#import "AudioHandoffCC.h"
#import <notify.h>

static NSString *const kAHPrefsRootful = @"/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist";
static NSString *const kAHPrefsRootless = @"/var/jb/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist";
static CFStringRef const kAHPrefsChanged = CFSTR("com.saihgupr.audiohandoff.prefschanged");

static NSString *AHPrefsPath(void) {
    return [[NSFileManager defaultManager] fileExistsAtPath:kAHPrefsRootful] ? kAHPrefsRootful : kAHPrefsRootless;
}

static BOOL AHReadEnabled(void) {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:AHPrefsPath()];
    id value = prefs[@"enabled"];
    return value ? [value boolValue] : YES; // Matches the tweak's default
}

@implementation AudioHandoffCC {
    BOOL _enabled;
}

static void AHPrefsChangedCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    AudioHandoffCC *module = (__bridge AudioHandoffCC *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL enabled = AHReadEnabled();
        if (enabled != module->_enabled) {
            module->_enabled = enabled;
            [module refreshState];
        }
    });
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _enabled = AHReadEnabled();
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        (__bridge const void *)self,
                                        AHPrefsChangedCallback,
                                        kAHPrefsChanged,
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    }
    return self;
}

- (void)dealloc {
    CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge const void *)self, kAHPrefsChanged, NULL);
}

- (UIImage *)iconGlyph {
    return [[UIImage imageNamed:@"icon" inBundle:[NSBundle bundleForClass:[self class]] compatibleWithTraitCollection:nil] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

- (UIColor *)selectedColor {
    return [UIColor systemBlueColor];
}

- (BOOL)isSelected {
    _enabled = AHReadEnabled(); // Always reflect what's on disk
    return _enabled;
}

- (void)setSelected:(BOOL)selected {
    _enabled = selected;

    NSString *path = AHPrefsPath();
    NSMutableDictionary *prefs = [NSMutableDictionary dictionaryWithContentsOfFile:path] ?: [NSMutableDictionary dictionary];
    prefs[@"enabled"] = @(selected);
    [prefs writeToFile:path atomically:YES];

    // The tweak reloads its preferences on this notification
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), kAHPrefsChanged, NULL, NULL, true);
    [self refreshState];
}

@end
