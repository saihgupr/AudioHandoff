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
@property (nonatomic, assign) BOOL showNotifications;
@property (nonatomic, assign) BOOL autoTransferWhenPlaying;
@property (nonatomic, assign) NSInteger connectedDeviceVolume;
@property (nonatomic, assign) BOOL connectedDeviceVolumeEnabled;
@property (nonatomic, assign) BOOL backgroundPolling;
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
    self.showNotifications = YES;
    self.autoTransferWhenPlaying = YES;
    self.connectedDeviceVolume = 70;
    self.connectedDeviceVolumeEnabled = NO;
    self.backgroundPolling = NO;

    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:[self prefsFilePath]];
    if (dict) {
        if (dict[@"enabled"]) self.isEnabled = [dict[@"enabled"] boolValue];
        if (dict[@"showNotifications"]) self.showNotifications = [dict[@"showNotifications"] boolValue];
        if (dict[@"autoTransferWhenPlaying"]) self.autoTransferWhenPlaying = [dict[@"autoTransferWhenPlaying"] boolValue];
        if (dict[@"connectedDeviceVolume"]) self.connectedDeviceVolume = [dict[@"connectedDeviceVolume"] integerValue];
        if (dict[@"connectedDeviceVolumeEnabled"]) self.connectedDeviceVolumeEnabled = [dict[@"connectedDeviceVolumeEnabled"] boolValue];
        if (dict[@"backgroundPolling"]) self.backgroundPolling = [dict[@"backgroundPolling"] boolValue];
        if (dict[@"managedHeadphones"] && [dict[@"managedHeadphones"] isKindOfClass:[NSArray class]]) {
            [self.managedHeadphones addObjectsFromArray:dict[@"managedHeadphones"]];
        }
    }
}

- (void)savePreferences {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"enabled"] = @(self.isEnabled);
    dict[@"showNotifications"] = @(self.showNotifications);
    dict[@"autoTransferWhenPlaying"] = @(self.autoTransferWhenPlaying);
    dict[@"connectedDeviceVolume"] = @(self.connectedDeviceVolume);
    dict[@"connectedDeviceVolumeEnabled"] = @(self.connectedDeviceVolumeEnabled);
    dict[@"backgroundPolling"] = @(self.backgroundPolling);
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

        PSSpecifier *notifySpec = [PSSpecifier preferenceSpecifierNamed:@"Show Notifications"
                                                                 target:self
                                                                    set:@selector(setNotificationsValue:specifier:)
                                                                    get:@selector(getNotificationsValue:)
                                                                 detail:nil
                                                                   cell:6
                                                                   edit:nil];
        [specs addObject:notifySpec];

        PSSpecifier *autoTransferSpec = [PSSpecifier preferenceSpecifierNamed:@"Auto-Transfer When Playing"
                                                                       target:self
                                                                          set:@selector(setAutoTransferValue:specifier:)
                                                                          get:@selector(getAutoTransferValue:)
                                                                       detail:nil
                                                                         cell:6
                                                                         edit:nil];
        [specs addObject:autoTransferSpec];

        NSString *volumeToggleLabel = self.connectedDeviceVolumeEnabled
            ? [NSString stringWithFormat:@"Volume After Connection (%ld%%)", (long)self.connectedDeviceVolume]
            : @"Volume After Connection";
        PSSpecifier *volumeToggleSpec = [PSSpecifier preferenceSpecifierNamed:volumeToggleLabel
                                                                          target:self
                                                                             set:@selector(setConnectedDeviceVolumeEnabledValue:specifier:)
                                                                             get:@selector(getConnectedDeviceVolumeEnabledValue:)
                                                                          detail:nil
                                                                            cell:6
                                                                            edit:nil];
        [specs addObject:volumeToggleSpec];

        if (self.connectedDeviceVolumeEnabled) {
            NSString *volumeLabel = [NSString stringWithFormat:@"Desired Volume (%ld%%)", (long)self.connectedDeviceVolume];
            PSSpecifier *volumeSpec = [PSSpecifier preferenceSpecifierNamed:volumeLabel
                                                                       target:self
                                                                          set:@selector(setConnectedDeviceVolumeValue:specifier:)
                                                                          get:@selector(getConnectedDeviceVolumeValue:)
                                                                       detail:nil
                                                                         cell:5
                                                                         edit:nil];
            [volumeSpec setProperty:@0 forKey:@"min"];
            [volumeSpec setProperty:@100 forKey:@"max"];
            [specs addObject:volumeSpec];
        }

        // 2. Battery & Performance Section
        PSSpecifier *groupBattery = [PSSpecifier groupSpecifierWithName:@"Battery & Performance"];
        [groupBattery setProperty:@"Continuous safety-net polling repeatedly wakes the CPU every 2 seconds to check playback state. Disable to allow full deep sleep and maximum battery life." forKey:@"footerText"];
        [specs addObject:groupBattery];

        PSSpecifier *pollSpec = [PSSpecifier preferenceSpecifierNamed:@"Continuous Polling"
                                                               target:self
                                                                  set:@selector(setBackgroundPollingValue:specifier:)
                                                                  get:@selector(getBackgroundPollingValue:)
                                                               detail:nil
                                                                 cell:6
                                                                 edit:nil];
        [specs addObject:pollSpec];

        // 3. Managed Headphones Section
        PSSpecifier *groupDevices = [PSSpecifier groupSpecifierWithName:@"Managed Headphones"];
        [groupDevices setProperty:@"Enable switches for the headphones you want to automatically connect when playing media on this device." forKey:@"footerText"];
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

- (id)getNotificationsValue:(PSSpecifier *)specifier {
    return @(self.showNotifications);
}

- (void)setNotificationsValue:(id)value specifier:(PSSpecifier *)specifier {
    self.showNotifications = [value boolValue];
    [self savePreferences];
}

- (id)getAutoTransferValue:(PSSpecifier *)specifier {
    return @(self.autoTransferWhenPlaying);
}

- (void)setAutoTransferValue:(id)value specifier:(PSSpecifier *)specifier {
    self.autoTransferWhenPlaying = [value boolValue];
    [self savePreferences];
}

- (id)getConnectedDeviceVolumeValue:(PSSpecifier *)specifier {
    return @(self.connectedDeviceVolume);
}

- (void)setConnectedDeviceVolumeValue:(id)value specifier:(PSSpecifier *)specifier {
    self.connectedDeviceVolume = [value integerValue];
    [self savePreferences];
    _specifiers = nil;
    [self reloadSpecifiers];
}

- (id)getConnectedDeviceVolumeEnabledValue:(PSSpecifier *)specifier {
    return @(self.connectedDeviceVolumeEnabled);
}

- (void)setConnectedDeviceVolumeEnabledValue:(id)value specifier:(PSSpecifier *)specifier {
    self.connectedDeviceVolumeEnabled = [value boolValue];
    [self savePreferences];
    _specifiers = nil;
    [self reloadSpecifiers];
}

- (id)getBackgroundPollingValue:(PSSpecifier *)specifier {
    return @(self.backgroundPolling);
}

- (void)setBackgroundPollingValue:(id)value specifier:(PSSpecifier *)specifier {
    self.backgroundPolling = [value boolValue];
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
