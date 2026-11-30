#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "../Source/SettingsKeys.h"
#import "SAAppListController.h"
#import <Preferences/PSSpecifier.h>
#import <notify.h>

@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
@property (nonatomic, readonly) NSString *applicationIdentifier;
@property (nonatomic, readonly) NSString *applicationType;
@property (nonatomic, readonly) NSString *localizedName;
@property (nonatomic, readonly) NSArray<NSString *> *appTags;
@end

@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (NSArray<LSApplicationProxy *> *)allInstalledApplications;
@end

@interface UIImage (Private)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier format:(int)format scale:(CGFloat)scale;
@end

@interface PSSpecifier (Missing)
+ (id)groupSpecifierWithHeader:(NSString *)header footer:(NSString *)footer;
@end

@implementation SAAppListController

- (id)specifiers {
	if (_specifiers == nil) {
        NSMutableArray *specifiers = [NSMutableArray new];
        PSSpecifier *spec;

        // System applications
        spec = [PSSpecifier groupSpecifierWithHeader:@"System Applications" footer:nil];
        [specifiers addObject:spec];
        [self addApplicationsToList:specifiers systemApps:YES];

        // User applications
        spec = [PSSpecifier groupSpecifierWithHeader:@"User Applications" footer:nil];
        [specifiers addObject:spec];
        [self addApplicationsToList:specifiers systemApps:NO];

        _specifiers = specifiers;
    }

	return _specifiers;
}

- (void)addApplicationsToList:(NSMutableArray *)specifiers systemApps:(BOOL)systemApps {
    NSString *type = systemApps ? @"System" : @"User";
    NSMutableDictionary<NSString *, NSString *> *applications = [NSMutableDictionary new];
    for (LSApplicationProxy *proxy in [[LSApplicationWorkspace defaultWorkspace] allInstalledApplications]) {
        if (![proxy.applicationType isEqualToString:type] ||
            [proxy.appTags containsObject:@"hidden"] ||
            !proxy.localizedName.length)
            continue;
        applications[proxy.applicationIdentifier] = proxy.localizedName;
    }

    NSArray *orderedKeys = [applications keysSortedByValueUsingSelector:@selector(localizedCaseInsensitiveCompare:)];

    NSDictionary *preferences = [NSDictionary dictionaryWithContentsOfFile:kPrefPath];
    NSSet *enabledApps = [NSSet setWithArray:preferences[kEnabledApps] ? : SADefaultEnabledApps()];

    // Add each application as a switch
    for (NSString *key in orderedKeys) {
        PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:applications[key]
                                                           target:self
                                                              set:@selector(setPreferenceValue:specifier:)
                                                              get:@selector(readPreferenceValue:)
                                                           detail:nil
                                                             cell:PSSwitchCell
                                                             edit:nil];
        [spec setProperty:key forKey:kKey];
        [spec setProperty:@([enabledApps containsObject:key]) forKey:kDefault];

        UIImage *icon = [UIImage _applicationIconImageForBundleIdentifier:key format:0 scale:[UIScreen mainScreen].scale];
        [spec setProperty:icon forKey:kIconImage];

        [specifiers addObject:spec];
    }
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSMutableDictionary *preferences = [NSMutableDictionary dictionaryWithContentsOfFile:kPrefPath];
    if (!preferences) preferences = [NSMutableDictionary new];
    NSString *key = [specifier propertyForKey:kKey];

    NSMutableSet *enabledApps = [NSMutableSet setWithArray:preferences[kEnabledApps] ? : SADefaultEnabledApps()];

    if ([value isEqualToNumber:@NO])
        [enabledApps removeObject:key];
    else if ([value isEqualToNumber:@YES])
        [enabledApps addObject:key];

    preferences[kEnabledApps] = [enabledApps allObjects];
    [preferences writeToFile:kPrefPath atomically:YES];

    notify_post(kSettingsChanged);
}

@end
