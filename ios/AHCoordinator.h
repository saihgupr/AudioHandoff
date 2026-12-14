#import <Foundation/Foundation.h>
#import "AHMeshManager.h"
#import "AHBluetoothManager.h"

@interface AHCoordinator : NSObject <AHMeshManagerDelegate, AHBluetoothManagerDelegate>

@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL showNotifications;
@property (nonatomic, assign) BOOL autoTransferWhenPlaying;
@property (nonatomic, strong) NSArray<NSString *> *managedHeadphones;

+ (instancetype)sharedInstance;

- (void)start;
- (void)loadPreferences;
- (void)handlePlaybackStateChanged:(BOOL)isPlaying app:(NSString *)app isAirPlayRoute:(BOOL)isAirPlayRoute;
// A real play command can arrive while the cached state still says playing
// (common right after a respring). Re-arm fresh-start detection so it is not
// swallowed as a steady-state poll.
- (void)noteExternalPlayStart;
- (void)showBanner:(NSString *)text;
- (void)showDebugBanner:(NSString *)text;
- (void)showHUDWithTitle:(NSString *)title subtitle:(NSString *)subtitle icon:(NSString *)icon;
- (BOOL)isLocalPlaybackActive;
- (void)triggerPlaybackCheck;
- (void)performConnectionToTarget:(NSString *)target reason:(NSString *)reason showToast:(BOOL)showToast;
- (void)requestManualTakeoverForTarget:(NSString *)target reason:(NSString *)reason;
// Send the managed headphones to another mesh device by (spoken) name, mirroring the Mac menu.
- (void)summonDeviceNamed:(NSString *)name;
// Release the managed headphones from this iPhone, mirroring the Mac menu's release.
- (void)disconnectHeadphones;
- (void)handleLocalRouteChanged;

@property (nonatomic, copy) void (^playbackCheckBlock)(void);

@end

