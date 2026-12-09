#import "AHBluetoothManager.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <AVFoundation/AVFoundation.h>

@implementation AHBluetoothDevice
@end

@interface BluetoothManager : NSObject
+ (instancetype)sharedInstance;
- (NSArray *)pairedDevices;
- (NSArray *)connectedDevices;
@end

@interface BluetoothDevice : NSObject
- (NSString *)name;
- (NSString *)address;
- (BOOL)connected;
- (BOOL)audioConnected;
- (unsigned int)connectedServicesCount;
- (void)connect;
- (void)disconnect;
@end

@implementation AHBluetoothManager {
    id _btManager;
    BluetoothDevice *_pendingConnectRawDev;
    AHBluetoothConnectCompletion _pendingConnectCompletion;
    dispatch_source_t _pendingConnectTimer;
    BluetoothDevice *_pendingDisconnectRawDev;
    AHBluetoothDisconnectCompletion _pendingDisconnectCompletion;
    dispatch_source_t _pendingDisconnectTimer;
}

+ (instancetype)sharedInstance {
    static AHBluetoothManager *sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sharedInstance = [[self alloc] init];
    });
    return sharedInstance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [self loadBluetoothManager];
        [self registerNotifications];
    }
    return self;
}

- (void)loadBluetoothManager {
    void *btHandle = dlopen("/System/Library/PrivateFrameworks/BluetoothManager.framework/BluetoothManager", RTLD_NOW);
    if (btHandle) {
        Class BluetoothManagerClass = objc_getClass("BluetoothManager");
        if (BluetoothManagerClass) {
            _btManager = [BluetoothManagerClass sharedInstance];
        }
    }
}

- (void)registerNotifications {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self
           selector:@selector(handleDeviceConnectedNotification:)
               name:@"BluetoothDeviceConnectSuccessNotification"
             object:nil];
    [nc addObserver:self
           selector:@selector(handleDeviceConnectFailedNotification:)
               name:@"BluetoothDeviceConnectFailedNotification"
             object:nil];
    [nc addObserver:self
           selector:@selector(handleDeviceDisconnectedNotification:)
               name:@"BluetoothDeviceDisconnectSuccessNotification"
             object:nil];
}

- (NSString *)normalizedAddress:(NSString *)address {
    if (!address) return @"";
    NSString *s = [[address lowercaseString] stringByReplacingOccurrencesOfString:@"-" withString:@""];
    s = [s stringByReplacingOccurrencesOfString:@":" withString:@""];
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (BOOL)isHexAddress:(NSString *)str {
    NSString *norm = [self normalizedAddress:str];
    if (norm.length != 12) return NO;
    NSCharacterSet *hexSet = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"];
    return [norm rangeOfCharacterFromSet:[hexSet invertedSet]].location == NSNotFound;
}

- (BOOL)isRawLEDevice:(BluetoothDevice *)dev {
    NSString *lower = [[[dev name] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    return [lower hasPrefix:@"le_"] || [lower hasPrefix:@"le-"];
}

- (NSString *)baseNameByStrippingLEPrefix:(NSString *)name {
    NSString *trimmed = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *lower = [trimmed lowercaseString];
    if ([lower hasPrefix:@"le_"] || [lower hasPrefix:@"le-"]) {
        return [[trimmed substringFromIndex:3] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
    return trimmed;
}

- (BOOL)isDevice:(BluetoothDevice *)dev1 matchingDevice:(BluetoothDevice *)dev2 {
    if (!dev1 || !dev2) return NO;
    if (dev1 == dev2) return YES;
    NSString *addr1 = [self normalizedAddress:[dev1 address]];
    NSString *addr2 = [self normalizedAddress:[dev2 address]];
    if (addr1.length > 0 && addr2.length > 0 && [addr1 isEqualToString:addr2]) {
        return YES;
    }
    NSString *name1 = [[[dev1 name] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    NSString *name2 = [[[dev2 name] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    if (name1.length > 0 && name2.length > 0 && [name1 isEqualToString:name2]) {
        return YES;
    }
    return NO;
}

- (AHBluetoothDevice *)deviceFromRaw:(BluetoothDevice *)raw {
    if (!raw) return nil;
    AHBluetoothDevice *dev = [[AHBluetoothDevice alloc] init];
    dev.name = [raw name] ?: @"Unknown Device";
    dev.address = [raw address] ?: @"";
    BOOL conn = NO;
    if ([raw respondsToSelector:@selector(connected)]) {
        conn = [raw connected];
    }
    if (!conn && [raw respondsToSelector:@selector(audioConnected)]) {
        conn = [raw audioConnected];
    }
    if (!conn && [raw respondsToSelector:@selector(connectedServicesCount)]) {
        conn = ([raw connectedServicesCount] > 0);
    }
    dev.connected = conn;
    return dev;
}

- (void)handleDeviceConnectedNotification:(NSNotification *)note {
    BluetoothDevice *rawDev = note.object;
    if (!rawDev || ![rawDev isKindOfClass:objc_getClass("BluetoothDevice")]) return;
    AHBluetoothDevice *dev = [self deviceFromRaw:rawDev];
    NSLog(@"[AudioHandoff:BT] Notification: Device connected: %@ (%@)", dev.name, dev.address);

    if (_pendingConnectCompletion && [self isDevice:rawDev matchingDevice:_pendingConnectRawDev]) {
        AHBluetoothConnectCompletion comp = _pendingConnectCompletion;
        _pendingConnectCompletion = nil;
        _pendingConnectRawDev = nil;
        if (_pendingConnectTimer) {
            dispatch_source_cancel(_pendingConnectTimer);
            _pendingConnectTimer = nil;
        }
        comp(YES, dev);
    }

    if ([self.delegate respondsToSelector:@selector(bluetoothDeviceDidConnect:)]) {
        [self.delegate bluetoothDeviceDidConnect:dev];
    }
}

- (void)handleDeviceConnectFailedNotification:(NSNotification *)note {
    BluetoothDevice *rawDev = note.object;
    if (!rawDev || ![rawDev isKindOfClass:objc_getClass("BluetoothDevice")]) return;
    AHBluetoothDevice *dev = [self deviceFromRaw:rawDev];
    NSLog(@"[AudioHandoff:BT] Notification: Device connect failed: %@ (%@)", dev.name, dev.address);

    if (_pendingConnectCompletion && [self isDevice:rawDev matchingDevice:_pendingConnectRawDev]) {
        AHBluetoothConnectCompletion comp = _pendingConnectCompletion;
        _pendingConnectCompletion = nil;
        _pendingConnectRawDev = nil;
        if (_pendingConnectTimer) {
            dispatch_source_cancel(_pendingConnectTimer);
            _pendingConnectTimer = nil;
        }
        comp(NO, dev);
    }

    if ([self.delegate respondsToSelector:@selector(bluetoothDeviceDidFailToConnect:)]) {
        [self.delegate bluetoothDeviceDidFailToConnect:dev];
    }
}

- (void)handleDeviceDisconnectedNotification:(NSNotification *)note {
    BluetoothDevice *rawDev = note.object;
    if (!rawDev || ![rawDev isKindOfClass:objc_getClass("BluetoothDevice")]) return;
    AHBluetoothDevice *dev = [self deviceFromRaw:rawDev];
    NSLog(@"[AudioHandoff:BT] Notification: Device disconnected: %@ (%@)", dev.name, dev.address);

    if (_pendingDisconnectCompletion && [self isDevice:rawDev matchingDevice:_pendingDisconnectRawDev]) {
        BOOL stillConnected = [_pendingDisconnectRawDev respondsToSelector:@selector(connected)] ? [_pendingDisconnectRawDev connected] : NO;
        if (!stillConnected) {
            AHBluetoothDisconnectCompletion comp = _pendingDisconnectCompletion;
            _pendingDisconnectCompletion = nil;
            _pendingDisconnectRawDev = nil;
            if (_pendingDisconnectTimer) {
                dispatch_source_cancel(_pendingDisconnectTimer);
                _pendingDisconnectTimer = nil;
            }
            comp(YES, dev);
        }
    }

    if ([self.delegate respondsToSelector:@selector(bluetoothDeviceDidDisconnect:)]) {
        [self.delegate bluetoothDeviceDidDisconnect:dev];
    }
}

- (BluetoothDevice *)preferClassicDeviceIfNeeded:(BluetoothDevice *)matched inClassicList:(NSArray<BluetoothDevice *> *)classicDevices {
    if (!matched || ![self isRawLEDevice:matched]) return matched;
    NSString *baseLower = [[self baseNameByStrippingLEPrefix:[matched name] ?: @""] lowercaseString];
    if (baseLower.length == 0) return matched;

    for (BluetoothDevice *classic in classicDevices) {
        NSString *classicName = [[[classic name] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
        if ([classicName isEqualToString:baseLower]) {
            NSLog(@"[AudioHandoff:BT] Filtered out LE device %@ (%@) in favor of Classic %@", [matched name], [matched address], [classic name]);
            return classic;
        }
    }
    return matched;
}

- (BluetoothDevice *)findRawDeviceNamed:(NSString *)name orAddress:(NSString *)address {
    if (!_btManager) [self loadBluetoothManager];
    if (!_btManager) return nil;

    NSString *cleanName = [[name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    NSString *cleanAddr = [self normalizedAddress:address];
    if (cleanAddr.length == 0 && [self isHexAddress:name]) {
        cleanAddr = [self normalizedAddress:name];
    }

    NSMutableArray<BluetoothDevice *> *classicDevices = [NSMutableArray array];
    NSMutableArray<BluetoothDevice *> *leDevices = [NSMutableArray array];
    for (BluetoothDevice *dev in [_btManager pairedDevices]) {
        if ([self isRawLEDevice:dev]) {
            [leDevices addObject:dev];
        } else {
            [classicDevices addObject:dev];
        }
    }

    NSArray<NSArray<BluetoothDevice *> *> *partitions = @[classicDevices, leDevices];
    for (NSArray<BluetoothDevice *> *group in partitions) {
        // 1. Exact normalized MAC address match
        if (cleanAddr.length > 0) {
            for (BluetoothDevice *dev in group) {
                NSString *devAddr = [self normalizedAddress:[dev address]];
                if (devAddr.length > 0 && [devAddr isEqualToString:cleanAddr]) {
                    return [self preferClassicDeviceIfNeeded:dev inClassicList:classicDevices];
                }
            }
        }
        // 2. Exact trimmed lowercase name match
        if (cleanName.length > 0) {
            for (BluetoothDevice *dev in group) {
                NSString *devName = [[[dev name] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
                if (devName.length > 0 && [devName isEqualToString:cleanName]) {
                    return [self preferClassicDeviceIfNeeded:dev inClassicList:classicDevices];
                }
            }
        }
        // 3. Substring name match
        if (cleanName.length > 0) {
            for (BluetoothDevice *dev in group) {
                NSString *devName = [[[dev name] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
                if (devName.length > 0 && ([devName containsString:cleanName] || [cleanName containsString:devName])) {
                    return [self preferClassicDeviceIfNeeded:dev inClassicList:classicDevices];
                }
            }
        }
    }
    return nil;
}

- (AHBluetoothDevice *)findDeviceNamed:(NSString *)name orAddress:(NSString *)address {
    BluetoothDevice *raw = [self findRawDeviceNamed:name orAddress:address];
    return [self deviceFromRaw:raw];
}

- (NSArray<AHBluetoothDevice *> *)pairedDevices {
    if (!_btManager) [self loadBluetoothManager];
    if (!_btManager) return @[];

    NSMutableArray *list = [NSMutableArray array];
    for (BluetoothDevice *rawDev in [_btManager pairedDevices]) {
        [list addObject:[self deviceFromRaw:rawDev]];
    }
    return list;
}

- (BOOL)isConnectedToDeviceNamed:(NSString *)name orAddress:(NSString *)address {
    BluetoothDevice *dev = [self findRawDeviceNamed:name orAddress:address];
    return dev ? [dev connected] : NO;
}

- (AHBluetoothDevice *)anyConnectedDeviceInList:(NSArray<NSString *> *)list {
    if (list.count == 0) return nil;

    // First check: AVAudioSession currentRoute (authoritative when audio is actively playing or routed)
    AVAudioSessionRouteDescription *route = [[AVAudioSession sharedInstance] currentRoute];
    for (AVAudioSessionPortDescription *port in route.outputs) {
        if ([port.portType isEqualToString:AVAudioSessionPortBluetoothA2DP] ||
            [port.portType isEqualToString:AVAudioSessionPortBluetoothHFP] ||
            [port.portType isEqualToString:AVAudioSessionPortBluetoothLE] ||
            [port.portType isEqualToString:AVAudioSessionPortAirPlay] ||
            [port.portType isEqualToString:AVAudioSessionPortHeadphones]) {
            NSString *portName = [[port.portName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
            for (NSString *target in list) {
                NSString *cleanTarget = [[target stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
                if (cleanTarget.length > 0 && ([portName isEqualToString:cleanTarget] || [portName containsString:cleanTarget] || [cleanTarget containsString:portName])) {
                    AHBluetoothDevice *audioDev = [[AHBluetoothDevice alloc] init];
                    audioDev.name = port.portName;
                    audioDev.address = @"";
                    audioDev.connected = YES;
                    return audioDev;
                }
            }
        }
    }

    // Second check: BluetoothManager paired/connected devices
    NSArray<AHBluetoothDevice *> *paired = [self pairedDevices];
    for (AHBluetoothDevice *dev in paired) {
        if (!dev.connected) continue;
        NSString *devName = [[dev.name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
        NSString *devAddr = [self normalizedAddress:dev.address];
        
        for (NSString *target in list) {
            NSString *cleanTarget = [[target stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
            NSString *cleanTargetNoPunct = [self normalizedAddress:cleanTarget];
            
            if ((cleanTargetNoPunct.length > 0 && devAddr.length > 0 && [devAddr isEqualToString:cleanTargetNoPunct]) ||
                (cleanTarget.length > 0 && ([devName isEqualToString:cleanTarget] || [devName containsString:cleanTarget] || [cleanTarget containsString:devName]))) {
                return dev;
            }
        }
    }
    return nil;
}

- (AHBluetoothDevice *)activeAudioRouteDeviceInList:(NSArray<NSString *> *)list {
    if (list.count == 0) return nil;

    AVAudioSessionRouteDescription *route = [[AVAudioSession sharedInstance] currentRoute];
    for (AVAudioSessionPortDescription *port in route.outputs) {
        if (![port.portType isEqualToString:AVAudioSessionPortBluetoothA2DP] &&
            ![port.portType isEqualToString:AVAudioSessionPortBluetoothHFP] &&
            ![port.portType isEqualToString:AVAudioSessionPortBluetoothLE]) {
            continue;
        }
        NSString *portName = [[port.portName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
        for (NSString *target in list) {
            // AVAudioSession reports a port name, not a MAC address. A headset
            // configured by address alone still has to match here, otherwise a
            // routed device would look link-only and get dropped.
            NSString *candidate = target;
            if ([self isHexAddress:target]) {
                BluetoothDevice *raw = [self findRawDeviceNamed:@"" orAddress:target];
                if (raw.name.length > 0) candidate = raw.name;
            }
            NSString *cleanTarget = [[candidate stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
            if (cleanTarget.length > 0 &&
                ([portName isEqualToString:cleanTarget] || [portName containsString:cleanTarget] || [cleanTarget containsString:portName])) {
                AHBluetoothDevice *dev = [[AHBluetoothDevice alloc] init];
                dev.name = port.portName;
                dev.address = @"";
                dev.connected = YES;
                return dev;
            }
        }
    }
    return nil;
}

- (void)connectToDeviceNamed:(NSString *)name orAddress:(NSString *)address completion:(AHBluetoothConnectCompletion)completion {
    BluetoothDevice *dev = [self findRawDeviceNamed:name orAddress:address];
    if (!dev) {
        NSLog(@"[AudioHandoff:BT] Device not found: name='%@' addr='%@'", name, address);
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(NO, nil); });
        }
        return;
    }

    AHBluetoothDevice *ahDev = [self deviceFromRaw:dev];
    if ([dev connected]) {
        NSLog(@"[AudioHandoff:BT] Already connected to %@", [dev name]);
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(YES, ahDev); });
        }
        return;
    }

    NSLog(@"[AudioHandoff:BT] Initiating connection to %@ (%@)...", [dev name], [dev address]);

    if (_pendingConnectTimer) {
        dispatch_source_cancel(_pendingConnectTimer);
        _pendingConnectTimer = nil;
    }
    if (_pendingConnectCompletion) {
        AHBluetoothConnectCompletion oldComp = _pendingConnectCompletion;
        _pendingConnectCompletion = nil;
        _pendingConnectRawDev = nil;
        oldComp(NO, nil);
    }

    _pendingConnectRawDev = dev;
    _pendingConnectCompletion = [completion copy];

    if ([NSThread isMainThread]) {
        [dev connect];
    } else {
        dispatch_sync(dispatch_get_main_queue(), ^{ [dev connect]; });
    }

    __weak typeof(self) weakSelf = self;
    __block int pollCount = 0;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), (uint64_t)(0.15 * NSEC_PER_SEC), (uint64_t)(0.03 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        pollCount++;
        
        if ([dev connected]) {
            NSLog(@"[AudioHandoff:BT] Poll detected connection established for %@", [dev name]);
            if (self->_pendingConnectTimer) {
                dispatch_source_cancel(self->_pendingConnectTimer);
                self->_pendingConnectTimer = nil;
            }
            if (self->_pendingConnectCompletion) {
                AHBluetoothConnectCompletion comp = self->_pendingConnectCompletion;
                self->_pendingConnectCompletion = nil;
                self->_pendingConnectRawDev = nil;
                comp(YES, [self deviceFromRaw:dev]);
            }
        } else if (pollCount >= 54) { // ~8.1 seconds timeout
            NSLog(@"[AudioHandoff:BT] Connect attempt timed out for %@", [dev name]);
            if (self->_pendingConnectTimer) {
                dispatch_source_cancel(self->_pendingConnectTimer);
                self->_pendingConnectTimer = nil;
            }
            if (self->_pendingConnectCompletion) {
                AHBluetoothConnectCompletion comp = self->_pendingConnectCompletion;
                self->_pendingConnectCompletion = nil;
                self->_pendingConnectRawDev = nil;
                comp(NO, [self deviceFromRaw:dev]);
            }
        }
    });
    _pendingConnectTimer = timer;
    dispatch_resume(timer);
}

- (BOOL)connectToDeviceNamed:(NSString *)name orAddress:(NSString *)address {
    BluetoothDevice *dev = [self findRawDeviceNamed:name orAddress:address];
    if (!dev) return NO;
    if ([dev connected]) return YES;
    if ([NSThread isMainThread]) {
        [dev connect];
    } else {
        dispatch_sync(dispatch_get_main_queue(), ^{ [dev connect]; });
    }
    return YES;
}

- (void)disconnectDeviceNamed:(NSString *)name orAddress:(NSString *)address completion:(AHBluetoothDisconnectCompletion)completion {
    BluetoothDevice *dev = [self findRawDeviceNamed:name orAddress:address];
    if (!dev) {
        NSLog(@"[AudioHandoff:BT] Disconnect: device not found — name='%@' addr='%@'", name, address);
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(NO, nil); });
        return;
    }
    if (![dev connected]) {
        NSLog(@"[AudioHandoff:BT] Disconnect: %@ already disconnected", [dev name]);
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(YES, [self deviceFromRaw:dev]); });
        return;
    }
    NSLog(@"[AudioHandoff:BT] Disconnecting from %@ (%@)...", [dev name], [dev address]);

    if (_pendingDisconnectTimer) {
        dispatch_source_cancel(_pendingDisconnectTimer);
        _pendingDisconnectTimer = nil;
    }
    if (_pendingDisconnectCompletion) {
        AHBluetoothDisconnectCompletion oldComp = _pendingDisconnectCompletion;
        _pendingDisconnectCompletion = nil;
        _pendingDisconnectRawDev = nil;
        oldComp(NO, nil);
    }

    _pendingDisconnectRawDev = dev;
    _pendingDisconnectCompletion = [completion copy];

    if ([NSThread isMainThread]) {
        [dev disconnect];
    } else {
        dispatch_sync(dispatch_get_main_queue(), ^{ [dev disconnect]; });
    }

    __weak typeof(self) weakSelf = self;
    __block int pollCount = 0;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), (uint64_t)(0.08 * NSEC_PER_SEC), (uint64_t)(0.02 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        pollCount++;

        BOOL stillConnected = [dev connected];
        if (!stillConnected) {
            NSLog(@"[AudioHandoff:BT] Disconnect verified for %@ after %.2fs", [dev name], pollCount * 0.08);
            if (self->_pendingDisconnectTimer) {
                dispatch_source_cancel(self->_pendingDisconnectTimer);
                self->_pendingDisconnectTimer = nil;
            }
            if (self->_pendingDisconnectCompletion) {
                AHBluetoothDisconnectCompletion comp = self->_pendingDisconnectCompletion;
                self->_pendingDisconnectCompletion = nil;
                self->_pendingDisconnectRawDev = nil;
                comp(YES, [self deviceFromRaw:dev]);
            }
        } else if (pollCount >= 32) { // ~2.56 seconds timeout
            NSUInteger svcCount = [dev respondsToSelector:@selector(connectedServicesCount)] ? [dev connectedServicesCount] : 0;
            NSLog(@"[AudioHandoff:BT] Disconnect timed out for %@ (connected=%d services=%lu)", [dev name], stillConnected, (unsigned long)svcCount);
            if (self->_pendingDisconnectTimer) {
                dispatch_source_cancel(self->_pendingDisconnectTimer);
                self->_pendingDisconnectTimer = nil;
            }
            if (self->_pendingDisconnectCompletion) {
                AHBluetoothDisconnectCompletion comp = self->_pendingDisconnectCompletion;
                self->_pendingDisconnectCompletion = nil;
                self->_pendingDisconnectRawDev = nil;
                comp(NO, [self deviceFromRaw:dev]);
            }
        }
    });
    _pendingDisconnectTimer = timer;
    dispatch_resume(timer);
}

- (NSString *)diagnosticSummaryForDeviceNamed:(NSString *)name orAddress:(NSString *)address {
    BluetoothDevice *raw = [self findRawDeviceNamed:name orAddress:address];
    BOOL btConn = raw && [raw respondsToSelector:@selector(connected)] ? [raw connected] : NO;
    NSUInteger svcCount = (raw && [raw respondsToSelector:@selector(connectedServicesCount)]) ? [raw connectedServicesCount] : 0;
    unsigned int svcMask = 0;
    BOOL hasMask = NO;
    SEL svcSel = NSSelectorFromString(@"connectedServices");
    if (raw && [raw respondsToSelector:svcSel]) {
        svcMask = ((unsigned int (*)(id, SEL))objc_msgSend)(raw, svcSel);
        hasMask = YES;
    }

    NSMutableArray<NSString *> *ports = [NSMutableArray array];
    AVAudioSessionRouteDescription *route = [[AVAudioSession sharedInstance] currentRoute];
    for (AVAudioSessionPortDescription *port in route.outputs) {
        [ports addObject:[NSString stringWithFormat:@"%@(%@)", port.portName ?: @"?", port.portType ?: @"?"]];
    }
    NSString *portList = ports.count > 0 ? [ports componentsJoinedByString:@", "] : @"none";
    if (hasMask) {
        return [NSString stringWithFormat:@"bt=%@ addr=%@ connected=%d servicesCount=%lu servicesMask=0x%x audioOutputs=[%@]",
                raw.name ?: name ?: @"?", raw.address ?: address ?: @"?", btConn, (unsigned long)svcCount, svcMask, portList];
    }
    return [NSString stringWithFormat:@"bt=%@ addr=%@ connected=%d servicesCount=%lu audioOutputs=[%@]",
            raw.name ?: name ?: @"?", raw.address ?: address ?: @"?", btConn, (unsigned long)svcCount, portList];
}

- (BOOL)disconnectDeviceNamed:(NSString *)name orAddress:(NSString *)address {
    BluetoothDevice *dev = [self findRawDeviceNamed:name orAddress:address];
    if (!dev) return NO;
    if (![dev connected]) return YES;
    if ([NSThread isMainThread]) {
        [dev disconnect];
    } else {
        dispatch_sync(dispatch_get_main_queue(), ^{ [dev disconnect]; });
    }
    [NSThread sleepForTimeInterval:0.3];
    return ![dev connected];
}

@end

