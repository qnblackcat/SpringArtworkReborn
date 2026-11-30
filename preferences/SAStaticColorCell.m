#import "SAStaticColorCell.h"
#import "../Source/Common.h"
#import "../Source/SettingsKeys.h"

@implementation SAStaticColorCell {
    UIView *_swatch;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)reuseIdentifier
                    specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier specifier:specifier];
    if (self) {
        _swatch = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 28, 28)];
        _swatch.layer.cornerRadius = 14;
        _swatch.layer.borderWidth = 1;
        _swatch.layer.borderColor = [UIColor.grayColor colorWithAlphaComponent:0.5].CGColor;
        self.accessoryView = _swatch;
        [self refreshSwatch];
    }
    return self;
}

- (void)refreshSwatch {
    NSDictionary *preferences = [NSDictionary dictionaryWithContentsOfFile:kPrefPath];
    UIColor *color = SAColorFromString(preferences[kStaticColor]) ?: UIColor.blackColor;
    _swatch.backgroundColor = color;
}

@end
