#import "Spotify.h"
#import "Common.h"
#import <notify.h>
#import <AVFoundation/AVAsset.h>

/* Spotify 9.x moved its service system to Swift, so injecting a service and observing the player is no
   longer possible. Forward the Canvas video that Spotify is about to play to SpringBoard instead. */

static BOOL sendCanvasURL(NSURL *url) {
    NSDictionary *info = @{
        kCanvasURL: url.absoluteString,
        kBundleID: [NSBundle mainBundle].bundleIdentifier
    };
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:kCanvasInfoFileName];
    BOOL written = [info writeToFile:path atomically:YES];
    notify_post(kCanvasChangedNotification);

    log(@"wrote canvas info to %@ (%d) and notified: %@", path, written, url);
    return written;
}

static NSURL *lastSentCanvasURL;

%group SpotifyCanvas

/* Spotify stores the Canvas videos in Library/Caches/Canvases and plays them through an AVURLAsset.
   That is the only reliable spot left to find out which video is about to be shown. */
%hook AVURLAsset

- (instancetype)initWithURL:(NSURL *)URL options:(NSDictionary *)options {
    if (URL.isFileURL && [URL.path containsString:@"/Caches/Canvases/"] &&
        ![URL isEqual:lastSentCanvasURL]) {
        log(@"AVURLAsset canvas: %@", URL);
        /* Only remember the URL once it was delivered, so that it is retried otherwise. */
        lastSentCanvasURL = sendCanvasURL(URL) ? URL : nil;
    }
    return %orig;
}

%end
%end


%ctor {
    NSDictionary *preferences = [NSDictionary dictionaryWithContentsOfFile:kPrefPath];
    NSString *bundleID = [NSBundle mainBundle].bundleIdentifier;
    NSNumber *canvasEnabled = preferences[kCanvasEnabled];

    log(@"Spotify ctor, bundle %@, canvasEnabled %@", bundleID, canvasEnabled);
    if (isSpotify(bundleID) && (!canvasEnabled || [canvasEnabled boolValue]))
        %init(SpotifyCanvas);
}
