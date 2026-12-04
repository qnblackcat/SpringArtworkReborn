#import <Foundation/Foundation.h>

const char *kSpotifySettingsChanged = "com.qn.springartworkreborn/spotifySettingsChanged";
const char *kSettingsChanged = "com.qn.springartworkreborn/settingsChanged";

// General
NSString *const kEnabled = @"enabled";
NSString *const kEnabledMode = @"enabledMode";
NSString *const kShakeToPause = @"shakeToPause";
NSString *const kPauseContentWithMedia = @"pauseContentWithMedia";
NSString *const kHideArtworkWhenPaused = @"hideArtworkWhenPaused";
NSString *const kHideArtworkPauseDelay = @"hideArtworkPauseDelay";
NSString *const kTintFolderIcons = @"tintFolderIcons";
NSString *const kHideDockBackground = @"hideDockBackground";

// Normal artwork
NSString *const kArtworkEnabled = @"artworkEnabled";
NSString *const kEnabledApps = @"enabledApps";

NSArray<NSString *> *SADefaultEnabledApps(void) {
    return @[@"com.apple.Music", @"com.google.ios.youtubemusic", @"com.spotify.client"];
}
NSString *const kArtworkBackgroundMode = @"artworkBackgroundMode";
NSString *const kStaticColor = @"staticColor";

NSString *const kOnlyBackground = @"onlyBackground";
NSString *const kBlurColoringMode = @"blurColoringMode";
NSString *const kOverrideTextColorMode = @"overrideTextColorMode";
NSString *const kBlurRadius = @"blurRadius";
NSString *const kAnimateArtwork = @"animateArtwork";
NSString *const kArtworkRotationSpeed = @"artworkRotationSpeed";
NSString *const kArtworkCenterEnabled = @"artworkCenterEnabled";
NSString *const kArtworkCenterSizePercentage = @"artworkCenterSizePercentage";
NSString *const kArtworkCornerRadiusPercentage = @"artworkCornerRadiusPercentage";
NSString *const kArtworkWidthPercentage = @"artworkWidthPercentage";
NSString *const kArtworkYOffsetPercentage = @"artworkYOffsetPercentage";

// Video artwork
NSString *const kCanvasEnabled = @"canvasEnabled";
NSString *const kCanvasOnlyWiFi = @"canvasOnlyWiFi";

// Troubleshooting
NSString *const kDebug = @"debug";
