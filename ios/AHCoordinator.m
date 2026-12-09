#import "AHCoordinator.h"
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

// MPAVRoutingController fallback cache: latest async (airPlay, timestamp), guarded by a small lock.
static BOOL sAHMPAVAirPlay = NO;
static NSTimeInterval sAHMPAVTime = 0;
static NSTimeInterval sAHMPAVLastQuery = 0;
static NSLock *sAHMPAVLock = nil;
static dispatch_once_t sAHMPAVLockOnce;

static void AHRefreshMPAVRouteAsync(void) {
    @try {
        Class cls = objc_getClass("MPAVRoutingController");
        if (!cls) return;
        SEL sel = @selector(getActiveRouteWithTimeout:completion:);
        if (![(id)cls respondsToSelector:sel]) return;
        dispatch_once(&sAHMPAVLockOnce, ^{ sAHMPAVLock = [[NSLock alloc] init]; });
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        if (sAHMPAVLock) {
            [sAHMPAVLock lock];
            NSTimeInterval lastQ = sAHMPAVLastQuery;
            [sAHMPAVLock unlock];
            if (now - lastQ < 5.0) return;
            [sAHMPAVLock lock];
            sAHMPAVLastQuery = now;
            [sAHMPAVLock unlock];
        }
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            @try {
                Class c2 = objc_getClass("MPAVRoutingController");
                if (!c2) return;
                SEL s2 = @selector(getActiveRouteWithTimeout:completion:);
                if (![(id)c2 respondsToSelector:s2]) return;
                void (^completion)(id) = ^(id route) {
                    @try {
                        BOOL air = NO;
                        if (route && [route respondsToSelector:@selector(isAirPlayingToDevice)]) {
                            air = ((BOOL (*)(id, SEL))objc_msgSend)(route, @selector(isAirPlayingToDevice));
                        }
                        if (sAHMPAVLock) {
                            [sAHMPAVLock lock];
                            sAHMPAVAirPlay = air;
                            sAHMPAVTime = [[NSDate date] timeIntervalSince1970];
                            [sAHMPAVLock unlock];
                        }
                    } @catch (...) {}
                };
                ((void (*)(id, SEL, double, id))objc_msgSend)((id)c2, s2, 5.0, completion);
            } @catch (...) {}
        });
    } @catch (...) {}
}

// AirPlay route cache.
//
// MRAVOutputContext inspection is an XPC round trip to mediaremoted. It runs
// on SpringBoard's main thread and sits directly in front of the Bluetooth
// connect on the RELEASE_AUDIO path, so a slow query adds its full latency to
// every handoff. The route only changes when the user (or AirPlay itself)
// moves the stream, and those changes are announced through AVAudioSession
// and MediaRemote notifications, so keep the last answer and invalidate it on
// those events instead of querying for every decision.
static const NSTimeInterval AHAirPlayCacheHardTTL = 60.0;
static const NSTimeInterval AHAirPlayCacheSoftTTL = 5.0;
static const NSTimeInterval AHAirPlayRefreshMinInterval = 1.0;

// A respring restarts the coordinator with no previous playback state. Without
// this, the first poll that sees existing playback looks like a fresh start and
// steals the headphones from whoever really has them. Ignore transitions for a
// few seconds so startup can seed the current state instead.
static const NSTimeInterval AHStartupGracePeriod = 10.0;

// After a headset's link comes back without an audio route, wait this long for
// its A2DP setup before reclaiming it. Reclaims are at most one per window, so a
// headset that never routes cannot be recycled in a loop.
static const NSTimeInterval AHLinkOnlyReconnectDelay = 1.5;
static const NSTimeInterval AHLinkReclaimCooldown = 30.0;
static NSTimeInterval sAHLastLinkReclaimTime = 0;

static BOOL sAHAirPlayHasCache = NO;
static BOOL sAHAirPlayCachedResult = NO;
static NSString *sAHAirPlayCachedDestination = nil;
static NSTimeInterval sAHAirPlayCachedAt = 0;
static NSTimeInterval sAHAirPlayLastRefreshRequest = 0;
static NSUInteger sAHAirPlayCacheGeneration = 0;
static NSLock *sAHAirPlayCacheLock = nil;
static dispatch_once_t sAHAirPlayCacheLockOnce;
static dispatch_queue_t sAHAirPlayScanQueue = nil;

static void AHEnsureAirPlayCachePrimitives(void) {
    dispatch_once(&sAHAirPlayCacheLockOnce, ^{
        sAHAirPlayCacheLock = [[NSLock alloc] init];
        sAHAirPlayScanQueue = dispatch_queue_create("com.saihgupr.audiohandoff.airplay-scan", DISPATCH_QUEUE_SERIAL);
    });
}

void AHInvalidateAirPlayCache(void) {
    AHEnsureAirPlayCachePrimitives();
    [sAHAirPlayCacheLock lock];
    sAHAirPlayHasCache = NO;
    sAHAirPlayCachedAt = 0;
    sAHAirPlayCacheGeneration += 1;
    [sAHAirPlayCacheLock unlock];
    // Drop the fallback's freshness too; otherwise a stale MPAV answer can
    // keep reporting AirPlay for up to 15s after the route already moved.
    if (sAHMPAVLock) {
        [sAHMPAVLock lock];
        sAHMPAVTime = 0;
        [sAHMPAVLock unlock];
    }
    AHLog(@"[AirPlayScan] cache invalidated (route changed)");
}

static void AHAirPlayCacheStore(BOOL result, NSString *destination, NSUInteger generation) {
    AHEnsureAirPlayCachePrimitives();
    [sAHAirPlayCacheLock lock];
    if (generation != sAHAirPlayCacheGeneration) {
        [sAHAirPlayCacheLock unlock];
        AHLog(@"[AirPlayScan] discarded scan result: route changed while scanning");
        return;
    }
    sAHAirPlayHasCache = YES;
    sAHAirPlayCachedResult = result;
    sAHAirPlayCachedDestination = destination.length > 0 ? [destination copy] : nil;
    sAHAirPlayCachedAt = [[NSDate date] timeIntervalSince1970];
    [sAHAirPlayCacheLock unlock];
}

static BOOL AHScanAirPlayRouteNow(NSString **outDestinationName) {
    if (outDestinationName) *outDestinationName = nil;
    CFAbsoluteTime scanStart = CFAbsoluteTimeGetCurrent();

    static dispatch_once_t onceToken;
    static CFStringRef (*sTypeDesc)(unsigned int) = NULL;
    static CFStringRef (*sCopyBTID)(id) = NULL;
    dispatch_once(&onceToken, ^{
        void *mrHandle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        if (mrHandle) {
            sTypeDesc = (CFStringRef (*)(unsigned int))dlsym(mrHandle, "MRAVOutputDeviceTypeCopyDescription");
            sCopyBTID = (CFStringRef (*)(id))dlsym(mrHandle, "MRAVOutputDeviceCopyBluetoothID");
        }
        dispatch_once(&sAHMPAVLockOnce, ^{ sAHMPAVLock = [[NSLock alloc] init]; });
    });

    AHEnsureAirPlayCachePrimitives();
    [sAHAirPlayCacheLock lock];
    NSUInteger generation = sAHAirPlayCacheGeneration;
    [sAHAirPlayCacheLock unlock];

    static NSTimeInterval sLastDumpTime = 0;
    static BOOL sLastResult = NO;
    static BOOL sHasLast = NO;

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    BOOL mpavAir = NO;
    BOOL mpavFresh = NO;
    if (sAHMPAVLock) {
        [sAHMPAVLock lock];
        mpavAir = sAHMPAVAirPlay;
        mpavFresh = (sAHMPAVTime > 0) && ((now - sAHMPAVTime) < 15.0);
        [sAHMPAVLock unlock];
    }
    if (!mpavFresh) {
        AHRefreshMPAVRouteAsync();
    }

    BOOL final = NO;
    NSString *foundDest = nil;

    do {
        Class ctxCls = objc_getClass("MRAVOutputContext");
        if (!ctxCls) {
            final = (mpavFresh && mpavAir) ? YES : NO;
            if (!sHasLast || final != sLastResult || (now - sLastDumpTime) >= 10.0) {
                AHLog(@"[AirPlayScan] early-exit: nil MRAVOutputContext class -> %d (mpavFresh=%d mpavAir=%d)", final, mpavFresh, mpavAir);
                sLastDumpTime = now; sLastResult = final; sHasLast = YES;
            }
            break;
        }
        SEL selShared = @selector(sharedSystemAudioContext);
        if (![(id)ctxCls respondsToSelector:selShared]) {
            final = (mpavFresh && mpavAir) ? YES : NO;
            if (!sHasLast || final != sLastResult || (now - sLastDumpTime) >= 10.0) {
                AHLog(@"[AirPlayScan] early-exit: no sharedSystemAudioContext -> %d (mpavFresh=%d mpavAir=%d)", final, mpavFresh, mpavAir);
                sLastDumpTime = now; sLastResult = final; sHasLast = YES;
            }
            break;
        }
        id ctx = ((id (*)(id, SEL))objc_msgSend)((id)ctxCls, selShared);
        if (!ctx) {
            final = (mpavFresh && mpavAir) ? YES : NO;
            if (!sHasLast || final != sLastResult || (now - sLastDumpTime) >= 10.0) {
                AHLog(@"[AirPlayScan] early-exit: nil sharedSystemAudioContext -> %d (mpavFresh=%d mpavAir=%d)", final, mpavFresh, mpavAir);
                sLastDumpTime = now; sLastResult = final; sHasLast = YES;
            }
            break;
        }
        SEL selDevices = @selector(outputDevices);
        if (![ctx respondsToSelector:selDevices]) {
            final = (mpavFresh && mpavAir) ? YES : NO;
            if (!sHasLast || final != sLastResult || (now - sLastDumpTime) >= 10.0) {
                AHLog(@"[AirPlayScan] early-exit: ctx lacks outputDevices -> %d (mpavFresh=%d mpavAir=%d)", final, mpavFresh, mpavAir);
                sLastDumpTime = now; sLastResult = final; sHasLast = YES;
            }
            break;
        }
        NSArray *devices = ((NSArray * (*)(id, SEL))objc_msgSend)(ctx, selDevices);
        if (![devices isKindOfClass:[NSArray class]] || devices.count == 0) {
            final = (mpavFresh && mpavAir) ? YES : NO;
            if (!sHasLast || final != sLastResult || (now - sLastDumpTime) >= 10.0) {
                AHLog(@"[AirPlayScan] early-exit: empty devices (isArray=%d count=%lu) -> %d (mpavFresh=%d mpavAir=%d)",
                      [devices isKindOfClass:[NSArray class]], (unsigned long)[(NSArray *)devices count], final, mpavFresh, mpavAir);
                sLastDumpTime = now; sLastResult = final; sHasLast = YES;
            }
            break;
        }

        SEL selIsLocal = @selector(isLocalDevice);
        SEL selType = @selector(deviceType);
        SEL selLocName = @selector(localizedName);
        SEL selName = @selector(name);
        NSMutableString *dump = [NSMutableString stringWithFormat:@"count=%lu", (unsigned long)devices.count];
        BOOL mravAir = NO;
    for (id dev in devices) {
        if (!dev) {
            [dump appendString:@" | {<nil-dev>}"];
            continue;
        }
        @try {
            BOOL isLocal = NO;
            if ([dev respondsToSelector:selIsLocal]) {
                isLocal = ((BOOL (*)(id, SEL))objc_msgSend)(dev, selIsLocal);
            }
            unsigned int type = 0;
            if ([dev respondsToSelector:selType]) {
                type = ((unsigned int (*)(id, SEL))objc_msgSend)(dev, selType);
            }
            NSString *typeStr = nil;
            if (sTypeDesc) {
                @try {
                    CFStringRef cf = sTypeDesc(type);
                    if (cf) typeStr = (__bridge_transfer NSString *)cf;
                } @catch (...) {}
            }
            NSString *btIDVal = nil;
            if (sCopyBTID) {
                @try {
                    CFStringRef cfID = sCopyBTID(dev);
                    if (cfID) btIDVal = (__bridge_transfer NSString *)cfID;
                } @catch (...) {}
            }
            NSString *btPresence = !sCopyBTID ? @"n/a" : (btIDVal.length > 0 ? @"yes" : @"no");
            NSString *devLabel = @"?";
            @try {
                if ([dev respondsToSelector:selLocName]) {
                    id v = ((id (*)(id, SEL))objc_msgSend)(dev, selLocName);
                    if ([v isKindOfClass:[NSString class]] && [(NSString *)v length]) devLabel = (NSString *)v;
                } else if ([dev respondsToSelector:selName]) {
                    id v = ((id (*)(id, SEL))objc_msgSend)(dev, selName);
                    if ([v isKindOfClass:[NSString class]] && [(NSString *)v length]) devLabel = (NSString *)v;
                }
            } @catch (...) {}
            [dump appendFormat:@" | {local=%d type=%u desc=%@ bt=%@ name=%@}",
             isLocal, type, typeStr ?: @"(nil)", btPresence, devLabel];
            if (isLocal) continue;
            NSString *lower = [(typeStr ? typeStr : @"") lowercaseString];
            BOOL isAir = NO;
            if ([lower rangeOfString:@"airplay"].location != NSNotFound) {
                isAir = YES;
            } else if ([lower rangeOfString:@"bluetooth"].location != NSNotFound) {
                continue;
            } else if (typeStr.length == 0 && btIDVal.length == 0) {
                isAir = YES;
            }
            if (isAir) {
                mravAir = YES;
                if (!foundDest && devLabel.length > 0 && ![devLabel isEqualToString:@"?"]) {
                    foundDest = devLabel;
                }
            }
        } @catch (...) {
            [dump appendString:@" | {<exc>}"];
        }
    }
        final = (mravAir || (mpavFresh && mpavAir)) ? YES : NO;
        if (!sHasLast || final != sLastResult || (now - sLastDumpTime) >= 10.0) {
            AHLog(@"[AirPlayScan] result=%d mrav=%d mpavFresh=%d mpavAir=%d dest='%@' %@", final, mravAir, mpavFresh, mpavAir, foundDest ?: @"none", dump);
            sLastDumpTime = now; sLastResult = final; sHasLast = YES;
        }
    } while (0);

    AHAirPlayCacheStore(final, foundDest, generation);
    if (outDestinationName && foundDest.length > 0) {
        *outDestinationName = foundDest;
    }

    NSTimeInterval duration = CFAbsoluteTimeGetCurrent() - scanStart;
    if (duration >= 0.025) {
        AHLog(@"[AirPlayScan] scan took %.1fms (result=%d dest='%@')", duration * 1000.0, final, foundDest ?: @"none");
    }
    return final;
}

BOOL AHSystemAudioIsAirPlayWithDestination(NSString **outDestinationName) {
    if (outDestinationName) *outDestinationName = nil;
    AHEnsureAirPlayCachePrimitives();

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    BOOL hasCache = NO;
    BOOL cachedResult = NO;
    NSString *cachedDestination = nil;
    BOOL shouldRefresh = NO;
    NSTimeInterval age = 0;

    [sAHAirPlayCacheLock lock];
    age = now - sAHAirPlayCachedAt;
    if (sAHAirPlayHasCache) {
        hasCache = YES;
        cachedResult = sAHAirPlayCachedResult;
        cachedDestination = sAHAirPlayCachedDestination;
        if (age >= AHAirPlayCacheSoftTTL && (now - sAHAirPlayLastRefreshRequest) >= AHAirPlayRefreshMinInterval) {
            sAHAirPlayLastRefreshRequest = now;
            shouldRefresh = YES;
        }
    }
    [sAHAirPlayCacheLock unlock];

    if (hasCache && age < AHAirPlayCacheHardTTL) {
        // Serve the remembered route immediately. Route changes invalidate
        // this cache, and a soft-expired entry gets refreshed in the
        // background, so the handoff path never waits on mediaremoted.
        if (shouldRefresh) {
            dispatch_async(sAHAirPlayScanQueue, ^{
                AHScanAirPlayRouteNow(NULL);
            });
        }
        if (outDestinationName && cachedDestination.length > 0) {
            *outDestinationName = cachedDestination;
        }
        return cachedResult;
    }

    // No usable cache (first call after launch or a route invalidation):
    // scan synchronously once so the next decision is made on fresh data.
    __block BOOL result = NO;
    __block NSString *destination = nil;
    dispatch_sync(sAHAirPlayScanQueue, ^{
        result = AHScanAirPlayRouteNow(&destination);
    });
    if (outDestinationName && destination.length > 0) {
        *outDestinationName = destination;
    }
    return result;
}

BOOL AHSystemAudioIsAirPlayCachedWithDestination(NSString **outDestinationName) {
    if (outDestinationName) *outDestinationName = nil;
    AHEnsureAirPlayCachePrimitives();

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    BOOL hasCache = NO;
    BOOL cachedResult = NO;
    NSString *cachedDestination = nil;
    BOOL shouldRefresh = NO;

    [sAHAirPlayCacheLock lock];
    hasCache = sAHAirPlayHasCache;
    if (hasCache) {
        cachedResult = sAHAirPlayCachedResult;
        cachedDestination = sAHAirPlayCachedDestination;
    }
    NSTimeInterval age = now - sAHAirPlayCachedAt;
    if ((!hasCache || age >= AHAirPlayCacheSoftTTL) &&
        (now - sAHAirPlayLastRefreshRequest) >= AHAirPlayRefreshMinInterval) {
        sAHAirPlayLastRefreshRequest = now;
        shouldRefresh = YES;
    }
    [sAHAirPlayCacheLock unlock];

    if (!hasCache) {
        // Nothing measured yet (or a route change invalidated the entry and
        // the notification handler could not prewarm it). Scan once rather
        // than deciding blind; this is the old behavior, not the common path.
        __block BOOL result = NO;
        __block NSString *destination = nil;
        dispatch_sync(sAHAirPlayScanQueue, ^{
            result = AHScanAirPlayRouteNow(&destination);
        });
        if (outDestinationName && destination.length > 0) {
            *outDestinationName = destination;
        }
        return result;
    }

    // Never block the caller (RELEASE_AUDIO runs directly in front of the
    // Bluetooth connect). Return the last known route and refresh off-thread.
    if (shouldRefresh) {
        dispatch_async(sAHAirPlayScanQueue, ^{
            AHScanAirPlayRouteNow(NULL);
        });
    }
    if (outDestinationName && cachedDestination.length > 0) {
        *outDestinationName = cachedDestination;
    }
    return cachedResult;
}

BOOL AHSystemAudioIsAirPlay(void) {
    return AHSystemAudioIsAirPlayWithDestination(NULL);
}

@interface AHCoordinator ()
- (void)broadcastClaimForDeviceName:(NSString *)name address:(NSString *)address;
@end

@implementation AHCoordinator {
    BOOL _isConnecting;
    BOOL _isCurrentlyPlaying;
    BOOL _isAirPlayRoute;
    BOOL _hasSeededPlaybackState;
    NSTimeInterval _startedAt;
    NSArray *_managedHeadphones;
    NSString *_lastConnectTarget;
    NSTimeInterval _lastConnectTime;
    NSString *_lastYieldTarget;
    NSTimeInterval _lastYieldTime;
    NSString *_lastClaimKey;
    NSTimeInterval _lastClaimTime;
    BOOL _lastClaimPlaying;
    NSMutableDictionary<NSString *, NSDictionary *> *_peerPlaybackStates;
    // Cooldowns to prevent ping-pong REQUEST_AUDIO loops
    NSTimeInterval _lastRequestAudioTime;          // for handlePlaybackStateChanged
    NSUInteger _requestGeneration;                 // invalidates pending deferred REQUEST_AUDIO
    NSTimeInterval _lastPlaybackStopTime;         // to distinguish track transitions from genuine play starts
    NSMutableDictionary<NSString *, NSNumber *> *_autoTransferLastRequestTime; // per-target for CLAIM_AUDIO
    NSString *_lastIdleDropKey;
    NSTimeInterval _lastIdleDropTime;
    NSString *_lastRecycleKey;
    NSTimeInterval _lastRecycleTime;
    dispatch_source_t _fallbackConnectTimer;
    dispatch_source_t _announceHeartbeatTimer;
    // YES while this device was the last one to hold the headphones' audio route.
    // Cleared when a peer claims them, so only the last holder reclaims a link.
    BOOL _lastAudioHolderIsLocal;
    NSTimeInterval _manualTakeoverUntil;
    NSString *_manualTakeoverTarget;
    NSString *_manualTakeoverAddress;
    NSUInteger _manualTakeoverGeneration;
    BOOL _manualTakeoverAcked;
    BOOL _isVerifyingAudioRoute;
    dispatch_source_t _audioVerifyTimer;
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
        _startedAt = 0;
        _managedHeadphones = @[];
        _peerPlaybackStates = [NSMutableDictionary dictionary];
        _lastRequestAudioTime = 0;
        _lastPlaybackStopTime = 0;
        _autoTransferLastRequestTime = [NSMutableDictionary dictionary];
        _lastAudioHolderIsLocal = NO;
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

- (BOOL)isPeerDeviceNamed:(NSString *)name {
    if (!name.length || [name isEqualToString:@"?"]) return NO;
    NSString *clean = [[name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    
    @synchronized(_peerPlaybackStates) {
        for (NSString *peerId in _peerPlaybackStates) {
            NSDictionary *info = _peerPlaybackStates[peerId];
            NSString *pName = [[info[@"name"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
            if (pName.length && ([clean containsString:pName] || [pName containsString:clean])) {
                return YES;
            }
        }
    }
    
    // Also match standard Mac hostname / hardware patterns even if peer hasn't announced recently
    if ([clean containsString:@"mac mini"] || [clean containsString:@"mac-mini"] ||
        [clean containsString:@"macbook"] || [clean containsString:@"imac"] ||
        [clean containsString:@"mac studio"] || [clean containsString:@"mac pro"]) {
        return YES;
    }
    return NO;
}

- (BOOL)isAirPlayingToPeer {
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    NSString *dest = nil;
    // Cached variant: this runs on the RELEASE_AUDIO path immediately before
    // performConnectionToTarget, so it must never wait on mediaremoted.
    BOOL air = AHSystemAudioIsAirPlayCachedWithDestination(&dest);
    BOOL peer = air && [self isPeerDeviceNamed:dest];
    NSTimeInterval ms = (CFAbsoluteTimeGetCurrent() - start) * 1000.0;
    if (ms >= 10.0) {
        AHLog(@"[AirPlayScan] isAirPlayingToPeer took %.1fms (air=%d dest='%@' peer=%d)", ms, air, dest ?: @"none", peer);
    }
    return peer;
}

- (void)start {
    _startedAt = [[NSDate date] timeIntervalSince1970];
    _hasSeededPlaybackState = NO;
    [self loadPreferences];
    [AHMeshManager sharedInstance].delegate = self;
    [[AHMeshManager sharedInstance] startListening];
    [AHBluetoothManager sharedInstance].delegate = self;
    AHLog(@"Started on iOS. Managed: %@", _managedHeadphones);
    AHLog(@"[Startup] Seeding playback state; ignoring handoffs for %.0fs", AHStartupGracePeriod);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self announcePresenceLogging:YES];
        [self startAnnounceHeartbeat];
    });
}

- (void)announcePresenceLogging:(BOOL)log {
    NSString *primaryTarget = self->_managedHeadphones.firstObject ?: @"";
    AHBluetoothDevice *targetDev = [[AHBluetoothManager sharedInstance] findDeviceNamed:primaryTarget orAddress:primaryTarget];
    NSString *targetName = targetDev.name.length ? targetDev.name : primaryTarget;
    NSString *targetAddr = targetDev.address ?: @"";
    // Report ownership, not just a Bluetooth link: a multipoint headset can
    // stay connected here while another device owns the audio stream.
    BOOL holding = [[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:_managedHeadphones] != nil;
    BOOL playing = _isCurrentlyPlaying && [self isLocalPlaybackActive] && ![self isAirPlayingToPeer];
    [[AHMeshManager sharedInstance] broadcastType:@"ANNOUNCE"
                                  targetHeadphone:targetName
                                    targetAddress:targetAddr
                                          payload:@{
                                              @"playback_state": playing ? @"playing" : @"idle",
                                              @"holding": @(holding)
                                          }];
    if (log) AHLog(@"Announced presence to mesh");
}

// A peer only learns another peer's IP by receiving a packet from it, and iOS
// drops broadcast frames while its Wi-Fi naps, so announcing once at startup
// leaves a freshly installed peer unable to reach this device at all. A
// heartbeat keeps both directions on the reliable unicast path.
- (void)startAnnounceHeartbeat {
    if (_announceHeartbeatTimer) return;
    _announceHeartbeatTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(_announceHeartbeatTimer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)),
                              (uint64_t)(20 * NSEC_PER_SEC),
                              (uint64_t)(1 * NSEC_PER_SEC));
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(_announceHeartbeatTimer, ^{
        [weakSelf announcePresenceLogging:NO];
    });
    dispatch_resume(_announceHeartbeatTimer);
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

- (void)broadcastClaimForDeviceName:(NSString *)name address:(NSString *)address {
    NSString *key = address.length > 0 ? address : (name ?: @"");
    // A claim is the only thing that tells a playing peer the headphones
    // moved, and a UDP broadcast can be dropped by a napping receiver. Send a
    // short burst; receiving a duplicate claim is harmless. Derive the state
    // from live evidence so a stale "playing" flag cannot block the pull.
    BOOL playing = _isCurrentlyPlaying && [self isLocalPlaybackActive];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];

    // Bluetooth connection callbacks can fire several times for one connect.
    // Suppress identical claims within a short window, but never suppress a
    // claim whose playback state changed.
    if (key.length > 0 &&
        [key isEqualToString:_lastClaimKey] &&
        playing == _lastClaimPlaying &&
        (now - _lastClaimTime) < 2.0) {
        AHLog(@"Skipping duplicate CLAIM_AUDIO for %@ (debounce)", name ?: key);
        return;
    }

    _lastClaimKey = [key copy];
    _lastClaimTime = now;
    _lastClaimPlaying = playing;

    NSString *claimName = name ?: @"";
    NSString *claimAddress = address ?: @"";
    AHLog(@"Broadcasting CLAIM_AUDIO burst for %@ (playing: %d)", name ?: key, playing);
    for (NSInteger attempt = 0; attempt < 3; attempt++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(attempt * 0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[AHMeshManager sharedInstance] broadcastType:@"CLAIM_AUDIO"
                                          targetHeadphone:claimName
                                            targetAddress:claimAddress
                                                  payload:@{
                                                      @"playback_state": playing ? @"playing" : @"idle",
                                                      @"success": @(YES)
                                                  }];
        });
    }
}

- (void)reconnectLinkOnlyDevice:(NSString *)target {
    if (!_enabled || !target.length || _isConnecting) return;

    AHBluetoothDevice *routed = [[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:@[target]];
    if (routed) {
        AHLog(@"[Reconnect] %@ brought up its audio route by itself — claiming", routed.name);
        _lastAudioHolderIsLocal = YES;
        [self broadcastClaimForDeviceName:routed.name address:target];
        return;
    }

    if (!_lastAudioHolderIsLocal) {
        AHLog(@"[Reconnect] %@ link is back with no audio route; a peer was the last holder", target);
        return;
    }

    // Idle bystander protection: only reclaim while this device is playing.
    if (![self isLocalPlaybackActive]) {
        AHLog(@"[Reconnect] %@ link is back with no audio route; not playing, leaving it alone", target);
        return;
    }

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if ((now - sAHLastLinkReclaimTime) < AHLinkReclaimCooldown) {
        AHLog(@"[Reconnect] %@ reclaim skipped (cooldown)", target);
        return;
    }
    sAHLastLinkReclaimTime = now;

    AHLog(@"[Reconnect] %@ link is back with no audio route; reclaiming as the last holder", target);
    [self performConnectionToTarget:target reason:@"Link Reconnected" showToast:NO];
}

- (void)bluetoothDeviceDidConnect:(AHBluetoothDevice *)device {
    AHLog(@"[BT Notification] Device connected: %@ (%@)", device.name, device.address);
    if ([self isManagedDevice:device]) {
        if (_isConnecting || _isVerifyingAudioRoute) {
            AHLog(@"[BT Notification] Managed connect in flight for %@ — deferring to route verifier", device.name);
            return;
        }
        [self cancelFallbackTimeout];

        if (![[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:_managedHeadphones]) {
            // A link is not ownership. Give the headset a moment to bring up
            // A2DP, then reclaim it if this device was the last holder.
            NSString *target = device.name.length ? device.name : device.address;
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(AHLinkOnlyReconnectDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf reconnectLinkOnlyDevice:target];
            });
            return;
        }

        _lastAudioHolderIsLocal = YES;
        AHLog(@"Managed device connected: %@ — broadcasting CLAIM_AUDIO", device.name);
        [self broadcastClaimForDeviceName:device.name address:device.address];

        NSString *devName = device.name;
        NSString *devAddr = device.address;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.85 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            if ([[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:@[devName ?: @"", devAddr ?: @""]]) {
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

- (BOOL)isManualTakeoverActiveForTarget:(NSString *)target {
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (_manualTakeoverUntil <= now) return NO;
    if (!target.length) return YES;

    NSString *cleanTarget = [[target stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    NSString *cleanTargetAddr = [[cleanTarget stringByReplacingOccurrencesOfString:@":" withString:@""] stringByReplacingOccurrencesOfString:@"-" withString:@""];
    NSString *storedName = [[_manualTakeoverTarget stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    NSString *storedAddr = [[[_manualTakeoverAddress lowercaseString] stringByReplacingOccurrencesOfString:@":" withString:@""] stringByReplacingOccurrencesOfString:@"-" withString:@""];

    if (storedName.length == 0 && storedAddr.length == 0) return YES;
    if (storedAddr.length > 0 && cleanTargetAddr.length > 0 && [storedAddr isEqualToString:cleanTargetAddr]) return YES;
    if (storedName.length > 0 && ([storedName isEqualToString:cleanTarget] || [storedName containsString:cleanTarget] || [cleanTarget containsString:storedName])) return YES;
    return NO;
}

- (void)clearManualTakeover {
    _manualTakeoverUntil = 0;
    _manualTakeoverTarget = nil;
    _manualTakeoverAddress = nil;
    _manualTakeoverAcked = NO;
    _manualTakeoverGeneration++;
}

- (void)cancelAudioVerifyTimer {
    if (_audioVerifyTimer) {
        dispatch_source_cancel(_audioVerifyTimer);
        _audioVerifyTimer = nil;
    }
    _isVerifyingAudioRoute = NO;
}

- (void)cancelFallbackTimeout {
    if (_fallbackConnectTimer) {
        dispatch_source_cancel(_fallbackConnectTimer);
        _fallbackConnectTimer = nil;
    }
}

- (void)armFallbackTimeoutToTarget:(NSString *)target {
    [self armFallbackTimeoutToTarget:target delay:0.6 reason:@"Fallback Timeout (No Peer Holding Link)"];
}

- (void)armFallbackTimeoutToTarget:(NSString *)target delay:(NSTimeInterval)delay reason:(NSString *)reason {
    [self cancelFallbackTimeout];
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER, (int64_t)(0.05 * NSEC_PER_SEC));

    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf cancelFallbackTimeout];
        BOOL manualActive = [strongSelf isManualTakeoverActiveForTarget:target];
        if ((!strongSelf->_isCurrentlyPlaying && !manualActive) || strongSelf->_isConnecting) return;
        AHBluetoothDevice *connectedDev = [[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:strongSelf->_managedHeadphones];
        if (connectedDev) return;

        AHLog(@"Fallback timeout expired (%.0fms) -> triggering direct connect to %@ (reason: %@, manual: %d)", delay * 1000.0, target, reason, manualActive);
        if (manualActive) {
            [strongSelf clearManualTakeover];
        }
        [strongSelf performConnectionToTarget:target reason:reason showToast:manualActive];
    });
    _fallbackConnectTimer = timer;
    dispatch_resume(timer);
    AHLog(@"Fallback armed (%.0fms) for %@ (reason: %@)", delay * 1000.0, target, reason);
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

- (BOOL)isWithinStartupGrace {
    if (_startedAt <= 0) return NO;
    return ([[NSDate date] timeIntervalSince1970] - _startedAt) < AHStartupGracePeriod;
}

- (void)noteExternalPlayStart {
    if (!_enabled || _managedHeadphones.count == 0) return;
    if ([self isWithinStartupGrace]) return;
    if (!_isCurrentlyPlaying) return;
    if ([[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:_managedHeadphones]) return;

    AHLog(@"[Playback] Fresh play event while already marked playing; re-arming handoff detection");
    _isCurrentlyPlaying = NO;
    _lastPlaybackStopTime = 0;
    _requestGeneration++;
}

- (void)handlePlaybackStateChanged:(BOOL)isPlaying app:(NSString *)app isAirPlayRoute:(BOOL)isAirPlayRoute {
    BOOL stateChanged = (isPlaying != _isCurrentlyPlaying);
    _isCurrentlyPlaying = isPlaying;
    _isAirPlayRoute = isAirPlayRoute;
    if (!_enabled || _managedHeadphones.count == 0) return;

    if (!_hasSeededPlaybackState) {
        _hasSeededPlaybackState = YES;
        AHLog(@"[Startup] Initial playback state: %@ (app: %@) — not treating as a fresh playback start",
              isPlaying ? @"playing" : @"idle", app ?: @"Media");
        return;
    }
    if ([self isWithinStartupGrace]) {
        if (stateChanged) {
            AHLog(@"[Startup] Ignoring playback transition to %@ during startup grace (%.1fs)",
                  isPlaying ? @"playing" : @"idle",
                  [[NSDate date] timeIntervalSince1970] - _startedAt);
        }
        return;
    }

    AHBluetoothDevice *connectedDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones];
    // A Bluetooth link is not ownership. Multipoint headsets stay connected to
    // the device that does not have the A2DP stream, so "connected" can be true
    // while audio is actually coming out of this device's speaker. Only the
    // active AVAudioSession route means this device holds the headphones.
    AHBluetoothDevice *routedDev = [[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:_managedHeadphones];
    BOOL hasActiveAudioRoute = (routedDev != nil);
    BOOL linkOnly = (connectedDev != nil && !hasActiveAudioRoute);

    if (isPlaying) {
        if (!hasActiveAudioRoute) {
            NSString *airDest = nil;
            BOOL isAir = AHSystemAudioIsAirPlayWithDestination(&airDest);
            if (isAir && [self isPeerDeviceNamed:airDest]) {
                AHLog(@"Playback active but system output is AirPlay to peer '%@' — suppressing REQUEST_AUDIO", airDest ?: @"Mac");
                return;
            } else if (isAir) {
                AHLog(@"Playback active with AirPlay to generic speaker '%@' — permitting REQUEST_AUDIO for headphones", airDest ?: @"Speaker");
            }
        }
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        // Distinguish brief track transitions (gap < 2.0s) from genuine new playback starts
        BOOL isSongTransition = (stateChanged && _lastPlaybackStopTime > 0 && (now - _lastPlaybackStopTime) < 2.0);

        NSString *appName = app.length > 0 ? app : @"Media";
        if (stateChanged && !isSongTransition) {
            AHLog(@"iOS Playback Started (app: %@). Connected: %@%@", appName,
                  connectedDev.name ?: @"None",
                  linkOnly ? @" (link only — not the active audio route)" : (hasActiveAudioRoute ? @" (active audio route)" : @""));
        }

        // Determine if REQUEST_AUDIO should be broadcast:
        // Only on a genuine start from stopped/paused state (stateChanged == YES).
        // Steady-state "still playing" polls never broadcast: pausing must never
        // transfer, and handoffs only start when a device begins playing while
        // the holder is not playing.
        BOOL shouldRequest = NO;
        if (!hasActiveAudioRoute && !_isConnecting && !isSongTransition) {
            if (stateChanged && (now - _lastRequestAudioTime > 2.0)) {
                // Takeover protection: don't steal from a playing peer unless Auto-Transfer is ON.
                if (!_autoTransferWhenPlaying) {
                    NSString *myId = [AHMeshManager sharedInstance].deviceId;
                    NSString *myName = [AHMeshManager sharedInstance].deviceName;
                    NSMutableArray *excluding = [NSMutableArray array];
                    if (myId) [excluding addObject:myId];
                    if (myName) [excluding addObject:myName];
                    NSUInteger othersPlaying = [self otherPeersPlayingCountExcluding:excluding];
                    if (othersPlaying > 0) {
                        AHLog(@"iOS Playback Started (app: %@) — suppressed: %lu peer(s) playing and Auto-Transfer OFF (enable to steal)", appName, (unsigned long)othersPlaying);
                        return;
                    }
                }
                shouldRequest = YES;
            } else if (!stateChanged) {
                AHLog(@"iOS Playback Active (app: %@) — recovery request suppressed (handoffs only on fresh playback start)", appName);
            }
        }

        if (shouldRequest) {
            _lastRequestAudioTime = now;
            NSString *primaryTarget = _managedHeadphones.firstObject ?: @"";
            AHBluetoothDevice *targetDev = [[AHBluetoothManager sharedInstance] findDeviceNamed:primaryTarget orAddress:primaryTarget];
            NSString *targetName = targetDev.name.length ? targetDev.name : primaryTarget;
            NSString *targetAddr = targetDev.address ?: @"";

            // Fresh playback start (shouldRequest is only set on stateChanged):
            // defer to allow AirPlay route stabilization.
            NSUInteger gen = ++_requestGeneration;
            NSString *blockTargetName = [targetName copy];
            NSString *blockTargetAddr = [targetAddr copy];
            NSString *blockApp = [app copy] ?: @"";
            AHLog(@"[AudioHandoff] Deferring REQUEST_AUDIO for %@ by 2.0s to allow AirPlay route stabilization", blockTargetName);
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) return;
                if (gen != strongSelf->_requestGeneration) {
                    AHLog(@"[AudioHandoff] Deferred REQUEST_AUDIO canceled: superseded (gen %lu != current %lu)",
                          (unsigned long)gen, (unsigned long)strongSelf->_requestGeneration);
                    return;
                }
                if (!strongSelf->_isCurrentlyPlaying) {
                    AHLog(@"[AudioHandoff] Deferred REQUEST_AUDIO canceled: playback stopped");
                    return;
                }
                if ([strongSelf isAirPlayingToPeer]) {
                    AHLog(@"[AudioHandoff] Deferred REQUEST_AUDIO canceled: system output is AirPlay to peer");
                    return;
                }
                AHBluetoothDevice *dev = [[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:strongSelf->_managedHeadphones];
                if (dev) {
                    AHLog(@"[AudioHandoff] Deferred REQUEST_AUDIO canceled: %@ is already the active audio route", dev.name);
                    return;
                }
                if (strongSelf->_isConnecting) {
                    AHLog(@"[AudioHandoff] Deferred REQUEST_AUDIO canceled: connect in progress");
                    return;
                }
                AHBluetoothDevice *linkOnlyDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:strongSelf->_managedHeadphones];
                void (^broadcastPlaybackRequest)(void) = ^{
                    if (gen != strongSelf->_requestGeneration || !strongSelf->_isCurrentlyPlaying || [strongSelf isAirPlayingToPeer]) {
                        return;
                    }
                    if ([[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:strongSelf->_managedHeadphones] || strongSelf->_isConnecting) {
                        return;
                    }
                    AHLog(@"Broadcasting REQUEST_AUDIO to peers for %@ (%@)", blockTargetName, blockTargetAddr);
                    [[AHMeshManager sharedInstance] broadcastType:@"REQUEST_AUDIO"
                                                  targetHeadphone:blockTargetName
                                                    targetAddress:blockTargetAddr
                                                          payload:@{
                                                              @"playback_state": @"playing",
                                                              @"app_id": blockApp,
                                                              @"priority": @(10)
                                                          }];
                    [strongSelf armFallbackTimeoutToTarget:blockTargetName];
                };
                if (linkOnlyDev) {
                    // Route stabilization is over and this is still a link with
                    // no audio on it. Drop it and wait for teardown before negotiating
                    // so the peer's release leaves a clean path for a fresh A2DP connect.
                    AHLog(@"[Ownership] %@ is still link-only after stabilization; dropping the idle link before REQUEST_AUDIO", linkOnlyDev.name ?: blockTargetName);
                    NSString *dropKey = linkOnlyDev.address.length > 0 ? linkOnlyDev.address : (linkOnlyDev.name ?: blockTargetName);
                    [[AHBluetoothManager sharedInstance] disconnectDeviceNamed:linkOnlyDev.name orAddress:dropKey completion:^(BOOL success, AHBluetoothDevice *dropped) {
                        AHLog(@"[Ownership] Idle link drop for %@: %@", linkOnlyDev.name ?: dropKey, success ? @"disconnected" : @"still connected");
                        broadcastPlaybackRequest();
                    }];
                } else {
                    broadcastPlaybackRequest();
                }
            });
        }
    } else if (stateChanged) {
        AHLog(@"iOS Playback Paused/Stopped");
        _requestGeneration++;
        AHLog(@"[AudioHandoff] Invalidated pending deferred REQUEST_AUDIO");
        _lastPlaybackStopTime = [[NSDate date] timeIntervalSince1970];
        [self cancelFallbackTimeout];
    } else {
        // Duplicate stop poll while already idle: still invalidate any pending
        // deferred request so a stale start can never fire after playback ended.
        _requestGeneration++;
    }
}

- (void)dropIdleLinkToDevice:(AHBluetoothDevice *)device {
    if (!device) return;
    NSString *key = device.address.length > 0 ? device.address : (device.name ?: @"");
    if (!key.length) return;

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if ([key isEqualToString:_lastIdleDropKey] && (now - _lastIdleDropTime) < 10.0) {
        AHLog(@"[Ownership] Skipping duplicate idle link drop for %@ (cooldown)", device.name ?: key);
        return;
    }
    _lastIdleDropKey = [key copy];
    _lastIdleDropTime = now;

    AHLog(@"[Ownership] %@ is link-only (not the active audio route). Dropping the idle link before requesting audio.", device.name ?: key);
    [[AHBluetoothManager sharedInstance] disconnectDeviceNamed:device.name orAddress:key completion:^(BOOL success, AHBluetoothDevice *dropped) {
        AHLog(@"[Ownership] Idle link drop for %@: %@", device.name ?: key, success ? @"disconnected" : @"still connected");
    }];
}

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
        AHLog(@"[ManualTakeover] %@ is already the active audio route", routedDev.name ?: targetName);
        [self showHUDWithTitle:@"Already Connected" subtitle:(routedDev.name.length ? routedDev.name : targetName) icon:@"headphones.circle.fill"];
        return;
    }

    if (_isConnecting || _isVerifyingAudioRoute) {
        AHLog(@"[ManualTakeover] Connect already in progress for %@", targetName);
        return;
    }

    [self cancelFallbackTimeout];
    [self cancelAudioVerifyTimer];

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    _manualTakeoverTarget = [targetName copy];
    _manualTakeoverAddress = [targetAddr copy];
    _manualTakeoverUntil = now + 12.0;
    _manualTakeoverAcked = NO;
    NSUInteger gen = ++_manualTakeoverGeneration;

    AHLog(@"[ManualTakeover] Summoning %@ (%@) (reason: %@)", targetName, targetAddr, reason);
    [self showHUDWithTitle:@"Connecting..." subtitle:targetName icon:@"headphones"];

    BOOL playing = _isCurrentlyPlaying && [self isLocalPlaybackActive];
    __weak typeof(self) weakSelf = self;
    void (^sendManualRequest)(void) = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || gen != strongSelf->_manualTakeoverGeneration) return;

        NSDictionary *payload = @{
            @"playback_state": playing ? @"playing" : @"idle",
            @"app_id": @"manual-takeover",
            @"priority": @(50)
        };
        AHLog(@"[ManualTakeover] Broadcasting priority-50 REQUEST_AUDIO for %@ (%@)", targetName, targetAddr);
        [[AHMeshManager sharedInstance] broadcastType:@"REQUEST_AUDIO"
                                      targetHeadphone:targetName
                                        targetAddress:targetAddr
                                              payload:payload];
        [strongSelf armFallbackTimeoutToTarget:targetName delay:1.2 reason:@"Manual Takeover Fallback"];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s2 = weakSelf;
            if (!s2 || gen != s2->_manualTakeoverGeneration || s2->_manualTakeoverAcked) return;
            if (![s2 isManualTakeoverActiveForTarget:targetName] || s2->_isConnecting) return;
            [[AHMeshManager sharedInstance] broadcastType:@"REQUEST_AUDIO"
                                          targetHeadphone:targetName
                                            targetAddress:targetAddr
                                                  payload:payload];
        });
    };

    AHBluetoothDevice *linkOnlyDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:checkList];
    if (linkOnlyDev) {
        NSString *dropKey = linkOnlyDev.address.length > 0 ? linkOnlyDev.address : targetName;
        AHLog(@"[ManualTakeover] %@ is link-only (no audio route) — disconnecting before REQUEST_AUDIO", linkOnlyDev.name ?: targetName);
        [[AHBluetoothManager sharedInstance] disconnectDeviceNamed:linkOnlyDev.name orAddress:dropKey completion:^(BOOL success, AHBluetoothDevice *dropped) {
            AHLog(@"[ManualTakeover] Pre-summon zombie disconnect for %@: %@", linkOnlyDev.name ?: dropKey, success ? @"disconnected" : @"still connected");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                sendManualRequest();
            });
        }];
        return;
    }

    sendManualRequest();
}

- (void)performConnectionToTarget:(NSString *)target reason:(NSString *)reason {
    [self performConnectionToTarget:target reason:reason showToast:NO recoveryAttempt:0];
}

- (void)performConnectionToTarget:(NSString *)target reason:(NSString *)reason showToast:(BOOL)showToast {
    [self performConnectionToTarget:target reason:reason showToast:showToast recoveryAttempt:0];
}

- (void)performConnectionToTarget:(NSString *)target reason:(NSString *)reason showToast:(BOOL)showToast recoveryAttempt:(NSUInteger)recoveryAttempt {
    [self cancelFallbackTimeout];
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
        [self clearManualTakeover];
        return;
    }

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    AHBluetoothDevice *linkDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:checkList];
    if (linkDev) {
        // Multipoint link with no audio on it: iOS will not perform a fresh
        // A2DP handshake while the old link exists, so recycle it first.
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
                [strongSelf clearManualTakeover];
                if (showToast) {
                    [strongSelf showHUDWithTitle:@"Audio Route Failed" subtitle:displayName icon:@"exclamationmark.triangle"];
                }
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
    if (showToast && recoveryAttempt == 0) {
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
                AHLog(@"Failed to connect to %@ (%@) — %@", finalName, target,
                      [[AHBluetoothManager sharedInstance] diagnosticSummaryForDeviceNamed:finalName orAddress:connectAddr]);
                if (showToast) {
                    [strongSelf showHUDWithTitle:@"Connection Failed" subtitle:finalName icon:@"xmark.circle"];
                }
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

    __weak typeof(self) weakSelf = self;
    void (^completeWithAudioRoute)(AHBluetoothDevice *, NSTimeInterval) = ^(AHBluetoothDevice *routed, NSTimeInterval elapsed) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf cancelAudioVerifyTimer];
        strongSelf->_isConnecting = NO;
        [strongSelf clearManualTakeover];
        strongSelf->_lastAudioHolderIsLocal = YES;

        NSString *routedName = routed.name.length ? routed.name : displayName;
        AHLog(@"[AudioVerify] Audio route confirmed for %@ (%@) in %.2fs", routedName, finalAddr, elapsed);
        [strongSelf applyConfiguredConnectedDeviceVolume];
        [strongSelf broadcastClaimForDeviceName:displayName address:finalAddr];
        [strongSelf showHUDWithTitle:@"Connected" subtitle:displayName icon:@"headphones.circle.fill"];
    };

    AHBluetoothDevice *immediate = [[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:verifyList];
    if (immediate) {
        completeWithAudioRoute(immediate, 0.0);
        return;
    }

    __block int pollCount = 0;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), (uint64_t)(0.25 * NSEC_PER_SEC), (uint64_t)(0.05 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        pollCount++;

        AHBluetoothDevice *routed = [[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:verifyList];
        if (routed) {
            completeWithAudioRoute(routed, pollCount * 0.25);
            return;
        }

        if (pollCount >= 2 && ![[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:verifyList]) {
            AHLog(@"[AudioVerify] %@ disconnected before audio route came up", displayName);
            [strongSelf cancelAudioVerifyTimer];
            strongSelf->_isConnecting = NO;
            [strongSelf clearManualTakeover];
            if (showToast) {
                [strongSelf showHUDWithTitle:@"Connection Failed" subtitle:displayName icon:@"xmark.circle"];
            }
            return;
        }

        if (pollCount >= 14) { // 3.5 seconds without audio route
            [strongSelf cancelAudioVerifyTimer];
            NSString *diag = [[AHBluetoothManager sharedInstance] diagnosticSummaryForDeviceNamed:displayName orAddress:finalAddr];
            AHLog(@"[AudioVerify] %@ connected link-only with NO audio route after 3.5s (attempt %lu) — %@",
                  displayName, (unsigned long)recoveryAttempt, diag);

            if (recoveryAttempt < 1) {
                BOOL playing = strongSelf->_isCurrentlyPlaying && [strongSelf isLocalPlaybackActive];
                [[AHMeshManager sharedInstance] broadcastType:@"REQUEST_AUDIO"
                                              targetHeadphone:displayName
                                                targetAddress:finalAddr
                                                      payload:@{
                                                          @"playback_state": playing ? @"playing" : @"idle",
                                                          @"app_id": @"audio-route-recovery",
                                                          @"priority": @(50)
                                                      }];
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
                    [s2 clearManualTakeover];
                    AHLog(@"[AudioVerify] Dropped unrecoverable link-only connection for %@ (disconn=%d)", displayName, disconn);
                    if (showToast) {
                        [s2 showHUDWithTitle:@"Audio Route Failed" subtitle:displayName icon:@"exclamationmark.triangle"];
                    }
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
    BOOL manualActive = [self isManualTakeoverActiveForTarget:nil];
    if (!_enabled && !(manualActive && ([type isEqualToString:@"RELEASE_ACK"] || [type isEqualToString:@"RELEASE_AUDIO"] || [type isEqualToString:@"AUDIO_IN_USE"]))) {
        return;
    }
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
            NSString *devName = activeDev.name;
            // Some iOS builds return a connected device without an address.
            // Fall back to the address carried in the request so peers can
            // still resolve the target.
            NSString *devAddr = activeDev.address.length > 0 ? activeDev.address : (addr ?: @"");
            NSString *requesterId = sender[@"id"] ?: @"";
            NSString *requesterName = senderName ?: @"";

            // Takeover protection: if iOS is playing and Auto-Transfer is OFF,
            // defend instead of yielding — unless the requester explicitly
            // asked to steal (manual takeover priority 50+, phone call 100).
            NSNumber *reqPriority = message[@"payload"][@"priority"];
            NSInteger requestPriority = reqPriority ? [reqPriority integerValue] : 10;
            BOOL holderPlaying = (_isCurrentlyPlaying && [self isLocalPlaybackActive]);
            if (holderPlaying && !_autoTransferWhenPlaying && requestPriority < 50) {
                AHLog(@"Defending %@: iOS playing and Auto-Transfer OFF. Rejecting REQUEST_AUDIO from '%@' (priority %ld)",
                      devName, senderName, (long)requestPriority);
                [[AHMeshManager sharedInstance] broadcastType:@"AUDIO_IN_USE"
                                              targetHeadphone:devName
                                                targetAddress:devAddr
                                                      payload:@{
                                                          @"playback_state": @"playing",
                                                          @"success": @(NO),
                                                          @"recipient_id": requesterId,
                                                          @"recipient_name": requesterName
                                                      }];
                [self showHUDWithTitle:@"Holding Audio"
                              subtitle:[NSString stringWithFormat:@"%@ (Auto-Transfer OFF)", devName]
                                  icon:@"headphones"];
                return;
            }

            AHLog(@"Disconnecting %@ (%@) on behalf of remote node '%@'...",
                  devName, devAddr, senderName);
            [self showHUDWithTitle:@"Releasing Audio"
                          subtitle:[NSString stringWithFormat:@"%@ → %@", devName, senderName]
                              icon:@"arrow.triangle.swap"];

            // Tell the requester we are yielding before the Bluetooth link is
            // actually free. The requester cancels its 600ms fallback and waits
            // for the real RELEASE_AUDIO instead of racing our disconnect.
            [[AHMeshManager sharedInstance] broadcastType:@"RELEASE_ACK"
                                          targetHeadphone:devName
                                            targetAddress:devAddr
                                                  payload:@{
                                                      @"playback_state": @"yielding",
                                                      @"success": @(YES),
                                                      @"recipient_id": requesterId,
                                                      @"recipient_name": requesterName
                                                  }];

            // Pause local playback on iOS if playing
            void *mrHandle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
            if (mrHandle) {
                void (*sendCmd)(unsigned int, id) = (void (*)(unsigned int, id))dlsym(mrHandle, "MRMediaRemoteSendCommand");
                if (sendCmd) {
                    sendCmd(1, nil); // 1 = kMRPause
                }
            }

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
        if ([self isManualTakeoverActiveForTarget:nil]) {
            [self clearManualTakeover];
            [self showHUDWithTitle:@"Busy" subtitle:[NSString stringWithFormat:@"%@ is playing", senderName] icon:@"headphones"];
        }
    } else if ([type isEqualToString:@"RELEASE_ACK"]) {
        [self updatePeerPlaybackStateForPeer:sender[@"id"] name:senderName isPlaying:NO];
        NSString *recipientId = message[@"payload"][@"recipient_id"];
        NSString *recipientName = message[@"payload"][@"recipient_name"];
        NSString *myId = [AHMeshManager sharedInstance].deviceId;
        NSString *myName = [AHMeshManager sharedInstance].deviceName;
        if (recipientId.length > 0) {
            BOOL matchesId = [recipientId isEqualToString:myId];
            BOOL matchesName = recipientName.length > 0 && [[recipientName lowercaseString] isEqualToString:[myName lowercaseString]];
            if (!matchesId && !matchesName) {
                AHLog(@"[Mesh] RELEASE_ACK was for '%@' (not me: '%@') — ignoring.", recipientName ?: recipientId, myName);
                return;
            }
        }
        NSString *ackName = message[@"target_bt"][@"name"];
        NSString *ackAddr = message[@"target_bt"][@"address"];
        NSString *ackTarget = (ackName.length > 0) ? ackName : ((ackAddr.length > 0) ? ackAddr : _managedHeadphones.firstObject);
        if ([self isManualTakeoverActiveForTarget:ackTarget]) {
            _manualTakeoverAcked = YES;
        }
        AHLog(@"[Mesh] Peer '%@' acknowledged release for '%@'; waiting for RELEASE_AUDIO.", senderName, ackTarget);
        [self armFallbackTimeoutToTarget:ackTarget delay:4.0 reason:@"Release Ack Timeout"];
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

        NSString *name = message[@"target_bt"][@"name"];
        NSString *addr = message[@"target_bt"][@"address"];
        NSString *reqTarget = (name.length > 0) ? name : ((addr.length > 0) ? addr : _managedHeadphones.firstObject);

        BOOL manualActive = [self isManualTakeoverActiveForTarget:reqTarget];
        if (manualActive) {
            AHLog(@"[Mesh] Manual takeover active — honoring RELEASE_AUDIO from '%@' for '%@'.", senderName, reqTarget);
            [self clearManualTakeover];
            if (reqTarget.length) {
                __weak typeof(self) weakSelf = self;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [weakSelf performConnectionToTarget:reqTarget reason:@"Peer Released Audio (Manual)" showToast:YES];
                });
            }
            return;
        }

        if (!_isCurrentlyPlaying && [self isLocalPlaybackActive]) {
            AHLog(@"[Mesh] Remote node '%@' released audio: reconciling _isCurrentlyPlaying from active audio session.", senderName);
            _isCurrentlyPlaying = YES;
        }

        if (!_isCurrentlyPlaying) {
            AHLog(@"Remote node '%@' released audio, but iOS is not playing media. Ignoring.", senderName);
            return;
        }

        // Fresh-evidence check: stale _isCurrentlyPlaying must never trigger a
        // connect. Only connect when local playback is actively verified right
        // now and the output is not AirPlay to a peer (pausing must never transfer).
        if (![self isLocalPlaybackActive] || [self isAirPlayingToPeer]) {
            AHLog(@"iPad not playing or output is AirPlay to peer — ignoring RELEASE_AUDIO, not connecting");
            return;
        }

        AHLog(@"Remote node '%@' released audio for '%@'. Connecting immediately on iOS!", senderName, reqTarget);
        
        if (reqTarget) {
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf performConnectionToTarget:reqTarget reason:@"Peer Released Audio" showToast:YES];
            });
        }
    } else if ([type isEqualToString:@"ANNOUNCE"]) {
        BOOL isPlaying = [message[@"payload"][@"playback_state"] isEqualToString:@"playing"];
        [self updatePeerPlaybackStateForPeer:sender[@"id"] name:senderName isPlaying:isPlaying];
    } else if ([type isEqualToString:@"CLAIM_AUDIO"]) {
        [self cancelFallbackTimeout];
        BOOL claimantPlaying = [message[@"payload"][@"playback_state"] isEqualToString:@"playing"];
        [self updatePeerPlaybackStateForPeer:sender[@"id"] name:senderName isPlaying:claimantPlaying];
        AHLog(@"[Mesh] Remote node '%@' claimed audio (playing: %d)", senderName, claimantPlaying);
        _lastAudioHolderIsLocal = NO;

        // If remote peer claimed audio and local audio is not actively playing, clear stale playback state
        if (![self isLocalPlaybackActive] && _isCurrentlyPlaying) {
            AHLog(@"[Mesh] Remote node '%@' claimed audio; local audio not actively playing. Clearing stale _isCurrentlyPlaying.", senderName);
            _isCurrentlyPlaying = NO;
        }

        // Auto-Transfer When Playing:
        // If this iOS device is playing media, the claimant peer is idle,
        // no other peers on the mesh network are playing, and the toggle is enabled.
        // Requires freshly re-derived local playback evidence (not just the
        // cached _isCurrentlyPlaying flag) so a stale/paused state can never
        // trigger a transfer.
        if (_autoTransferWhenPlaying && _isCurrentlyPlaying && [self isLocalPlaybackActive] && !claimantPlaying && ![self isAirPlayingToPeer] && ![self isWithinStartupGrace]) {
            AHBluetoothDevice *connectedDev = [[AHBluetoothManager sharedInstance] activeAudioRouteDeviceInList:_managedHeadphones];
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

                        void (^sendAutoRequest)(void) = ^{
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                if (!self->_isCurrentlyPlaying || [self isAirPlayingToPeer]) return;
                                [[AHMeshManager sharedInstance] broadcastType:@"REQUEST_AUDIO"
                                                              targetHeadphone:target ?: @""
                                                                targetAddress:addr ?: @""
                                                                      payload:@{
                                                                          @"playback_state": @"playing",
                                                                          @"priority": @(10)
                                                                      }];
                            });
                        };

                        AHBluetoothDevice *linkOnlyDev = [[AHBluetoothManager sharedInstance] anyConnectedDeviceInList:_managedHeadphones];
                        if (linkOnlyDev) {
                            NSString *dropKey = linkOnlyDev.address.length > 0 ? linkOnlyDev.address : (linkOnlyDev.name ?: target);
                            [[AHBluetoothManager sharedInstance] disconnectDeviceNamed:linkOnlyDev.name orAddress:dropKey completion:^(BOOL success, AHBluetoothDevice *dropped) {
                                AHLog(@"[Ownership] Auto-transfer idle link drop for %@: %@", linkOnlyDev.name ?: dropKey, success ? @"disconnected" : @"still connected");
                                sendAutoRequest();
                            }];
                        } else {
                            sendAutoRequest();
                        }
                    }
                } else {
                    AHLog(@"Skipping auto-transfer: %lu other peer(s) are actively playing", (unsigned long)otherCount);
                }
            }
        }
    }
}

@end
