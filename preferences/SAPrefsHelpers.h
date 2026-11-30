#import <UIKit/UIKit.h>

/* Small replacements for the helpers that used to come from an external repo. */
static inline void openURL(NSURL *url) {
    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
}

static inline void openTwitterWithUsername(NSString *username) {
    NSURL *app = [NSURL URLWithString:[@"twitter://user?screen_name=" stringByAppendingString:username]];
    if ([[UIApplication sharedApplication] canOpenURL:app])
        openURL(app);
    else
        openURL([NSURL URLWithString:[@"https://twitter.com/" stringByAppendingString:username]]);
}

static inline void openTwitter(void) {
    openTwitterWithUsername(@"Nosskirneh");
}
