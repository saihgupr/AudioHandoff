#import "AHCoordinator.h"
#import <UIKit/UIKit.h>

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
    NSString *_lastConnectTarget;
    NSTimeInterval _lastConnectTime;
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
        _showDebugNotifications = YES;
        _isCurrentlyPlaying = NO;
        _managedHeadphones = @[];
        [self loadPreferences];
    }
    return self;
}

- (void)showDebugBanner:(NSString *)text {
    AHLog(@"[Status] %@", text);
}

- (void)loadPreferences {
    NSString *path = PREFS_PATH;
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        path = ROOTLESS_PREFS_PATH;
    }
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:path];
    if (prefs) {
        if (prefs[@"enabled"]) _enabled = [prefs[@"enabled"] boolValue];
        if (prefs[@"showDebugNotifications"]) _showDebugNotifications = [prefs[@"showDebugNotifications"] boolValue];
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
    
    // Announce our presence so peers learn our IP for unicast fallback
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[AHMeshManager sharedInstance] broadcastType:@"ANNOUNCE"
                                      targetHeadphone:@""
                                        targetAddress:@""
                                              payload:@{@"platform": @"ios"}];
        AHLog(@"Sent ANNOUNCE to peers");
    });
}

- (void)handlePlaybackStateChanged:(BOOL)isPlaying app:(NSString *)app {
    if (isPlaying == _isCurrentlyPlaying) return;
    _isCurrentlyPlaying = isPlaying;
    if (!_enabled || _managedHeadphones.count == 0) return;

    AHBluetoothDevice *connectedDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones];

    if (isPlaying) {
        NSString *appName = app.length > 0 ? app : @"Media";
        AHLog(@"iOS Playback Started (app: %@). Connected: %@", appName, connectedDev.name ?: @"None");
        
        if (!connectedDev && !_isConnecting) {
            AHLog(@"Broadcasting REQUEST_AUDIO to peers");
            [[AHMeshManager sharedInstance] broadcastType:@"REQUEST_AUDIO"
                                          targetHeadphone:@""
                                            targetAddress:@""
                                                  payload:@{
                                                      @"playback_state": @"playing",
                                                      @"app_id": app ?: @"",
                                                      @"priority": @(10)
                                                  }];

            if (_pendingConnectBlock) {
                dispatch_block_cancel(_pendingConnectBlock);
            }

            __weak typeof(self) weakSelf = self;
            _pendingConnectBlock = dispatch_block_create(0, ^{
                [weakSelf performConnectionWithReason:@"iOS Playback Started"];
            });

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), _pendingConnectBlock);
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

    for (NSString *target in _managedHeadphones) {
        [self performConnectionToTarget:target reason:reason];
        AHBluetoothDevice *nowConn = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones];
        if (nowConn) break;
    }
}

- (void)performConnectionToTarget:(NSString *)target reason:(NSString *)reason {
    if (!target.length) return;
    AHBluetoothDevice *connectedDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:@[target]];
    if (connectedDev) return;

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (_isConnecting || ([target isEqualToString:_lastConnectTarget] && (now - _lastConnectTime) < 1.5)) {
        return;
    }
    _isConnecting = YES;
    _lastConnectTarget = [target copy];
    _lastConnectTime = now;

    AHBluetoothDevice *dev = [[AHBluetoothManager sharedInstance] findDeviceNamed:target orAddress:target];
    NSString *displayName = dev.name.length ? dev.name : target;

    AHLog(@"Connecting to %@ (%@) (reason: %@)...", displayName, target, reason);
    [self showDebugBanner:[NSString stringWithFormat:@"🎧 Connecting to %@", displayName]];

    BOOL success = [[AHBluetoothManager sharedInstance] connectToDeviceNamed:target orAddress:target];
    _isConnecting = NO;

    if (success) {
        AHLog(@"Initiated connect to %@ (%@)", displayName, target);
    } else {
        AHLog(@"Failed to initiate connect to %@ (%@)", displayName, target);
        [self showDebugBanner:[NSString stringWithFormat:@"❌ Failed to connect to %@", displayName]];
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
        NSMutableArray *checkList = [NSMutableArray array];
        if (name.length > 0) [checkList addObject:name];
        if (addr.length > 0 && ![checkList containsObject:addr]) [checkList addObject:addr];
        for (NSString *h in _managedHeadphones) {
            if (![checkList containsObject:h]) [checkList addObject:h];
        }
        AHBluetoothDevice *activeDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:checkList];

        AHLog(@"[Mesh] REQUEST_AUDIO from '%@': targetName='%@' targetAddr='%@' checkList=%@ activeDev=%@",
              senderName, name ?: @"(nil)", addr ?: @"(nil)", checkList, activeDev.name ?: @"(none)");

        if (activeDev) {
            AHLog(@"Disconnecting %@ (%@) on behalf of remote node '%@'...",
                  activeDev.name, activeDev.address, senderName);
            [self showDebugBanner:[NSString stringWithFormat:@"🎧 Releasing %@ to '%@'", activeDev.name, senderName]];

            // Dispatch to background so the mesh callback returns immediately.
            // disconnectDeviceNamed: now dispatch_syncs to main internally, so it's safe here.
            NSString *devName = activeDev.name;
            NSString *devAddr = activeDev.address;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                BOOL disconn = [[AHBluetoothManager sharedInstance] disconnectDeviceNamed:devName orAddress:devAddr];
                AHLog(@"Disconnect result for %@: %@ — broadcasting RELEASE_AUDIO", devName, disconn ? @"SUCCESS" : @"FAILED");

                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (!disconn) {
                        [self showDebugBanner:[NSString stringWithFormat:@"⚠️ Failed to release %@ — notifying Mac anyway", devName]];
                    }
                    [[AHMeshManager sharedInstance] broadcastType:@"RELEASE_AUDIO"
                                                  targetHeadphone:devName
                                                    targetAddress:devAddr
                                                          payload:@{
                                                              @"playback_state": @"paused",
                                                              @"success": @(disconn)
                                                          }];
                });
            });
        } else {
            AHLog(@"[Mesh] REQUEST_AUDIO: no matching connected device found on iOS — ignoring");
        }
    } else if ([type isEqualToString:@"AUDIO_IN_USE"]) {
        AHLog(@"Remote node '%@' is actively playing audio. Suppressing connection attempt.", senderName);
        if (_pendingConnectBlock) {
            dispatch_block_cancel(_pendingConnectBlock);
            _pendingConnectBlock = nil;
        }
    } else if ([type isEqualToString:@"RELEASE_AUDIO"]) {
        if (!_isCurrentlyPlaying && !_pendingConnectBlock) {
            AHLog(@"Remote node '%@' released audio, but iOS is not playing media. Ignoring.", senderName);
            return;
        }

        NSString *name = message[@"target_bt"][@"name"];
        NSString *addr = message[@"target_bt"][@"address"];
        NSString *reqTarget = (name.length > 0) ? name : ((addr.length > 0) ? addr : _managedHeadphones.firstObject);
        
        AHLog(@"Remote node '%@' released audio for '%@'. Connecting immediately on iOS!", senderName, reqTarget);
        
        if (_pendingConnectBlock) {
            dispatch_block_cancel(_pendingConnectBlock);
            _pendingConnectBlock = nil;
        }
        if (reqTarget) {
            [self performConnectionToTarget:reqTarget reason:@"Peer Released Audio"];
        }
    }
}

@end
