#import "AHBluetoothManager.h"
#import <objc/runtime.h>
#import <dlfcn.h>

@implementation AHBluetoothDevice
@end

@interface BluetoothManager : NSObject
+ (instancetype)sharedInstance;
- (NSArray *)pairedDevices;
@end

@interface BluetoothDevice : NSObject
- (NSString *)name;
- (NSString *)address;
- (BOOL)connected;
- (void)connect;
- (void)disconnect;
@end

@implementation AHBluetoothManager {
    id _btManager;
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

- (BluetoothDevice *)findRawDeviceNamed:(NSString *)name orAddress:(NSString *)address {
    if (!_btManager) [self loadBluetoothManager];
    if (!_btManager) return nil;

    NSString *cleanName = [[name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    NSString *cleanAddr = [[[[address lowercaseString] stringByReplacingOccurrencesOfString:@"-" withString:@""] stringByReplacingOccurrencesOfString:@":" withString:@""] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    for (BluetoothDevice *dev in [_btManager pairedDevices]) {
        NSString *devName = [[[dev name] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
        NSString *devAddr = [[[[[dev address] lowercaseString] stringByReplacingOccurrencesOfString:@"-" withString:@""] stringByReplacingOccurrencesOfString:@":" withString:@""] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

        if (cleanAddr.length > 0 && devAddr.length > 0 && [devAddr isEqualToString:cleanAddr]) {
            return dev;
        }
        if (cleanName.length > 0 && ([devName isEqualToString:cleanName] || [devName containsString:cleanName] || [cleanName containsString:devName])) {
            return dev;
        }
    }
    return nil;
}

- (NSArray<AHBluetoothDevice *> *)pairedDevices {
    if (!_btManager) [self loadBluetoothManager];
    if (!_btManager) return @[];

    NSMutableArray *list = [NSMutableArray array];
    for (BluetoothDevice *rawDev in [_btManager pairedDevices]) {
        AHBluetoothDevice *dev = [[AHBluetoothDevice alloc] init];
        dev.name = [rawDev name] ?: @"Unknown Device";
        dev.address = [rawDev address] ?: @"";
        dev.connected = [rawDev connected];
        NSLog(@"[AudioHandoff:BT] Paired device: '%@' (%@) connected=%d", dev.name, dev.address, dev.connected);
        [list addObject:dev];
    }
    return list;
}

- (BOOL)isConnectedToDeviceNamed:(NSString *)name orAddress:(NSString *)address {
    BluetoothDevice *dev = [self findRawDeviceNamed:name orAddress:address];
    return dev ? [dev connected] : NO;
}

- (AHBluetoothDevice *)anyConnectedDeviceInList:(NSArray<NSString *> *)list {
    NSArray<AHBluetoothDevice *> *paired = [self pairedDevices];
    
    // Pass 1: find a device in list that is actively connected
    for (AHBluetoothDevice *dev in paired) {
        if (!dev.connected) continue;
        NSString *devName = [[dev.name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
        NSString *devAddr = [[[[[dev.address lowercaseString] stringByReplacingOccurrencesOfString:@"-" withString:@""] stringByReplacingOccurrencesOfString:@":" withString:@""] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
        
        for (NSString *target in list) {
            NSString *cleanTarget = [[target stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
            NSString *cleanTargetNoPunct = [[[[cleanTarget stringByReplacingOccurrencesOfString:@"-" withString:@""] stringByReplacingOccurrencesOfString:@":" withString:@""] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
            
            if ((cleanTargetNoPunct.length > 0 && devAddr.length > 0 && [devAddr isEqualToString:cleanTargetNoPunct]) ||
                (cleanTarget.length > 0 && ([devName isEqualToString:cleanTarget] || [devName containsString:cleanTarget] || [cleanTarget containsString:devName]))) {
                return dev;
            }
        }
    }
    
    // Pass 2: if no actively connected device found, match by target priority in list order
    for (NSString *target in list) {
        NSString *cleanTarget = [[target stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
        NSString *cleanTargetNoPunct = [[[[cleanTarget stringByReplacingOccurrencesOfString:@"-" withString:@""] stringByReplacingOccurrencesOfString:@":" withString:@""] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
        if (cleanTarget.length == 0) continue;
        
        for (AHBluetoothDevice *dev in paired) {
            NSString *devName = [[dev.name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
            NSString *devAddr = [[[[[dev.address lowercaseString] stringByReplacingOccurrencesOfString:@"-" withString:@""] stringByReplacingOccurrencesOfString:@":" withString:@""] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
            
            if ((cleanTargetNoPunct.length > 0 && devAddr.length > 0 && [devAddr isEqualToString:cleanTargetNoPunct]) ||
                (cleanTarget.length > 0 && ([devName isEqualToString:cleanTarget] || [devName containsString:cleanTarget] || [cleanTarget containsString:devName]))) {
                return dev;
            }
        }
    }
    return nil;
}

- (BOOL)connectToDeviceNamed:(NSString *)name orAddress:(NSString *)address {
    BluetoothDevice *dev = [self findRawDeviceNamed:name orAddress:address];
    if (!dev) {
        NSLog(@"[AudioHandoff:BT] Device not found: name='%@' addr='%@'", name, address);
        return NO;
    }
    if ([dev connected]) {
        NSLog(@"[AudioHandoff:BT] Already connected to %@", [dev name]);
        return YES;
    }
    NSLog(@"[AudioHandoff:BT] Connecting to %@ (%@)...", [dev name], [dev address]);
    // BluetoothManager private framework requires main thread
    if ([NSThread isMainThread]) {
        [dev connect];
    } else {
        dispatch_sync(dispatch_get_main_queue(), ^{ [dev connect]; });
    }
    return YES;
}

- (BOOL)disconnectDeviceNamed:(NSString *)name orAddress:(NSString *)address {
    BluetoothDevice *dev = [self findRawDeviceNamed:name orAddress:address];
    if (!dev) {
        NSLog(@"[AudioHandoff:BT] Disconnect: device not found — name='%@' addr='%@'", name, address);
        return NO;
    }
    if (![dev connected]) {
        NSLog(@"[AudioHandoff:BT] Disconnect: %@ already disconnected", [dev name]);
        return YES; // already disconnected = success
    }
    NSLog(@"[AudioHandoff:BT] Disconnecting from %@ (%@)...", [dev name], [dev address]);
    // BluetoothManager private framework requires main thread — calling off-thread silently does nothing
    if ([NSThread isMainThread]) {
        [dev disconnect];
    } else {
        dispatch_sync(dispatch_get_main_queue(), ^{ [dev disconnect]; });
    }
    // Give the framework a moment to process the disconnect
    [NSThread sleepForTimeInterval:0.3];
    BOOL success = ![dev connected];
    NSLog(@"[AudioHandoff:BT] Disconnect result for %@: %@ (connected=%@)",
          [dev name], success ? @"SUCCESS" : @"FAILED", [dev connected] ? @"YES" : @"NO");
    return success;
}

@end
