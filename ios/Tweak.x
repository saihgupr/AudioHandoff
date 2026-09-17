#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/message.h>
#import "AHCoordinator.h"

typedef void (*MRRegisterFunc)(dispatch_queue_t);
typedef void (*MRIsPlayingFunc)(dispatch_queue_t, void (^)(Boolean));

#import <AVFoundation/AVFoundation.h>

static MRIsPlayingFunc sMRGetIsPlaying = NULL;

static void checkPlaybackStateAndNotify() {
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
            if (!isPlaying && [mediaCtrl respondsToSelector:@selector(isNowPlaying)]) {
                isPlaying = ((BOOL (*)(id, SEL))objc_msgSend)(mediaCtrl, @selector(isNowPlaying));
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
    
    // Check 2: AVAudioSession isOtherAudioPlaying (detects third-party audio apps e.g. Podcasts, YouTube)
    if (!isPlaying) {
        AVAudioSession *session = [AVAudioSession sharedInstance];
        if (session.isOtherAudioPlaying) {
            isPlaying = YES;
        }
    }
    
    if (isPlaying) {
        [[AHCoordinator sharedInstance] handlePlaybackStateChanged:YES app:appName ?: @"Media"];
        return;
    }
    
    // Check 3: MRMediaRemoteGetNowPlayingApplicationIsPlaying
    if (sMRGetIsPlaying) {
        sMRGetIsPlaying(dispatch_get_main_queue(), ^(Boolean isPlayingNow) {
            BOOL active = (BOOL)isPlayingNow || [AVAudioSession sharedInstance].isOtherAudioPlaying;
            [[AHCoordinator sharedInstance] handlePlaybackStateChanged:active app:appName ?: @"Media"];
        });
    } else {
        [[AHCoordinator sharedInstance] handlePlaybackStateChanged:NO app:appName ?: @"Media"];
    }
}

static NSTimer *sPollTimer = nil;

static void updatePollTimerState() {
    BOOL shouldPoll = [AHCoordinator sharedInstance].backgroundPollingEnabled;
    if (shouldPoll) {
        if (!sPollTimer) {
            sPollTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                                                         repeats:YES
                                                           block:^(NSTimer * _Nonnull timer) {
                checkPlaybackStateAndNotify();
            }];
            [[NSRunLoop mainRunLoop] addTimer:sPollTimer forMode:NSRunLoopCommonModes];
            NSLog(@"[AudioHandoff] Background safety-net polling timer active (every 2.0s)");
        }
    } else {
        if (sPollTimer) {
            [sPollTimer invalidate];
            sPollTimer = nil;
            NSLog(@"[AudioHandoff] Background safety-net polling timer stopped (battery save mode)");
        }
    }
}

static void onDarwinPlaybackNotification(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    checkPlaybackStateAndNotify();
}

static void onDarwinPrefsNotification(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    [[AHCoordinator sharedInstance] loadPreferences];
    updatePollTimerState();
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
            updatePollTimerState();
        });
    }
}
