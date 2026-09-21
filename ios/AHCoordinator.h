#import <Foundation/Foundation.h>
#import "AHMeshManager.h"
#import "AHBluetoothManager.h"

@interface AHCoordinator : NSObject <AHMeshManagerDelegate, AHBluetoothManagerDelegate>

@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL showNotifications;
@property (nonatomic, assign) BOOL autoTransferWhenPlaying;
@property (nonatomic, assign) BOOL backgroundPollingEnabled;
@property (nonatomic, strong) NSArray<NSString *> *managedHeadphones;

+ (instancetype)sharedInstance;

- (void)start;
- (void)loadPreferences;
- (void)handlePlaybackStateChanged:(BOOL)isPlaying app:(NSString *)app;
- (void)showBanner:(NSString *)text;
- (void)showDebugBanner:(NSString *)text;
- (void)showHUDWithTitle:(NSString *)title subtitle:(NSString *)subtitle icon:(NSString *)icon;
- (BOOL)isLocalPlaybackActive;
- (void)triggerPlaybackCheck;

@property (nonatomic, copy) void (^playbackCheckBlock)(void);

@end

