#import "AHPRootListController.h"
#import <objc/runtime.h>
#import <dlfcn.h>
#import <notify.h>

#define PREFS_PATH @"/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist"
#define ROOTLESS_PREFS_PATH @"/var/jb/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist"

@interface BluetoothManager : NSObject
+ (instancetype)sharedInstance;
- (NSArray *)pairedDevices;
@end

@interface BluetoothDevice : NSObject
- (NSString *)name;
- (NSString *)address;
- (BOOL)connected;
@end

@interface AHPRootListController () <UITableViewDelegate, UITableViewDataSource>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSMutableArray<NSString *> *managedHeadphones;
@property (nonatomic, assign) BOOL isEnabled;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *pairedDevices;
@end

@implementation AHPRootListController

- (NSString *)prefsFilePath {
    if ([[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb"]) {
        return ROOTLESS_PREFS_PATH;
    }
    return PREFS_PATH;
}

- (void)loadPreferences {
    self.managedHeadphones = [NSMutableArray array];
    self.isEnabled = YES;

    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:[self prefsFilePath]];
    if (dict) {
        if (dict[@"enabled"]) self.isEnabled = [dict[@"enabled"] boolValue];
        if (dict[@"managedHeadphones"]) {
            [self.managedHeadphones addObjectsFromArray:dict[@"managedHeadphones"]];
        }
    }
}

- (void)savePreferences {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"enabled"] = @(self.isEnabled);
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

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"AudioHandoff";
    [self loadPreferences];
    [self loadPairedDevices];

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:self.tableView];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self loadPreferences];
    [self loadPairedDevices];
    [self.tableView reloadData];
}

#pragma mark - Table View Data Source

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    return MAX(1, self.pairedDevices.count);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"General";
    return @"Managed Headphones";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return @"Select the headphones you want to automatically switch when playing media across your devices.";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"SwitchCell"];
        cell.textLabel.text = @"Automatic Switching";
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = self.isEnabled;
        [sw addTarget:self action:@selector(toggleEnabled:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        return cell;
    } else {
        if (self.pairedDevices.count == 0) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"EmptyCell"];
            cell.textLabel.text = @"No paired Bluetooth devices found";
            cell.textLabel.textColor = [UIColor secondaryLabelColor];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }

        NSDictionary *dev = self.pairedDevices[indexPath.row];
        NSString *name = dev[@"name"];
        NSString *addr = dev[@"address"];
        BOOL isConn = [dev[@"connected"] boolValue];

        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"DeviceCell"];
        cell.textLabel.text = name;
        cell.detailTextLabel.text = isConn ? @"Connected" : addr;
        cell.detailTextLabel.textColor = isConn ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor];

        BOOL isManaged = [self.managedHeadphones containsObject:name] || [self.managedHeadphones containsObject:addr];
        cell.accessoryType = isManaged ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;

        return cell;
    }
}

- (void)toggleEnabled:(UISwitch *)sender {
    self.isEnabled = sender.on;
    [self savePreferences];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 1 || self.pairedDevices.count == 0) return;

    NSDictionary *dev = self.pairedDevices[indexPath.row];
    NSString *name = dev[@"name"];
    NSString *addr = dev[@"address"];

    NSString *key = (addr.length > 0) ? addr : name;
    if ([self.managedHeadphones containsObject:key] || [self.managedHeadphones containsObject:name]) {
        [self.managedHeadphones removeObject:key];
        [self.managedHeadphones removeObject:name];
    } else {
        [self.managedHeadphones addObject:key];
    }

    [self savePreferences];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

@end
