#import "AHCoordinator.h"

#define PREFS_PATH @"/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist"
#define ROOTLESS_PREFS_PATH @"/var/jb/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist"

static void AHLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    
    NSLog(@"[AudioHandoff] %@", msg);
    NSString *logLine = [NSString stringWithFormat:@"[%@] %@\n", [NSDate date], msg];
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:@"/tmp/audiohandoff.log"];
    if (!handle) {
        [@"" writeToFile:@"/tmp/audiohandoff.log" atomically:YES encoding:NSUTF8StringEncoding error:nil];
        handle = [NSFileHandle fileHandleForWritingAtPath:@"/tmp/audiohandoff.log"];
    }
    [handle seekToEndOfFile];
    [handle writeData:[logLine dataUsingEncoding:NSUTF8StringEncoding]];
    [handle closeFile];
}

@implementation AHCoordinator {
    BOOL _isConnecting;
    BOOL _isCurrentlyPlaying;
    dispatch_block_t _pendingConnectBlock;
}

+ (instancetype)sharedInstance {
    static AHCoordinator *sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sharedInstance = [[self alloc] init];
    });
    return sharedInstance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _enabled = YES;
        _isCurrentlyPlaying = NO;
        _managedHeadphones = @[];
        [self loadPreferences];
    }
    return self;
}

- (void)loadPreferences {
    NSString *path = PREFS_PATH;
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        path = ROOTLESS_PREFS_PATH;
    }
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:path];
    if (prefs) {
        if (prefs[@"enabled"]) _enabled = [prefs[@"enabled"] boolValue];
        if (prefs[@"managedHeadphones"] && [prefs[@"managedHeadphones"] isKindOfClass:[NSArray class]]) {
            _managedHeadphones = [prefs[@"managedHeadphones"] copy];
        } else if (prefs[@"targetHeadphone"]) {
            _managedHeadphones = @[prefs[@"targetHeadphone"]];
        }
    }
}

- (void)start {
    [self loadPreferences];
    [AHMeshManager sharedInstance].delegate = self;
    [[AHMeshManager sharedInstance] startListening];
    AHLog(@"Started on iOS. Managed: %@", _managedHeadphones);
}

- (void)handlePlaybackStateChanged:(BOOL)isPlaying app:(NSString *)app {
    if (isPlaying == _isCurrentlyPlaying) return;
    _isCurrentlyPlaying = isPlaying;
    if (!_enabled || _managedHeadphones.count == 0) return;

    AHBluetoothDevice *connectedDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones];

    if (isPlaying) {
        AHLog(@"iOS Playback Started (app: %@). Connected: %@", app, connectedDev.name ?: @"None");
        if (!connectedDev && !_isConnecting) {
            // Broadcast audio request to mesh for all managed headphones
            for (NSString *target in _managedHeadphones) {
                [[AHMeshManager sharedInstance] broadcastType:@"REQUEST_AUDIO"
                                              targetHeadphone:target
                                                targetAddress:target
                                                      payload:@{
                                                          @"playback_state": @"playing",
                                                          @"app_id": app ?: @"",
                                                          @"priority": @(10)
                                                      }];
            }

            if (_pendingConnectBlock) {
                dispatch_block_cancel(_pendingConnectBlock);
            }

            // Immediately attempt direct connection, with fallback timer
            __weak typeof(self) weakSelf = self;
            _pendingConnectBlock = dispatch_block_create(0, ^{
                [weakSelf performConnectionWithReason:@"iOS Playback Started"];
            });

            // Quick 250ms debounce in case peer yields first
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), _pendingConnectBlock);
        }
    } else {
        AHLog(@"iOS Playback Paused/Stopped");
        if (_pendingConnectBlock) {
            dispatch_block_cancel(_pendingConnectBlock);
            _pendingConnectBlock = nil;
        }
    }
}

- (void)performConnectionWithReason:(NSString *)reason {
    if (_isConnecting || _managedHeadphones.count == 0) return;
    AHBluetoothDevice *connectedDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones];
    if (connectedDev) return;

    _isConnecting = YES;
    NSTimeInterval startTs = [[NSDate date] timeIntervalSince1970];
    NSString *target = _managedHeadphones.firstObject;
    AHLog(@"Connecting to %@ (reason: %@)...", target, reason);

    BOOL success = [[AHBluetoothManager sharedInstance] connectToDeviceNamed:target orAddress:target];
    _isConnecting = NO;

    NSTimeInterval elapsedMs = ([[NSDate date] timeIntervalSince1970] - startTs) * 1000.0;
    if (success) {
        AHLog(@"Successfully initiated connect in %.0fms", elapsedMs);
        [[AHMeshManager sharedInstance] broadcastType:@"CLAIM_AUDIO"
                                      targetHeadphone:target
                                        targetAddress:target
                                              payload:@{
                                                  @"playback_state": @"connected",
                                                  @"latency_ms": @(elapsedMs),
                                                  @"success": @(YES)
                                              }];
    }
}

#pragma mark - AHMeshManagerDelegate

- (void)didReceiveMeshMessage:(NSDictionary *)message fromIP:(NSString *)ip {
    if (!_enabled) return;
    NSString *type = message[@"type"];
    NSDictionary *sender = message[@"sender"];
    NSString *senderName = sender[@"name"] ?: @"Remote";
    AHLog(@"[Mesh] Received '%@' from '%@' (%@)", type, senderName, ip);

    if ([type isEqualToString:@"REQUEST_AUDIO"]) {
        NSString *addr = message[@"target_bt"][@"address"];
        NSString *name = message[@"target_bt"][@"name"];
        NSString *reqTarget = (addr.length > 0) ? addr : ((name.length > 0) ? name : nil);
        NSArray *checkList = reqTarget ? @[reqTarget] : _managedHeadphones;
        AHBluetoothDevice *activeDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:checkList];

        if (activeDev) {
            // If iOS is currently actively playing media, DO NOT yield!
            if (_isCurrentlyPlaying) {
                AHLog(@"Remote '%@' requested audio, but iOS is actively PLAYING. Denying takeover.", senderName);
                [[AHMeshManager sharedInstance] broadcastType:@"AUDIO_IN_USE"
                                              targetHeadphone:activeDev.name
                                                targetAddress:activeDev.address
                                                      payload:@{
                                                          @"playback_state": @"playing",
                                                          @"success": @(NO)
                                                      }];
                return;
            }

            AHLog(@"Remote node '%@' requested audio (iOS is paused/idle). Disconnecting %@ on iOS...", senderName, activeDev.name);
            BOOL disconn = [[AHBluetoothManager sharedInstance] disconnectDeviceNamed:activeDev.name orAddress:activeDev.address];

            [[AHMeshManager sharedInstance] broadcastType:@"RELEASE_AUDIO"
                                          targetHeadphone:activeDev.name
                                            targetAddress:activeDev.address
                                                  payload:@{
                                                      @"playback_state": @"paused",
                                                      @"success": @(disconn)
                                                  }];
        }
    } else if ([type isEqualToString:@"AUDIO_IN_USE"]) {
        AHLog(@"Remote node '%@' is actively playing audio. Suppressing connection attempt.", senderName);
        if (_pendingConnectBlock) {
            dispatch_block_cancel(_pendingConnectBlock);
            _pendingConnectBlock = nil;
        }
    } else if ([type isEqualToString:@"RELEASE_AUDIO"]) {
        NSString *addr = message[@"target_bt"][@"address"];
        NSString *name = message[@"target_bt"][@"name"];
        NSString *reqTarget = (addr.length > 0) ? addr : ((name.length > 0) ? name : _managedHeadphones.firstObject);
        
        AHLog(@"Remote node released audio for '%@'. Connecting immediately on iOS!", reqTarget);
        if (_pendingConnectBlock) {
            dispatch_block_cancel(_pendingConnectBlock);
            _pendingConnectBlock = nil;
        }
        if (reqTarget) {
            [[AHBluetoothManager sharedInstance] connectToDeviceNamed:reqTarget orAddress:reqTarget];
        }
    }
}

@end
