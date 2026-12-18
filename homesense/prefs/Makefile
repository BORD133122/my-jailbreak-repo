TARGET = iphone:clang:15.6:15.0
ARCHS = arm64
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = HomeSensePrefs
HomeSensePrefs_FILES = HSRootListController.m
HomeSensePrefs_FRAMEWORKS = UIKit
HomeSensePrefs_PRIVATE_FRAMEWORKS = Preferences
HomeSensePrefs_INSTALL_PATH = /Library/PreferenceBundles
HomeSensePrefs_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk
