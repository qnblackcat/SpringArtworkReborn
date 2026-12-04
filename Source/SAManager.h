#import "SAImageHelper.h"
#import "SAViewControllerManager.h"
#import "SpringBoard.h"
#import "SettingsKeys.h"
#import "SABlurEffect.h"

#if __IPHONE_OS_VERSION_MAX_ALLOWED < 100000
typedef enum UIImpactFeedbackStyle : NSInteger {
    UIImpactFeedbackStyleHeavy,
    UIImpactFeedbackStyleLight,
    UIImpactFeedbackStyleMedium
} UIImpactFeedbackStyle;

@interface UIImpactFeedbackGenerator : NSObject
- (id)initWithStyle:(UIImpactFeedbackStyle)style;
- (void)impactOccurred;
@end
#endif

@interface SAManager : NSObject<SAViewControllerManager>
@property (nonatomic, assign) BOOL enabled;

@property (nonatomic, retain, readonly) AVAsset *canvasAsset;
@property (nonatomic, retain, readonly) UIImage *canvasThumbnail;
@property (nonatomic, retain, readonly) SAColorInfo *colorInfo;
@property (nonatomic, retain, readonly) UIColor *blendedCDBackgroundColor;
@property (nonatomic, retain, readonly) UIColor *folderColor;
@property (nonatomic, retain, readonly) UIColor *folderBackgroundColor;
@property (nonatomic, assign, readonly) BOOL useBackgroundColor;
@property (nonatomic, retain, readonly) UIImage *artworkImage;
@property (nonatomic, retain, readonly) UIImage *blurredImage;
@property (nonatomic, retain, readonly) SABlurEffect *blurEffect;

@property (nonatomic, assign, readonly) EnabledMode enabledMode;
@property (nonatomic, retain) SAViewController *inChargeController;
@property (nonatomic, assign) BOOL isSharedWallpaper;
- (void)posterActiveVariantChanged:(long long)variant;
@property (nonatomic, retain, readonly) _UILegibilitySettings *legibilitySettings;
@property (nonatomic, assign, readonly) BOOL insideApp;
@property (nonatomic, assign) BOOL lockscreenPulledDownInApp;
/* YES while the stock Now Playing artwork is zoomed over the lockscreen (iOS 16+).
   Our content is covered then, so it is paused until the artwork shrinks again. */
@property (nonatomic, assign) BOOL nowPlayingArtworkExpanded;

/* Settings properties */
@property (nonatomic, assign, readonly) BOOL onlyBackground;
@property (nonatomic, assign, readonly) int artworkWidthPercentage;
@property (nonatomic, assign, readonly) BOOL artworkCenterEnabled; // Center hole of the spinning artwork
@property (nonatomic, assign, readonly) int artworkCenterSizePercentage; // Center hole of the spinning artwork, % of its width
@property (nonatomic, assign, readonly) int artworkRotationSpeed; // Percent, 100 = one turn per 15 seconds
@property (nonatomic, assign, readonly) int artworkYOffsetPercentage;
@property (nonatomic, assign, readonly) BOOL shakeToPause;
@property (nonatomic, assign, readonly) BOOL hideDockBackground;
// ---

@property (nonatomic, assign, readonly) UIInterfaceOrientation lastRotatedInterfaceOrientation;

+ (instancetype)sharedManager;
- (void)setupWithPreferences:(NSDictionary *)preferences;

- (void)toggleEnabled;
- (void)setEnabled:(BOOL)enabled;

- (void)togglePlayManually;
- (void)setupHaptic;

- (BOOL)hasContent;
- (BOOL)hasPlayableContent;
- (BOOL)isCanvasActive;
- (void)recomputeInsideApp;
- (BOOL)hasAnimatingArtwork;

/* isDirty marks that there has been a change of canvasURL,
   but we're not updating it because once the event occurred
   the device was either at sleep or some app was in the foreground. */
- (BOOL)isDirty;
- (BOOL)changedContent;

- (void)hide;
- (void)mediaWidgetDidActivate:(BOOL)activate;
- (CMTime)canvasCurrentTime;
- (NSNumber *)artworkAnimationTime;
- (BOOL)isManuallyPaused;

- (int)artworkCornerRadiusPercentage;
- (void)setShouldAddRotation;

- (void)wallpaperRotatedToOrientationInterface:(UIInterfaceOrientation)orientation duration:(CGFloat)duration;
@end
