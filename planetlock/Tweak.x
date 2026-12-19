// PlanetLock — planetary lock screen (rootless, iOS 15+, arm64)
//
// The scene itself lives in PLPlanetView. This file only hooks SpringBoard:
// it injects the view into SBLockScreenViewControllerBase's hierarchy, keeps
// it laid out and pauses all animation when the lock screen goes away.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#import "PLPlanetView.h"

// SpringBoard's lock screen controller. Declared explicitly so Logos knows it
// is a view controller (and so `self` can be passed as UIViewController *).
@interface SBLockScreenViewControllerBase : UIViewController
@end

static PLPlanetView *gPLView = nil;

static void PLAttachToLockController(UIViewController *controller, BOOL forceLayout) {
	if (!controller || !controller.isViewLoaded) return;
	UIView *host = controller.view;
	if (!host) return;

	if (!gPLView) {
		gPLView = [[PLPlanetView alloc] initWithFrame:CGRectZero];
	}

	if (gPLView.superview != host) {
		[gPLView removeFromSuperview];
		[gPLView pl_bindToHost:controller];
		[host addSubview:gPLView];
		forceLayout = YES;
	}

	if (forceLayout) {
		[gPLView pl_layoutInHost];
	}
	[host bringSubviewToFront:gPLView];
	[gPLView pl_setActive:YES];
}

static void PLDetachFromLockController(void) {
	[gPLView pl_setActive:NO];
}

static void PLPreferencesChanged(CFNotificationCenterRef center,
                                 void *observer,
                                 CFStringRef name,
                                 const void *object,
                                 CFDictionaryRef userInfo) {
	dispatch_async(dispatch_get_main_queue(), ^{
		[gPLView pl_reloadPrefs];
	});
}

%ctor {
	CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
	                                NULL,
	                                PLPreferencesChanged,
	                                CFSTR("com.bord133122.planetlock/prefsChanged"),
	                                NULL,
	                                CFNotificationSuspensionBehaviorDeliverImmediately);
}

%hook SBLockScreenViewControllerBase

- (void)viewDidAppear:(BOOL)animated {
	%orig;
	PLAttachToLockController(self, YES);
}

- (void)viewWillAppear:(BOOL)animated {
	%orig;
	PLAttachToLockController(self, YES);
}

- (void)viewDidLayoutSubviews {
	%orig;
	PLAttachToLockController(self, YES);
}

- (void)viewWillDisappear:(BOOL)animated {
	%orig;
	PLDetachFromLockController();
}

%end
