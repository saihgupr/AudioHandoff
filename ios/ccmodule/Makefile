include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = AudioHandoffCC
AudioHandoffCC_BUNDLE_EXTENSION = bundle
AudioHandoffCC_FILES = AudioHandoffCC.m
AudioHandoffCC_CFLAGS = -fobjc-arc
AudioHandoffCC_FRAMEWORKS = UIKit
AudioHandoffCC_PRIVATE_FRAMEWORKS = ControlCenterUIKit
AudioHandoffCC_INSTALL_PATH = /Library/ControlCenter/Bundles
AudioHandoffCC_LDFLAGS += -F/opt/theos/sdks/iPhoneOS16.5.sdk/System/Library/PrivateFrameworks

include $(THEOS_MAKE_PATH)/bundle.mk
