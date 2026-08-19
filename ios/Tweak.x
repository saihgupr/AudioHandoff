#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import "AHCoordinator.h"

// Private MediaRemote APIs
extern void MRMediaRemoteRegisterForNowPlayingNotifications(dispatch_queue_t queue);
extern void MRMediaRemoteGetNowPlayingApplicationPlaybackState(dispatch_queue_t queue, void (^completion)(unsigned int state));
extern void MRMediaRemoteGetNowPlayingInfo(dispatch_queue_t queue, void (^completion)(CFDictionaryRef information));

static void checkPlaybackStateAndNotify() {
    MRMediaRemoteGetNowPlayingApplicationPlaybackState(dispatch_get_main_queue(), ^(unsigned int state) {
        // 1: Playing, 2: Paused, 3: Stopped, 4: Interrupted
        BOOL isPlaying = (state == 1);
        [[AHCoordinator sharedInstance] handlePlaybackStateChanged:isPlaying app:nil];
    });
}

static void onPlaybackNotification(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    checkPlaybackStateAndNotify();
}

%ctor {
    @autoreleasepool {
        NSLog(@"[AudioHandoff] SpringBoard tweak loaded.");
        
        // Dynamically open MediaRemote
        void *mrHandle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        if (mrHandle) {
            MRMediaRemoteRegisterForNowPlayingNotifications(dispatch_get_main_queue());
            
            [[NSNotificationCenter defaultCenter] addObserverForName:@"kMRMediaRemoteNowPlayingApplicationPlaybackStateDidChangeNotification"
                                                              object:nil
                                                               queue:[NSOperationQueue mainQueue]
                                                          usingBlock:^(NSNotification *note) {
                checkPlaybackStateAndNotify();
            }];
            
            [[NSNotificationCenter defaultCenter] addObserverForName:@"kMRMediaRemoteNowPlayingInfoDidChangeNotification"
                                                              object:nil
                                                               queue:[NSOperationQueue mainQueue]
                                                          usingBlock:^(NSNotification *note) {
                checkPlaybackStateAndNotify();
            }];
        }
        
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[AHCoordinator sharedInstance] start];
        });

        // Listen for preference changes from Settings app
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            NULL,
            (CFNotificationCallback)checkPlaybackStateAndNotify,
            CFSTR("com.saihgupr.audiohandoff.prefschanged"),
            NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately
        );
    }
}
