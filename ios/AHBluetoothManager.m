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
    NSString *cleanAddr = [[address stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    cleanAddr = [cleanAddr stringByReplacingOccurrencesOfString:@"-" withString:@":"];

    for (BluetoothDevice *dev in [_btManager pairedDevices]) {
        NSString *devAddr = [[[dev address] lowercaseString] stringByReplacingOccurrencesOfString:@"-" withString:@":"];
        NSString *devName = [[dev name] lowercaseString];

        if (cleanAddr.length > 0 && [devAddr isEqualToString:cleanAddr]) {
            return dev;
        }
        if (cleanName.length > 0 && ([devName isEqualToString:cleanName] || [devName containsString:cleanName])) {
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
        [list addObject:dev];
    }
    return list;
}

- (BOOL)isConnectedToDeviceNamed:(NSString *)name orAddress:(NSString *)address {
    BluetoothDevice *dev = [self findRawDeviceNamed:name orAddress:address];
    return dev ? [dev connected] : NO;
}

- (AHBluetoothDevice *)anyConnectedDeviceInList:(NSArray<NSString *> *)list {
    for (AHBluetoothDevice *dev in [self pairedDevices]) {
        if (dev.connected) {
            for (NSString *target in list) {
                NSString *cleanTarget = [[target stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
                NSString *devName = [dev.name lowercaseString];
                NSString *devAddr = [[dev.address lowercaseString] stringByReplacingOccurrencesOfString:@"-" withString:@":"];
                if ([devAddr isEqualToString:cleanTarget] || [devName isEqualToString:cleanTarget] || [devName containsString:cleanTarget]) {
                    return dev;
                }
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
    [dev connect];
    return YES;
}

- (BOOL)disconnectDeviceNamed:(NSString *)name orAddress:(NSString *)address {
    BluetoothDevice *dev = [self findRawDeviceNamed:name orAddress:address];
    if (!dev) return NO;
    if (![dev connected]) return YES;
    NSLog(@"[AudioHandoff:BT] Disconnecting from %@...", [dev name]);
    [dev disconnect];
    return YES;
}

@end
