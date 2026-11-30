#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Preferences/Preferences.h>
#import <HBLog.h>
#import "SASettingsListController.h"
#import "../Source/Common.h"
#import "../Source/SettingsKeys.h"
#import "SAPrefsHelpers.h"
#import "../Source/SALog.h"


@interface SARootListController : SASettingsListController
@end

@implementation SARootListController {
    NSArray<PSSpecifier *> *_debugSpecifiers; // Share / Copy / Clear, only shown while Debug is on
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *specifiers = [[self loadSpecifiersFromPlistName:@"Root" target:self] mutableCopy];

        NSSet *debugIDs = [NSSet setWithArray:@[@"shareDebugLog", @"copyDebugLog", @"clearDebugLog"]];
        _debugSpecifiers = [specifiers filteredArrayUsingPredicate:
                            [NSPredicate predicateWithBlock:^BOOL(PSSpecifier *spec, id bindings) {
            return [debugIDs containsObject:spec.identifier];
        }]];

        NSDictionary *preferences = [NSDictionary dictionaryWithContentsOfFile:kPrefPath];
        BOOL debugOn = [preferences[kDebug] boolValue];
        if (!debugOn)
            [specifiers removeObjectsInArray:_debugSpecifiers];

        _specifiers = specifiers;
        [self setDebugFooterVisible:debugOn reload:NO];
    }

    return _specifiers;
}

/* The hint under the Troubleshooting group only makes sense while Debug is on. */
- (void)setDebugFooterVisible:(BOOL)visible reload:(BOOL)reload {
    /* Not specifierForID: _specifiers may have been assigned directly, before PSListController indexed it. */
    NSUInteger index = [_specifiers indexOfObjectPassingTest:^BOOL(PSSpecifier *spec, NSUInteger idx, BOOL *stop) {
        return [spec.identifier isEqualToString:kDebug];
    }];
    if (index == NSNotFound || index == 0)
        return;

    PSSpecifier *group = _specifiers[index - 1];
    [group setProperty:(visible ? @"Reproduce the problem, then share or copy the log" : nil)
                forKey:@"footerText"];
    /* Reloading the group also reloads the Debug switch, which reads its value from the prefs file.
       preferenceValueChanged: runs before the new value is saved, so wait until it has been. */
    if (reload)
        dispatch_async(dispatch_get_main_queue(), ^{
            [self reloadSpecifier:group animated:YES];
        });
}

- (void)setDebugSpecifiersVisible:(BOOL)visible {
    [self setDebugFooterVisible:visible reload:YES];
    BOOL shown = [_specifiers containsObject:_debugSpecifiers.firstObject];
    if (visible == shown)
        return;

    if (visible)
        [self insertContiguousSpecifiers:_debugSpecifiers afterSpecifierID:kDebug animated:YES];
    else
        [self removeContiguousSpecifiers:_debugSpecifiers animated:YES];
}

- (void)loadView {
    [super loadView];
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    id value = [super readPreferenceValue:specifier];

    NSString *key = [specifier propertyForKey:kKey];
    if ([key isEqualToString:kEnabledMode]) {
        EnabledMode pickedMode = (EnabledMode)[value intValue];
        [self enableHomescreenSpecifiers:pickedMode];
    }

    return value;
}

- (void)preferenceValueChanged:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:kKey];
    if ([key isEqualToString:kDebug])
        [self setDebugSpecifiersVisible:[value boolValue]];
    if ([key isEqualToString:kEnabledMode]) {
        EnabledMode pickedMode = (EnabledMode)[value intValue];
        [self enableHomescreenSpecifiers:pickedMode];
    }
}

- (void)enableHomescreenSpecifiers:(EnabledMode)mode {
    BOOL homescreenEnabled = (mode != LockscreenMode);
    [self setEnabled:homescreenEnabled
        forSpecifier:[self specifierForID:kTintFolderIcons]];

    [self setEnabled:homescreenEnabled
        forSpecifier:[self specifierForID:kHideDockBackground]];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadSpecifiers];
}

- (void)sendEmail {
    openURL([NSURL URLWithString:@"mailto:andreaskhenriksson@gmail.com?subject=SpringArtworkReborn"]);
}

- (void)myTweaks {
    openURL([NSURL URLWithString:@"https://henrikssonbrothers.com/cydia/repo/packages.html"]);
}

- (void)followTwitter {
    openTwitter();
}

- (void)followTwitterDat {
    openTwitterWithUsername(@"t70438299");
}

- (void)sourceCode {
    openURL([NSURL URLWithString:@"https://github.com/qnblackcat/SpringArtworkReborn"]);
}

- (void)discordServer {
    openURL([NSURL URLWithString:@"https://discord.gg/qMc63e6"]);
}

- (void)iconCredits {
    openTwitterWithUsername(@"pupsicola_");
}

- (void)copyDebugLog {
    NSString *log = SALogFileRead(200 * 1024);
    BOOL empty = log.length == 0;
    if (!empty)
        [UIPasteboard generalPasteboard].string = log;

    [self presentAlertWithTitle:empty ? @"No debug log" : @"Debug log copied"
                        message:empty ? @"Turn Debug on and reproduce the problem first." : @"The log is in the clipboard."
                        actions:@[[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]]];
}

- (void)shareDebugLog {
    NSString *log = SALogFileRead(200 * 1024);
    if (!log.length) {
        [self presentAlertWithTitle:@"No debug log"
                            message:@"Turn Debug on and reproduce the problem first."
                            actions:@[[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]]];
        return;
    }

    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"SpringArtworkReborn-debug.log"]];
    [log writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    UIActivityViewController *controller = [[UIActivityViewController alloc] initWithActivityItems:@[url]
                                                                              applicationActivities:nil];
    controller.popoverPresentationController.sourceView = self.view;
    controller.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 0, 0);
    [self presentViewController:controller animated:YES completion:nil];
}

- (void)clearDebugLog {
    SALogFileClear();
}

@end


// Colorful UISwitches
@interface SASwitchTableCell : PSSwitchTableCell
@end

@implementation SASwitchTableCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(id)identifier specifier:(id)specifier {
    self = [super initWithStyle:style reuseIdentifier:identifier specifier:specifier];
    if (self)
        [((UISwitch *)[self control]) setOnTintColor:SAColor];
    return self;
}

@end


// Header
@interface SASettingsHeaderCell : PSTableCell {
    UILabel *_label;
}
@end

@implementation SASettingsHeaderCell
- (id)initWithSpecifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"headerCell" specifier:specifier];
    if (self) {
        _label = [[UILabel alloc] initWithFrame:[self frame]];
        [_label setTranslatesAutoresizingMaskIntoConstraints:NO];
        [_label setAdjustsFontSizeToFitWidth:YES];
        [_label setFont:[UIFont fontWithName:@"HelveticaNeue-UltraLight" size:48]];

        NSMutableAttributedString *attributedString = [[NSMutableAttributedString alloc] initWithString:@"SpringArtworkReborn"];

        [_label setAttributedText:attributedString];
        [_label setTextAlignment:NSTextAlignmentCenter];
        [_label setBackgroundColor:[UIColor clearColor]];

        [self addSubview:_label];
        [self setBackgroundColor:[UIColor clearColor]];

        // Setup constraints
        NSLayoutConstraint *leftConstraint = [NSLayoutConstraint constraintWithItem:_label attribute:NSLayoutAttributeLeft relatedBy:NSLayoutRelationEqual toItem:self attribute:NSLayoutAttributeLeft multiplier:1.0 constant:0.0];
        NSLayoutConstraint *rightConstraint = [NSLayoutConstraint constraintWithItem:_label attribute:NSLayoutAttributeRight relatedBy:NSLayoutRelationEqual toItem:self attribute:NSLayoutAttributeRight multiplier:1.0 constant:0.0];
        NSLayoutConstraint *bottomConstraint = [NSLayoutConstraint constraintWithItem:_label attribute:NSLayoutAttributeBottom relatedBy:NSLayoutRelationEqual toItem:self attribute:NSLayoutAttributeBottom multiplier:1.0 constant:0.0];
        NSLayoutConstraint *topConstraint = [NSLayoutConstraint constraintWithItem:_label attribute:NSLayoutAttributeTop relatedBy:NSLayoutRelationEqual toItem:self attribute:NSLayoutAttributeTop multiplier:1.0 constant:0.0];
        [self addConstraints:[NSArray arrayWithObjects:leftConstraint, rightConstraint, bottomConstraint, topConstraint, nil]];
    }
    return self;
}

- (CGFloat)preferredHeightForWidth:(CGFloat)arg1 {
    // Return a custom cell height.
    return 140.f;
}

@end


@interface SAColorButtonCell : PSTableCell
@end


@implementation SAColorButtonCell

- (void)layoutSubviews {
    [super layoutSubviews];
    [self.textLabel setTextColor:SAColor];
}

@end
