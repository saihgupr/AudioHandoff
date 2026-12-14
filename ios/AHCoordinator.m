#import "AHCoordinator.h"
#import "AHHandoffEngine.h"
#import <MediaPlayer/MediaPlayer.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <unistd.h>

#define PREFS_PATH @"/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist"
#define ROOTLESS_PREFS_PATH @"/var/jb/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist"

static void AHAppendLogBytes(const char *cPath, const char *cBytes, size_t len) {
    if (!cPath || !cBytes || len == 0) return;
    @try {
        int fd = open(cPath, O_WRONLY | O_APPEND | O_CREAT, 0644);
        if (fd >= 0) {
            size_t off = 0;
            while (off < len) {
                ssize_t w = write(fd, cBytes + off, len - off);
                if (w <= 0) break;
                off += (size_t)w;
            }
            close(fd);
        }
    } @catch (...) {}
}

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
        // The trailing Z means UTC. Without an explicit timezone the formatter
        // prints local time with a UTC suffix, which puts iOS log lines five
        // hours behind the Mac and Android logs during diagnosis.
        sDateFormatter.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];
        sDateFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        [sDateFormatter setDateFormat:@"yyyy-MM-dd'T'HH:mm:ss'Z'"];
        sLogQueue = dispatch_queue_create("com.saihgupr.audiohandoff.logger", DISPATCH_QUEUE_SERIAL);
    });

    dispatch_async(sLogQueue, ^{
        @try {
            NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [sDateFormatter stringFromDate:[NSDate date]], msg];
            NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
            if (data) {
                const char *bytes = (const char *)[data bytes];
                size_t len = (size_t)[data length];
                AHAppendLogBytes("/tmp/audiohandoff_ios.log", bytes, len);
                AHAppendLogBytes("/var/mobile/Documents/audiohandoff_ios.log", bytes, len);
            }
        } @catch (...) {}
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
    BOOL _isYielding;
    BOOL _isVerifyingAudioRoute;
    BOOL _isCurrentlyPlaying;
    BOOL _hasSeededPlaybackState;
    NSString *_currentAppName;
    NSArray *_managedHeadphones;
    NSString *_lastConnectTarget;
    NSTimeInterval _lastConnectTime;
    NSString *_lastRecycleKey;
    NSTimeInterval _lastRecycleTime;

    NSMutableDictionary<NSString *, NSMutableDictionary *> *_peerStates;
    int64_t _localClock;
    int64_t _maxSeenClock;
    BOOL _manualSummon;
    int64_t _lastConnectAttemptedClock;
    int64_t _lastConnectToastClock;
    BOOL _waitingForPeerYield;
    BOOL _userReleasedSession;
    BOOL _lastLocalHolding;
    BOOL _lastLocalBtLinked;
    NSString *_lastDecisionSummary;

    dispatch_source_t _yieldWaitTimer;
    dispatch_source_t _heartbeatTimer;
    dispatch_source_t _audioVerifyTimer;
    BOOL (^_audioVerifyImmediateCheck)(void);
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
        _hasSeededPlaybackState = NO;
        _managedHeadphones = @[];
        _peerStates = [NSMutableDictionary dictionary];
        _localClock = 0;
        _maxSeenClock = 0;
        _manualSummon = NO;
        _lastConnectAttemptedClock = -1;
        _lastConnectToastClock = -1;
        _waitingForPeerYield = NO;
        _userReleasedSession = NO;
        [self loadPreferences];
    }
    return self;
}

- (void)showHUDWithTitle:(NSString *)title subtitle:(NSString *)subtitle icon:(NSString *)icon {
    AHLog(@"[HUD] %@ - %@ (%@)", title, subtitle, icon);
    if ((_enabled || _manualSummon) && _showNotifications) {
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
    BOOL wasLoaded = (_managedHeadphones != nil);
    NSString *path = PREFS_PATH;
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        path = ROOTLESS_PREFS_PATH;
    }
    _autoTransferWhenPlaying = YES;
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:path];
    if (prefs) {
        if (prefs[@"enabled"]) _enabled = [prefs[@"enabled"] boolValue];
        if (prefs[@"showNotifications"]) _showNotifications = [prefs[@"showNotifications"] boolValue];
        if (prefs[@"autoTransferWhenPlaying"]) _autoTransferWhenPlaying = [prefs[@"autoTransferWhenPlaying"] boolValue];
        if (prefs[@"managedHeadphones"] && [prefs[@"managedHeadphones"] isKindOfClass:[NSArray class]]) {
            _managedHeadphones = [prefs[@"managedHeadphones"] copy];
        } else if (prefs[@"targetHeadphone"]) {
            _managedHeadphones = @[prefs[@"targetHeadphone"]];
        }
    }
    AHLog(@"Preferences loaded: enabled=%d, showNotifications=%d, autoTransferWhenPlaying=%d, managedHeadphones=%@",
          _enabled, _showNotifications, _autoTransferWhenPlaying, _managedHeadphones);
    if (wasLoaded) {
        [self broadcastStateWithReason:@"prefs_changed"];
        [self reconcile];
    }
}

- (void)start {
    _hasSeededPlaybackState = NO;
    [self loadPreferences];
    [AHMeshManager sharedInstance].delegate = self;
    [[AHMeshManager sharedInstance] startListening];
    [AHBluetoothManager sharedInstance].delegate = self;

    _lastLocalHolding = ([[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:_managedHeadphones] != nil);
    _lastLocalBtLinked = ([[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones] != nil);

    AHLog(@"Started on iOS (reconciler v2). Managed: %@", _managedHeadphones);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self broadcastStateWithReason:@"startup"];
        [self startHeartbeat];
        [self reconcile];
    });
}

- (void)startHeartbeat {
    if (_heartbeatTimer) return;
    _heartbeatTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(_heartbeatTimer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)),
                              (uint64_t)(5 * NSEC_PER_SEC),
                              (uint64_t)(0.5 * NSEC_PER_SEC));
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(_heartbeatTimer, ^{
        [weakSelf handleLocalRouteChangedForceBroadcast:YES];
    });
    dispatch_resume(_heartbeatTimer);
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

#pragma mark - Local State & Sensors

- (void)bumpClock {
    _localClock = MAX(_localClock, _maxSeenClock) + 1;
}

- (void)resetClockIfCompletelyIdle {
    BOOL holding = ([[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:_managedHeadphones] != nil);
    BOOL btLinked = ([[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones] != nil);
    BOOL playing = _isCurrentlyPlaying && [self isLocalPlaybackActive];
    if (!holding && !btLinked && !playing && !_manualSummon) {
        _localClock = 0;
        _lastConnectAttemptedClock = -1;
        _lastConnectToastClock = -1;
    }
}

- (AHNodeState *)currentLocalNodeState {
    BOOL holding = ([[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:_managedHeadphones] != nil);
    BOOL btLinked = ([[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones] != nil);
    BOOL playing = _isCurrentlyPlaying && [self isLocalPlaybackActive];
    return [[AHNodeState alloc] initWithId:[AHMeshManager sharedInstance].deviceId ?: @"ios"
                                      name:[AHMeshManager sharedInstance].deviceName ?: @"iOS"
                                   holding:holding
                                  btLinked:btLinked
                                   playing:playing
                               intentClock:_localClock
                              manualSummon:_manualSummon
                              autoTransfer:_autoTransferWhenPlaying];
}

- (void)broadcastStateWithReason:(NSString *)reason {
    NSString *primaryTarget = _managedHeadphones.firstObject ?: @"";
    AHBluetoothDevice *targetDev = [[AHBluetoothManager sharedInstance] findDeviceNamed:primaryTarget orAddress:primaryTarget];
    NSString *targetName = targetDev.name.length ? targetDev.name : primaryTarget;
    NSString *targetAddr = targetDev.address ?: @"";

    AHNodeState *node = [self currentLocalNodeState];
    NSMutableDictionary *payload = [NSMutableDictionary dictionaryWithDictionary:@{
        @"playback_state": node.playing ? @"playing" : @"idle",
        @"holding": @(node.holding),
        @"bt_linked": @(node.btLinked),
        @"intent_clock": @(node.intentClock),
        @"manual_summon": @(node.manualSummon),
        @"auto_transfer": @(node.autoTransfer),
        @"priority": @(node.manualSummon ? 50 : 10)
    }];
    if (_currentAppName.length > 0 && node.playing) {
        payload[@"app_id"] = _currentAppName;
    }

    [[AHMeshManager sharedInstance] broadcastType:@"STATE"
                                  targetHeadphone:targetName
                                    targetAddress:targetAddr
                                          payload:payload];
}

- (void)handleLocalRouteChanged {
    [self handleLocalRouteChangedForceBroadcast:NO];
}

- (void)handleLocalRouteChangedForceBroadcast:(BOOL)forceBroadcast {
    if (!forceBroadcast && _isVerifyingAudioRoute && _audioVerifyImmediateCheck) {
        if (_audioVerifyImmediateCheck()) {
            return;
        }
    }
    BOOL holding = ([[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:_managedHeadphones] != nil);
    BOOL btLinked = ([[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones] != nil);
    BOOL changed = (holding != _lastLocalHolding) || (btLinked != _lastLocalBtLinked);
    _lastLocalHolding = holding;
    _lastLocalBtLinked = btLinked;

    [self resetClockIfCompletelyIdle];

    if (changed) {
        AHLog(@"[State] Local route changed: holding=%d bt_linked=%d clock=%lld", holding, btLinked, _localClock);
        [self broadcastStateWithReason:@"route_changed"];
        [self reconcile];
    } else if (forceBroadcast) {
        [self broadcastStateWithReason:@"heartbeat"];
        [self reconcile];
    }
}

#pragma mark - AHBluetoothManagerDelegate

- (void)bluetoothDeviceDidConnect:(AHBluetoothDevice *)device {
    AHLog(@"[BT Notification] Device connected: %@ (%@)", device.name, device.address);
    if (![self isManagedDevice:device]) return;
    if (_isConnecting || _isVerifyingAudioRoute) {
        AHLog(@"[BT Notification] Managed connect in flight for %@ — deferring to route verifier", device.name);
        return;
    }
    [self handleLocalRouteChanged];
}

- (void)bluetoothDeviceDidDisconnect:(AHBluetoothDevice *)device {
    AHLog(@"[BT Notification] Device disconnected: %@ (%@)", device.name, device.address);
    if ([self isManagedDevice:device] && !_isConnecting && !_isYielding) {
        [self handleLocalRouteChanged];
    }
}

- (void)bluetoothDeviceDidFailToConnect:(AHBluetoothDevice *)device {
    AHLog(@"[BT Notification] Device connect failed: %@ (%@)", device.name, device.address);
}

#pragma mark - Helpers & Playback Observation

- (void)cancelAudioVerifyTimer {
    _audioVerifyImmediateCheck = nil;
    if (_audioVerifyTimer) {
        dispatch_source_cancel(_audioVerifyTimer);
        _audioVerifyTimer = nil;
    }
    _isVerifyingAudioRoute = NO;
}

- (void)cancelYieldWaitTimer {
    if (_yieldWaitTimer) {
        dispatch_source_cancel(_yieldWaitTimer);
        _yieldWaitTimer = nil;
    }
    _waitingForPeerYield = NO;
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

- (void)noteExternalPlayStart {
    // Reconciler tracks true playback state and route changes without resetting
    // _isCurrentlyPlaying mid-stream.
}

- (void)handlePlaybackStateChanged:(BOOL)isPlaying app:(NSString *)app isAirPlayRoute:(BOOL)isAirPlayRoute {
    BOOL stateChanged = (isPlaying != _isCurrentlyPlaying);
    _isCurrentlyPlaying = isPlaying;
    if (app.length > 0) {
        _currentAppName = [app copy];
    }

    if (!_hasSeededPlaybackState) {
        _hasSeededPlaybackState = YES;
        AHLog(@"[Startup] Initial playback state: %@ (app: %@) clock=0",
              isPlaying ? @"playing" : @"idle", app ?: @"Media");
        [self broadcastStateWithReason:@"startup_seed"];
        [self reconcile];
        return;
    }

    if (!stateChanged) {
        return;
    }

    if (isPlaying) {
        if (![self isLocalPlaybackActive]) return;
        _userReleasedSession = NO;
        _manualSummon = NO;
        [self bumpClock];
        int64_t startedClock = _localClock;
        AHLog(@"[State] Local playback active (app: %@) -> clock=%lld", _currentAppName ?: @"Media", _localClock);
        [self broadcastStateWithReason:@"playback_started"];
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf && strongSelf->_localClock == startedClock && strongSelf->_isCurrentlyPlaying) {
                [strongSelf broadcastStateWithReason:@"playback_started_dup"];
            }
        });
        [self reconcile];
    } else {
        AHLog(@"iOS Playback Paused/Stopped");
        [self resetClockIfCompletelyIdle];
        [self broadcastStateWithReason:@"playback_stopped"];
        [self reconcile];
    }
}

#pragma mark - Manual Summon & Desired-State Reconciler

- (void)requestManualTakeoverForTarget:(NSString *)target reason:(NSString *)reason {
    if (!target.length) return;

    AHBluetoothDevice *dev = [[AHBluetoothManager sharedInstance] findDeviceNamed:target orAddress:target];
    NSString *targetName = dev.name.length ? dev.name : target;
    NSString *targetAddr = dev.address ?: @"";

    NSMutableArray *checkList = [NSMutableArray array];
    if (targetName.length) [checkList addObject:targetName];
    if (targetAddr.length && ![checkList containsObject:targetAddr]) [checkList addObject:targetAddr];
    if (![checkList containsObject:target]) [checkList addObject:target];

    AHBluetoothDevice *routedDev = [[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:checkList];
    if (routedDev) {
        AHLog(@"[ManualSummon] %@ is already the active audio route", routedDev.name ?: targetName);
        [self showHUDWithTitle:@"Already Connected" subtitle:(routedDev.name.length ? routedDev.name : targetName) icon:@"headphones.circle.fill"];
        return;
    }

    if (_isConnecting || _isVerifyingAudioRoute) {
        AHLog(@"[ManualSummon] Connect already in progress for %@", targetName);
        return;
    }

    [self cancelYieldWaitTimer];
    [self cancelAudioVerifyTimer];

    _userReleasedSession = NO;
    [self bumpClock];
    _manualSummon = YES;
    _lastConnectAttemptedClock = -1;
    _lastConnectToastClock = _localClock;

    AHLog(@"[ManualSummon] Summoning %@ (%@) clock=%lld (reason: %@)", targetName, targetAddr, _localClock, reason);
    [self showHUDWithTitle:@"Connecting..." subtitle:targetName icon:@"headphones"];

    [self broadcastStateWithReason:@"manual_summon"];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf broadcastStateWithReason:@"manual_summon_dup"];
    });
    [self reconcile];
}

// Send the managed headphones to the named peer (the spoken name, e.g. "mac mini"). The peer
// resolves itself by id (from its STATE) or by name and does its own manual takeover; if it is
// unknown, we still address it by the spoken name. Mirrors the Mac menu's SUMMON.
- (void)summonDeviceNamed:(NSString *)spokenName {
    NSString *name = [spokenName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!name.length) return;
    if (_managedHeadphones.count == 0) {
        [self showBanner:@"⚠️ No managed headphones configured"];
        return;
    }

    NSString *want = [name lowercaseString];
    NSString *recipientId = @"";
    NSString *recipientName = name;
    for (int pass = 0; pass < 2 && !recipientId.length; pass++) {
        @synchronized (_peerStates) {
            for (NSString *key in _peerStates) {
                AHNodeState *st = _peerStates[key][@"state"];
                NSString *peerName = [st.name lowercaseString];
                BOOL match = pass == 0 ? [peerName isEqualToString:want]
                                      : ([peerName hasPrefix:want] || [want hasPrefix:peerName]);
                if (match) {
                    recipientId = st.deviceId ?: @"";
                    if (st.name.length) recipientName = st.name;
                    break;
                }
            }
        }
    }

    [self bumpClock];
    if (_localClock > _maxSeenClock) _maxSeenClock = _localClock;

    NSString *target = _managedHeadphones.firstObject ?: @"";
    AHBluetoothDevice *dev = [[AHBluetoothManager sharedInstance] findDeviceNamed:target orAddress:target];
    NSString *targetName = dev.name.length ? dev.name : target;
    NSString *targetAddr = dev.address ?: @"";

    NSDictionary *payload = @{
        @"playback_state": @"idle",
        @"app_id": @"remote-summon",
        @"priority": @50,
        @"recipient_id": recipientId,
        @"recipient_name": recipientName,
        @"intent_clock": @(_localClock),
        @"manual_summon": @YES,
    };
    AHLog(@"[SummonSend] Sending %@ to %@ (id=%@) clock=%lld", targetName, recipientName, recipientId, _localClock);
    [self showHUDWithTitle:@"Sending Headphones"
                   subtitle:[NSString stringWithFormat:@"%@ → %@", targetName, recipientName]
                       icon:@"arrow.triangle.swap"];
    [[AHMeshManager sharedInstance] broadcastType:@"SUMMON"
                                  targetHeadphone:targetName
                                    targetAddress:targetAddr
                                          payload:payload];

    // Holding them ourselves? Release so the other device can take the audio route.
    if ([[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones]) {
        [self performYieldToWinner:recipientName reason:@"remote_summon"];
    }
}

// Release the managed headphones from this iPhone (RemoteCompanion's Disconnect action).
// Same user-released session the Mac menu's release sets, so the reconciler does not pull
// them straight back. A peer that holds the headphones is only named in a banner here; this
// version does not release a connection on another device.
- (void)disconnectHeadphones {
    _userReleasedSession = YES;
    _manualSummon = NO;
    _localClock = 0;
    _lastConnectAttemptedClock = -1;
    _lastConnectToastClock = -1;
    [self cancelYieldWaitTimer];

    AHBluetoothDevice *linked = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones];
    if (!linked) {
        NSString *holder = @"";
        for (AHNodeState *p in [self freshPeerNodeStates]) {
            if (p.holding && p.name.length) {
                holder = p.name;
                break;
            }
        }
        if (holder.length) [self showBanner:[NSString stringWithFormat:@"🎧 Headphones are on %@", holder]];
        else [self showBanner:@"🎧 Headphones already disconnected"];
        [self broadcastStateWithReason:@"disconnect_none"];
        return;
    }

    NSString *devName = linked.name ?: @"Headphones";
    NSString *devAddr = linked.address.length > 0 ? linked.address : devName;
    AHLog(@"[UserDisconnect] Disconnecting %@ (%@)", devName, devAddr);
    [self showHUDWithTitle:@"Disconnecting Headphones" subtitle:devName icon:@"headphones"];

    void *mrHandle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (mrHandle) {
        void (*sendCmd)(unsigned int, id) = (void (*)(unsigned int, id))dlsym(mrHandle, "MRMediaRemoteSendCommand");
        if (sendCmd) {
            sendCmd(1, nil); // kMRPause
        }
    }

    _isYielding = YES;
    __weak typeof(self) weakSelf = self;
    [[AHBluetoothManager sharedInstance] disconnectDeviceNamed:devName orAddress:devAddr completion:^(BOOL disconn, AHBluetoothDevice *d) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_isYielding = NO;
        strongSelf->_lastLocalHolding = NO;
        strongSelf->_lastLocalBtLinked = ([[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:strongSelf->_managedHeadphones] != nil);
        AHLog(@"[UserDisconnect] Disconnect result for %@: %@", devName, disconn ? @"SUCCESS" : @"FAILED");
        [strongSelf broadcastStateWithReason:@"released_local"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf broadcastStateWithReason:@"released_local_dup"];
        });
    }];
}

- (NSArray<AHNodeState *> *)freshPeerNodeStates {
    NSDate *now = [NSDate date];
    NSMutableArray<AHNodeState *> *list = [NSMutableArray array];
    @synchronized(_peerStates) {
        NSMutableArray<NSString *> *expired = [NSMutableArray array];
        for (NSString *peerId in _peerStates) {
            NSDictionary *rec = _peerStates[peerId];
            NSDate *ts = rec[@"lastHeard"];
            if (!ts || [now timeIntervalSinceDate:ts] > 20.0) {
                [expired addObject:peerId];
            } else {
                AHNodeState *st = rec[@"state"];
                if (st) [list addObject:st];
            }
        }
        [_peerStates removeObjectsForKeys:expired];
    }
    return list;
}

- (void)reconcile {
    if (!_enabled && !_manualSummon) return;
    if (_managedHeadphones.count == 0) return;

    AHNodeState *local = [self currentLocalNodeState];
    NSArray<AHNodeState *> *peers = [self freshPeerNodeStates];
    NSMutableArray<AHNodeState *> *allNodes = [NSMutableArray arrayWithObject:local];
    [allNodes addObjectsFromArray:peers];

    AHOwnerDecision *decision = [AHHandoffEngine resolveDesiredOwnerForNodes:allNodes];
    NSString *reasonStr = [AHOwnerDecision reasonString:decision.reason];
    NSString *summary = [NSString stringWithFormat:@"owner=%@ reason=%@ local=(hold:%d,bt:%d,play:%d,clk:%lld,man:%d)",
                         decision.ownerId ?: @"none", reasonStr, local.holding, local.btLinked, local.playing, local.intentClock, local.manualSummon];
    if (![summary isEqualToString:_lastDecisionSummary]) {
        _lastDecisionSummary = [summary copy];
        AHLog(@"[Reconcile] %@", summary);
    }

    // Branch 1: Local holds or is BT-linked, and another node should own the headphones -> YIELD.
    if ((local.holding || local.btLinked) && decision.ownerId.length > 0 && ![decision.ownerId isEqualToString:local.deviceId]) {
        if (!_isYielding && (!_isConnecting || decision.reason == AHOwnerReasonManualSummon)) {
            NSString *winnerName = decision.ownerId;
            for (AHNodeState *p in peers) {
                if ([p.deviceId isEqualToString:decision.ownerId]) {
                    winnerName = p.name;
                    break;
                }
            }
            [self performYieldToWinner:winnerName reason:reasonStr];
        }
        return;
    }

    // Branch 2: This device should own the headphones, and does not yet hold the audio route.
    if ([decision.ownerId isEqualToString:local.deviceId] && !local.holding) {
        if (_userReleasedSession && !_manualSummon) {
            return;
        }

        AHNodeState *linkedPeer = nil;
        for (AHNodeState *p in peers) {
            if (p.holding) {
                linkedPeer = p;
                break;
            }
            if (p.btLinked && !linkedPeer) {
                linkedPeer = p;
            }
        }

        if (linkedPeer) {
            if (_lastConnectToastClock != _localClock) {
                _lastConnectToastClock = _localClock;
                NSString *target = _managedHeadphones.firstObject ?: @"";
                AHBluetoothDevice *dev = target.length ? [[AHBluetoothManager sharedInstance] findDeviceNamed:target orAddress:target] : nil;
                NSString *displayName = dev.name.length ? dev.name : (target.length ? target : @"Headphones");
                NSString *holderName = linkedPeer.name ?: @"";
                NSString *subtitle = holderName.length ? [NSString stringWithFormat:@"%@ ← %@", displayName, holderName] : displayName;
                [self showHUDWithTitle:@"Transferring Headphones" subtitle:subtitle icon:@"headphones"];
            }
            if (!_waitingForPeerYield) {
                _waitingForPeerYield = YES;
                [self armYieldWaitTimerWithDelay:3.0 reason:@"Peer Yield Timeout"];
            }
            return;
        }

        NSString *target = _managedHeadphones.firstObject ?: @"";
        if (!target.length) return;

        if (_waitingForPeerYield) {
            [self cancelYieldWaitTimer];
            _lastConnectAttemptedClock = _localClock;
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf performConnectionToTarget:target reason:@"Peer Yielded Audio" showToast:YES];
            });
            return;
        }

        if (_manualSummon && _lastConnectAttemptedClock != _localClock) {
            if (!_yieldWaitTimer) {
                [self armYieldWaitTimerWithDelay:0.3 reason:@"Manual Summon"];
            }
            return;
        }

        if ((local.playing && _localClock > 0 && _lastConnectAttemptedClock != _localClock) ||
            (local.btLinked && !local.holding && _lastConnectAttemptedClock != _localClock)) {
            _lastConnectAttemptedClock = _localClock;
            NSString *reason = local.btLinked ? @"Link-Only Recovery" : @"Playback Started";
            [self performConnectionToTarget:target reason:reason showToast:NO];
        }
        return;
    }

    // Branch 3: Local holds the audio route and is the desired owner.
    if ([decision.ownerId isEqualToString:local.deviceId] && local.holding) {
        [self cancelYieldWaitTimer];
        return;
    }
}

- (void)armYieldWaitTimerWithDelay:(NSTimeInterval)delay reason:(NSString *)reason {
    if (_yieldWaitTimer) {
        dispatch_source_cancel(_yieldWaitTimer);
        _yieldWaitTimer = nil;
    }
    int64_t expectedClock = _localClock;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER, (int64_t)(0.05 * NSEC_PER_SEC));

    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf cancelYieldWaitTimer];
        if ([[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:strongSelf->_managedHeadphones]) return;
        if (strongSelf->_localClock != expectedClock) return;

        AHNodeState *local = [strongSelf currentLocalNodeState];
        NSMutableArray<AHNodeState *> *allNodes = [NSMutableArray arrayWithObject:local];
        [allNodes addObjectsFromArray:[strongSelf freshPeerNodeStates]];
        AHOwnerDecision *decision = [AHHandoffEngine resolveDesiredOwnerForNodes:allNodes];
        if (![decision.ownerId isEqualToString:local.deviceId]) return;

        NSString *target = strongSelf->_managedHeadphones.firstObject ?: @"";
        if (!target.length) return;
        strongSelf->_lastConnectAttemptedClock = expectedClock;
        [strongSelf performConnectionToTarget:target reason:reason showToast:YES];
    });
    _yieldWaitTimer = timer;
    dispatch_resume(timer);
}

- (void)performYieldToWinner:(NSString *)winnerName reason:(NSString *)reason {
    AHBluetoothDevice *linked = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones];
    if (!linked) return;

    _isYielding = YES;
    [self cancelYieldWaitTimer];
    _manualSummon = NO;
    _localClock = 0;
    _lastConnectAttemptedClock = -1;
    _lastConnectToastClock = -1;

    NSString *devName = linked.name ?: @"Headphones";
    NSString *devAddr = linked.address.length > 0 ? linked.address : devName;
    AHLog(@"Releasing %@ (%@) to %@ (reason: %@)", devName, devAddr, winnerName, reason);
    [self showHUDWithTitle:@"Releasing Audio"
                  subtitle:[NSString stringWithFormat:@"%@ → %@", devName, winnerName]
                      icon:@"arrow.triangle.swap"];

    void *mrHandle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (mrHandle) {
        void (*sendCmd)(unsigned int, id) = (void (*)(unsigned int, id))dlsym(mrHandle, "MRMediaRemoteSendCommand");
        if (sendCmd) {
            sendCmd(1, nil); // kMRPause
        }
    }

    __weak typeof(self) weakSelf = self;
    [[AHBluetoothManager sharedInstance] disconnectDeviceNamed:devName orAddress:devAddr completion:^(BOOL disconn, AHBluetoothDevice *d) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_isYielding = NO;
        strongSelf->_lastLocalHolding = NO;
        strongSelf->_lastLocalBtLinked = ([[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:strongSelf->_managedHeadphones] != nil);
        AHLog(@"Disconnect result for %@: %@", devName, disconn ? @"SUCCESS" : @"FAILED");
        [strongSelf broadcastStateWithReason:@"yield_complete"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf broadcastStateWithReason:@"yield_complete_dup"];
        });
    }];
}

- (void)performConnectionToTarget:(NSString *)target reason:(NSString *)reason {
    [self performConnectionToTarget:target reason:reason showToast:NO recoveryAttempt:0];
}

- (void)performConnectionToTarget:(NSString *)target reason:(NSString *)reason showToast:(BOOL)showToast {
    [self performConnectionToTarget:target reason:reason showToast:showToast recoveryAttempt:0];
}

- (void)performConnectionToTarget:(NSString *)target reason:(NSString *)reason showToast:(BOOL)showToast recoveryAttempt:(NSUInteger)recoveryAttempt {
    [self cancelYieldWaitTimer];
    if (!target.length) return;

    AHBluetoothDevice *dev = [[AHBluetoothManager sharedInstance] findDeviceNamed:target orAddress:target];
    NSString *displayName = dev.name.length ? dev.name : target;
    NSString *devAddr = dev.address ?: @"";
    NSMutableArray *checkList = [NSMutableArray array];
    if (displayName.length) [checkList addObject:displayName];
    if (devAddr.length && ![checkList containsObject:devAddr]) [checkList addObject:devAddr];
    if (![checkList containsObject:target]) [checkList addObject:target];

    AHBluetoothDevice *routedDev = [[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:checkList];
    if (routedDev) {
        _manualSummon = NO;
        [self broadcastStateWithReason:@"already_routed"];
        return;
    }

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    AHBluetoothDevice *linkDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:checkList];
    if (linkDev) {
        NSString *key = linkDev.address.length > 0 ? linkDev.address : (devAddr.length > 0 ? devAddr : target);
        if (_isConnecting || (recoveryAttempt == 0 && [key isEqualToString:_lastRecycleKey] && (now - _lastRecycleTime) < 5.0)) {
            return;
        }
        _lastRecycleKey = [key copy];
        _lastRecycleTime = now;
        _isConnecting = YES;
        AHLog(@"[Ownership] %@ is link-only (not the active audio route). Recycling the link before connecting.", linkDev.name ?: displayName);
        __weak typeof(self) weakSelf = self;
        [[AHBluetoothManager sharedInstance] disconnectDeviceNamed:linkDev.name orAddress:key completion:^(BOOL success, AHBluetoothDevice *dropped) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            if (!success && [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:checkList]) {
                AHLog(@"[Ownership] Failed to drop zombie link for %@ — %@", linkDev.name ?: displayName,
                      [[AHBluetoothManager sharedInstance] diagnosticSummaryForDeviceNamed:displayName orAddress:key]);
                strongSelf->_isConnecting = NO;
                strongSelf->_manualSummon = NO;
                [strongSelf broadcastStateWithReason:@"zombie_drop_failed"];
                return;
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) s2 = weakSelf;
                if (!s2) return;
                s2->_isConnecting = NO;
                s2->_lastConnectTime = 0;
                [s2 performConnectionToTarget:target reason:@"Recycled Idle Link" showToast:showToast recoveryAttempt:recoveryAttempt];
            });
        }];
        return;
    }

    if (_isConnecting || (recoveryAttempt == 0 && [target isEqualToString:_lastConnectTarget] && (now - _lastConnectTime) < 1.5)) {
        return;
    }
    _isConnecting = YES;
    _lastConnectTarget = [target copy];
    _lastConnectTime = now;

    AHLog(@"Connecting to %@ (%@) (reason: %@, showToast: %d, attempt: %lu)...", displayName, target, reason, showToast, (unsigned long)recoveryAttempt);
    if (showToast && recoveryAttempt == 0 && _lastConnectToastClock != _localClock) {
        _lastConnectToastClock = _localClock;
        [self showHUDWithTitle:@"Connecting..." subtitle:displayName icon:@"headphones"];
    }

    __weak typeof(self) weakSelf = self;
    NSString *connectAddr = devAddr.length > 0 ? devAddr : target;
    [[AHBluetoothManager sharedInstance] connectToDeviceNamed:displayName orAddress:connectAddr completion:^(BOOL success, AHBluetoothDevice *connectedDevice) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            NSString *finalName = connectedDevice.name.length ? connectedDevice.name : displayName;

            if (success) {
                AHLog(@"Bluetooth link connected to %@ (%@) — verifying audio route...", finalName, target);
                [strongSelf verifyAudioRouteForDevice:connectedDevice
                                               target:target
                                          displayName:finalName
                                               reason:reason
                                            showToast:showToast
                                      recoveryAttempt:recoveryAttempt];
            } else {
                strongSelf->_isConnecting = NO;
                strongSelf->_manualSummon = NO;
                [strongSelf broadcastStateWithReason:@"connect_failed"];
                AHLog(@"Failed to connect to %@ (%@) — %@", finalName, target,
                      [[AHBluetoothManager sharedInstance] diagnosticSummaryForDeviceNamed:finalName orAddress:connectAddr]);
            }
        });
    }];
}

- (void)verifyAudioRouteForDevice:(AHBluetoothDevice *)connectedDevice
                           target:(NSString *)target
                      displayName:(NSString *)displayName
                           reason:(NSString *)reason
                        showToast:(BOOL)showToast
                  recoveryAttempt:(NSUInteger)recoveryAttempt {
    [self cancelAudioVerifyTimer];
    _isVerifyingAudioRoute = YES;

    NSString *finalAddr = connectedDevice.address.length > 0 ? connectedDevice.address : target;
    NSMutableArray *verifyList = [NSMutableArray array];
    if (displayName.length) [verifyList addObject:displayName];
    if (finalAddr.length && ![verifyList containsObject:finalAddr]) [verifyList addObject:finalAddr];
    if (target.length && ![verifyList containsObject:target]) [verifyList addObject:target];

    CFAbsoluteTime verifyStart = CFAbsoluteTimeGetCurrent();
    __weak typeof(self) weakSelf = self;
    void (^completeWithAudioRoute)(AHBluetoothDevice *, NSTimeInterval) = ^(AHBluetoothDevice *routed, NSTimeInterval elapsed) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_isVerifyingAudioRoute) return;
        [strongSelf cancelAudioVerifyTimer];
        strongSelf->_isConnecting = NO;
        strongSelf->_manualSummon = NO;
        strongSelf->_lastLocalHolding = YES;
        strongSelf->_lastLocalBtLinked = YES;

        NSString *routedName = routed.name.length ? routed.name : displayName;
        AHLog(@"[AudioVerify] Audio route confirmed for %@ (%@) in %.2fs", routedName, finalAddr, elapsed);
        [strongSelf applyConfiguredConnectedDeviceVolume];
        [strongSelf broadcastStateWithReason:@"connected"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf broadcastStateWithReason:@"connected_dup"];
        });
        [strongSelf showHUDWithTitle:@"Connected" subtitle:displayName icon:@"headphones.circle.fill"];
        [strongSelf reconcile];
    };

    AHBluetoothDevice *immediate = [[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:verifyList];
    if (immediate) {
        completeWithAudioRoute(immediate, 0.0);
        return;
    }

    _audioVerifyImmediateCheck = ^BOOL {
        AHBluetoothDevice *routed = [[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:verifyList];
        if (!routed) return NO;
        completeWithAudioRoute(routed, CFAbsoluteTimeGetCurrent() - verifyStart);
        return YES;
    };

    __block int pollCount = 0;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)), (uint64_t)(0.10 * NSEC_PER_SEC), (uint64_t)(0.02 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_isVerifyingAudioRoute) return;
        pollCount++;

        AHBluetoothDevice *routed = [[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:verifyList];
        if (routed) {
            completeWithAudioRoute(routed, CFAbsoluteTimeGetCurrent() - verifyStart);
            return;
        }

        if (pollCount >= 5 && ![[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:verifyList]) {
            AHLog(@"[AudioVerify] %@ disconnected before audio route came up", displayName);
            [strongSelf cancelAudioVerifyTimer];
            strongSelf->_isConnecting = NO;
            strongSelf->_manualSummon = NO;
            [strongSelf broadcastStateWithReason:@"connect_dropped"];
            return;
        }

        if (pollCount >= 35) { // 3.5 seconds without audio route
            [strongSelf cancelAudioVerifyTimer];
            NSString *diag = [[AHBluetoothManager sharedInstance] diagnosticSummaryForDeviceNamed:displayName orAddress:finalAddr];
            AHLog(@"[AudioVerify] %@ connected link-only with NO audio route after 3.5s (attempt %lu) — %@",
                  displayName, (unsigned long)recoveryAttempt, diag);

            if (recoveryAttempt < 1) {
                if (showToast) {
                    [strongSelf showHUDWithTitle:@"Reconnecting Audio..." subtitle:displayName icon:@"arrow.triangle.2.circlepath"];
                }
                [[AHBluetoothManager sharedInstance] disconnectDeviceNamed:displayName orAddress:finalAddr completion:^(BOOL disconn, AHBluetoothDevice *d) {
                    AHLog(@"[AudioVerify] Zombie link disconnect for %@: %@", displayName, disconn ? @"disconnected" : @"still connected");
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) s2 = weakSelf;
                        if (!s2) return;
                        s2->_isConnecting = NO;
                        s2->_lastConnectTime = 0;
                        [s2 performConnectionToTarget:target reason:@"Audio Route Recovery" showToast:showToast recoveryAttempt:recoveryAttempt + 1];
                    });
                }];
            } else {
                [[AHBluetoothManager sharedInstance] disconnectDeviceNamed:displayName orAddress:finalAddr completion:^(BOOL disconn, AHBluetoothDevice *d) {
                    __strong typeof(weakSelf) s2 = weakSelf;
                    if (!s2) return;
                    s2->_isConnecting = NO;
                    s2->_manualSummon = NO;
                    [s2 broadcastStateWithReason:@"audio_route_failed"];
                    AHLog(@"[AudioVerify] Dropped unrecoverable link-only connection for %@ (disconn=%d)", displayName, disconn);
                }];
            }
        }
    });
    _audioVerifyTimer = timer;
    dispatch_resume(timer);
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
    NSString *type = message[@"type"];
    NSDictionary *sender = message[@"sender"];
    NSString *senderId = sender[@"id"] ?: @"";
    NSString *senderName = sender[@"name"] ?: @"Remote";
    NSDictionary *payload = message[@"payload"];

    if ([type isEqualToString:@"STATE"] || [type isEqualToString:@"ANNOUNCE"]) {
        if (!senderId.length) return;
        NSString *pb = [payload[@"playback_state"] lowercaseString] ?: @"idle";
        BOOL peerPlaying = [pb isEqualToString:@"playing"];
        BOOL peerHolding = [payload[@"holding"] boolValue];
        BOOL peerBtLinked = payload[@"bt_linked"] ? [payload[@"bt_linked"] boolValue] : peerHolding;
        int64_t peerClock = payload[@"intent_clock"] ? [payload[@"intent_clock"] longLongValue] : 0;
        BOOL peerManual = [payload[@"manual_summon"] boolValue];
        BOOL peerAuto = payload[@"auto_transfer"] ? [payload[@"auto_transfer"] boolValue] : YES;

        if (peerClock > _maxSeenClock) {
            _maxSeenClock = peerClock;
        }

        AHNodeState *newState = [[AHNodeState alloc] initWithId:senderId
                                                           name:senderName
                                                        holding:peerHolding
                                                       btLinked:peerBtLinked
                                                        playing:peerPlaying
                                                    intentClock:peerClock
                                                   manualSummon:peerManual
                                                   autoTransfer:peerAuto];

        BOOL stateChanged = NO;
        @synchronized(_peerStates) {
            AHNodeState *prev = _peerStates[senderId][@"state"];
            stateChanged = (!prev ||
                            prev.holding != newState.holding ||
                            prev.btLinked != newState.btLinked ||
                            prev.playing != newState.playing ||
                            prev.intentClock != newState.intentClock ||
                            prev.manualSummon != newState.manualSummon ||
                            prev.autoTransfer != newState.autoTransfer);
            _peerStates[senderId] = [@{
                @"state": newState,
                @"lastHeard": [NSDate date]
            } mutableCopy];
        }

        if (stateChanged) {
            AHLog(@"[PeerState] %@: holding=%d bt=%d playing=%d clock=%lld manual=%d auto=%d",
                  senderName, peerHolding, peerBtLinked, peerPlaying, peerClock, peerManual, peerAuto);
        }

        [self reconcile];
    } else if ([type isEqualToString:@"SUMMON"]) {
        NSString *recipientId = payload[@"recipient_id"] ?: @"";
        NSString *recipientName = payload[@"recipient_name"] ?: @"";
        NSString *myId = [AHMeshManager sharedInstance].deviceId ?: @"";
        NSString *myName = [AHMeshManager sharedInstance].deviceName ?: @"";
        BOOL matches = [recipientId isEqualToString:myId] ||
                       (recipientName.length > 0 && [[recipientName lowercaseString] isEqualToString:[myName lowercaseString]]);
        if (!matches) return;

        if (payload[@"intent_clock"]) {
            int64_t c = [payload[@"intent_clock"] longLongValue];
            if (c > _maxSeenClock) _maxSeenClock = c;
        }
        NSString *target = _managedHeadphones.firstObject ?: @"";
        if (target.length) {
            [self requestManualTakeoverForTarget:target reason:[NSString stringWithFormat:@"Remote Summon from %@", senderName]];
        }
    }
}

@end
