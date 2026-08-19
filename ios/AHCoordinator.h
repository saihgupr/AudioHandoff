#import <Foundation/Foundation.h>
#import "AHMeshManager.h"
#import "AHBluetoothManager.h"

@interface AHCoordinator : NSObject <AHMeshManagerDelegate>

@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, strong) NSArray<NSString *> *managedHeadphones;

+ (instancetype)sharedInstance;

- (void)start;
- (void)loadPreferences;
- (void)handlePlaybackStateChanged:(BOOL)isPlaying app:(NSString *)app;

@end
