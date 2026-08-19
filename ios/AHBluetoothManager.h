#import <Foundation/Foundation.h>

@interface AHBluetoothDevice : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *address;
@property (nonatomic, assign) BOOL connected;
@end

@interface AHBluetoothManager : NSObject

+ (instancetype)sharedInstance;

- (NSArray<AHBluetoothDevice *> *)pairedDevices;
- (AHBluetoothDevice *)findDeviceNamed:(NSString *)name orAddress:(NSString *)address;
- (BOOL)isConnectedToDeviceNamed:(NSString *)name orAddress:(NSString *)address;
- (AHBluetoothDevice *)anyConnectedDeviceInList:(NSArray<NSString *> *)list;
- (BOOL)connectToDeviceNamed:(NSString *)name orAddress:(NSString *)address;
- (BOOL)disconnectDeviceNamed:(NSString *)name orAddress:(NSString *)address;

@end
