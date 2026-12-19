// PlanetLock — planetary lock screen (rootless, iOS 15+, arm64)
//
// Everything is drawn with Core Graphics in a single, non-interactive view:
//   * central planet, painted with the current battery level (ring + digits);
//   * one satellite per lock screen notification, orbiting on dashed rings;
//   * a seeded starfield that twinkles and shifts with the gyroscope;
//   * slowly rotating orbits and a soft corona behind the planet.

#import "PLPlanetView.h"

#import <QuartzCore/QuartzCore.h>
#import <CoreMotion/CoreMotion.h>
#import <math.h>
#import <objc/runtime.h>

#pragma mark - Preferences

static NSString *const kPLDomain = @"com.bord133122.planetlock";

static BOOL gPLEnabled = YES;
static CGFloat gPLScale = 1.0;
static CGFloat gPLVertical = 0.46;
static BOOL gPLStars = YES;

static id PLPref(NSString *key) {
	return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,
	                                                   (__bridge CFStringRef)kPLDomain));
}

static void PLLoadPrefs(void) {
	CFPreferencesAppSynchronize((__bridge CFStringRef)kPLDomain);

	id value = PLPref(@"Enabled");
	gPLEnabled = value ? [value boolValue] : YES;

	value = PLPref(@"Scale");
	gPLScale = value ? MAX(0.4, MIN(1.8, [value doubleValue])) : 1.0;

	value = PLPref(@"VerticalPosition");
	gPLVertical = value ? MAX(0.12, MIN(0.9, [value doubleValue])) : 0.46;

	value = PLPref(@"ShowStars");
	gPLStars = value ? [value boolValue] : YES;
}

#pragma mark - Geometry helpers

static CGFloat PLClamp(CGFloat v, CGFloat lo, CGFloat hi) {
	return v < lo ? lo : (v > hi ? hi : v);
}

static CGColorRef PLCreateColor(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
	CGFloat components[4] = { r, g, b, a };
	CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
	CGColorRef color = CGColorCreate(space, components);
	CGColorSpaceRelease(space);
	return color;
}

static UIColor *PLBatteryColor(CGFloat level, BOOL charging) {
	if (charging) return [UIColor colorWithRed:0.40 green:0.86 blue:1.00 alpha:1.0];
	if (level > 0.50) return [UIColor colorWithRed:0.36 green:0.88 blue:0.56 alpha:1.0];
	if (level > 0.20) return [UIColor colorWithRed:1.00 green:0.73 blue:0.28 alpha:1.0];
	return [UIColor colorWithRed:1.00 green:0.37 blue:0.38 alpha:1.0];
}

#pragma mark - Star model

typedef struct {
	float x, y;       // 0..1 in scene space
	float radius;
	float brightness;
	float depth;      // 0..1, parallax strength
	float phase;      // twinkle phase
} PLStar;

enum { kPLStarCount = 120 };

#pragma mark - Notification probing

// Lock screen notifications live in SBLockScreenNotificationListController,
// a child of the lock screen controller. Class names are private, so the
// controller is located by name at runtime and several data sources are tried
// before falling back to counting notification view controllers.
static UIViewController *PLFindNotificationController(UIViewController *vc, int depth) {
	if (!vc || depth > 6) return nil;

	NSString *name = NSStringFromClass(vc.class).lowercaseString;
	if ([name containsString:@"notification"] &&
	    ![name containsString:@"presentation"] &&
	    [vc isViewLoaded] && vc.view.subviews.count > 0) {
		return vc;
	}

	for (UIViewController *child in vc.childViewControllers) {
		UIViewController *found = PLFindNotificationController(child, depth + 1);
		if (found) return found;
	}
	return nil;
}

static void PLWalkViews(UIView *view, int depth, void (^block)(UIView *view)) {
	if (!view || depth > 8) return;
	block(view);
	for (UIView *sub in view.subviews) {
		PLWalkViews(sub, depth + 1, block);
	}
}

static NSInteger PLCountFromNotificationController(UIViewController *vc) {
	if (!vc) return 0;

	NSArray *keys = @[ @"_notificationRequests", @"notificationRequests",
	                   @"_requests", @"requests", @"_bulletinRequests" ];
	for (NSString *key in keys) {
		id value = nil;
		@try {
			value = [vc valueForKey:key];
		} @catch (__unused NSException *e) {
			value = nil;
		}
		if ([value isKindOfClass:[NSArray class]]) return (NSInteger)[(NSArray *)value count];
		if ([value isKindOfClass:[NSSet class]]) return (NSInteger)[(NSSet *)value count];
	}

	@try {
		id model = [vc valueForKey:@"_model"];
		for (NSString *key in keys) {
			id value = [model valueForKey:key];
			if ([value isKindOfClass:[NSArray class]]) return (NSInteger)[(NSArray *)value count];
		}
	} @catch (__unused NSException *e) {
	}

	__block NSInteger count = 0;
	PLWalkViews(vc.view, 0, ^(UIView *view) {
		NSString *name = NSStringFromClass(view.class);
		if ([name containsString:@"NotificationViewController"] &&
		    ![name containsString:@"List"]) {
			count++;
		}
	});
	return count;
}

#pragma mark - Planet view

@interface PLPlanetView () {
	PLStar _stars[kPLStarCount];
	CGFloat _time;
	CGFloat _tiltX;
	CGFloat _tiltY;
	CGFloat _targetTiltX;
	CGFloat _targetTiltY;
	CGFloat _batteryLevel;
	BOOL _charging;
	NSInteger _notifications;
	NSTimeInterval _lastFrame;
	NSTimeInterval _lastNotificationCheck;
	BOOL _active;
	CADisplayLink *_link;
	CMMotionManager *_motion;
	__weak UIViewController *_host;
}
@end

@implementation PLPlanetView

#pragma mark Lifecycle

- (instancetype)initWithFrame:(CGRect)frame {
	self = [super initWithFrame:frame];
	if (self) {
		self.opaque = NO;
		self.backgroundColor = [UIColor clearColor];
		self.userInteractionEnabled = NO;
		self.clipsToBounds = NO;
		self.layer.allowsGroupOpacity = YES;

		PLLoadPrefs();
		_batteryLevel = 1.0;
		[self pl_setupStars];
		[self pl_setupBatteryObserving];
	}
	return self;
}

- (void)willMoveToWindow:(UIWindow *)newWindow {
	[super willMoveToWindow:newWindow];
	if (!newWindow) [self pl_setActive:NO];
}

- (void)dealloc {
	[_link invalidate];
	[_motion stopDeviceMotionUpdates];
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)pl_setupStars {
	for (int i = 0; i < kPLStarCount; i++) {
		// A slight radial bias makes the field denser around the planet.
		CGFloat angle = (CGFloat)arc4random_uniform(10000) / 10000.0 * (CGFloat)M_PI * 2.0;
		CGFloat radius = sqrt((CGFloat)arc4random_uniform(10000) / 10000.0) * 0.5;
		_stars[i].x = 0.5 + cos(angle) * radius;
		_stars[i].y = 0.5 + sin(angle) * radius;
		_stars[i].radius = 0.6 + (CGFloat)arc4random_uniform(1000) / 1000.0 * 1.6;
		_stars[i].brightness = 0.25 + (CGFloat)arc4random_uniform(1000) / 1000.0 * 0.65;
		_stars[i].depth = 0.3 + (CGFloat)arc4random_uniform(1000) / 1000.0 * 0.7;
		_stars[i].phase = (CGFloat)arc4random_uniform(6283) / 1000.0;
	}
}

- (void)pl_setupBatteryObserving {
	UIDevice *device = [UIDevice currentDevice];
	device.batteryMonitoringEnabled = YES;
	_batteryLevel = device.batteryLevel >= 0 ? device.batteryLevel : 1.0;
	_charging = (device.batteryState == UIDeviceBatteryStateCharging ||
	             device.batteryState == UIDeviceBatteryStateFull);

	NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
	[center addObserver:self selector:@selector(pl_batteryChanged:)
	               name:UIDeviceBatteryLevelDidChangeNotification object:nil];
	[center addObserver:self selector:@selector(pl_batteryChanged:)
	               name:UIDeviceBatteryStateDidChangeNotification object:nil];
}

- (void)pl_batteryChanged:(NSNotification *)note {
	UIDevice *device = [UIDevice currentDevice];
	_batteryLevel = device.batteryLevel >= 0 ? device.batteryLevel : 1.0;
	_charging = (device.batteryState == UIDeviceBatteryStateCharging ||
	             device.batteryState == UIDeviceBatteryStateFull);
	[self setNeedsDisplay];
}

#pragma mark Public control

- (void)pl_bindToHost:(UIViewController *)host {
	_host = host;
}

- (void)pl_layoutInHost {
	CGRect bounds = self.superview.bounds;
	if (CGRectIsEmpty(bounds)) return;

	CGFloat size = MIN(bounds.size.width * 0.62f, 220.0f) * gPLScale;
	CGFloat centerX = CGRectGetMidX(bounds);
	CGFloat centerY = bounds.size.height * gPLVertical;

	self.bounds = CGRectMake(0, 0, size, size);
	self.center = CGPointMake(centerX, centerY);
}

- (void)pl_reloadPrefs {
	PLLoadPrefs();
	if (_active) {
		self.hidden = !gPLEnabled;
		if (gPLEnabled) {
			[self pl_layoutInHost];
			[self pl_startAnimating];
		} else {
			[self pl_stopAnimating];
		}
	}
	[self setNeedsDisplay];
}

- (void)pl_setActive:(BOOL)active {
	if (_active == active) {
		if (active && gPLEnabled) [self setNeedsDisplay];
		return;
	}
	_active = active;

	if (active) {
		self.hidden = !gPLEnabled;
		[self pl_refreshNotifications];
		if (gPLEnabled) [self pl_startAnimating];
	} else {
		[self pl_stopAnimating];
		self.hidden = YES;
	}
}

- (void)pl_startAnimating {
	if (!_link) {
		_link = [CADisplayLink displayLinkWithTarget:self selector:@selector(pl_tick)];
		if ([_link respondsToSelector:@selector(setPreferredFramesPerSecond:)]) {
			_link.preferredFramesPerSecond = 30;
		}
		[_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
	}
	_link.paused = NO;

	if (!_motion) _motion = [[CMMotionManager alloc] init];
	if (_motion.isDeviceMotionAvailable && !_motion.isDeviceMotionActive) {
		_motion.deviceMotionUpdateInterval = 1.0 / 30.0;
		__weak __typeof(self) weakSelf = self;
		[_motion startDeviceMotionUpdatesUsingReferenceFrame:CMAttitudeReferenceFrameXArbitraryZVertical
		                                           toQueue:[NSOperationQueue mainQueue]
		                                       withHandler:^(CMDeviceMotion *motion, NSError *error) {
			__strong __typeof(weakSelf) self = weakSelf;
			if (!self || !motion) {
				return;
			}
			// Roll drives the horizontal parallax, pitch the vertical one.
			CGFloat roll = PLClamp((CGFloat)motion.attitude.roll, -0.9f, 0.9f);
			CGFloat pitch = PLClamp((CGFloat)motion.attitude.pitch, -0.6f, 0.9f);
			self->_targetTiltX = roll / 0.9f;
			self->_targetTiltY = (pitch - 0.35f) / 0.9f;
		}];
	}
}

- (void)pl_stopAnimating {
	_link.paused = YES;
	[_motion stopDeviceMotionUpdates];
}

- (void)pl_refreshNotifications {
	_lastNotificationCheck = CACurrentMediaTime();
	_notifications = PLCountFromNotificationController(PLFindNotificationController(_host, 0));
}

#pragma mark Frame driver

- (void)pl_tick {
	NSTimeInterval now = CACurrentMediaTime();
	NSTimeInterval delta = _lastFrame > 0 ? now - _lastFrame : 1.0 / 30.0;
	_lastFrame = now;
	delta = PLClamp(delta, 0.0, 0.1);
	_time += delta;

	// Smooth the gyroscope so the scene drifts instead of snapping.
	_tiltX += (_targetTiltX - _tiltX) * 0.12;
	_tiltY += (_targetTiltY - _tiltY) * 0.12;

	if (now - _lastNotificationCheck > 1.0) {
		[self pl_refreshNotifications];
	}

	[self setNeedsDisplay];
}

#pragma mark Drawing

- (void)drawRect:(CGRect)rect {
	CGContextRef ctx = UIGraphicsGetCurrentContext();
	if (!ctx) return;

	CGRect bounds = self.bounds;
	CGFloat size = MIN(bounds.size.width, bounds.size.height);
	if (size <= 0) return;

	CGPoint center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
	CGFloat planetRadius = size * 0.15f;
	CGFloat flatten = 0.52f;

	UIColor *planetColor = PLBatteryColor(_batteryLevel, _charging);
	CGFloat level = PLClamp(_batteryLevel, 0.0f, 1.0f);

	if (gPLStars) {
		[self pl_drawStarsInContext:ctx center:center size:size];
	}
	[self pl_drawCoronaInContext:ctx center:center size:size color:planetColor];
	[self pl_drawOrbitsInContext:ctx center:center size:size flatten:flatten];
	[self pl_drawSatellitesInContext:ctx center:center size:size flatten:flatten];
	[self pl_drawPlanetInContext:ctx center:center radius:planetRadius level:level color:planetColor];
}

- (void)pl_drawStarsInContext:(CGContextRef)ctx center:(CGPoint)center size:(CGFloat)size {
	CGFloat parallaxX = _tiltX * 16.0f;
	CGFloat parallaxY = _tiltY * 16.0f;

	for (int i = 0; i < kPLStarCount; i++) {
		PLStar star = _stars[i];
		CGFloat twinkle = 0.55f + 0.45f * sinf((float)(_time * 0.9f + star.phase));
		CGFloat alpha = star.brightness * twinkle;
		CGFloat x = center.x + (star.x - 0.5f) * size + parallaxX * star.depth;
		CGFloat y = center.y + (star.y - 0.5f) * size + parallaxY * star.depth;

		CGContextSetFillColorWithColor(ctx, PLCreateColor(1.0, 1.0, 1.0, alpha));
		CGContextFillEllipseInRect(ctx, CGRectMake(x, y, star.radius, star.radius));
	}
}

- (void)pl_drawCoronaInContext:(CGContextRef)ctx center:(CGPoint)center size:(CGFloat)size color:(UIColor *)color {
	CGFloat pulse = 0.10f + 0.03f * sinf((float)(_time * 0.7f));
	CGColorRef inner = [color colorWithAlphaComponent:pulse].CGColor;
	CGColorRef outer = [color colorWithAlphaComponent:0.0f].CGColor;
	CGColorRef colors[2] = { inner, outer };
	CGGradientRef gradient = CGGradientCreateWithColors(NULL, (__bridge CFArrayRef)@[ (__bridge id)inner, (__bridge id)outer ], NULL);
	if (gradient) {
		CGContextDrawRadialGradient(ctx, gradient, center, 0,
		                            center, size * 0.48f, 0);
		CGGradientRelease(gradient);
	}
	(void)colors;
}

- (void)pl_drawOrbitsInContext:(CGContextRef)ctx center:(CGPoint)center size:(CGFloat)size flatten:(CGFloat)flatten {
	CGFloat rotation = _tiltX * 0.12f;

	CGContextSaveGState(ctx);
	CGContextTranslateCTM(ctx, center.x, center.y);
	CGContextRotateCTM(ctx, rotation);

	for (int i = 0; i < 3; i++) {
		CGFloat rx = size * (0.27f + i * 0.07f);
		CGFloat ry = rx * flatten;
		CGRect ellipse = CGRectMake(-rx, -ry, 2 * rx, 2 * ry);

		CGContextSetLineDash(ctx, 0, NULL, 0);
		CGContextSetLineWidth(ctx, 0.8f);
		CGContextSetStrokeColorWithColor(ctx, PLCreateColor(1, 1, 1, 0.10f));
		CGContextStrokeEllipseInRect(ctx, ellipse);

		// A brighter arc slides along each ring, so the orbits read as moving.
		CGFloat start = _time * (0.55f - i * 0.12f) + i * 2.1f;
		CGContextSetLineWidth(ctx, 1.5f);
		CGContextSetStrokeColorWithColor(ctx, PLCreateColor(1, 1, 1, 0.30f));
		CGContextMoveToPoint(ctx, rx * cosf((float)start), ry * sinf((float)start));
		for (int step = 1; step <= 28; step++) {
			CGFloat a = start + 0.95f * step / 28.0f;
			CGContextAddLineToPoint(ctx, rx * cosf((float)a), ry * sinf((float)a));
		}
		CGContextStrokePath(ctx);
	}

	CGContextRestoreGState(ctx);
}

- (void)pl_drawSatellitesInContext:(CGContextRef)ctx center:(CGPoint)center size:(CGFloat)size flatten:(CGFloat)flatten {
	NSInteger count = MIN(_notifications, 7);
	if (count <= 0) return;

	CGFloat rotation = _tiltX * 0.12f;
	CGFloat cosRot = cosf((float)rotation);
	CGFloat sinRot = sinf((float)rotation);

	for (NSInteger i = 0; i < count; i++) {
		CGFloat ring = size * (0.27f + (i % 3) * 0.07f);
		CGFloat ry = ring * flatten;
		CGFloat speed = 0.55f - (CGFloat)(i % 3) * 0.12f;
		CGFloat angle = _time * speed + i * (CGFloat)M_PI * 2.0f / MAX((CGFloat)count, 1.0f);

		UIColor *tint = [UIColor colorWithRed:0.85 green:0.94 blue:1.0 alpha:1.0];
		if (i % 4 == 3) tint = [UIColor colorWithRed:1.0 green:0.86 blue:0.55 alpha:1.0];

		// Comet trail behind the satellite.
		for (int tail = 3; tail >= 1; tail--) {
			CGFloat a = angle - tail * 0.07f;
			CGFloat x = ring * cosf((float)a);
			CGFloat y = ry * sinf((float)a);
			CGFloat px = center.x + x * cosRot - y * sinRot;
			CGFloat py = center.y + x * sinRot + y * cosRot;
			CGFloat alpha = 0.10f * (1.0f - tail / 4.0f);
			CGContextSetFillColorWithColor(ctx, [tint colorWithAlphaComponent:alpha].CGColor);
			CGContextFillEllipseInRect(ctx, CGRectMake(px - 1.4f, py - 1.4f, 2.8f, 2.8f));
		}

		CGFloat x = ring * cosf((float)angle);
		CGFloat y = ry * sinf((float)angle);
		CGFloat px = center.x + x * cosRot - y * sinRot;
		CGFloat py = center.y + x * sinRot + y * cosRot;

		CGContextSetFillColorWithColor(ctx, [tint colorWithAlphaComponent:0.22f].CGColor);
		CGContextFillEllipseInRect(ctx, CGRectMake(px - 6.0f, py - 6.0f, 12.0f, 12.0f));
		CGContextSetFillColorWithColor(ctx, [tint colorWithAlphaComponent:0.95f].CGColor);
		CGContextFillEllipseInRect(ctx, CGRectMake(px - 2.6f, py - 2.6f, 5.2f, 5.2f));
	}
}

- (void)pl_drawPlanetInContext:(CGContextRef)ctx center:(CGPoint)center radius:(CGFloat)radius level:(CGFloat)level color:(UIColor *)color {
	CGFloat r = 0, g = 0, b = 0, a = 1;
	[color getRed:&r green:&g blue:&b alpha:&a];

	// Soft outer glow.
	CGContextSaveGState(ctx);
	CGContextSetShadowWithColor(ctx, CGSizeZero, radius * 0.8f,
	                            [color colorWithAlphaComponent:0.55f].CGColor);
	CGContextSetFillColorWithColor(ctx, [color colorWithAlphaComponent:0.85f].CGColor);
	CGContextFillEllipseInRect(ctx, CGRectMake(center.x - radius, center.y - radius,
	                                           radius * 2, radius * 2));
	CGContextRestoreGState(ctx);

	// Lit sphere: bright highlight towards the top-left.
	CGRect planetRect = CGRectMake(center.x - radius, center.y - radius, radius * 2, radius * 2);
	CGContextSaveGState(ctx);
	CGContextAddEllipseInRect(ctx, planetRect);
	CGContextClip(ctx);

	CGGradientRef gradient = CGGradientCreateWithColors(NULL,
		(__bridge CFArrayRef)@[ (id)[UIColor colorWithRed:MIN(1.0, r * 0.5 + 0.45)
		                                             green:MIN(1.0, g * 0.5 + 0.45)
		                                              blue:MIN(1.0, b * 0.5 + 0.45)
		                                             alpha:1.0].CGColor,
		                        (id)color.CGColor,
		                        (id)[UIColor colorWithRed:r * 0.35 green:g * 0.35 blue:b * 0.35
		                                             alpha:1.0].CGColor ],
		NULL);
	if (gradient) {
		CGContextDrawRadialGradient(ctx, gradient,
		                            CGPointMake(center.x - radius * 0.35f, center.y - radius * 0.35f),
		                            0, center, radius * 1.25f, 0);
		CGGradientRelease(gradient);
	}

	// Subtle gas bands, drifting slowly.
	CGContextSaveGState(ctx);
	CGContextTranslateCTM(ctx, center.x, center.y);
	CGContextRotateCTM(ctx, _tiltX * 0.18f);
	for (int i = 0; i < 3; i++) {
		CGFloat y = radius * (-0.45f + i * 0.40f + 0.05f * sinf((float)(_time * 0.5f + i)));
		CGContextSetFillColorWithColor(ctx, PLCreateColor(0, 0, 0, 0.10f));
		CGContextFillRect(ctx, CGRectMake(-radius, y, radius * 2, radius * 0.17f));
	}
	CGContextRestoreGState(ctx);

	// Night side shading.
	CGColorRef inner = PLCreateColor(0, 0, 0, 0.0f);
	CGColorRef outer = PLCreateColor(0, 0, 0, 0.35f);
	CGGradientRef shade = CGGradientCreateWithColors(NULL,
		(__bridge CFArrayRef)@[ (__bridge id)inner, (__bridge id)outer ], NULL);
	if (shade) {
		CGContextDrawRadialGradient(ctx, shade,
		                            CGPointMake(center.x + radius * 0.55f, center.y + radius * 0.55f),
		                            0, center, radius * 1.4f, 0);
		CGGradientRelease(shade);
	}
	CGContextRestoreGState(ctx);

	// Battery ring.
	CGFloat ringRadius = radius + 7.0f;
	CGContextSetLineWidth(ctx, 3.0f);
	CGContextSetLineCap(ctx, kCGLineCapRound);
	CGContextSetStrokeColorWithColor(ctx, PLCreateColor(1, 1, 1, 0.16f));
	CGContextAddArc(ctx, center.x, center.y, ringRadius, 0, (CGFloat)M_PI * 2, 0);
	CGContextStrokePath(ctx);

	CGFloat pulse = _charging ? (0.65f + 0.35f * sinf((float)(_time * 3.0f))) : 1.0f;
	CGContextSetStrokeColorWithColor(ctx, [color colorWithAlphaComponent:pulse].CGColor);
	CGContextAddArc(ctx, center.x, center.y, ringRadius,
	                -(CGFloat)M_PI_2, -(CGFloat)M_PI_2 + (CGFloat)M_PI * 2.0f * level, 0);
	CGContextStrokePath(ctx);

	// Battery percentage inside the planet.
	NSString *text = _batteryLevel < 0.0f
		? @"--"
		: [NSString stringWithFormat:@"%d", (int)lroundf((float)level * 100.0f)];

	UIFont *font = [UIFont monospacedDigitSystemFontOfSize:radius * 0.82f
	                                                weight:UIFontWeightBold];
	NSDictionary *shadowAttrs = @{
		NSFontAttributeName: font,
		NSForegroundColorAttributeName: [UIColor colorWithWhite:0.0f alpha:0.45f]
	};
	NSDictionary *attrs = @{
		NSFontAttributeName: font,
		NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0f alpha:0.96f]
	};

	CGSize textSize = [text sizeWithAttributes:attrs];
	CGRect textRect = CGRectMake(center.x - textSize.width / 2.0f,
	                             center.y - textSize.height / 2.0f,
	                             textSize.width, textSize.height);
	[text drawInRect:CGRectOffset(textRect, 0, 1.0f) withAttributes:shadowAttrs];
	[text drawInRect:textRect withAttributes:attrs];

	// Charging bolt.
	if (_charging) {
		CGContextSaveGState(ctx);
		CGPoint p = CGPointMake(center.x + ringRadius * 0.72f, center.y - ringRadius * 0.72f);
		CGContextMoveToPoint(ctx, p.x + 1.0f, p.y - 5.0f);
		CGContextAddLineToPoint(ctx, p.x - 3.5f, p.y + 1.0f);
		CGContextAddLineToPoint(ctx, p.x, p.y + 1.0f);
		CGContextAddLineToPoint(ctx, p.x - 1.0f, p.y + 5.0f);
		CGContextAddLineToPoint(ctx, p.x + 3.5f, p.y - 1.0f);
		CGContextAddLineToPoint(ctx, p.x, p.y - 1.0f);
		CGContextClosePath(ctx);
		CGContextSetFillColorWithColor(ctx, [UIColor colorWithWhite:1.0f alpha:0.9f].CGColor);
		CGContextFillPath(ctx);
		CGContextRestoreGState(ctx);
	}
}

@end
