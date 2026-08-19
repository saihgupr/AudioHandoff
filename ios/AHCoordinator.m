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

@interface AHBannerHUD : NSObject
+ (void)showBannerWithText:(NSString *)text;
@end

@implementation AHBannerHUD

static UIWindow *sBannerWindow = nil;
static UILabel *sBannerLabel = nil;
static dispatch_block_t sDismissBlock = nil;

+ (void)showBannerWithText:(NSString *)text {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (sDismissBlock) {
            dispatch_block_cancel(sDismissBlock);
            sDismissBlock = nil;
        }

        if (!sBannerWindow) {
            if (@available(iOS 13.0, *)) {
                UIWindowScene *scene = nil;
                for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
                    if ([s isKindOfClass:[UIWindowScene class]] && s.activationState == UISceneActivationStateForegroundActive) {
                        scene = (UIWindowScene *)s;
                        break;
                    }
                }
                if (scene) {
                    sBannerWindow = [[UIWindow alloc] initWithWindowScene:scene];
                } else {
                    sBannerWindow = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
                }
            } else {
                sBannerWindow = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
            }

            sBannerWindow.windowLevel = UIWindowLevelAlert + 100.0;
            sBannerWindow.userInteractionEnabled = NO;
            sBannerWindow.backgroundColor = [UIColor clearColor];

            UIViewController *vc = [[UIViewController alloc] init];
            vc.view.backgroundColor = [UIColor clearColor];
            sBannerWindow.rootViewController = vc;

            CGFloat screenWidth = [UIScreen mainScreen].bounds.size.width;
            UIView *pillView = [[UIView alloc] initWithFrame:CGRectMake((screenWidth - 340) / 2.0, 52, 340, 48)];
            pillView.tag = 999;
            pillView.backgroundColor = [UIColor colorWithRed:0.12 green:0.12 blue:0.14 alpha:0.95];
            pillView.layer.cornerRadius = 24;
            pillView.layer.masksToBounds = YES;
            pillView.layer.borderWidth = 1.0;
            pillView.layer.borderColor = [UIColor colorWithWhite:0.35 alpha:0.8].CGColor;
            pillView.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;

            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectInset(pillView.bounds, 14, 4)];
            lbl.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
            lbl.textColor = [UIColor whiteColor];
            lbl.textAlignment = NSTextAlignmentCenter;
            lbl.numberOfLines = 2;
            lbl.adjustsFontSizeToFitWidth = YES;
            [pillView addSubview:lbl];
            sBannerLabel = lbl;

            [vc.view addSubview:pillView];
        }

        sBannerLabel.text = text;
        sBannerWindow.hidden = NO;
        sBannerWindow.alpha = 0.0;

        UIView *pill = [sBannerWindow.rootViewController.view viewWithTag:999];
        pill.transform = CGAffineTransformMakeTranslation(0, -35);

        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            sBannerWindow.alpha = 1.0;
            pill.transform = CGAffineTransformIdentity;
        } completion:nil];

        sDismissBlock = dispatch_block_create(0, ^{
            [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
                sBannerWindow.alpha = 0.0;
                pill.transform = CGAffineTransformMakeTranslation(0, -35);
            } completion:^(BOOL finished) {
                if (finished && sBannerWindow.alpha == 0.0) {
                    sBannerWindow.hidden = YES;
                }
            }];
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), sDismissBlock);
    });
}
@end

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
        _showDebugNotifications = YES;
        _isCurrentlyPlaying = NO;
        _managedHeadphones = @[];
        [self loadPreferences];
    }
    return self;
}

- (void)showDebugBanner:(NSString *)text {
    if (_showDebugNotifications) {
        [AHBannerHUD showBannerWithText:text];
    }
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
}

- (void)handlePlaybackStateChanged:(BOOL)isPlaying app:(NSString *)app {
    if (isPlaying == _isCurrentlyPlaying) return;
    _isCurrentlyPlaying = isPlaying;
    if (!_enabled || _managedHeadphones.count == 0) return;

    AHBluetoothDevice *connectedDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones];

    if (isPlaying) {
        NSString *appName = app.length > 0 ? app : @"Media";
        AHLog(@"iOS Playback Started (app: %@). Connected: %@", appName, connectedDev.name ?: @"None");
        [self showDebugBanner:[NSString stringWithFormat:@"🎵 iOS Media Playing (%@)", appName]];
        
        if (!connectedDev && !_isConnecting) {
            for (NSString *target in _managedHeadphones) {
                AHLog(@"Broadcasting REQUEST_AUDIO for '%@'", target);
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

            __weak typeof(self) weakSelf = self;
            _pendingConnectBlock = dispatch_block_create(0, ^{
                [weakSelf performConnectionWithReason:@"iOS Playback Started"];
            });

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

    _isConnecting = YES;
    NSTimeInterval startTs = [[NSDate date] timeIntervalSince1970];
    AHLog(@"Connecting to %@ (reason: %@)...", target, reason);
    [self showDebugBanner:[NSString stringWithFormat:@"🎧 Connecting to %@...", target]];

    BOOL success = [[AHBluetoothManager sharedInstance] connectToDeviceNamed:target orAddress:target];
    _isConnecting = NO;

    NSTimeInterval elapsedMs = ([[NSDate date] timeIntervalSince1970] - startTs) * 1000.0;
    if (success) {
        AHLog(@"Successfully initiated connect to %@ in %.0fms", target, elapsedMs);
        [self showDebugBanner:[NSString stringWithFormat:@"🎧 Connected to %@ (%.0fms)", target, elapsedMs]];
        [[AHMeshManager sharedInstance] broadcastType:@"CLAIM_AUDIO"
                                      targetHeadphone:target
                                        targetAddress:target
                                              payload:@{
                                                  @"playback_state": @"connected",
                                                  @"latency_ms": @(elapsedMs),
                                                  @"success": @(YES)
                                              }];
    } else {
        AHLog(@"Failed to initiate connect to %@", target);
        [self showDebugBanner:[NSString stringWithFormat:@"❌ Failed to connect to %@", target]];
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

        [self showDebugBanner:[NSString stringWithFormat:@"📡 Recv REQUEST_AUDIO from '%@'", senderName]];

        if (activeDev) {
            if (_isCurrentlyPlaying) {
                AHLog(@"Remote '%@' requested audio, but iOS is actively PLAYING. Denying takeover.", senderName);
                [self showDebugBanner:[NSString stringWithFormat:@"⚠️ Denied takeover to '%@' (iOS Playing)", senderName]];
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
            [self showDebugBanner:[NSString stringWithFormat:@"🎧 Releasing %@ to '%@'...", activeDev.name, senderName]];
            BOOL disconn = [[AHBluetoothManager sharedInstance] disconnectDeviceNamed:activeDev.name orAddress:activeDev.address];

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [[AHMeshManager sharedInstance] broadcastType:@"RELEASE_AUDIO"
                                              targetHeadphone:activeDev.name
                                                targetAddress:activeDev.address
                                                      payload:@{
                                                          @"playback_state": @"paused",
                                                          @"success": @(disconn)
                                                      }];
            });
        }
    } else if ([type isEqualToString:@"AUDIO_IN_USE"]) {
        AHLog(@"Remote node '%@' is actively playing audio. Suppressing connection attempt.", senderName);
        [self showDebugBanner:[NSString stringWithFormat:@"⚠️ '%@' is actively playing audio", senderName]];
        if (_pendingConnectBlock) {
            dispatch_block_cancel(_pendingConnectBlock);
            _pendingConnectBlock = nil;
        }
    } else if ([type isEqualToString:@"RELEASE_AUDIO"]) {
        NSString *addr = message[@"target_bt"][@"address"];
        NSString *name = message[@"target_bt"][@"name"];
        NSString *reqTarget = (addr.length > 0) ? addr : ((name.length > 0) ? name : _managedHeadphones.firstObject);
        
        AHLog(@"Remote node '%@' released audio for '%@'. Connecting immediately on iOS!", senderName, reqTarget);
        [self showDebugBanner:[NSString stringWithFormat:@"📡 '%@' released audio! Connecting...", senderName]];
        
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
