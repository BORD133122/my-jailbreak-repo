ARCHS = arm64
TARGET = iphone:clang:15.6:15.0
THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = PlanetLock
PlanetLock_FILES = Tweak.x PLPlanetView.m
PlanetLock_CFLAGS = -fobjc-arc
PlanetLock_FRAMEWORKS = UIKit Foundation QuartzCore CoreGraphics CoreMotion
PlanetLock_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 SpringBoard"
