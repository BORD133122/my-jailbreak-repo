// HomeSense — home button gestures for iPhone 7 / 8 / SE (iOS 15.x, rootless)
//
// The hardware home button is driven by SpringBoard's SBHomeHardwareButton,
// which owns a SBHomeHardwareButtonGestureRecognizerConfiguration object with
// one recognizer per gesture (single tap, long press, tap-and-hold, rest).
// We replace individual recognizers with our own so a gesture can be remapped
// without touching the rest of the button's behaviour.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

#pragma mark - Preferences

typedef NS_ENUM(NSInteger, HSAction) {
	HSActionNative = -1,   // leave the system gesture untouched
	HSActionHome = 0,
	HSActionLock,
	HSActionAppSwitcher,
	HSActionScreenshot,
	HSActionControlCenter,
	HSActionNotificationCenter,
	HSActionReachability,
	HSActionSiri,
	HSActionLaunchApp,
	HSActionNothing
};

static NSString *const kHSDomain = @"com.bord133122.homesense";
static CFStringRef const kHSChanged = CFSTR("com.bord133122.homesense/prefsChanged");

static BOOL gEnabled = YES;
static BOOL gHaptics = YES;
static BOOL gRestHaptic = NO;
static HSAction gSingleTap = HSActionNative;
static HSAction gDoubleTap = HSActionNative;
static HSAction gLongPress = HSActionNative;
static HSAction gTapAndHold = HSActionScreenshot;
static NSString *gLaunchBundleID = @"";

static NSMutableArray *gOurRecognizers = nil;

static id HSCopyPref(NSString *key) {
	return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)kHSDomain));
}

static HSAction HSActionFromPref(NSString *key, HSAction fallback) {
	id value = HSCopyPref(key);
	if (![value isKindOfClass:[NSNumber class]]) return fallback;
	NSInteger raw = [value integerValue];
	if (raw < HSActionNative || raw > HSActionNothing) return fallback;
	return (HSAction)raw;
}

static void HSLoadPrefs(void) {
	CFPreferencesAppSynchronize((__bridge CFStringRef)kHSDomain);

	id value = HSCopyPref(@"Enabled");
	gEnabled = value ? [value boolValue] : YES;

	value = HSCopyPref(@"HapticsEnabled");
	gHaptics = value ? [value boolValue] : YES;

	value = HSCopyPref(@"RestHapticEnabled");
	gRestHaptic = value ? [value boolValue] : NO;

	gSingleTap = HSActionFromPref(@"SingleTapAction", HSActionNative);
	gDoubleTap = HSActionFromPref(@"DoubleTapAction", HSActionNative);
	gLongPress = HSActionFromPref(@"LongPressAction", HSActionNative);
	gTapAndHold = HSActionFromPref(@"TapAndHoldAction", HSActionScreenshot);

	value = HSCopyPref(@"LaunchBundleID");
	gLaunchBundleID = [value isKindOfClass:[NSString class]] ? value : @"";
}

#pragma mark - Private interfaces

@interface SpringBoard : UIApplication
- (void)_simulateHomeButtonPress;
- (void)_simulateHomeButtonPressWithCompletion:(id)completion;
- (void)_simulateLockButtonPress;
- (void)takeScreenshot;
- (id)screenshotManager;
@end

@interface SBScreenshotManager : NSObject
- (void)saveScreenshotsWithCompletion:(id)completion;
@end

@interface SBMainSwitcherViewController : NSObject
+ (id)sharedInstance;
- (BOOL)toggleSwitcherNoninteractively;
- (BOOL)toggleMainSwitcherNoninteractivelyWithSource:(NSInteger)source animated:(BOOL)animated;
@end

@interface SBControlCenterController : NSObject
+ (id)sharedInstance;
- (BOOL)isVisible;
- (void)presentAnimated:(BOOL)animated;
- (void)dismissAnimated:(BOOL)animated;
@end

@interface SBCoverSheetPresentationManager : NSObject
+ (id)sharedInstance;
- (BOOL)isVisible;
- (id)coverSheetSlidingViewController;
@end

@interface SBCoverSheetSlidingViewController : UIViewController
- (void)_dismissCoverSheetAnimated:(BOOL)animated withCompletion:(id)completion;
- (void)_presentCoverSheetAnimated:(BOOL)animated withCompletion:(id)completion;
- (void)_presentCoverSheetAnimated:(BOOL)animated forUserGesture:(BOOL)userGesture withCompletion:(id)completion;
@end

@interface SBReachabilityManager : NSObject
+ (id)sharedInstance;
- (void)toggleReachability;
@end

@interface SBAssistantController : NSObject
+ (id)sharedInstance;
+ (BOOL)isAssistantVisible;
- (BOOL)handleSiriButtonDownEventFromSource:(NSInteger)source activationEvent:(NSInteger)event;
- (void)handleSiriButtonUpEventFromSource:(NSInteger)source;
- (void)dismissPluginForEvent:(NSInteger)event;
@end

@interface SBApplicationController : NSObject
+ (id)sharedInstance;
- (id)applicationWithBundleIdentifier:(NSString *)bundleIdentifier;
@end

@interface SBMainWorkspace : NSObject
+ (id)sharedInstance;
- (id)createRequestForApplicationActivation:(id)entity options:(NSUInteger)options;
- (void)executeTransitionRequest:(id)request;
@end

@interface SBWorkspaceApplication : NSObject
+ (id)entityForApplication:(id)application;
@end

@interface SBDeviceApplicationSceneEntity : NSObject
- (id)initWithApplicationForMainDisplay:(id)application;
@end

@interface SBBacklightController : NSObject
+ (id)sharedInstance;
- (BOOL)screenIsOn;
@end

@interface UIGestureRecognizer (HSPressTypes)
- (NSArray *)allowedPressTypes;
- (void)setAllowedPressTypes:(NSArray *)pressTypes;
@end

@interface UIHBClickGestureRecognizer : UIGestureRecognizer
- (void)setClickCount:(NSInteger)clickCount;
@end

@interface SBHBDoubleTapUpGestureRecognizer : UIHBClickGestureRecognizer
@end

@interface SBSystemGestureManager : NSObject
+ (id)mainDisplayManager;
@end

@interface _UISystemGestureManager : NSObject
+ (id)sharedInstance;
- (void)addGestureRecognizer:(UIGestureRecognizer *)recognizer toDisplayWithIdentity:(id)identity;
@end

@interface FBSystemGestureManager : NSObject
+ (id)sharedInstance;
- (void)addGestureRecognizer:(UIGestureRecognizer *)recognizer toDisplay:(id)display;
- (void)addGestureRecognizer:(UIGestureRecognizer *)recognizer toDisplayWithIdentity:(id)identity;
@end

@interface SBHomeHardwareButtonGestureRecognizerConfiguration : NSObject
- (id)singleTapGestureRecognizer;
- (id)doubleTapUpGestureRecognizer;
- (id)longTapGestureRecognizer;
- (id)tapAndHoldTapGestureRecognizer;
- (id)vibrationGestureRecognizer;
- (id)initialButtonDownGestureRecognizer;
- (id)systemGestureManager;
- (void)setSingleTapGestureRecognizer:(id)recognizer;
- (void)setLongTapGestureRecognizer:(id)recognizer;
- (void)setTapAndHoldTapGestureRecognizer:(id)recognizer;
- (void)setVibrationGestureRecognizer:(id)recognizer;
@end

@interface SBHomeHardwareButton : NSObject <UIGestureRecognizerDelegate>
- (id)gestureRecognizerConfiguration;
- (void)setGestureRecognizerConfiguration:(id)configuration;
- (void)_createGestureRecognizersWithConfiguration:(id)configuration;
- (void)doubleTapUp:(id)sender;

// Added by HomeSense
- (void)hs_setupGestureRecognizers:(id)configuration;
- (void)hs_singleTapUp:(id)sender;
- (void)hs_longTap:(UILongPressGestureRecognizer *)recognizer;
- (void)hs_tapAndHold:(UILongPressGestureRecognizer *)recognizer;
- (void)hs_restTouch:(UILongPressGestureRecognizer *)recognizer;
@end

#pragma mark - Helpers

// -1 = unknown, 0 = off, 1 = on
static int HSScreenState(void) {
	Class cls = objc_getClass("SBBacklightController");
	if (cls && [cls respondsToSelector:@selector(sharedInstance)]) {
		id controller = [cls performSelector:@selector(sharedInstance)];
		if ([controller respondsToSelector:@selector(screenIsOn)]) {
			return ((BOOL (*)(id, SEL))objc_msgSend)(controller, @selector(screenIsOn)) ? 1 : 0;
		}
	}
	return -1;
}

static id HSGet(id object, NSString *selectorName) {
	if (!object) return nil;
	SEL selector = NSSelectorFromString(selectorName);
	if (![object respondsToSelector:selector]) return nil;
	return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static void HSHaptic(UIImpactFeedbackStyle style) {
	if (!gHaptics) return;
	UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:style];
	[generator prepare];
	[generator impactOccurred];
}

static void HSOpenApp(NSString *bundleIdentifier) {
	if (bundleIdentifier.length == 0) return;

	Class appControllerClass = objc_getClass("SBApplicationController");
	Class workspaceClass = objc_getClass("SBMainWorkspace");
	if (!appControllerClass || !workspaceClass) return;

	id appController = [appControllerClass performSelector:@selector(sharedInstance)];
	if (![appController respondsToSelector:@selector(applicationWithBundleIdentifier:)]) return;
	id application = [appController applicationWithBundleIdentifier:bundleIdentifier];
	if (!application) return;

	id entity = nil;
	Class workspaceApplicationClass = objc_getClass("SBWorkspaceApplication");
	if (workspaceApplicationClass && [workspaceApplicationClass respondsToSelector:@selector(entityForApplication:)]) {
		entity = [workspaceApplicationClass entityForApplication:application];
	} else {
		Class sceneEntityClass = objc_getClass("SBDeviceApplicationSceneEntity");
		if (sceneEntityClass) {
			entity = [[sceneEntityClass alloc] initWithApplicationForMainDisplay:application];
		}
	}
	if (!entity) return;

	id workspace = [workspaceClass performSelector:@selector(sharedInstance)];
	if (![workspace respondsToSelector:@selector(createRequestForApplicationActivation:options:)] ||
	    ![workspace respondsToSelector:@selector(executeTransitionRequest:)]) return;

	id request = [workspace createRequestForApplicationActivation:entity options:0];
	if (request) [workspace executeTransitionRequest:request];
}

static void HSPerformAction(HSAction action) {
	if (action == HSActionNative || action == HSActionNothing) return;

	SpringBoard *springBoard = (SpringBoard *)[UIApplication sharedApplication];

	switch (action) {
		case HSActionHome:
			if ([springBoard respondsToSelector:@selector(_simulateHomeButtonPress)]) {
				[springBoard _simulateHomeButtonPress];
			} else if ([springBoard respondsToSelector:@selector(_simulateHomeButtonPressWithCompletion:)]) {
				[springBoard _simulateHomeButtonPressWithCompletion:nil];
			}
			break;

		case HSActionLock:
			if ([springBoard respondsToSelector:@selector(_simulateLockButtonPress)]) {
				[springBoard _simulateLockButtonPress];
			}
			break;

		case HSActionAppSwitcher: {
			Class cls = objc_getClass("SBMainSwitcherViewController");
			if (!cls) break;
			id controller = [cls performSelector:@selector(sharedInstance)];
			if ([controller respondsToSelector:@selector(toggleMainSwitcherNoninteractivelyWithSource:animated:)]) {
				[controller toggleMainSwitcherNoninteractivelyWithSource:1 animated:YES];
			} else if ([controller respondsToSelector:@selector(toggleSwitcherNoninteractively)]) {
				[controller toggleSwitcherNoninteractively];
			}
			break;
		}

		case HSActionScreenshot:
			if ([springBoard respondsToSelector:@selector(takeScreenshot)]) {
				[springBoard takeScreenshot];
			} else if ([springBoard respondsToSelector:@selector(screenshotManager)]) {
				id manager = [springBoard screenshotManager];
				if ([manager respondsToSelector:@selector(saveScreenshotsWithCompletion:)]) {
					[manager saveScreenshotsWithCompletion:nil];
				}
			}
			break;

		case HSActionControlCenter: {
			Class cls = objc_getClass("SBControlCenterController");
			if (!cls) break;
			id controller = [cls performSelector:@selector(sharedInstance)];
			if ([controller isVisible]) {
				[controller dismissAnimated:YES];
			} else {
				[controller presentAnimated:YES];
			}
			break;
		}

		case HSActionNotificationCenter: {
			Class cls = objc_getClass("SBCoverSheetPresentationManager");
			if (!cls) break;
			id manager = [cls performSelector:@selector(sharedInstance)];
			id sliding = nil;
			@try { sliding = [manager valueForKey:@"coverSheetSlidingViewController"]; } @catch (__unused NSException *e) {}
			if (!sliding) break;
			if ([manager isVisible]) {
				if ([sliding respondsToSelector:@selector(_dismissCoverSheetAnimated:withCompletion:)]) {
					[sliding _dismissCoverSheetAnimated:YES withCompletion:nil];
				}
			} else if ([sliding respondsToSelector:@selector(_presentCoverSheetAnimated:forUserGesture:withCompletion:)]) {
				[sliding _presentCoverSheetAnimated:YES forUserGesture:NO withCompletion:nil];
			} else if ([sliding respondsToSelector:@selector(_presentCoverSheetAnimated:withCompletion:)]) {
				[sliding _presentCoverSheetAnimated:YES withCompletion:nil];
			}
			break;
		}

		case HSActionReachability: {
			Class cls = objc_getClass("SBReachabilityManager");
			if (!cls) break;
			id manager = [cls performSelector:@selector(sharedInstance)];
			if ([manager respondsToSelector:@selector(toggleReachability)]) {
				[manager toggleReachability];
			}
			break;
		}

		case HSActionSiri: {
			Class cls = objc_getClass("SBAssistantController");
			if (!cls) break;
			id assistant = [cls performSelector:@selector(sharedInstance)];
			if ([cls respondsToSelector:@selector(isAssistantVisible)] && [cls isAssistantVisible]) {
				if ([assistant respondsToSelector:@selector(dismissPluginForEvent:)]) {
					[assistant dismissPluginForEvent:1];
				}
			} else if ([assistant respondsToSelector:@selector(handleSiriButtonDownEventFromSource:activationEvent:)]) {
				[assistant handleSiriButtonDownEventFromSource:1 activationEvent:1];
				if ([assistant respondsToSelector:@selector(handleSiriButtonUpEventFromSource:)]) {
					[assistant handleSiriButtonUpEventFromSource:1];
				}
			}
			break;
		}

		case HSActionLaunchApp:
			HSOpenApp(gLaunchBundleID);
			break;

		case HSActionNative:
		case HSActionNothing:
			break;
	}
}

static void HSTrigger(HSAction action) {
	if (!gEnabled || action == HSActionNative || action == HSActionNothing) return;
	HSPerformAction(action);
	if (action == HSActionScreenshot) {
		HSHaptic(UIImpactFeedbackStyleMedium);
	} else {
		HSHaptic(UIImpactFeedbackStyleLight);
	}
}

// Re-arm the recognizers after a custom long press so the next press is seen.
static void HSResetRecognizers(id configuration) {
	if (!configuration) return;
	NSArray *recognizers = @[
		HSGet(configuration, @"singleTapGestureRecognizer") ?: [NSNull null],
		HSGet(configuration, @"longTapGestureRecognizer") ?: [NSNull null],
		HSGet(configuration, @"tapAndHoldTapGestureRecognizer") ?: [NSNull null],
		HSGet(configuration, @"doubleTapUpGestureRecognizer") ?: [NSNull null]
	];
	for (id recognizer in recognizers) {
		if (![recognizer isKindOfClass:[UIGestureRecognizer class]]) continue;
		((UIGestureRecognizer *)recognizer).enabled = NO;
		((UIGestureRecognizer *)recognizer).enabled = YES;
	}
}

static void HSAddRecognizer(UIGestureRecognizer *recognizer, id configuration) {
	id gestureManager = nil;
	if ([configuration respondsToSelector:@selector(systemGestureManager)]) {
		gestureManager = [configuration systemGestureManager];
	}

	id identity = nil;
	if (gestureManager) {
		@try { identity = [gestureManager valueForKey:@"_displayIdentity"]; } @catch (__unused NSException *e) {}
	}

	Class fbManagerClass = objc_getClass("FBSystemGestureManager");
	if (fbManagerClass) {
		id manager = [fbManagerClass performSelector:@selector(sharedInstance)];
		if (identity && [manager respondsToSelector:@selector(addGestureRecognizer:toDisplayWithIdentity:)]) {
			[manager addGestureRecognizer:recognizer toDisplayWithIdentity:identity];
			[gOurRecognizers addObject:recognizer];
			return;
		}
		if ([manager respondsToSelector:@selector(addGestureRecognizer:toDisplay:)]) {
			id display = nil;
			SEL displaySelector = NSSelectorFromString(@"display");
			if (gestureManager && [gestureManager respondsToSelector:displaySelector]) {
				display = ((id (*)(id, SEL))objc_msgSend)(gestureManager, displaySelector);
			}
			if (display) {
				[manager addGestureRecognizer:recognizer toDisplay:display];
				[gOurRecognizers addObject:recognizer];
				return;
			}
		}
	}

	Class uiManagerClass = objc_getClass("_UISystemGestureManager");
	if (uiManagerClass && identity) {
		id manager = [uiManagerClass performSelector:@selector(sharedInstance)];
		if ([manager respondsToSelector:@selector(addGestureRecognizer:toDisplayWithIdentity:)]) {
			[manager addGestureRecognizer:recognizer toDisplayWithIdentity:identity];
			[gOurRecognizers addObject:recognizer];
		}
	}
}

static NSArray *HSPressTypes(id referenceRecognizer) {
	if (referenceRecognizer && [referenceRecognizer respondsToSelector:@selector(allowedPressTypes)]) {
		return [referenceRecognizer allowedPressTypes];
	}
	return nil;
}

static void HSApplyPressTypes(id recognizer, id reference) {
	NSArray *pressTypes = HSPressTypes(reference);
	if (pressTypes && [recognizer respondsToSelector:@selector(setAllowedPressTypes:)]) {
		[recognizer setAllowedPressTypes:pressTypes];
	}
}

#pragma mark - Tweak

%hook SBHomeHardwareButton

- (void)_createGestureRecognizersWithConfiguration:(id)configuration {
	%orig;
	[self hs_setupGestureRecognizers:configuration];
}

- (void)setGestureRecognizerConfiguration:(id)configuration {
	%orig;
	[self hs_setupGestureRecognizers:configuration];
}

%new
- (void)hs_setupGestureRecognizers:(id)configuration {
	if (!gEnabled || !configuration) return;
	if (!gOurRecognizers) gOurRecognizers = [NSMutableArray array];

	// One install per configuration object; rebuilt on respring.
	if (objc_getAssociatedObject(configuration, @selector(hs_setupGestureRecognizers:))) return;

	if (![configuration respondsToSelector:@selector(doubleTapUpGestureRecognizer)]) return;
	id doubleTapRecognizer = HSGet(configuration, @"doubleTapUpGestureRecognizer");
	if (!doubleTapRecognizer) return;

	objc_setAssociatedObject(configuration, @selector(hs_setupGestureRecognizers:), @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

	id longTapRecognizer = HSGet(configuration, @"longTapGestureRecognizer");
	id tapAndHoldRecognizer = HSGet(configuration, @"tapAndHoldTapGestureRecognizer");
	id initialButtonDownRecognizer = HSGet(configuration, @"initialButtonDownGestureRecognizer");

	@try {
		// Single tap (opt-in: it replaces the "go home" press)
		if (gSingleTap != HSActionNative) {
			Class clickClass = objc_getClass("SBHBDoubleTapUpGestureRecognizer");
			if (clickClass) {
				UIHBClickGestureRecognizer *recognizer = [[clickClass alloc] initWithTarget:self action:@selector(hs_singleTapUp:)];
				[recognizer setDelegate:self];
				if ([recognizer respondsToSelector:@selector(setClickCount:)]) [recognizer setClickCount:1];
				HSApplyPressTypes(recognizer, doubleTapRecognizer);
				if (longTapRecognizer) [recognizer requireGestureRecognizerToFail:longTapRecognizer];
				if (tapAndHoldRecognizer) [recognizer requireGestureRecognizerToFail:tapAndHoldRecognizer];
				[recognizer requireGestureRecognizerToFail:doubleTapRecognizer];
				if (initialButtonDownRecognizer) [recognizer requireGestureRecognizerToFail:initialButtonDownRecognizer];
				HSAddRecognizer(recognizer, configuration);
				if ([configuration respondsToSelector:@selector(setSingleTapGestureRecognizer:)]) {
					[configuration setSingleTapGestureRecognizer:recognizer];
				}
			}
		}

		// Long press (opt-in: replaces Siri)
		if (gLongPress != HSActionNative) {
			UILongPressGestureRecognizer *recognizer = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(hs_longTap:)];
			[recognizer setDelegate:self];
			[recognizer setNumberOfTapsRequired:0];
			[recognizer setMinimumPressDuration:0.4];
			HSApplyPressTypes(recognizer, doubleTapRecognizer);
			if (initialButtonDownRecognizer) [recognizer requireGestureRecognizerToFail:initialButtonDownRecognizer];
			HSAddRecognizer(recognizer, configuration);
			if ([configuration respondsToSelector:@selector(setLongTapGestureRecognizer:)]) {
				[configuration setLongTapGestureRecognizer:recognizer];
			}
		}

		// Tap-and-hold: no system gesture lives here by default
		if (gTapAndHold != HSActionNative) {
			UILongPressGestureRecognizer *recognizer = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(hs_tapAndHold:)];
			[recognizer setDelegate:self];
			[recognizer setNumberOfTapsRequired:1];
			[recognizer setMinimumPressDuration:0.4];
			HSApplyPressTypes(recognizer, doubleTapRecognizer);
			if (initialButtonDownRecognizer) [recognizer requireGestureRecognizerToFail:initialButtonDownRecognizer];
			HSAddRecognizer(recognizer, configuration);
			if ([configuration respondsToSelector:@selector(setTapAndHoldTapGestureRecognizer:)]) {
				[configuration setTapAndHoldTapGestureRecognizer:recognizer];
			}
		}

		// Resting a finger on the sensor (capacitive ring) — Taptic feedback
		if (gRestHaptic) {
			UILongPressGestureRecognizer *recognizer = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(hs_restTouch:)];
			[recognizer setDelegate:self];
			[recognizer setNumberOfTapsRequired:0];
			[recognizer setMinimumPressDuration:0.0];
			HSApplyPressTypes(recognizer, doubleTapRecognizer);
			HSAddRecognizer(recognizer, configuration);
			if ([configuration respondsToSelector:@selector(setVibrationGestureRecognizer:)]) {
				[configuration setVibrationGestureRecognizer:recognizer];
			}
		}
	} @catch (__unused NSException *exception) {
		NSLog(@"[HomeSense] gesture setup failed: %@", exception);
	}
}

%new
- (void)hs_singleTapUp:(id)sender {
	HSTrigger(gSingleTap == HSActionNative ? HSActionHome : gSingleTap);
}

%new
- (void)hs_longTap:(UILongPressGestureRecognizer *)recognizer {
	if (recognizer.state != UIGestureRecognizerStateBegan) return;
	HSTrigger(gLongPress == HSActionNative ? HSActionSiri : gLongPress);
	HSResetRecognizers(HSGet(self, @"gestureRecognizerConfiguration"));
}

%new
- (void)hs_tapAndHold:(UILongPressGestureRecognizer *)recognizer {
	if (recognizer.state != UIGestureRecognizerStateBegan) return;
	HSTrigger(gTapAndHold);
	HSResetRecognizers(HSGet(self, @"gestureRecognizerConfiguration"));
}

%new
- (void)hs_restTouch:(UILongPressGestureRecognizer *)recognizer {
	if (recognizer.state != UIGestureRecognizerStateBegan) return;
	if (!gRestHaptic || HSScreenState() != 1) return;
	HSHaptic(UIImpactFeedbackStyleLight);
}

- (void)doubleTapUp:(id)sender {
	if (gEnabled && gDoubleTap != HSActionNative) {
		HSTrigger(gDoubleTap);
		return;
	}
	%orig;
}

- (BOOL)gestureRecognizer:(id)first shouldRecognizeSimultaneouslyWithGestureRecognizer:(id)second {
	if ([gOurRecognizers containsObject:first] || [gOurRecognizers containsObject:second]) {
		return YES;
	}
	return %orig;
}

- (BOOL)gestureRecognizerShouldBegin:(id)recognizer {
	if ([gOurRecognizers containsObject:recognizer] && HSScreenState() == 0) {
		return NO;
	}
	return %orig;
}

%end

#pragma mark - Preferences change

static void HSOnPrefsChanged(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
	HSLoadPrefs();
}

%ctor {
	gOurRecognizers = [NSMutableArray array];
	HSLoadPrefs();

	CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
		(CFNotificationCallback)HSOnPrefsChanged, kHSChanged, NULL,
		CFNotificationSuspensionBehaviorDeliverImmediately);

	NSLog(@"[HomeSense] loaded (enabled=%d, single=%ld, double=%ld, long=%ld, hold=%ld)",
		gEnabled, (long)gSingleTap, (long)gDoubleTap, (long)gLongPress, (long)gTapAndHold);
}
