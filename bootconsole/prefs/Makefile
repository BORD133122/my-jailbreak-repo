TARGET = iphone:clang:15.6:15.0
ARCHS = arm64
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = BootConsolePrefs
BootConsolePrefs_FILES = BCRootListController.m
BootConsolePrefs_FRAMEWORKS = UIKit
BootConsolePrefs_PRIVATE_FRAMEWORKS = Preferences
BootConsolePrefs_INSTALL_PATH = /Library/PreferenceBundles
BootConsolePrefs_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk
