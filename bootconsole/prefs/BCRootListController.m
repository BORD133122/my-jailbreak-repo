#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <notify.h>

static NSString *const kBCPrefsDomain = @"com.bord133122.bootconsole";
static NSString *const kBCPrefsChanged = @"com.bord133122.bootconsole/prefsChanged";
static NSString *const kBCRespringNotification = @"com.bord133122.bootconsole/respring";

@interface BCRootListController : PSListController
@end

@implementation BCRootListController

- (NSArray *)specifiers {
	if (!_specifiers) {
		_specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
	}
	return _specifiers;
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
	[super setPreferenceValue:value specifier:specifier];
	[self notifyChanged];
}

- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
	[self notifyChanged];
}

- (void)notifyChanged {
	notify_post(kBCPrefsChanged.UTF8String);
}

#pragma mark - Actions

- (void)respring {
	[self respring:nil];
}

- (void)respring:(PSSpecifier *)specifier {
	UIAlertController *alert = [UIAlertController
		alertControllerWithTitle:@"Respring"
		message:@"SpringBoard will restart so you can watch BootConsole."
		preferredStyle:UIAlertControllerStyleAlert];

	[alert addAction:[UIAlertAction actionWithTitle:@"Cancel"
		style:UIAlertActionStyleCancel handler:nil]];

	__weak typeof(self) weakSelf = self;
	[alert addAction:[UIAlertAction actionWithTitle:@"Respring"
		style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
			[weakSelf notifyChanged];
			notify_post(kBCRespringNotification.UTF8String);
		}]];

	[self presentViewController:alert animated:YES completion:nil];
}

- (void)resetSettings {
	[self resetSettings:nil];
}

- (void)resetSettings:(PSSpecifier *)specifier {
	UIAlertController *alert = [UIAlertController
		alertControllerWithTitle:@"Reset settings"
		message:@"Restore all BootConsole options to their defaults?"
		preferredStyle:UIAlertControllerStyleAlert];

	[alert addAction:[UIAlertAction actionWithTitle:@"Cancel"
		style:UIAlertActionStyleCancel handler:nil]];

	__weak typeof(self) weakSelf = self;
	[alert addAction:[UIAlertAction actionWithTitle:@"Reset"
		style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
			[weakSelf resetPreferences];
		}]];

	[self presentViewController:alert animated:YES completion:nil];
}

- (void)resetPreferences {
	NSArray<NSString *> *keys = @[
		@"Enabled", @"ShowCommands", @"ShowLogo", @"SkipFirstBoot",
		@"TextColor", @"FinalMessage", @"Speed", @"HoldSeconds"
	];
	for (NSString *key in keys) {
		CFPreferencesSetAppValue((__bridge CFStringRef)key, NULL,
			(__bridge CFStringRef)kBCPrefsDomain);
	}
	CFPreferencesAppSynchronize((__bridge CFStringRef)kBCPrefsDomain);
	[self notifyChanged];
	[self reloadSpecifiers];
}

@end
