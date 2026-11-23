#import "AudioHandoffCC.h"
#import <notify.h>
#import <objc/runtime.h>

static NSString *const kAHPrefsRootful = @"/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist";
static NSString *const kAHPrefsRootless = @"/var/jb/var/mobile/Library/Preferences/com.saihgupr.audiohandoff.plist";
static CFStringRef const kAHPrefsChanged = CFSTR("com.saihgupr.audiohandoff.prefschanged");

// Tap toggles AudioHandoff. Long press asks the tweak to pull the managed
// headphones onto this device, the same action as "Connect Headphones Here".
static NSString *const kAHRemoteConnect = @"com.saihgupr.audiohandoff.remotecommand.connect";
static void *kAHLongPressKey = &kAHLongPressKey;

static NSString *AHPrefsPath(void) {
    return [[NSFileManager defaultManager] fileExistsAtPath:kAHPrefsRootful] ? kAHPrefsRootful : kAHPrefsRootless;
}

static BOOL AHReadEnabled(void) {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:AHPrefsPath()];
    id value = prefs[@"enabled"];
    return value ? [value boolValue] : YES; // Matches the tweak's default
}

@interface CCUIToggleModule (AudioHandoffContent)
- (UIViewController<CCUIContentModuleContentViewController> *)contentViewControllerForContext:(id)context;
@end

@interface AudioHandoffCC () <UIGestureRecognizerDelegate>
@end

@implementation AudioHandoffCC {
    BOOL _enabled;
}

// iOS 14-16 asks for the tile through this context method. The older
// contentViewController getter is not implemented by CCUIToggleModule on
// these versions, so this is the hook to use.
- (UIViewController<CCUIContentModuleContentViewController> *)contentViewControllerForContext:(id)context {
    UIViewController<CCUIContentModuleContentViewController> *vc = [super contentViewControllerForContext:context];
    [self attachLongPressToViewController:vc];
    return vc;
}

- (void)attachLongPressToViewController:(UIViewController *)vc {
    if (!vc || objc_getAssociatedObject(vc, kAHLongPressKey)) return;
    objc_setAssociatedObject(vc, kAHLongPressKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    press.minimumPressDuration = 0.5;
    // A hold cancels the pending tap, so the toggle does not flip as well.
    press.cancelsTouchesInView = YES;
    press.delegate = self;
    [vc.view addGestureRecognizer:press];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)press {
    if (press.state != UIGestureRecognizerStateBegan) return;

    UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [haptic impactOccurred];

    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)kAHRemoteConnect,
                                         NULL, NULL, true);
}

// Never starve Control Center's own tap and expansion recognizers.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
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
