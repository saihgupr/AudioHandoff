include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = AudioHandoffPrefs

AudioHandoffPrefs_FILES = AHPRootListController.m
AudioHandoffPrefs_FRAMEWORKS = UIKit
AudioHandoffPrefs_PRIVATE_FRAMEWORKS = Preferences BluetoothManager
AudioHandoffPrefs_INSTALL_PATH = /Library/PreferenceBundles
AudioHandoffPrefs_CFLAGS = -fobjc-arc -Wno-unused-function -Wno-unused-variable
AudioHandoffPrefs_LDFLAGS += -F/opt/theos/sdks/iPhoneOS16.5.sdk/System/Library/PrivateFrameworks

include $(THEOS_MAKE_PATH)/bundle.mk
