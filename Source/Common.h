#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "SettingsKeys.h"
#import "SALog.h"

#define kSpringBoardBundleID @"com.apple.springboard"
#define kMusicBundleID @"com.apple.Music"
#define kDeezerBundleID @"com.deezer.Deezer"

#define ANIMATION_DURATION 0.75

extern NSString *const kCanvasMessage;
/* Spotify writes the Canvas info to this file in its container and posts the notification, SpringBoard picks it up. */
#define kCanvasChangedNotification "com.qn.springartworkreborn/canvasChanged"
#define kCanvasInfoFileName @"springartworkreborn-canvas.plist"
extern NSString *const kCanvasURL;
extern NSString *const kArtwork;
extern NSString *const kTrackIdentifier;
extern NSString *const kBundleID;

extern NSString *const kCanvasAsset;
extern NSString *const kCanvasThumbnail;
extern NSString *const kIsDirty;
extern NSString *const kArtworkImage;
extern NSString *const kBlurredImage;
extern NSString *const kColor;
extern NSString *const kChangeOfContent;

#define kManualSpotifyUpdate "com.qn.springartworkreborn/manualSpotifyUpdate"


#ifdef __cplusplus
extern "C" {
#endif

BOOL isSpotify(NSString *bundleID);

/* Colors are stored as "#RRGGBB" or "#RRGGBB:alpha" (the format libcolorpicker used),
   "#RRGGBBAA" is accepted as well. */
UIColor *SAColorFromString(NSString *string);
NSString *SAStringFromColor(UIColor *color);

#ifdef __cplusplus
}
#endif
