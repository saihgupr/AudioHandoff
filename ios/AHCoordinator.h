#import <Foundation/Foundation.h>
#import "AHMeshManager.h"
#import "AHBluetoothManager.h"

BOOL AHSystemAudioIsAirPlay(void);
BOOL AHSystemAudioIsAirPlayWithDestination(NSString **outDestinationName);
BOOL AHSystemAudioIsAirPlayCachedWithDestination(NSString **outDestinationName);
void AHInvalidateAirPlayCache(void);

@interface AHCoordinator : NSObject <AHMeshManagerDelegate, AHBluetoothManagerDelegate>

@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL showNotifications;
@property (nonatomic, assign) BOOL autoTransferWhenPlaying;
@property (nonatomic, strong) NSArray<NSString *> *managedHeadphones;

+ (instancetype)sharedInstance;

- (void)start;
- (void)loadPreferences;
- (void)handlePlaybackStateChanged:(BOOL)isPlaying app:(NSString *)app isAirPlayRoute:(BOOL)isAirPlayRoute;
- (void)showBanner:(NSString *)text;
- (void)showDebugBanner:(NSString *)text;
- (void)showHUDWithTitle:(NSString *)title subtitle:(NSString *)subtitle icon:(NSString *)icon;
- (BOOL)isLocalPlaybackActive;
- (void)triggerPlaybackCheck;
- (void)performConnectionToTarget:(NSString *)target reason:(NSString *)reason showToast:(BOOL)showToast;

@property (nonatomic, copy) void (^playbackCheckBlock)(void);

@end

