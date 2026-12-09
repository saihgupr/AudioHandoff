#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <dlfcn.h>
#import <objc/message.h>
#import "AHCoordinator.h"

typedef void (*MRRegisterFunc)(dispatch_queue_t);
typedef void (*MRIsPlayingFunc)(dispatch_queue_t, void (^)(Boolean));
typedef void (*MRGetPlaybackStateFunc)(dispatch_queue_t, void (^)(unsigned int));

static MRIsPlayingFunc sMRGetIsPlaying = NULL;
static MRGetPlaybackStateFunc sMRGetPlaybackState = NULL;

static BOOL sSpringBoardLaunched = NO;
static NSTimer *sAdaptivePollTimer = nil;
static NSTimeInterval sAdaptivePollUntil = 0;

static void stopAdaptivePolling(void) {
    if (sAdaptivePollTimer) {
        [sAdaptivePollTimer invalidate];
        sAdaptivePollTimer = nil;
    }
}

static void checkPlaybackStateAndNotify(void);

static void handleRemoteCommand(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    NSString *commandName = (__bridge NSString *)name;
    dispatch_async(dispatch_get_main_queue(), ^{
        AHCoordinator *coordinator = [AHCoordinator sharedInstance];
        if ([commandName isEqualToString:@"com.saihgupr.audiohandoff.remotecommand.switch-on"]) coordinator.enabled = YES;
        else if ([commandName isEqualToString:@"com.saihgupr.audiohandoff.remotecommand.switch-off"]) coordinator.enabled = NO;
        else if ([commandName isEqualToString:@"com.saihgupr.audiohandoff.remotecommand.switch-toggle"]) coordinator.enabled = !coordinator.enabled;
        else if ([commandName isEqualToString:@"com.saihgupr.audiohandoff.remotecommand.connect"]) {
            NSString *target = coordinator.managedHeadphones.firstObject;
            if (target.length) [coordinator requestManualTakeoverForTarget:target reason:@"Remote Companion Action"];
            else [coordinator showBanner:@"⚠️ No managed headphones configured"];
            return;
        } else {
            return;
        }

        NSString *rootfulPath = @"/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist";
        NSString *rootlessPath = @"/var/jb/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist";
        NSString *path = [[NSFileManager defaultManager] fileExistsAtPath:rootfulPath] ? rootfulPath : rootlessPath;
        NSMutableDictionary *prefs = [NSMutableDictionary dictionaryWithContentsOfFile:path] ?: [NSMutableDictionary dictionary];
        prefs[@"enabled"] = @(coordinator.enabled);
        [prefs writeToFile:path atomically:YES];
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR("com.saihgupr.audiohandoff.prefschanged"), NULL, NULL, true);
    });
}

static void triggerAdaptivePolling(void) {
    if (!sSpringBoardLaunched) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    sAdaptivePollUntil = now + 12.0;

    if (!sAdaptivePollTimer) {
        sAdaptivePollTimer = [NSTimer scheduledTimerWithTimeInterval:1.2
                                                             repeats:YES
                                                               block:^(NSTimer * _Nonnull timer) {
            NSTimeInterval currentTime = [[NSDate date] timeIntervalSince1970];
            if (currentTime > sAdaptivePollUntil) {
                stopAdaptivePolling();
                return;
            }
            checkPlaybackStateAndNotify();
        }];
        [[NSRunLoop mainRunLoop] addTimer:sAdaptivePollTimer forMode:NSRunLoopCommonModes];
    }
}

static void checkPlaybackStateAndNotify(void) {
    if (!sSpringBoardLaunched) {
        Class wsClass = objc_getClass("SBMainWorkspace");
        if (wsClass && [wsClass respondsToSelector:@selector(sharedInstance)]) {
            if ([wsClass performSelector:@selector(sharedInstance)] != nil) {
                sSpringBoardLaunched = YES;
            }
        }
        if (!sSpringBoardLaunched) {
            return;
        }
    }

    BOOL isPlaying = NO;
    NSString *appName = nil;
    
    // Check 1: SBMediaController (authoritative in SpringBoard)
    Class sbMediaClass = objc_getClass("SBMediaController");
    if (sbMediaClass) {
        id mediaCtrl = [sbMediaClass performSelector:@selector(sharedInstance)];
        if (mediaCtrl) {
            if ([mediaCtrl respondsToSelector:@selector(isPlaying)]) {
                isPlaying = ((BOOL (*)(id, SEL))objc_msgSend)(mediaCtrl, @selector(isPlaying));
            }
            if ([mediaCtrl respondsToSelector:@selector(nowPlayingApplication)]) {
                id app = [mediaCtrl performSelector:@selector(nowPlayingApplication)];
                if (app) {
                    if ([app respondsToSelector:@selector(displayName)]) {
                        appName = [app performSelector:@selector(displayName)];
                    }
                    if ((!appName || appName.length == 0) && [app respondsToSelector:@selector(bundleIdentifier)]) {
                        appName = [app performSelector:@selector(bundleIdentifier)];
                    }
                }
            }
        }
    }

    // Resolve frontmost app if nowPlayingApplication is empty
    if (!appName || appName.length == 0) {
        Class appCtrlClass = objc_getClass("SBApplicationController");
        if (appCtrlClass) {
            id appCtrl = [appCtrlClass performSelector:@selector(sharedInstance)];
            if (appCtrl && [appCtrl respondsToSelector:@selector(frontmostApplication)]) {
                id frontApp = [appCtrl performSelector:@selector(frontmostApplication)];
                if (frontApp) {
                    if ([frontApp respondsToSelector:@selector(displayName)]) {
                        appName = [frontApp performSelector:@selector(displayName)];
                    }
                    if ((!appName || appName.length == 0) && [frontApp respondsToSelector:@selector(bundleIdentifier)]) {
                        appName = [frontApp performSelector:@selector(bundleIdentifier)];
                    }
                }
            }
        }
    }
    if (!appName || appName.length == 0) {
        id sb = [UIApplication sharedApplication];
        if ([sb respondsToSelector:@selector(_accessibilityFrontMostApplication)]) {
            id frontApp = [sb performSelector:@selector(_accessibilityFrontMostApplication)];
            if (frontApp) {
                if ([frontApp respondsToSelector:@selector(displayName)]) {
                    appName = [frontApp performSelector:@selector(displayName)];
                }
                if ((!appName || appName.length == 0) && [frontApp respondsToSelector:@selector(bundleIdentifier)]) {
                    appName = [frontApp performSelector:@selector(bundleIdentifier)];
                }
            }
        }
    }
    
    // Check 2: AVAudioSession isOtherAudioPlaying (detects third-party audio apps e.g. Safari video, YouTube)
    if (!isPlaying) {
        AVAudioSession *session = [AVAudioSession sharedInstance];
        if (session.isOtherAudioPlaying) {
            isPlaying = YES;
        }
    }
    
    if (isPlaying) {
        // AirPlay route inspection lives in AHCoordinator's cached probe.
        // Keeping it out of the poll path avoids redundant mediaremoted
        // round trips on every playback check.
        [[AHCoordinator sharedInstance] handlePlaybackStateChanged:YES app:appName ?: @"Media" isAirPlayRoute:NO];
        return;
    }
    
    // Check 3: MediaRemote APIs
    if (sMRGetPlaybackState) {
        NSString *blockApp = appName ?: @"Media";
        sMRGetPlaybackState(dispatch_get_main_queue(), ^(unsigned int state) {
            // state: 1 = Playing, 2 = Paused, 3 = Stopped, 4 = Interrupted
            BOOL mrPlaying = (state == 1);
            BOOL active = mrPlaying || [AVAudioSession sharedInstance].isOtherAudioPlaying;
            [[AHCoordinator sharedInstance] handlePlaybackStateChanged:active app:blockApp isAirPlayRoute:NO];
        });
    } else if (sMRGetIsPlaying) {
        NSString *blockApp = appName ?: @"Media";
        sMRGetIsPlaying(dispatch_get_main_queue(), ^(Boolean isPlayingNow) {
            BOOL active = (BOOL)isPlayingNow || [AVAudioSession sharedInstance].isOtherAudioPlaying;
            [[AHCoordinator sharedInstance] handlePlaybackStateChanged:active app:blockApp isAirPlayRoute:NO];
        });
    } else {
        [[AHCoordinator sharedInstance] handlePlaybackStateChanged:NO app:appName ?: @"Media" isAirPlayRoute:NO];
    }
}

static void onDarwinPlaybackNotification(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    if (!sSpringBoardLaunched) return;
    NSString *note = (__bridge NSString *)name;
    if ([note containsString:@"Route"] || [note containsString:@"route"] ||
        [note containsString:@"Endpoint"] || [note containsString:@"endpoint"]) {
        AHInvalidateAirPlayCache();
    }

    // A play command can arrive while the cached SBMediaController state still
    // says "playing" (common right after a respring). Ask MediaRemote for the
    // real state and let the coordinator re-arm the fresh-start check.
    BOOL playStateEvent = ([note containsString:@"PlaybackStateDidChange"] ||
                           [note containsString:@"IsPlayingDidChange"]);
    if (playStateEvent && sMRGetPlaybackState) {
        sMRGetPlaybackState(dispatch_get_main_queue(), ^(unsigned int state) {
            if (state == 1) {
                [[AHCoordinator sharedInstance] noteExternalPlayStart];
            }
            checkPlaybackStateAndNotify();
            triggerAdaptivePolling();
        });
        return;
    }

    checkPlaybackStateAndNotify();
    triggerAdaptivePolling();
}

static void onDarwinPrefsNotification(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    [[AHCoordinator sharedInstance] loadPreferences];
}

%hook SBMediaController

- (void)_nowPlayingAppIsPlayingDidChange {
    %orig;
    if (sMRGetPlaybackState) {
        sMRGetPlaybackState(dispatch_get_main_queue(), ^(unsigned int state) {
            if (state == 1) {
                [[AHCoordinator sharedInstance] noteExternalPlayStart];
            }
            checkPlaybackStateAndNotify();
            triggerAdaptivePolling();
        });
    } else {
        checkPlaybackStateAndNotify();
        triggerAdaptivePolling();
    }
}

- (void)setNowPlayingInfo:(id)arg1 {
    %orig;
    checkPlaybackStateAndNotify();
    triggerAdaptivePolling();
}

%end

%ctor {
    @autoreleasepool {
        NSString *bundleId = [[NSBundle mainBundle] bundleIdentifier];
        NSString *procName = [[NSProcessInfo processInfo] processName];
        
        BOOL isSB = [bundleId.lowercaseString isEqualToString:@"com.apple.springboard"] ||
                    [procName isEqualToString:@"SpringBoard"];
        if (!isSB) {
            return;
        }
        
        NSLog(@"[AudioHandoff] SpringBoard tweak loaded in %@", procName);
        
        void *mrHandle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        if (mrHandle) {
            MRRegisterFunc regFunc = (MRRegisterFunc)dlsym(mrHandle, "MRMediaRemoteRegisterForNowPlayingNotifications");
            sMRGetIsPlaying = (MRIsPlayingFunc)dlsym(mrHandle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
            sMRGetPlaybackState = (MRGetPlaybackStateFunc)dlsym(mrHandle, "MRMediaRemoteGetNowPlayingApplicationPlaybackState");
            
            if (regFunc) {
                regFunc(dispatch_get_main_queue());
            }
            
            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                NULL,
                onDarwinPlaybackNotification,
                CFSTR("com.apple.MediaRemote.nowPlayingApplicationPlaybackStateDidChange"),
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );

            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                NULL,
                onDarwinPlaybackNotification,
                CFSTR("com.apple.MediaRemote.nowPlayingInfoDidChange"),
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );

            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                NULL,
                onDarwinPlaybackNotification,
                CFSTR("com.apple.MediaRemote.nowPlayingApplicationIsPlayingDidChange"),
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );

            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                NULL,
                onDarwinPlaybackNotification,
                CFSTR("com.apple.MediaRemote.nowPlayingApplicationDidChange"),
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );

            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                NULL,
                onDarwinPlaybackNotification,
                CFSTR("com.apple.MediaRemote.nowPlayingApplicationClientStateDidChange"),
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );

            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                NULL,
                onDarwinPlaybackNotification,
                CFSTR("com.apple.springboard.lockstate"),
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );

            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                NULL,
                onDarwinPlaybackNotification,
                CFSTR("com.apple.springboard.hasBlankedScreen"),
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );

            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                NULL,
                onDarwinPlaybackNotification,
                CFSTR("kMRMediaRemoteRouteStatusDidChangeNotification"),
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );

            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                NULL,
                onDarwinPlaybackNotification,
                CFSTR("com.apple.MediaRemote.routeStatusDidChange"),
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );

            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                NULL,
                onDarwinPlaybackNotification,
                CFSTR("kMRMediaRemotePickableRoutesDidChangeNotification"),
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );

            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                NULL,
                onDarwinPlaybackNotification,
                CFSTR("com.apple.MediaRemote.pickableRoutesDidChange"),
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );

            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                NULL,
                onDarwinPlaybackNotification,
                CFSTR("kMRMediaRemoteActiveSystemEndpointDidChangeNotification"),
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );

            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                NULL,
                onDarwinPlaybackNotification,
                CFSTR("com.apple.MediaRemote.activeSystemEndpointDidChange"),
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );
        }

        // Listen for preference changes from Settings
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            NULL,
            onDarwinPrefsNotification,
            CFSTR("com.saihgupr.audiohandoff.prefschanged"),
            NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately
        );

        // Hook coordinator playback check block
        [AHCoordinator sharedInstance].playbackCheckBlock = ^{
            checkPlaybackStateAndNotify();
            triggerAdaptivePolling();
        };

        CFNotificationCenterRef darwinCenter = CFNotificationCenterGetDarwinNotifyCenter();
        for (NSString *commandName in @[@"switch-on", @"switch-off", @"switch-toggle", @"connect"]) {
            NSString *notificationName = [@"com.saihgupr.audiohandoff.remotecommand." stringByAppendingString:commandName];
            CFNotificationCenterAddObserver(darwinCenter, NULL, handleRemoteCommand, (__bridge CFStringRef)notificationName, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        }

        // Delay until SpringBoard is fully initialized
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            sSpringBoardLaunched = YES;

            // Safely observe audio session route changes and secondary audio hints after workspace is up
            NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
            [center addObserverForName:AVAudioSessionSilenceSecondaryAudioHintNotification
                                object:nil
                                 queue:[NSOperationQueue mainQueue]
                            usingBlock:^(NSNotification * _Nonnull note) {
                checkPlaybackStateAndNotify();
                triggerAdaptivePolling();
            }];

            [center addObserverForName:AVAudioSessionRouteChangeNotification
                                object:nil
                                 queue:[NSOperationQueue mainQueue]
                            usingBlock:^(NSNotification * _Nonnull note) {
                AHInvalidateAirPlayCache();
                [[AHCoordinator sharedInstance] handleLocalRouteChanged];
                checkPlaybackStateAndNotify();
                triggerAdaptivePolling();
            }];

            [center addObserverForName:AVAudioSessionInterruptionNotification
                                object:nil
                                 queue:[NSOperationQueue mainQueue]
                            usingBlock:^(NSNotification * _Nonnull note) {
                checkPlaybackStateAndNotify();
                triggerAdaptivePolling();
            }];

            [[AHCoordinator sharedInstance] start];
            checkPlaybackStateAndNotify();
        });
    }
}
