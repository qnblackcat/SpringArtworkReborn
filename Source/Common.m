#import "Common.h"

NSString *const kCanvasMessage = @"com.qn.springartworkreborn/canvasMessage";
NSString *const kCanvasURL = @"canvasURL";
NSString *const kArtwork = @"artwork";
NSString *const kTrackIdentifier = @"trackIdentifier";
NSString *const kBundleID = @"bundleID";

NSString *const kCanvasAsset = @"canvasAsset";
NSString *const kCanvasThumbnail = @"canvasThumbnail";
NSString *const kIsDirty = @"isDirty";
NSString *const kArtworkImage = @"artworkImage";
NSString *const kBlurredImage = @"blurredImage";
NSString *const kColor = @"color";
NSString *const kChangeOfContent = @"changeOfContent";


#define kSpotifyBundleID @"com.spotify.client"
#define kSpotifyInternalBundleID @"com.spotify.client.internal"

BOOL isSpotify(NSString *bundleID) {
    return [bundleID isEqualToString:kSpotifyBundleID] ||
           [bundleID isEqualToString:kSpotifyInternalBundleID];
}


UIColor *SAColorFromString(NSString *string) {
    if (![string isKindOfClass:[NSString class]] || !string.length)
        return nil;

    NSString *hex = string;
    CGFloat alpha = 1.0;
    NSRange colon = [hex rangeOfString:@":"];
    if (colon.location != NSNotFound) {
        alpha = [[hex substringFromIndex:colon.location + 1] doubleValue];
        hex = [hex substringToIndex:colon.location];
    }
    if ([hex hasPrefix:@"#"])
        hex = [hex substringFromIndex:1];

    if (hex.length != 6 && hex.length != 8)
        return nil;

    unsigned int value = 0;
    if (![[NSScanner scannerWithString:hex] scanHexInt:&value])
        return nil;

    if (hex.length == 8) {
        alpha = (value & 0xFF) / 255.0;
        value >>= 8;
    }

    return [UIColor colorWithRed:((value >> 16) & 0xFF) / 255.0
                           green:((value >> 8) & 0xFF) / 255.0
                            blue:(value & 0xFF) / 255.0
                           alpha:alpha];
}

NSString *SAStringFromColor(UIColor *color) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat white = 0;
        [color getWhite:&white alpha:&a];
        r = g = b = white;
    }
    return [NSString stringWithFormat:@"#%02X%02X%02X:%.2f",
            (int)round(r * 255), (int)round(g * 255), (int)round(b * 255), a];
}
