#import <Foundation/Foundation.h>

@protocol AHMeshManagerDelegate <NSObject>
- (void)didReceiveMeshMessage:(NSDictionary *)message fromIP:(NSString *)ip;
@end

@interface AHMeshManager : NSObject

@property (nonatomic, weak) id<AHMeshManagerDelegate> delegate;
@property (nonatomic, readonly) NSString *deviceId;
@property (nonatomic, readonly) NSString *deviceName;

+ (instancetype)sharedInstance;

- (void)startListening;
- (void)stopListening;

- (void)broadcastType:(NSString *)type
       targetHeadphone:(NSString *)headphone
         targetAddress:(NSString *)address
               payload:(NSDictionary *)payload;

@end
