#import <Foundation/Foundation.h>

@interface AHBluetoothDevice : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *address;
@property (nonatomic, assign) BOOL connected;
@end

typedef void (^AHBluetoothConnectCompletion)(BOOL success, AHBluetoothDevice *device);
typedef void (^AHBluetoothDisconnectCompletion)(BOOL success, AHBluetoothDevice *device);

@protocol AHBluetoothManagerDelegate <NSObject>
@optional
- (void)bluetoothDeviceDidConnect:(AHBluetoothDevice *)device;
- (void)bluetoothDeviceDidDisconnect:(AHBluetoothDevice *)device;
- (void)bluetoothDeviceDidFailToConnect:(AHBluetoothDevice *)device;
@end

@interface AHBluetoothManager : NSObject

@property (nonatomic, weak) id<AHBluetoothManagerDelegate> delegate;

+ (instancetype)sharedInstance;

- (NSArray<AHBluetoothDevice *> *)pairedDevices;
- (AHBluetoothDevice *)findDeviceNamed:(NSString *)name orAddress:(NSString *)address;
- (BOOL)isConnectedToDeviceNamed:(NSString *)name orAddress:(NSString *)address;
- (AHBluetoothDevice *)anyConnectedDeviceInList:(NSArray<NSString *> *)list;
- (void)connectToDeviceNamed:(NSString *)name orAddress:(NSString *)address completion:(AHBluetoothConnectCompletion)completion;
- (void)disconnectDeviceNamed:(NSString *)name orAddress:(NSString *)address completion:(AHBluetoothDisconnectCompletion)completion;
- (BOOL)connectToDeviceNamed:(NSString *)name orAddress:(NSString *)address;
- (BOOL)disconnectDeviceNamed:(NSString *)name orAddress:(NSString *)address;

@end

