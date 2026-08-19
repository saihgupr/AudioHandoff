#import "AHPRootListController.h"
#import <objc/runtime.h>
#import <dlfcn.h>
#import <notify.h>

#define PREFS_PATH @"/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist"
#define ROOTLESS_PREFS_PATH @"/var/jb/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist"

@interface PSSpecifier : NSObject
+ (instancetype)preferenceSpecifierNamed:(NSString *)name target:(id)target set:(SEL)set get:(SEL)get detail:(Class)detail cell:(long long)cell edit:(Class)edit;
+ (instancetype)groupSpecifierWithName:(NSString *)name;
+ (instancetype)emptyGroupSpecifier;
- (void)setProperty:(id)value forKey:(NSString *)key;
- (id)propertyForKey:(NSString *)key;
@end

@interface PSListController () {
@public
    NSArray *_specifiers;
}
- (void)reloadSpecifiers;
@end

@interface BluetoothManager : NSObject
+ (instancetype)sharedInstance;
- (NSArray *)pairedDevices;
@end

@interface BluetoothDevice : NSObject
- (NSString *)name;
- (NSString *)address;
- (BOOL)connected;
@end

@interface AHPRootListController ()
@property (nonatomic, strong) NSMutableArray<NSString *> *managedHeadphones;
@property (nonatomic, assign) BOOL isEnabled;
@property (nonatomic, assign) BOOL showDebugNotifications;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *pairedDevices;
@end

@implementation AHPRootListController

- (NSString *)prefsFilePath {
    if ([[NSFileManager defaultManager] fileExistsAtPath:PREFS_PATH]) {
        return PREFS_PATH;
    }
    if ([[NSFileManager defaultManager] fileExistsAtPath:ROOTLESS_PREFS_PATH]) {
        return ROOTLESS_PREFS_PATH;
    }
    return PREFS_PATH;
}

- (void)loadPreferences {
    self.managedHeadphones = [NSMutableArray array];
    self.isEnabled = YES;
    self.showDebugNotifications = YES;

    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:[self prefsFilePath]];
    if (dict) {
        if (dict[@"enabled"]) self.isEnabled = [dict[@"enabled"] boolValue];
        if (dict[@"showDebugNotifications"]) self.showDebugNotifications = [dict[@"showDebugNotifications"] boolValue];
        if (dict[@"managedHeadphones"] && [dict[@"managedHeadphones"] isKindOfClass:[NSArray class]]) {
            [self.managedHeadphones addObjectsFromArray:dict[@"managedHeadphones"]];
        }
    }
}

- (void)savePreferences {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"enabled"] = @(self.isEnabled);
    dict[@"showDebugNotifications"] = @(self.showDebugNotifications);
    dict[@"managedHeadphones"] = self.managedHeadphones;

    NSString *path = [self prefsFilePath];
    NSString *dir = [path stringByDeletingLastPathComponent];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    [dict writeToFile:path atomically:YES];

    notify_post("com.saihgupr.audiohandoff.prefschanged");
}

- (void)loadPairedDevices {
    self.pairedDevices = [NSMutableArray array];

    void *btHandle = dlopen("/System/Library/PrivateFrameworks/BluetoothManager.framework/BluetoothManager", RTLD_NOW);
    if (btHandle) {
        Class btClass = objc_getClass("BluetoothManager");
        if (btClass) {
            BluetoothManager *mgr = [btClass sharedInstance];
            for (BluetoothDevice *dev in [mgr pairedDevices]) {
                NSString *name = [dev name] ?: @"Unknown Device";
                NSString *addr = [dev address] ?: @"";
                BOOL connected = [dev connected];
                [self.pairedDevices addObject:@{
                    @"name": name,
                    @"address": addr,
                    @"connected": @(connected)
                }];
            }
        }
    }
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        [self loadPreferences];
        [self loadPairedDevices];

        NSMutableArray *specs = [NSMutableArray array];

        // 1. General Section
        PSSpecifier *groupGeneral = [PSSpecifier groupSpecifierWithName:@"General"];
        [specs addObject:groupGeneral];

        // PSSwitchCell is cell type 6
        PSSpecifier *enabledSpec = [PSSpecifier preferenceSpecifierNamed:@"Automatic Switching"
                                                                  target:self
                                                                     set:@selector(setEnabledValue:specifier:)
                                                                     get:@selector(getEnabledValue:)
                                                                  detail:nil
                                                                    cell:6
                                                                    edit:nil];
        [specs addObject:enabledSpec];

        PSSpecifier *debugSpec = [PSSpecifier preferenceSpecifierNamed:@"Show Debug Banners"
                                                                target:self
                                                                   set:@selector(setDebugValue:specifier:)
                                                                   get:@selector(getDebugValue:)
                                                                detail:nil
                                                                  cell:6
                                                                  edit:nil];
        [specs addObject:debugSpec];

        // 2. Managed Headphones Section
        PSSpecifier *groupDevices = [PSSpecifier groupSpecifierWithName:@"Managed Headphones"];
        [groupDevices setProperty:@"Enable switches for the headphones you want to automatically connect when playing media on this iPhone." forKey:@"footerText"];
        [specs addObject:groupDevices];

        if (self.pairedDevices.count == 0) {
            PSSpecifier *emptySpec = [PSSpecifier preferenceSpecifierNamed:@"No paired devices found"
                                                                    target:self
                                                                       set:nil
                                                                       get:nil
                                                                    detail:nil
                                                                      cell:3 // PSTitleValueCell
                                                                      edit:nil];
            [specs addObject:emptySpec];
        } else {
            for (NSDictionary *dev in self.pairedDevices) {
                NSString *name = dev[@"name"];
                NSString *addr = dev[@"address"];
                BOOL isConn = [dev[@"connected"] boolValue];
                NSString *label = isConn ? [NSString stringWithFormat:@"%@ (Connected)", name] : name;

                PSSpecifier *devSpec = [PSSpecifier preferenceSpecifierNamed:label
                                                                      target:self
                                                                         set:@selector(setDeviceEnabled:specifier:)
                                                                         get:@selector(getDeviceEnabled:)
                                                                      detail:nil
                                                                        cell:6 // PSSwitchCell
                                                                        edit:nil];
                [devSpec setProperty:addr forKey:@"deviceAddress"];
                [devSpec setProperty:name forKey:@"deviceName"];
                [specs addObject:devSpec];
            }
        }

        _specifiers = specs;
    }
    return _specifiers;
}

- (id)getEnabledValue:(PSSpecifier *)specifier {
    return @(self.isEnabled);
}

- (void)setEnabledValue:(id)value specifier:(PSSpecifier *)specifier {
    self.isEnabled = [value boolValue];
    [self savePreferences];
}

- (id)getDebugValue:(PSSpecifier *)specifier {
    return @(self.showDebugNotifications);
}

- (void)setDebugValue:(id)value specifier:(PSSpecifier *)specifier {
    self.showDebugNotifications = [value boolValue];
    [self savePreferences];
}

- (id)getDeviceEnabled:(PSSpecifier *)specifier {
    NSString *name = [specifier propertyForKey:@"deviceName"];
    NSString *addr = [specifier propertyForKey:@"deviceAddress"];

    BOOL isManaged = (addr && [self.managedHeadphones containsObject:addr]) ||
                     (name && [self.managedHeadphones containsObject:name]);
    return @(isManaged);
}

- (void)setDeviceEnabled:(id)value specifier:(PSSpecifier *)specifier {
    NSString *name = [specifier propertyForKey:@"deviceName"];
    NSString *addr = [specifier propertyForKey:@"deviceAddress"];
    BOOL enable = [value boolValue];

    NSString *key = (addr.length > 0) ? addr : name;
    if (enable) {
        if (key && ![self.managedHeadphones containsObject:key]) {
            [self.managedHeadphones addObject:key];
        }
        if (name && ![self.managedHeadphones containsObject:name]) {
            [self.managedHeadphones addObject:name];
        }
    } else {
        if (key) [self.managedHeadphones removeObject:key];
        if (name) [self.managedHeadphones removeObject:name];
    }

    [self savePreferences];
}

@end
