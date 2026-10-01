#import "AHCoordinator.h"
#import <MediaPlayer/MediaPlayer.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>
#import <dlfcn.h>

#define PREFS_PATH @"/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist"
#define ROOTLESS_PREFS_PATH @"/var/jb/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist"

static void AHLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    
    NSLog(@"[AudioHandoff] %@", msg);

    static NSDateFormatter *sDateFormatter = nil;
    static dispatch_queue_t sLogQueue = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sDateFormatter = [[NSDateFormatter alloc] init];
        [sDateFormatter setDateFormat:@"yyyy-MM-dd'T'HH:mm:ss'Z'"];
        sLogQueue = dispatch_queue_create("com.saihgupr.audiohandoff.logger", DISPATCH_QUEUE_SERIAL);
    });

    dispatch_async(sLogQueue, ^{
        NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [sDateFormatter stringFromDate:[NSDate date]], msg];
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        if (data) {
            NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:@"/tmp/audiohandoff_ios.log"];
            if (handle) {
                [handle seekToEndOfFile];
                [handle writeData:data];
                [handle closeFile];
            } else {
                [data writeToFile:@"/tmp/audiohandoff_ios.log" atomically:NO];
            }
        }
    });
}

@interface AHBannerHUD : NSObject
+ (void)showHUDWithTitle:(NSString *)title subtitle:(NSString *)subtitle icon:(NSString *)iconSymbol;
+ (void)showBannerWithText:(NSString *)text;
@end

@implementation AHBannerHUD

static UIWindow *sHUDWindow = nil;
static NSString *sLastHUDKey = nil;
static NSTimeInterval sLastHUDTime = 0;

+ (void)showBannerWithText:(NSString *)text {
    if (!text.length) return;
    [self showHUDWithTitle:@"AudioHandoff" subtitle:text icon:@"headphones"];
}

+ (void)showHUDWithTitle:(NSString *)title subtitle:(NSString *)subtitle icon:(NSString *)iconSymbol {
    if (!title.length && !subtitle.length) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *key = [NSString stringWithFormat:@"%@|%@|%@", title ?: @"", subtitle ?: @"", iconSymbol ?: @""];
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        if ([key isEqualToString:sLastHUDKey] && (now - sLastHUDTime) < 1.5) {
            return;
        }
        sLastHUDKey = [key copy];
        sLastHUDTime = now;

        if (sHUDWindow) {
            [sHUDWindow.layer removeAllAnimations];
            sHUDWindow.hidden = YES;
            sHUDWindow = nil;
        }

        CGRect screenBounds = [UIScreen mainScreen].bounds;
        CGFloat screenWidth = screenBounds.size.width;

        // Fonts matching native iOS Ringer / Dynamic HUD
        UIFont *titleFont = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
        UIFont *subtitleFont = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];

        CGFloat maxTextWidth = 0;
        if (title.length) {
            CGSize titleSize = [title sizeWithAttributes:@{NSFontAttributeName: titleFont}];
            maxTextWidth = titleSize.width;
        }
        if (subtitle.length) {
            CGSize subSize = [subtitle sizeWithAttributes:@{NSFontAttributeName: subtitleFont}];
            if (subSize.width > maxTextWidth) {
                maxTextWidth = subSize.width;
            }
        }

        BOOL hasIcon = NO;
        if (iconSymbol && ![iconSymbol isEqualToString:@""] && ![iconSymbol isEqualToString:@"none"]) {
            if (@available(iOS 13.0, *)) {
                if ([UIImage systemImageNamed:iconSymbol]) {
                    hasIcon = YES;
                }
            }
        }

        CGFloat leftPadding = 16.0;
        CGFloat iconWidth = hasIcon ? 20.0 : 0.0;
        CGFloat iconGap = hasIcon ? 10.0 : 0.0;
        CGFloat leftMargin = leftPadding + iconWidth + iconGap;

        CGFloat pillWidth = maxTextWidth + 2 * leftMargin;
        pillWidth = MAX(150.0, MIN(pillWidth, screenWidth - 32.0));

        BOOL hasSubtitle = (subtitle && ![subtitle isEqualToString:@""]);
        CGFloat pillHeight = hasSubtitle ? 50.0 : 40.0;

        CGFloat pillX = (screenWidth - pillWidth) / 2.0;
        CGFloat startY = -pillHeight - 20.0;

        CGFloat statusBarHeight = 20.0;
        if (@available(iOS 13.0, *)) {
            UIWindowScene *activeScene = nil;
            for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
                if ([s isKindOfClass:[UIWindowScene class]] && s.activationState == UISceneActivationStateForegroundActive) {
                    activeScene = (UIWindowScene *)s;
                    break;
                }
            }
            if (activeScene && activeScene.statusBarManager) {
                statusBarHeight = activeScene.statusBarManager.statusBarFrame.size.height;
            }
        }
        if (statusBarHeight == 0) {
            #pragma clang diagnostic push
            #pragma clang diagnostic ignored "-Wdeprecated-declarations"
            statusBarHeight = [UIApplication sharedApplication].statusBarFrame.size.height;
            #pragma clang diagnostic pop
        }

        CGFloat targetY = (statusBarHeight > 24.0) ? 15.0 : 12.0;

        UIWindow *hudWindow = nil;
        if (@available(iOS 13.0, *)) {
            UIWindowScene *activeScene = nil;
            for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
                if ([s isKindOfClass:[UIWindowScene class]] && s.activationState == UISceneActivationStateForegroundActive) {
                    activeScene = (UIWindowScene *)s;
                    break;
                }
            }
            if (activeScene) {
                hudWindow = [[UIWindow alloc] initWithWindowScene:activeScene];
                hudWindow.frame = CGRectMake(pillX, startY, pillWidth, pillHeight);
            } else {
                hudWindow = [[UIWindow alloc] initWithFrame:CGRectMake(pillX, startY, pillWidth, pillHeight)];
            }
        } else {
            hudWindow = [[UIWindow alloc] initWithFrame:CGRectMake(pillX, startY, pillWidth, pillHeight)];
        }

        sHUDWindow = hudWindow;
        hudWindow.windowLevel = UIWindowLevelAlert + 3000.0;
        hudWindow.backgroundColor = [UIColor clearColor];
        hudWindow.userInteractionEnabled = NO;

        UIViewController *rootVC = [[UIViewController alloc] init];
        rootVC.view.frame = CGRectMake(0, 0, pillWidth, pillHeight);
        rootVC.view.backgroundColor = [UIColor clearColor];
        hudWindow.rootViewController = rootVC;

        BOOL isDarkMode = YES;
        if (@available(iOS 12.0, *)) {
            if ([UIScreen mainScreen].traitCollection.userInterfaceStyle == UIUserInterfaceStyleLight) {
                isDarkMode = NO;
            }
        }

        UIBlurEffectStyle blurStyle = UIBlurEffectStyleDark;
        if (@available(iOS 13.0, *)) {
            blurStyle = isDarkMode ? UIBlurEffectStyleSystemMaterialDark : UIBlurEffectStyleSystemMaterialLight;
        }

        UIColor *titleColor = isDarkMode ? [UIColor whiteColor] : [UIColor colorWithWhite:0.0 alpha:0.85];
        UIColor *subColor = isDarkMode ? [UIColor colorWithWhite:1.0 alpha:0.65] : [UIColor colorWithWhite:0.0 alpha:0.5];
        UIColor *iconColor = isDarkMode ? [UIColor whiteColor] : [UIColor colorWithWhite:0.0 alpha:0.75];

        UIBlurEffect *blurEffect = [UIBlurEffect effectWithStyle:blurStyle];
        UIVisualEffectView *blurView = [[UIVisualEffectView alloc] initWithEffect:blurEffect];
        blurView.frame = CGRectMake(0, 0, pillWidth, pillHeight);
        blurView.layer.cornerRadius = pillHeight / 2.0;
        blurView.layer.masksToBounds = YES;
        [rootVC.view addSubview:blurView];

        if (hasIcon) {
            UIImage *iconImage = nil;
            if (@available(iOS 13.0, *)) {
                UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:16.0 weight:UIImageSymbolWeightMedium];
                iconImage = [UIImage systemImageNamed:iconSymbol withConfiguration:config];
            } else {
                iconImage = [UIImage systemImageNamed:iconSymbol];
            }

            if (iconImage) {
                UIImageView *iconView = [[UIImageView alloc] initWithImage:iconImage];
                iconView.tintColor = iconColor;
                iconView.contentMode = UIViewContentModeScaleAspectFit;
                iconView.frame = CGRectMake(leftPadding, (pillHeight - 20) / 2.0, 20, 20);
                [rootVC.view addSubview:iconView];
            }
        }

        NSTextAlignment alignment = NSTextAlignmentCenter;
        if (hasSubtitle) {
            UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 8.0, pillWidth, 18.0)];
            titleLabel.text = title;
            titleLabel.textColor = titleColor;
            titleLabel.font = titleFont;
            titleLabel.textAlignment = alignment;
            [rootVC.view addSubview:titleLabel];

            UILabel *subLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 26.0, pillWidth, 16.0)];
            subLabel.text = subtitle;
            subLabel.textColor = subColor;
            subLabel.font = subtitleFont;
            subLabel.textAlignment = alignment;
            [rootVC.view addSubview:subLabel];
        } else {
            UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, pillWidth, pillHeight)];
            titleLabel.text = title;
            titleLabel.textColor = titleColor;
            titleLabel.font = titleFont;
            titleLabel.textAlignment = alignment;
            [rootVC.view addSubview:titleLabel];
        }

        hudWindow.hidden = NO;

        [UIView animateWithDuration:0.5
                              delay:0.0
             usingSpringWithDamping:0.75
              initialSpringVelocity:1.0
                            options:UIViewAnimationOptionCurveEaseInOut
                         animations:^{
                             hudWindow.frame = CGRectMake(pillX, targetY, pillWidth, pillHeight);
                         }
                         completion:^(BOOL finished) {
                             if (sHUDWindow != hudWindow) {
                                 hudWindow.hidden = YES;
                                 return;
                             }
                             [UIView animateWithDuration:0.4
                                                   delay:2.2
                                                 options:UIViewAnimationOptionCurveEaseInOut
                                              animations:^{
                                                  hudWindow.frame = CGRectMake(pillX, startY, pillWidth, pillHeight);
                                              }
                                              completion:^(BOOL finished2) {
                                                  hudWindow.hidden = YES;
                                                  if (sHUDWindow == hudWindow) {
                                                      sHUDWindow = nil;
                                                  }
                                              }];
                         }];
    });
}
@end

@implementation AHCoordinator {
    BOOL _isConnecting;
    BOOL _isCurrentlyPlaying;
    NSArray *_managedHeadphones;
    NSString *_lastConnectTarget;
    NSTimeInterval _lastConnectTime;
    NSString *_lastYieldTarget;
    NSTimeInterval _lastYieldTime;
    NSMutableDictionary<NSString *, NSDictionary *> *_peerPlaybackStates;
    // Cooldowns to prevent ping-pong REQUEST_AUDIO loops
    NSTimeInterval _lastRequestAudioTime;          // for handlePlaybackStateChanged
    NSTimeInterval _lastPlaybackStopTime;         // to distinguish track transitions from genuine play starts
    NSMutableDictionary<NSString *, NSNumber *> *_autoTransferLastRequestTime; // per-target for CLAIM_AUDIO
    dispatch_source_t _fallbackConnectTimer;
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
        _showNotifications = YES;
        _autoTransferWhenPlaying = YES;
        _isCurrentlyPlaying = NO;
        _managedHeadphones = @[];
        _peerPlaybackStates = [NSMutableDictionary dictionary];
        _lastRequestAudioTime = 0;
        _lastPlaybackStopTime = 0;
        _autoTransferLastRequestTime = [NSMutableDictionary dictionary];
        [self loadPreferences];
    }
    return self;
}

- (void)showHUDWithTitle:(NSString *)title subtitle:(NSString *)subtitle icon:(NSString *)icon {
    AHLog(@"[HUD] %@ - %@ (%@)", title, subtitle, icon);
    if (_enabled && _showNotifications) {
        [AHBannerHUD showHUDWithTitle:title subtitle:subtitle icon:icon];
    }
}

- (void)showBanner:(NSString *)text {
    if (!text.length) return;
    NSString *clean = text;
    NSString *icon = @"headphones";
    if ([clean hasPrefix:@"🎧 "]) {
        clean = [clean substringFromIndex:3];
        icon = @"headphones";
    } else if ([clean hasPrefix:@"❌ "]) {
        clean = [clean substringFromIndex:3];
        icon = @"xmark.circle";
    } else if ([clean hasPrefix:@"⚠️ "]) {
        clean = [clean substringFromIndex:3];
        icon = @"exclamationmark.triangle";
    } else if ([clean hasPrefix:@"📡 "]) {
        clean = [clean substringFromIndex:3];
        icon = @"antenna.radiowaves.left.and.right";
    }
    [self showHUDWithTitle:@"AudioHandoff" subtitle:clean icon:icon];
}

- (void)showDebugBanner:(NSString *)text {
    [self showBanner:text];
}

- (void)loadPreferences {
    NSString *path = PREFS_PATH;
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        path = ROOTLESS_PREFS_PATH;
    }
    // Default backgroundPolling to NO for battery saving
    _backgroundPollingEnabled = NO;
    _autoTransferWhenPlaying = YES;
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:path];
    if (prefs) {
        if (prefs[@"enabled"]) _enabled = [prefs[@"enabled"] boolValue];
        if (prefs[@"showNotifications"]) _showNotifications = [prefs[@"showNotifications"] boolValue];
        if (prefs[@"autoTransferWhenPlaying"]) _autoTransferWhenPlaying = [prefs[@"autoTransferWhenPlaying"] boolValue];
        if (prefs[@"backgroundPolling"]) _backgroundPollingEnabled = [prefs[@"backgroundPolling"] boolValue];
        if (prefs[@"managedHeadphones"] && [prefs[@"managedHeadphones"] isKindOfClass:[NSArray class]]) {
            _managedHeadphones = [prefs[@"managedHeadphones"] copy];
        } else if (prefs[@"targetHeadphone"]) {
            _managedHeadphones = @[prefs[@"targetHeadphone"]];
        }
    }
    AHLog(@"Preferences loaded: enabled=%d, showNotifications=%d, autoTransferWhenPlaying=%d, backgroundPolling=%d, managedHeadphones=%@",
          _enabled, _showNotifications, _autoTransferWhenPlaying, _backgroundPollingEnabled, _managedHeadphones);
}

- (void)updatePeerPlaybackStateForPeer:(NSString *)peerId name:(NSString *)name isPlaying:(BOOL)isPlaying {
    if (!peerId.length) return;
    @synchronized(_peerPlaybackStates) {
        _peerPlaybackStates[peerId] = @{
            @"name": name ?: @"Remote",
            @"isPlaying": @(isPlaying),
            @"timestamp": [NSDate date]
        };
    }
}

- (NSUInteger)otherPeersPlayingCountExcluding:(NSArray<NSString *> *)excluding {
    NSUInteger count = 0;
    NSDate *now = [NSDate date];
    @synchronized(_peerPlaybackStates) {
        for (NSString *peerId in _peerPlaybackStates) {
            NSDictionary *info = _peerPlaybackStates[peerId];
            NSString *peerName = info[@"name"];
            if ([excluding containsObject:peerId] || (peerName && [excluding containsObject:peerName])) {
                continue;
            }
            NSDate *ts = info[@"timestamp"];
            if (ts && [now timeIntervalSinceDate:ts] < 60.0 && [info[@"isPlaying"] boolValue]) {
                count++;
            }
        }
    }
    return count;
}

- (void)start {
    [self loadPreferences];
    [AHMeshManager sharedInstance].delegate = self;
    [[AHMeshManager sharedInstance] startListening];
    [AHBluetoothManager sharedInstance].delegate = self;
    AHLog(@"Started on iOS. Managed: %@", _managedHeadphones);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSString *primaryTarget = self->_managedHeadphones.firstObject ?: @"";
        AHBluetoothDevice *targetDev = [[AHBluetoothManager sharedInstance] findDeviceNamed:primaryTarget orAddress:primaryTarget];
        NSString *targetName = targetDev.name.length ? targetDev.name : primaryTarget;
        NSString *targetAddr = targetDev.address ?: @"";
        [[AHMeshManager sharedInstance] broadcastType:@"ANNOUNCE"
                                      targetHeadphone:targetName
                                        targetAddress:targetAddr
                                              payload:@{
                                                  @"playback_state": self->_isCurrentlyPlaying ? @"playing" : @"idle"
                                              }];
    });
}

- (BOOL)isManagedDevice:(AHBluetoothDevice *)device {
    if (!device || _managedHeadphones.count == 0) return NO;
    NSString *devName = [[device.name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    NSString *devAddr = [[[[[device.address lowercaseString] stringByReplacingOccurrencesOfString:@"-" withString:@""] stringByReplacingOccurrencesOfString:@":" withString:@""] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];

    for (NSString *target in _managedHeadphones) {
        NSString *cleanTarget = [[target stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
        NSString *cleanTargetNoPunct = [[[[cleanTarget stringByReplacingOccurrencesOfString:@"-" withString:@""] stringByReplacingOccurrencesOfString:@":" withString:@""] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];

        if ((cleanTargetNoPunct.length > 0 && devAddr.length > 0 && [devAddr isEqualToString:cleanTargetNoPunct]) ||
            (cleanTarget.length > 0 && ([devName isEqualToString:cleanTarget] || [devName containsString:cleanTarget] || [cleanTarget containsString:devName]))) {
            return YES;
        }
    }
    return NO;
}

#pragma mark - AHBluetoothManagerDelegate

- (void)bluetoothDeviceDidConnect:(AHBluetoothDevice *)device {
    AHLog(@"[BT Notification] Device connected: %@ (%@)", device.name, device.address);
    if ([self isManagedDevice:device]) {
        _isConnecting = NO;
        [self cancelFallbackTimeout];

        AHLog(@"Managed device connected: %@ — broadcasting CLAIM_AUDIO", device.name);
        [[AHMeshManager sharedInstance] broadcastType:@"CLAIM_AUDIO"
                                      targetHeadphone:device.name
                                        targetAddress:device.address
                                              payload:@{
                                                  @"playback_state": _isCurrentlyPlaying ? @"playing" : @"idle",
                                                  @"success": @(YES)
                                              }];

        NSString *devName = device.name;
        NSString *devAddr = device.address;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.85 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            if ([[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:@[devName ?: @"", devAddr ?: @""]]) {
                [strongSelf showHUDWithTitle:@"Connected" subtitle:devName icon:@"headphones.circle.fill"];
            }
        });
    }
}

- (void)bluetoothDeviceDidDisconnect:(AHBluetoothDevice *)device {
    AHLog(@"[BT Notification] Device disconnected: %@ (%@)", device.name, device.address);
}

- (void)bluetoothDeviceDidFailToConnect:(AHBluetoothDevice *)device {
    AHLog(@"[BT Notification] Device connect failed: %@ (%@)", device.name, device.address);
}

- (void)cancelFallbackTimeout {
    if (_fallbackConnectTimer) {
        dispatch_source_cancel(_fallbackConnectTimer);
        _fallbackConnectTimer = nil;
    }
}

- (void)armFallbackTimeoutToTarget:(NSString *)target {
    [self cancelFallbackTimeout];
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER, (int64_t)(0.05 * NSEC_PER_SEC));

    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf cancelFallbackTimeout];
        if (!strongSelf->_isCurrentlyPlaying || strongSelf->_isConnecting) return;
        AHBluetoothDevice *connectedDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:strongSelf->_managedHeadphones];
        if (connectedDev) return;

        AHLog(@"Fallback timeout expired (600ms) -> triggering direct connect to %@ (reason: Fallback Timeout)", target);
        [strongSelf performConnectionToTarget:target reason:@"Fallback Timeout (No Peer Holding Link)" showToast:NO];
    });
    _fallbackConnectTimer = timer;
    dispatch_resume(timer);
    AHLog(@"REQUEST_AUDIO broadcast sent, 600ms fallback armed for %@", target);
}

- (BOOL)isLocalPlaybackActive {
    Class wsClass = objc_getClass("SBMainWorkspace");
    if (!wsClass || ![wsClass respondsToSelector:@selector(sharedInstance)] || [wsClass performSelector:@selector(sharedInstance)] == nil) {
        return [AVAudioSession sharedInstance].isOtherAudioPlaying;
    }
    Class sbMediaClass = objc_getClass("SBMediaController");
    if (sbMediaClass) {
        id mediaCtrl = [sbMediaClass performSelector:@selector(sharedInstance)];
        if (mediaCtrl) {
            if ([mediaCtrl respondsToSelector:@selector(isPlaying)]) {
                if (((BOOL (*)(id, SEL))objc_msgSend)(mediaCtrl, @selector(isPlaying))) {
                    return YES;
                }
            }
        }
    }
    if ([AVAudioSession sharedInstance].isOtherAudioPlaying) {
        return YES;
    }
    return NO;
}

- (void)triggerPlaybackCheck {
    if (self.playbackCheckBlock) {
        self.playbackCheckBlock();
    }
}

- (void)handlePlaybackStateChanged:(BOOL)isPlaying app:(NSString *)app {
    BOOL stateChanged = (isPlaying != _isCurrentlyPlaying);
    _isCurrentlyPlaying = isPlaying;
    if (!_enabled || _managedHeadphones.count == 0) return;

    AHBluetoothDevice *connectedDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones];

    if (isPlaying) {
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        // Distinguish brief track transitions (gap < 2.0s) from genuine new playback starts
        BOOL isSongTransition = (stateChanged && _lastPlaybackStopTime > 0 && (now - _lastPlaybackStopTime) < 2.0);

        NSString *appName = app.length > 0 ? app : @"Media";
        if (stateChanged && !isSongTransition) {
            AHLog(@"iOS Playback Started (app: %@). Connected: %@", appName, connectedDev.name ?: @"None");
        }

        // Determine if REQUEST_AUDIO should be broadcast:
        // 1. Genuine start from stopped/paused state (stateChanged == YES)
        // 2. Un-gated recovery: Playback is active, managed headphones are NOT connected locally,
        //    and cooldown has elapsed since the last request (e.g. stale state recovery or missed release).
        BOOL shouldRequest = NO;
        if (!connectedDev && !_isConnecting && !isSongTransition) {
            if (stateChanged && (now - _lastRequestAudioTime > 2.0)) {
                shouldRequest = YES;
            } else if (!stateChanged && (now - _lastRequestAudioTime > 5.0)) {
                AHLog(@"iOS Playback Active (app: %@, un-gated recovery). Connected: None (last request: %.1fs ago)",
                      appName, (now - _lastRequestAudioTime));
                shouldRequest = YES;
            }
        }

        if (shouldRequest) {
            _lastRequestAudioTime = now;
            NSString *primaryTarget = _managedHeadphones.firstObject ?: @"";
            AHBluetoothDevice *targetDev = [[AHBluetoothManager sharedInstance] findDeviceNamed:primaryTarget orAddress:primaryTarget];
            NSString *targetName = targetDev.name.length ? targetDev.name : primaryTarget;
            NSString *targetAddr = targetDev.address ?: @"";

            AHLog(@"Broadcasting REQUEST_AUDIO to peers for %@ (%@)", targetName, targetAddr);
            [[AHMeshManager sharedInstance] broadcastType:@"REQUEST_AUDIO"
                                          targetHeadphone:targetName
                                            targetAddress:targetAddr
                                                  payload:@{
                                                      @"playback_state": @"playing",
                                                      @"app_id": app ?: @"",
                                                      @"priority": @(10)
                                                  }];
            [self armFallbackTimeoutToTarget:targetName];
        }
    } else if (stateChanged) {
        AHLog(@"iOS Playback Paused/Stopped");
        _lastPlaybackStopTime = [[NSDate date] timeIntervalSince1970];
        [self cancelFallbackTimeout];
    }
}

- (void)performConnectionToTarget:(NSString *)target reason:(NSString *)reason {
    [self performConnectionToTarget:target reason:reason showToast:NO];
}

- (void)performConnectionToTarget:(NSString *)target reason:(NSString *)reason showToast:(BOOL)showToast {
    [self cancelFallbackTimeout];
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

    AHLog(@"Connecting to %@ (%@) (reason: %@, showToast: %d)...", displayName, target, reason, showToast);
    if (showToast) {
        [self showHUDWithTitle:@"Connecting..." subtitle:displayName icon:@"headphones"];
    }

    __weak typeof(self) weakSelf = self;
    [[AHBluetoothManager sharedInstance] connectToDeviceNamed:target orAddress:target completion:^(BOOL success, AHBluetoothDevice *connectedDevice) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf->_isConnecting = NO;
            NSString *finalName = connectedDevice.name.length ? connectedDevice.name : displayName;

            if (success) {
                AHLog(@"Successfully connected Bluetooth link to %@ (%@)", finalName, target);
                [strongSelf applyConfiguredConnectedDeviceVolume];

                [[AHMeshManager sharedInstance] broadcastType:@"CLAIM_AUDIO"
                                              targetHeadphone:finalName
                                                targetAddress:connectedDevice.address ?: target
                                                      payload:@{
                                                          @"playback_state": strongSelf->_isCurrentlyPlaying ? @"playing" : @"idle",
                                                          @"success": @(YES)
                                                      }];

                NSString *targetDevName = finalName;
                NSString *targetDevAddr = connectedDevice.address ?: target;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.85 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if ([[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:@[targetDevName ?: @"", targetDevAddr ?: @""]]) {
                        [strongSelf showHUDWithTitle:@"Connected" subtitle:targetDevName icon:@"headphones.circle.fill"];
                    }
                });
            } else {
                AHLog(@"Failed to connect to %@ (%@)", finalName, target);
            }
        });
    }];
}

- (void)applyConfiguredConnectedDeviceVolume {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist"];
    NSNumber *configured = prefs[@"connectedDeviceVolume"];
    if (!configured) {
        prefs = [NSDictionary dictionaryWithContentsOfFile:@"/var/jb/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist"];
        configured = prefs[@"connectedDeviceVolume"];
    }
    NSNumber *enabled = prefs[@"connectedDeviceVolumeEnabled"];
    if (!enabled) {
        enabled = [NSDictionary dictionaryWithContentsOfFile:@"/var/jb/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist"][@"connectedDeviceVolumeEnabled"];
    }
    if (!enabled.boolValue || !configured || configured.integerValue < 0) return;

    float volume = MAX(0.0f, MIN(1.0f, configured.floatValue / 100.0f));
    dispatch_async(dispatch_get_main_queue(), ^{
        MPVolumeView *volumeView = [[MPVolumeView alloc] initWithFrame:CGRectMake(-1000, -1000, 1, 1)];
        volumeView.hidden = YES;
        UIWindow *window = nil;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
                if (candidate.isKeyWindow) { window = candidate; break; }
            }
            if (window) break;
        }
        if (!window) return;
        [window addSubview:volumeView];
        UISlider *slider = nil;
        for (UIView *subview in volumeView.subviews) {
            if ([subview isKindOfClass:[UISlider class]]) { slider = (UISlider *)subview; break; }
        }
        [slider setValue:volume animated:NO];
        [slider sendActionsForControlEvents:UIControlEventTouchUpInside];
        [volumeView removeFromSuperview];
    });
}


#pragma mark - AHMeshManagerDelegate

- (void)didReceiveMeshMessage:(NSDictionary *)message fromIP:(NSString *)ip {
    if (!_enabled) return;
    NSString *type = message[@"type"];
    NSDictionary *sender = message[@"sender"];
    NSString *senderName = sender[@"name"] ?: @"Remote";
    AHLog(@"[Mesh] Received '%@' from '%@' (%@)", type, senderName, ip);

    if ([type isEqualToString:@"REQUEST_AUDIO"]) {
        [self updatePeerPlaybackStateForPeer:sender[@"id"] name:senderName isPlaying:YES];

        // If remote peer is requesting audio and local audio is not actively playing, clear stale playback state
        if (![self isLocalPlaybackActive] && _isCurrentlyPlaying) {
            AHLog(@"[Mesh] Remote node '%@' requested audio; local audio not actively playing. Clearing stale _isCurrentlyPlaying.", senderName);
            _isCurrentlyPlaying = NO;
            [self cancelFallbackTimeout];
        }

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
            [self showHUDWithTitle:@"Releasing Audio"
                          subtitle:[NSString stringWithFormat:@"%@ → %@", activeDev.name, senderName]
                              icon:@"arrow.triangle.swap"];

            // Pause local playback on iOS if playing
            void *mrHandle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
            if (mrHandle) {
                void (*sendCmd)(unsigned int, id) = (void (*)(unsigned int, id))dlsym(mrHandle, "MRMediaRemoteSendCommand");
                if (sendCmd) {
                    sendCmd(1, nil); // 1 = kMRPause
                }
            }

            NSString *devName = activeDev.name;
            NSString *devAddr = activeDev.address;
            NSString *requesterId = sender[@"id"] ?: @"";
            NSString *requesterName = senderName ?: @"";
            
            [[AHBluetoothManager sharedInstance] disconnectDeviceNamed:devName orAddress:devAddr completion:^(BOOL disconn, AHBluetoothDevice *d) {
                AHLog(@"Disconnect result for %@: %@ — broadcasting RELEASE_AUDIO to '%@'", devName, disconn ? @"SUCCESS" : @"FAILED", requesterName);

                dispatch_async(dispatch_get_main_queue(), ^{
                    [[AHMeshManager sharedInstance] broadcastType:@"RELEASE_AUDIO"
                                                  targetHeadphone:devName
                                                    targetAddress:devAddr
                                                          payload:@{
                                                              @"playback_state": @"paused",
                                                              @"success": @(disconn),
                                                              @"recipient_id": requesterId,
                                                              @"recipient_name": requesterName
                                                          }];
                });
            }];
        } else {
            AHLog(@"[Mesh] REQUEST_AUDIO: no matching connected device found on iOS — ignoring");
        }
    } else if ([type isEqualToString:@"AUDIO_IN_USE"]) {
        [self updatePeerPlaybackStateForPeer:sender[@"id"] name:senderName isPlaying:YES];
        [self cancelFallbackTimeout];
        AHLog(@"Remote node '%@' is actively playing audio. Canceling fallback timeout.", senderName);
    } else if ([type isEqualToString:@"RELEASE_AUDIO"]) {
        [self updatePeerPlaybackStateForPeer:sender[@"id"] name:senderName isPlaying:NO];
        [self cancelFallbackTimeout];
        NSString *recipientId = message[@"payload"][@"recipient_id"];
        NSString *recipientName = message[@"payload"][@"recipient_name"];
        NSString *myId = [AHMeshManager sharedInstance].deviceId;
        NSString *myName = [AHMeshManager sharedInstance].deviceName;
        
        // If release was intended for a specific node, only that node must connect!
        if (recipientId.length > 0) {
            BOOL matchesId = [recipientId isEqualToString:myId];
            BOOL matchesName = recipientName.length > 0 && [[recipientName lowercaseString] isEqualToString:[myName lowercaseString]];
            if (!matchesId && !matchesName) {
                AHLog(@"[Mesh] RELEASE_AUDIO was for '%@' (not me: '%@') — ignoring so recipient can connect.",
                      recipientName ?: recipientId, myName);
                return;
            }
        }

        if (!_isCurrentlyPlaying && [self isLocalPlaybackActive]) {
            AHLog(@"[Mesh] Remote node '%@' released audio: reconciling _isCurrentlyPlaying from active audio session.", senderName);
            _isCurrentlyPlaying = YES;
        }

        if (!_isCurrentlyPlaying) {
            AHLog(@"Remote node '%@' released audio, but iOS is not playing media. Ignoring.", senderName);
            return;
        }

        NSString *name = message[@"target_bt"][@"name"];
        NSString *addr = message[@"target_bt"][@"address"];
        NSString *reqTarget = (name.length > 0) ? name : ((addr.length > 0) ? addr : _managedHeadphones.firstObject);
        
        AHLog(@"Remote node '%@' released audio for '%@'. Connecting immediately on iOS!", senderName, reqTarget);
        
        if (reqTarget) {
            [self performConnectionToTarget:reqTarget reason:@"Peer Released Audio" showToast:YES];
        }
    } else if ([type isEqualToString:@"ANNOUNCE"]) {
        BOOL isPlaying = [message[@"payload"][@"playback_state"] isEqualToString:@"playing"];
        [self updatePeerPlaybackStateForPeer:sender[@"id"] name:senderName isPlaying:isPlaying];
    } else if ([type isEqualToString:@"CLAIM_AUDIO"]) {
        [self cancelFallbackTimeout];
        BOOL claimantPlaying = [message[@"payload"][@"playback_state"] isEqualToString:@"playing"];
        [self updatePeerPlaybackStateForPeer:sender[@"id"] name:senderName isPlaying:claimantPlaying];
        AHLog(@"[Mesh] Remote node '%@' claimed audio (playing: %d)", senderName, claimantPlaying);

        // If remote peer claimed audio and local audio is not actively playing, clear stale playback state
        if (![self isLocalPlaybackActive] && _isCurrentlyPlaying) {
            AHLog(@"[Mesh] Remote node '%@' claimed audio; local audio not actively playing. Clearing stale _isCurrentlyPlaying.", senderName);
            _isCurrentlyPlaying = NO;
        }

        // Auto-Transfer When Playing:
        // If this iOS device is playing media, the claimant peer is idle,
        // no other peers on the mesh network are playing, and the toggle is enabled:
        if (_autoTransferWhenPlaying && _isCurrentlyPlaying && !claimantPlaying) {
            AHBluetoothDevice *connectedDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones];
            if (!connectedDev && !_isConnecting) {
                NSString *myId = [AHMeshManager sharedInstance].deviceId;
                NSString *myName = [AHMeshManager sharedInstance].deviceName;
                NSMutableArray *excluding = [NSMutableArray array];
                if (sender[@"id"]) [excluding addObject:sender[@"id"]];
                if (senderName) [excluding addObject:senderName];
                if (myId) [excluding addObject:myId];
                if (myName) [excluding addObject:myName];

                NSUInteger otherCount = [self otherPeersPlayingCountExcluding:excluding];
                if (otherCount == 0) {
                    NSString *name = message[@"target_bt"][@"name"];
                    NSString *addr = message[@"target_bt"][@"address"];
                    NSString *target = (name.length > 0) ? name : ((addr.length > 0) ? addr : _managedHeadphones.firstObject);

                    // Cooldown: prevent ping-pong — don't fire REQUEST_AUDIO for the same target
                    // more than once every 30 seconds from the CLAIM_AUDIO auto-transfer path.
                    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
                    NSString *cooldownKey = target ?: @"__default__";
                    NSTimeInterval lastAutoReq = [_autoTransferLastRequestTime[cooldownKey] doubleValue];
                    if ((now - lastAutoReq) < 30.0) {
                        AHLog(@"Auto-transfer suppressed for '%@' (cooldown, last: %.0fs ago)", target, now - lastAutoReq);
                    } else {
                        _autoTransferLastRequestTime[cooldownKey] = @(now);
                        AHLog(@"Auto-transferring %@: only iOS is playing", target);
                        [self showHUDWithTitle:@"Auto-Transfer" subtitle:[NSString stringWithFormat:@"Requesting %@", target] icon:@"arrow.triangle.swap"];

                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            [[AHMeshManager sharedInstance] broadcastType:@"REQUEST_AUDIO"
                                                          targetHeadphone:target ?: @""
                                                            targetAddress:addr ?: @""
                                                                  payload:@{
                                                                      @"playback_state": @"playing",
                                                                      @"priority": @(10)
                                                                  }];
                        });
                    }
                } else {
                    AHLog(@"Skipping auto-transfer: %lu other peer(s) are actively playing", (unsigned long)otherCount);
                }
            }
        }
    }
}

@end
