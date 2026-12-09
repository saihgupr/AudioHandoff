FINALPACKAGE = 1
THEOS_PACKAGE_COMPRESSION = gzip
THEOS ?= /opt/theos
THEOS_DEVICE_IP = iphone.local
INSTALL_TARGET_USER = mobile
TARGET := iphone:clang:latest:14.0
INSTALL_TARGET_PROCESSES = SpringBoard

ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME ?= rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AudioHandoff

AudioHandoff_FILES = Tweak.x AHBluetoothManager.m AHMeshManager.m AHHandoffEngine.m AHCoordinator.m
AudioHandoff_CFLAGS = -fobjc-arc -Wno-unused-function -Wno-unused-variable
AudioHandoff_FRAMEWORKS = UIKit Foundation CoreFoundation AudioToolbox AVFoundation

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += prefs ccmodule
include $(THEOS_MAKE_PATH)/aggregate.mk
