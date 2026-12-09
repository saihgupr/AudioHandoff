#import "AHHandoffEngine.h"

@implementation AHNodeState

- (instancetype)initWithId:(NSString *)deviceId
                      name:(NSString *)name
                   holding:(BOOL)holding
                  btLinked:(BOOL)btLinked
                   playing:(BOOL)playing
               intentClock:(int64_t)intentClock
              manualSummon:(BOOL)manualSummon
              autoTransfer:(BOOL)autoTransfer {
    self = [super init];
    if (self) {
        _deviceId = [deviceId copy] ?: @"";
        _name = [name copy] ?: @"";
        _holding = holding;
        _btLinked = btLinked;
        _playing = playing;
        _intentClock = intentClock;
        _manualSummon = manualSummon;
        _autoTransfer = autoTransfer;
    }
    return self;
}

- (BOOL)isEqualToNodeState:(AHNodeState *)other {
    if (!other) return NO;
    return [self.deviceId isEqualToString:other.deviceId] &&
           self.holding == other.holding &&
           self.btLinked == other.btLinked &&
           self.playing == other.playing &&
           self.intentClock == other.intentClock &&
           self.manualSummon == other.manualSummon &&
           self.autoTransfer == other.autoTransfer;
}

@end

@implementation AHOwnerDecision

+ (NSString *)reasonString:(AHOwnerReason)reason {
    switch (reason) {
        case AHOwnerReasonManualSummon: return @"manual_summon";
        case AHOwnerReasonSinglePlayer: return @"single_player";
        case AHOwnerReasonAutoTransfer: return @"auto_transfer";
        case AHOwnerReasonHolderDefending: return @"holder_defending";
        case AHOwnerReasonKeepIdleHolder: return @"keep_idle_holder";
        case AHOwnerReasonNone: return @"none";
    }
}

@end

@implementation AHHandoffEngine

+ (BOOL)isNode:(AHNodeState *)a higherThan:(AHNodeState *)b {
    if (a.intentClock != b.intentClock) {
        return a.intentClock > b.intentClock;
    }
    return [a.deviceId compare:b.deviceId] == NSOrderedDescending;
}

+ (nullable AHNodeState *)bestInNodes:(NSArray<AHNodeState *> *)nodes {
    AHNodeState *best = nil;
    for (AHNodeState *node in nodes) {
        if (!best || [self isNode:node higherThan:best]) {
            best = node;
        }
    }
    return best;
}

+ (AHOwnerDecision *)decisionWithOwnerId:(nullable NSString *)ownerId reason:(AHOwnerReason)reason {
    AHOwnerDecision *d = [[AHOwnerDecision alloc] init];
    d.ownerId = ownerId;
    d.reason = reason;
    return d;
}

+ (AHOwnerDecision *)resolveDesiredOwnerForNodes:(NSArray<AHNodeState *> *)nodes {
    NSMutableArray<AHNodeState *> *holders = [NSMutableArray array];
    NSMutableArray<AHNodeState *> *manualNodes = [NSMutableArray array];
    NSMutableArray<AHNodeState *> *playingNodes = [NSMutableArray array];

    for (AHNodeState *node in nodes) {
        if (node.holding) [holders addObject:node];
        if (node.manualSummon) [manualNodes addObject:node];
        if (node.playing) [playingNodes addObject:node];
    }

    AHNodeState *currentHolder = [self bestInNodes:holders];
    AHNodeState *bestManual = [self bestInNodes:manualNodes];

    if (bestManual) {
        BOOL supersededByNewPlay = NO;
        for (AHNodeState *node in playingNodes) {
            if (node.intentClock > bestManual.intentClock) {
                supersededByNewPlay = YES;
                break;
            }
        }
        if (!supersededByNewPlay) {
            return [self decisionWithOwnerId:bestManual.deviceId reason:AHOwnerReasonManualSummon];
        }
    }

    if (playingNodes.count == 0) {
        if (currentHolder) {
            return [self decisionWithOwnerId:currentHolder.deviceId reason:AHOwnerReasonKeepIdleHolder];
        }
        return [self decisionWithOwnerId:nil reason:AHOwnerReasonNone];
    }

    if (currentHolder && currentHolder.playing) {
        if (!currentHolder.autoTransfer) {
            return [self decisionWithOwnerId:currentHolder.deviceId reason:AHOwnerReasonHolderDefending];
        }
        AHNodeState *winner = [self bestInNodes:playingNodes];
        AHOwnerReason reason = [winner.deviceId isEqualToString:currentHolder.deviceId]
            ? AHOwnerReasonHolderDefending
            : AHOwnerReasonAutoTransfer;
        return [self decisionWithOwnerId:winner.deviceId reason:reason];
    }

    if (currentHolder) {
        NSMutableArray<AHNodeState *> *eligible = [NSMutableArray array];
        for (AHNodeState *node in playingNodes) {
            if (node.intentClock >= currentHolder.intentClock) {
                [eligible addObject:node];
            }
        }
        AHNodeState *winner = [self bestInNodes:eligible];
        if (winner) {
            return [self decisionWithOwnerId:winner.deviceId reason:AHOwnerReasonSinglePlayer];
        }
        return [self decisionWithOwnerId:currentHolder.deviceId reason:AHOwnerReasonKeepIdleHolder];
    }

    AHNodeState *winner = [self bestInNodes:playingNodes];
    return [self decisionWithOwnerId:winner.deviceId reason:AHOwnerReasonSinglePlayer];
}

@end
