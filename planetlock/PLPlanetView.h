// PlanetLock — planetary lock screen for iPhone 7 Plus (iOS 15.x, rootless)
//
// PLPlanetView is a self-contained, non-interactive canvas that draws a tiny
// solar system on top of the lock screen: a planet painted with the current
// battery level, notification satellites on rotating orbits, a twinkling
// starfield and a parallax response to the gyroscope.

#import <UIKit/UIKit.h>

@interface PLPlanetView : UIView

// Attach/detach the canvas. While inactive the display link and the motion
// manager are stopped, so nothing runs in the background.
- (void)pl_setActive:(BOOL)active;

// Remember the lock screen controller so notification info can be probed.
- (void)pl_bindToHost:(UIViewController *)host;

// Recompute frame from the host view bounds and the preference values.
- (void)pl_layoutInHost;

// Re-read com.bord133122.planetlock preferences without a respring.
- (void)pl_reloadPrefs;

@end
