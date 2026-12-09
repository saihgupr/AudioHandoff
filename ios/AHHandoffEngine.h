#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, AHOwnerReason) {
    AHOwnerReasonManualSummon = 0,
    AHOwnerReasonSinglePlayer,
    AHOwnerReasonAutoTransfer,
    AHOwnerReasonHolderDefending,
    AHOwnerReasonKeepIdleHolder,
    AHOwnerReasonNone
};

@interface AHNodeState : NSObject
@property (nonatomic, copy) NSString *deviceId;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) BOOL holding;
@property (nonatomic, assign) BOOL btLinked;
@property (nonatomic, assign) BOOL playing;
@property (nonatomic, assign) int64_t intentClock;
@property (nonatomic, assign) BOOL manualSummon;
@property (nonatomic, assign) BOOL autoTransfer;

- (instancetype)initWithId:(NSString *)deviceId
                      name:(NSString *)name
                   holding:(BOOL)holding
                  btLinked:(BOOL)btLinked
                   playing:(BOOL)playing
               intentClock:(int64_t)intentClock
              manualSummon:(BOOL)manualSummon
              autoTransfer:(BOOL)autoTransfer;
@end

@interface AHOwnerDecision : NSObject
@property (nonatomic, copy, nullable) NSString *ownerId;
@property (nonatomic, assign) AHOwnerReason reason;

+ (NSString *)reasonString:(AHOwnerReason)reason;
@end

@interface AHHandoffEngine : NSObject
+ (AHOwnerDecision *)resolveDesiredOwnerForNodes:(NSArray<AHNodeState *> *)nodes;
@end

NS_ASSUME_NONNULL_END
