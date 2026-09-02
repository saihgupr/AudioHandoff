#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/message.h>
#import "AHCoordinator.h"

typedef void (*MRRegisterFunc)(dispatch_queue_t);
typedef void (*MRIsPlayingFunc)(dispatch_queue_t, void (^)(Boolean));

static MRIsPlayingFunc sMRGetIsPlaying = NULL;

static void checkPlaybackStateAndNotify() {
    BOOL isPlaying = NO;
    NSString *appName = @"Media";
    
    // Check 1: SBMediaController (authoritative in SpringBoard)
    Class sbMediaClass = objc_getClass("SBMediaController");
    if (sbMediaClass) {
        id mediaCtrl = [sbMediaClass performSelector:@selector(sharedInstance)];
        if (mediaCtrl) {
            if ([mediaCtrl respondsToSelector:@selector(isPlaying)]) {
                isPlaying = ((BOOL (*)(id, SEL))objc_msgSend)(mediaCtrl, @selector(isPlaying));
            }
            if (!isPlaying && [mediaCtrl respondsToSelector:@selector(isNowPlaying)]) {
                isPlaying = ((BOOL (*)(id, SEL))objc_msgSend)(mediaCtrl, @selector(isNowPlaying));
            }
            if ([mediaCtrl respondsToSelector:@selector(nowPlayingApplication)]) {
                id app = [mediaCtrl performSelector:@selector(nowPlayingApplication)];
                if (app && [app respondsToSelector:@selector(displayName)]) {
                    appName = [app performSelector:@selector(displayName)] ?: @"Media";
                }
            }
        }
    }
    
    if (isPlaying) {
        [[AHCoordinator sharedInstance] handlePlaybackStateChanged:YES app:appName];
        return;
    }
    
    // Check 2: MRMediaRemoteGetNowPlayingApplicationIsPlaying
    if (sMRGetIsPlaying) {
        sMRGetIsPlaying(dispatch_get_main_queue(), ^(Boolean isPlayingNow) {
            [[AHCoordinator sharedInstance] handlePlaybackStateChanged:(BOOL)isPlayingNow app:@"Media"];
        });
    } else {
        [[AHCoordinator sharedInstance] handlePlaybackStateChanged:NO app:@"Media"];
    }
}

static void onDarwinPlaybackNotification(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    checkPlaybackStateAndNotify();
}

static void onDarwinPrefsNotification(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    [[AHCoordinator sharedInstance] loadPreferences];
}

%hook SBMediaController

- (void)_nowPlayingAppIsPlayingDidChange {
    %orig;
    checkPlaybackStateAndNotify();
}

- (void)setNowPlayingInfo:(id)arg1 {
    %orig;
    checkPlaybackStateAndNotify();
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

        // Start coordinator
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[AHCoordinator sharedInstance] start];
            checkPlaybackStateAndNotify();
        });

        // Periodic 2.0s safety-net timer (matching macOS companion)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSTimer *pollTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                                                                 repeats:YES
                                                                   block:^(NSTimer * _Nonnull timer) {
                checkPlaybackStateAndNotify();
            }];
            [[NSRunLoop mainRunLoop] addTimer:pollTimer forMode:NSRunLoopCommonModes];
        });
    }
}
