#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import "AHCoordinator.h"

// Private MediaRemote APIs
extern void MRMediaRemoteRegisterForNowPlayingNotifications(dispatch_queue_t queue);
extern void MRMediaRemoteGetNowPlayingApplicationIsPlaying(dispatch_queue_t queue, void (^completion)(Boolean isPlaying));
extern void MRMediaRemoteGetNowPlayingApplicationPlaybackState(dispatch_queue_t queue, void (^completion)(unsigned int state));
extern void MRMediaRemoteGetNowPlayingInfo(dispatch_queue_t queue, void (^completion)(CFDictionaryRef information));
extern void MRMediaRemoteGetNowPlayingClient(dispatch_queue_t queue, void (^completion)(void *clientObj));
extern CFStringRef MRNowPlayingClientGetBundleIdentifier(void *clientObj);

extern CFStringRef kMRMediaRemoteNowPlayingInfoTitle;
extern CFStringRef kMRMediaRemoteNowPlayingInfoPlaybackRate;

static void checkPlaybackStateAndNotify() {
    MRMediaRemoteGetNowPlayingClient(dispatch_get_main_queue(), ^(void *clientObj) {
        NSString *bundleID = @"";
        if (clientObj) {
            CFStringRef bundleIDRef = MRNowPlayingClientGetBundleIdentifier(clientObj);
            if (bundleIDRef) {
                bundleID = (__bridge NSString *)bundleIDRef;
            }
        }

        MRMediaRemoteGetNowPlayingApplicationPlaybackState(dispatch_get_main_queue(), ^(unsigned int rawState) {
            MRMediaRemoteGetNowPlayingApplicationIsPlaying(dispatch_get_main_queue(), ^(Boolean isPlayingNow) {
                MRMediaRemoteGetNowPlayingInfo(dispatch_get_main_queue(), ^(CFDictionaryRef information) {
                    NSDictionary *info = (__bridge NSDictionary *)information;
                    NSNumber *playbackRate = info ? (info[(__bridge NSString *)kMRMediaRemoteNowPlayingInfoPlaybackRate] ?: @(0)) : @(0);

                    BOOL isPlaying = (rawState == 1) || isPlayingNow || ([playbackRate doubleValue] > 0.0);
                    [[AHCoordinator sharedInstance] handlePlaybackStateChanged:isPlaying app:bundleID];
                });
            });
        });
    });
}

static void onDarwinPlaybackNotification(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    checkPlaybackStateAndNotify();
}

static void onDarwinPrefsNotification(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    [[AHCoordinator sharedInstance] loadPreferences];
}

%ctor {
    @autoreleasepool {
        NSLog(@"[AudioHandoff] SpringBoard tweak loaded.");
        
        void *mrHandle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        if (mrHandle) {
            MRMediaRemoteRegisterForNowPlayingNotifications(dispatch_get_main_queue());
            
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

        // Start coordinator and periodic 0.5s fallback verification
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[AHCoordinator sharedInstance] start];
            
            [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer * _Nonnull timer) {
                checkPlaybackStateAndNotify();
            }];
        });
    }
}
