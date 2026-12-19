// BootConsole — a fake Linux boot console for the respring screen.
//
// SpringBoard is restarted on every respring. As soon as the new process has a
// window scene we put a full-screen terminal window above everything, print a
// few kernel-looking lines, reveal an ASCII Apple logo and type the welcome
// message. The overlay ignores touches and removes itself after a short hold.
//
// Tested target: iPhone 7 Plus (iPhone9,2), iOS 15.x, palera1n rootless.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <sys/sysctl.h>

#pragma mark - Preferences

static NSString *const kBCDomain = @"com.bord133122.bootconsole";
static CFStringRef const kBCPrefsChanged = CFSTR("com.bord133122.bootconsole/prefsChanged");
static CFStringRef const kBCRespring = CFSTR("com.bord133122.bootconsole/respring");

static BOOL gEnabled = YES;
static BOOL gShowCommands = YES;
static BOOL gShowLogo = YES;
static BOOL gSkipFirstBoot = NO;
static NSInteger gColorIndex = 0;      // 0 green, 1 white, 2 amber, 3 cyan, 4 purple
static NSInteger gSpeed = 1;           // 0 fast, 1 normal, 2 slow
static NSInteger gHoldSeconds = 2;
static NSString *gMessage = @"Welcome back, root.";

static id BCCopyPref(NSString *key) {
	return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,
		(__bridge CFStringRef)kBCDomain));
}

static NSInteger BCIntPref(NSString *key, NSInteger fallback, NSInteger min, NSInteger max) {
	id value = BCCopyPref(key);
	if (![value isKindOfClass:[NSNumber class]]) return fallback;
	NSInteger raw = [value integerValue];
	if (raw < min) return min;
	if (raw > max) return max;
	return raw;
}

static void BCLoadPrefs(void) {
	CFPreferencesAppSynchronize((__bridge CFStringRef)kBCDomain);

	id value = BCCopyPref(@"Enabled");
	gEnabled = value ? [value boolValue] : YES;

	value = BCCopyPref(@"ShowCommands");
	gShowCommands = value ? [value boolValue] : YES;

	value = BCCopyPref(@"ShowLogo");
	gShowLogo = value ? [value boolValue] : YES;

	value = BCCopyPref(@"SkipFirstBoot");
	gSkipFirstBoot = value ? [value boolValue] : NO;

	gColorIndex = BCIntPref(@"TextColor", 0, 0, 4);
	gSpeed = BCIntPref(@"Speed", 1, 0, 2);
	gHoldSeconds = BCIntPref(@"HoldSeconds", 2, 1, 8);

	value = BCCopyPref(@"FinalMessage");
	if ([value isKindOfClass:[NSString class]] && [value length] > 0) {
		gMessage = value;
	} else {
		gMessage = @"Welcome back, root.";
	}
}

static UIColor *BCTextColor(void) {
	switch (gColorIndex) {
		case 1: return [UIColor colorWithRed:0.96 green:0.96 blue:0.98 alpha:1.0];
		case 2: return [UIColor colorWithRed:1.00 green:0.69 blue:0.00 alpha:1.0];
		case 3: return [UIColor colorWithRed:0.35 green:0.78 blue:0.98 alpha:1.0];
		case 4: return [UIColor colorWithRed:0.75 green:0.36 blue:0.95 alpha:1.0];
		default: return [UIColor colorWithRed:0.20 green:1.00 blue:0.40 alpha:1.0];
	}
}

static NSTimeInterval BCLineInterval(void) {
	switch (gSpeed) {
		case 0: return 0.026;
		case 2: return 0.085;
		default: return 0.048;
	}
}

static NSTimeInterval BCTypingInterval(void) {
	switch (gSpeed) {
		case 0: return 0.018;
		case 2: return 0.070;
		default: return 0.038;
	}
}

#pragma mark - Device info

static NSString *BCDeviceModel(void) {
	char machine[64] = {0};
	size_t size = sizeof(machine);
	if (sysctlbyname("hw.machine", machine, &size, NULL, 0) != 0) {
		return @"iPhone";
	}
	NSString *identifier = [NSString stringWithUTF8String:machine];

	NSDictionary *names = @{
		@"iPhone9,1": @"iPhone 7",
		@"iPhone9,2": @"iPhone 7 Plus",
		@"iPhone9,3": @"iPhone 7",
		@"iPhone9,4": @"iPhone 7 Plus",
		@"iPhone10,1": @"iPhone 8",
		@"iPhone10,2": @"iPhone 8 Plus",
		@"iPhone10,4": @"iPhone 8",
		@"iPhone10,5": @"iPhone 8 Plus",
		@"iPhone8,1": @"iPhone 6s",
		@"iPhone8,2": @"iPhone 6s Plus",
		@"iPhone8,4": @"iPhone SE",
		@"iPhone12,1": @"iPhone 11",
		@"iPhone12,3": @"iPhone 11 Pro",
		@"iPhone12,5": @"iPhone 11 Pro Max",
	};
	NSString *friendly = names[identifier];
	if (friendly) return [NSString stringWithFormat:@"%@ (%@)", friendly, identifier];
	return identifier.length ? identifier : @"iPhone";
}

#pragma mark - Console window

@interface BCConsoleWindow : UIWindow
@end

@implementation BCConsoleWindow
// Touches go straight through to SpringBoard. The console is display-only.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
	return nil;
}
@end

#pragma mark - Console view controller

@interface BCConsoleViewController : UIViewController
@property (nonatomic, strong) UILabel *logLabel;
@property (nonatomic, strong) UILabel *logoLabel;
@property (nonatomic, strong) UILabel *messageLabel;
@property (nonatomic, strong) NSMutableArray<NSString *> *lines;
@property (nonatomic, strong) NSMutableArray<NSString *> *printed;
@property (nonatomic, assign) NSInteger lineIndex;
@property (nonatomic, strong) NSString *typedMessage;
@property (nonatomic, assign) NSInteger charIndex;
@property (nonatomic, strong) NSTimer *lineTimer;
@property (nonatomic, strong) NSTimer *typingTimer;
@property (nonatomic, strong) NSTimer *blinkTimer;
@property (nonatomic, assign) BOOL cursorOn;
@property (nonatomic, assign) BOOL consoleCursor;
@property (nonatomic, assign) BOOL blinking;
- (void)start;
@end

static UIWindow *gConsoleWindow = nil;
static BOOL gConsoleShown = NO;

@implementation BCConsoleViewController

- (instancetype)init {
	self = [super init];
	if (self) {
		_lines = [NSMutableArray array];
		_printed = [NSMutableArray array];
	}
	return self;
}

- (BOOL)prefersStatusBarHidden {
	return YES;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
	return YES;
}

- (UIStatusBarStyle)preferredStatusBarStyle {
	return UIStatusBarStyleLightContent;
}

- (void)viewDidLoad {
	[super viewDidLoad];

	self.view.backgroundColor = [UIColor blackColor];

	CGFloat width = UIScreen.mainScreen.bounds.size.width;
	CGFloat fontSize = MAX(9.0, MIN(15.0, (width - 32.0) / 34.5));
	UIFont *mono = [UIFont fontWithName:@"Menlo" size:fontSize];
	if (!mono) mono = [UIFont monospacedSystemFontOfSize:fontSize weight:UIFontWeightRegular];

	self.logLabel = [[UILabel alloc] initWithFrame:CGRectZero];
	self.logLabel.numberOfLines = 0;
	self.logLabel.translatesAutoresizingMaskIntoConstraints = NO;
	self.logLabel.textColor = BCTextColor();

	self.logoLabel = [[UILabel alloc] initWithFrame:CGRectZero];
	self.logoLabel.numberOfLines = 0;
	self.logoLabel.textAlignment = NSTextAlignmentCenter;
	self.logoLabel.translatesAutoresizingMaskIntoConstraints = NO;
	self.logoLabel.alpha = 0.0;
	self.logoLabel.hidden = YES;

	self.messageLabel = [[UILabel alloc] initWithFrame:CGRectZero];
	self.messageLabel.numberOfLines = 0;
	self.messageLabel.translatesAutoresizingMaskIntoConstraints = NO;
	self.messageLabel.hidden = YES;

	UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
		self.logLabel, self.logoLabel, self.messageLabel
	]];
	stack.axis = UILayoutConstraintAxisVertical;
	stack.alignment = UIStackViewAlignmentFill;
	stack.spacing = 14.0;
	stack.translatesAutoresizingMaskIntoConstraints = NO;
	[self.view addSubview:stack];

	UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
	[NSLayoutConstraint activateConstraints:@[
		[stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:28.0],
		[stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16.0],
		[stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16.0],
		[stack.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor constant:-16.0],
	]];
}

- (void)dealloc {
	[self stopTimers];
}

- (void)stopTimers {
	[self.lineTimer invalidate];
	[self.typingTimer invalidate];
	[self.blinkTimer invalidate];
	self.lineTimer = nil;
	self.typingTimer = nil;
	self.blinkTimer = nil;
}

#pragma mark Content

- (NSArray<NSString *> *)buildLines {
	NSMutableArray *texts = [NSMutableArray arrayWithArray:@[
		@"BootConsole 1.0.0 (rootless, tty1)",
		@"Linux 5.15.0-palera1n #1 SMP PREEMPT",
		@"CPU: Apple A10 Fusion (4 cores)",
		[NSString stringWithFormat:@"Machine: %@", BCDeviceModel()],
		@"Memory: 2896 MB available, 13 GB disk",
		@"palera1n: checkm8 exploit armed",
		@"/dev/disk0s1s1 mounted on / (ro)",
		@"/dev/disk0s1s2 mounted on /private/var",
		@"bootstrap: mounting /var/jb",
		@"ellekit: substrate compatibility up",
		@"launchd: spawned 214 services",
		@"SpringBoard: connecting to window server",
		@"SpringBoard: restoring icon layout",
		@"rootfs: remount complete",
		@"init: boot sequence complete",
		@"login: root (automatic)",
	]];

	NSTimeInterval stamp = 0.0;
	NSMutableArray *lines = [NSMutableArray array];
	for (NSString *text in texts) {
		stamp += 0.00015 + ((arc4random_uniform(700) + 80) / 1000000.0);
		[lines addObject:[NSString stringWithFormat:@"[%12.6f] %@", stamp, text]];
	}
	return lines;
}

- (NSAttributedString *)attributedLog {
	CGFloat width = UIScreen.mainScreen.bounds.size.width;
	CGFloat fontSize = MAX(9.0, MIN(15.0, (width - 32.0) / 34.5));
	UIFont *mono = [UIFont fontWithName:@"Menlo" size:fontSize];
	if (!mono) mono = [UIFont monospacedSystemFontOfSize:fontSize weight:UIFontWeightRegular];

	UIColor *main = BCTextColor();
	UIColor *dim = [main colorWithAlphaComponent:0.55];
	NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
	paragraph.lineSpacing = 1.0;

	NSDictionary *mainAttrs = @{
		NSFontAttributeName: mono,
		NSForegroundColorAttributeName: main,
		NSParagraphStyleAttributeName: paragraph,
	};
	NSDictionary *dimAttrs = @{
		NSFontAttributeName: mono,
		NSForegroundColorAttributeName: dim,
		NSParagraphStyleAttributeName: paragraph,
	};

	NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
	for (NSString *line in self.printed) {
		[out appendAttributedString:[[NSAttributedString alloc] initWithString:line attributes:mainAttrs]];
		if (line.length > 14) {
			[out addAttributes:dimAttrs range:NSMakeRange(0, 14)];
		}
		[out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:mainAttrs]];
	}
	NSString *cursor = self.consoleCursor && self.cursorOn ? @"█" : @" ";
	[out appendAttributedString:[[NSAttributedString alloc] initWithString:cursor attributes:mainAttrs]];
	return out;
}

- (void)renderLog {
	self.logLabel.attributedText = [self attributedLog];
}

- (void)renderMessage {
	if (self.messageLabel.hidden) return;

	CGFloat width = UIScreen.mainScreen.bounds.size.width;
	CGFloat base = MAX(9.0, MIN(15.0, (width - 32.0) / 34.5));
	CGFloat fontSize = base * 1.55;
	UIFont *font = [UIFont fontWithName:@"Menlo-Bold" size:fontSize];
	if (!font) font = [UIFont monospacedSystemFontOfSize:fontSize weight:UIFontWeightBold];

	UIColor *color = BCTextColor();
	NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
	paragraph.lineSpacing = 2.0;
	NSDictionary *attrs = @{
		NSFontAttributeName: font,
		NSForegroundColorAttributeName: color,
		NSParagraphStyleAttributeName: paragraph,
	};

	NSString *cursor = self.cursorOn ? @"█" : @" ";
	NSString *text = [NSString stringWithFormat:@"%@%@", self.typedMessage ?: @"", cursor];
	self.messageLabel.attributedText = [[NSAttributedString alloc] initWithString:text attributes:attrs];
}

#pragma mark Timeline

- (void)start {
	if (gShowCommands) {
		self.lines = [NSMutableArray arrayWithArray:[self buildLines]];
		self.printed = [NSMutableArray array];
		self.lineIndex = 0;
		self.consoleCursor = YES;
		self.cursorOn = YES;
		[self renderLog];

		self.lineTimer = [NSTimer timerWithTimeInterval:BCLineInterval()
			target:self selector:@selector(tickLine:) userInfo:nil repeats:YES];
		[[NSRunLoop mainRunLoop] addTimer:self.lineTimer forMode:NSRunLoopCommonModes];
	} else {
		[self finishLines];
	}
}

- (void)tickLine:(NSTimer *)timer {
	if (self.lineIndex >= (NSInteger)self.lines.count) {
		[timer invalidate];
		self.lineTimer = nil;
		[self finishLines];
		return;
	}

	[self.printed addObject:self.lines[self.lineIndex]];
	self.lineIndex += 1;
	[self renderLog];
}

- (void)finishLines {
	[self.lineTimer invalidate];
	self.lineTimer = nil;
	self.consoleCursor = NO;
	[self renderLog];

	if (gShowLogo) {
		[self showLogo];
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.55 * NSEC_PER_SEC)),
			dispatch_get_main_queue(), ^{
				[self beginTyping];
			});
	} else {
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
			dispatch_get_main_queue(), ^{
				[self beginTyping];
			});
	}
}

- (void)showLogo {
	NSString *logo =
		@"                    'c.\n"
		@"                 ,xNMM.\n"
		@"               .OMMMMo\n"
		@"               OMMM0,\n"
		@"     .;loddo:' loolloddol;.\n"
		@"   cKMMMMMMMMMMNWMMMMMMMMMM0:\n"
		@" .KMMMMMMMMMMMMMMMMMMMMMMMWd.\n"
		@" XMMMMMMMMMMMMMMMMMMMMMMMX.\n"
		@";MMMMMMMMMMMMMMMMMMMMMMMM:\n"
		@":MMMMMMMMMMMMMMMMMMMMMMMM:\n"
		@".MMMMMMMMMMMMMMMMMMMMMMMMX.\n"
		@" kMMMMMMMMMMMMMMMMMMMMMMMMWd.\n"
		@" .XMMMMMMMMMMMMMMMMMMMMMMMMMMk\n"
		@"  .XMMMMMMMMMMMMMMMMMMMMMMMMK.\n"
		@"    kMMMMMMMMMMMMMMMMMMMMMMd\n"
		@"     ;KMMMMMMMWXXWMMMMMMMk.\n"
		@"       .cooc,.    .,coo:.";

	CGFloat width = UIScreen.mainScreen.bounds.size.width;
	CGFloat base = MAX(9.0, MIN(15.0, (width - 32.0) / 34.5));
	UIFont *mono = [UIFont fontWithName:@"Menlo-Bold" size:base];
	if (!mono) mono = [UIFont monospacedSystemFontOfSize:base weight:UIFontWeightBold];

	NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
	paragraph.alignment = NSTextAlignmentCenter;
	paragraph.lineSpacing = 0.0;
	NSDictionary *attrs = @{
		NSFontAttributeName: mono,
		NSForegroundColorAttributeName: BCTextColor(),
		NSParagraphStyleAttributeName: paragraph,
	};

	self.logoLabel.attributedText = [[NSAttributedString alloc] initWithString:logo attributes:attrs];
	self.logoLabel.hidden = NO;
	[UIView animateWithDuration:0.30 animations:^{
		self.logoLabel.alpha = 1.0;
	}];
}

- (void)beginTyping {
	NSString *message = [gMessage stringByTrimmingCharactersInSet:
		[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (message.length == 0) message = @"Welcome back, root.";

	self.typedMessage = @"";
	self.charIndex = 0;
	self.cursorOn = YES;
	self.blinking = NO;
	self.messageLabel.hidden = NO;
	self.messageLabel.alpha = 0.0;
	[self renderMessage];
	[UIView animateWithDuration:0.12 animations:^{
		self.messageLabel.alpha = 1.0;
	}];

	self.typingTimer = [NSTimer timerWithTimeInterval:BCTypingInterval()
		target:self selector:@selector(tickCharacter:) userInfo:message repeats:YES];
	[[NSRunLoop mainRunLoop] addTimer:self.typingTimer forMode:NSRunLoopCommonModes];
}

- (void)tickCharacter:(NSTimer *)timer {
	NSString *message = timer.userInfo;

	if (self.charIndex >= (NSInteger)message.length) {
		[self finishTyping];
		return;
	}

	NSRange range = [message rangeOfComposedCharacterSequenceAtIndex:self.charIndex];
	self.charIndex = NSMaxRange(range);
	self.typedMessage = [message substringToIndex:self.charIndex];
	[self renderMessage];
}

- (void)finishTyping {
	[self.typingTimer invalidate];
	self.typingTimer = nil;

	self.blinking = YES;
	self.cursorOn = YES;
	[self renderMessage];

	self.blinkTimer = [NSTimer timerWithTimeInterval:0.48
		target:self selector:@selector(tickBlink:) userInfo:nil repeats:YES];
	[[NSRunLoop mainRunLoop] addTimer:self.blinkTimer forMode:NSRunLoopCommonModes];

	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(gHoldSeconds * NSEC_PER_SEC)),
		dispatch_get_main_queue(), ^{
			[self fadeOut];
		});
}

- (void)tickBlink:(NSTimer *)timer {
	self.cursorOn = !self.cursorOn;
	[self renderMessage];
}

- (void)fadeOut {
	[self stopTimers];
	UIWindow *window = self.view.window;
	[UIView animateWithDuration:0.40 animations:^{
		window.alpha = 0.0;
	} completion:^(BOOL finished) {
		window.hidden = YES;
		if (gConsoleWindow == window) gConsoleWindow = nil;
	}];
}

@end

#pragma mark - Window management

static UIWindowScene *BCFindWindowScene(void) {
	UIApplication *app = [UIApplication sharedApplication];
	if (!app) return nil;

	UIWindowScene *fallback = nil;
	for (UIScene *scene in app.connectedScenes) {
		if (![scene isKindOfClass:[UIWindowScene class]]) continue;
		UIWindowScene *windowScene = (UIWindowScene *)scene;
		if (windowScene.activationState == UISceneActivationStateForegroundActive) {
			return windowScene;
		}
		if (!fallback) fallback = windowScene;
	}
	return fallback;
}

static void BCShowIfNeeded(void) {
	if (gConsoleShown || !gEnabled) return;

	UIApplication *app = [UIApplication sharedApplication];
	if (!app) return;

	if (gSkipFirstBoot && NSProcessInfo.processInfo.systemUptime < 120.0) {
		gConsoleShown = YES;
		return;
	}

	UIWindowScene *scene = BCFindWindowScene();
	if (!scene) return; // try again on the next scheduled attempt

	gConsoleShown = YES;

	CGRect bounds = UIScreen.mainScreen.bounds;
	BCConsoleWindow *window = [[BCConsoleWindow alloc] initWithWindowScene:scene];
	window.frame = bounds;
	window.backgroundColor = [UIColor blackColor];
	window.windowLevel = UIWindowLevelStatusBar + 1000.0;
	window.userInteractionEnabled = NO;
	window.hidden = NO;

	BCConsoleViewController *controller = [[BCConsoleViewController alloc] init];
	window.rootViewController = controller;
	[controller loadViewIfNeeded];

	gConsoleWindow = window;
	[controller start];

	NSLog(@"[BootConsole] console shown (%.0fx%.0f, color=%ld, speed=%ld)",
		bounds.size.width, bounds.size.height, (long)gColorIndex, (long)gSpeed);
}

static void BCScheduleAttempts(void) {
	NSArray<NSNumber *> *delays = @[@0.30, @0.80, @1.50, @2.40, @3.60];
	for (NSNumber *delay in delays) {
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
			(int64_t)(delay.doubleValue * NSEC_PER_SEC)),
			dispatch_get_main_queue(), ^{
				BCShowIfNeeded();
			});
	}
}

#pragma mark - Notifications

static void BCOnPrefsChanged(CFNotificationCenterRef center, void *observer,
		CFStringRef name, const void *object, CFDictionaryRef userInfo) {
	BCLoadPrefs();
}

static void BCOnRespring(CFNotificationCenterRef center, void *observer,
		CFStringRef name, const void *object, CFDictionaryRef userInfo) {
	dispatch_async(dispatch_get_main_queue(), ^{
		// SpringBoard runs as mobile; launchd keeps it alive and restarts it.
		exit(0);
	});
}

#pragma mark - Hooks

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
	%orig;
	BCLoadPrefs();
	BCShowIfNeeded();
}

%end

%ctor {
	BCLoadPrefs();

	CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
		(CFNotificationCallback)BCOnPrefsChanged, kBCPrefsChanged, NULL,
		CFNotificationSuspensionBehaviorDeliverImmediately);
	CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
		(CFNotificationCallback)BCOnRespring, kBCRespring, NULL,
		CFNotificationSuspensionBehaviorDeliverImmediately);

	dispatch_async(dispatch_get_main_queue(), ^{
		BCScheduleAttempts();
	});

	NSLog(@"[BootConsole] loaded (enabled=%d, color=%ld, speed=%ld, hold=%lds)",
		gEnabled, (long)gColorIndex, (long)gSpeed, (long)gHoldSeconds);
}
