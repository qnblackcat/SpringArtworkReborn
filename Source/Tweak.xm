#import "SpringBoard.h"
#import <SpringBoard/SBMediaController.h>
#import "SAManager.h"
#import "Common.h"
#import "notifyDefines.h"
#import <notify.h>


__weak id sa_statusBarAssertionManager;
extern SAManager *manager;

SBWallpaperController *getWallpaperController() {
    return ((SBWallpaperController *)[%c(SBWallpaperController) sharedInstance]);
}

/* On iOS 16 the wallpaper views are created by PBUIWallpaperViewController (PaperBoardUI). */
%group PBUIWallpaperViewController
%hook PBUIWallpaperViewController
- (UIView *)_makeWallpaperViewWithConfiguration:(id)config
                                     forVariant:(long long)variant
                                         shared:(BOOL)shared
                                        options:(unsigned long long)options {
    UIView *view = %orig;
    SBWallpaperController *controller = getWallpaperController();
    log(@"_makeWallpaperView variant=%lld shared=%d view=%@ controller=%@", variant, shared, view, controller);
    return controller ? [controller sa_newWallpaperViewCreated:view variant:variant shared:shared] : view;
}
%end

/* On iOS 16 the wallpapers are posters rendered out of process and hosted by this view controller,
   there are no PBUIWallpaperViews to attach to. Treat its view as a shared wallpaper view. */
%hook PBUIPosterWallpaperRemoteViewController
- (void)viewDidLoad {
    %orig;

    UIView *view = self.view;
    long long variant = self.activeVariant;
    dispatch_async(dispatch_get_main_queue(), ^{
        SBWallpaperController *controller = getWallpaperController();
        log(@"poster wallpaper view loaded: %@ controller: %@", view, controller);
        if (controller && view) {
            [controller sa_newWallpaperViewCreated:view variant:0 shared:YES];
            [manager posterActiveVariantChanged:variant];
        }
    });
}

/* Both the lockscreen and the homescreen are drawn by this view controller, this tells which one is shown. */
- (void)setActiveVariant:(long long)variant {
    %orig;

    log(@"poster active variant: %lld", variant);
    [manager posterActiveVariantChanged:variant];
}
%end
%end


%group SpringBoard
    SAManager *manager;

    SBCoverSheetPrimarySlidingViewController *getSlidingViewController() {
        return ((SBCoverSheetPresentationManager *)[%c(SBCoverSheetPresentationManager) sharedInstance]).coverSheetSlidingViewController;
    }

    %hook SBWallpaperController
    - (void)activeInterfaceOrientationDidChangeToOrientation:(long long)interfaceOrientation
                                     willAnimateWithDuration:(double)duration
                                             fromOrientation:(long long)from {
        %orig;

        [manager wallpaperRotatedToOrientationInterface:(UIInterfaceOrientation)interfaceOrientation duration:duration];
    }
    %end

    %hook SBWallpaperController
    #define _self ((id<SBWallpaperControllerClass>)self)
    %property (nonatomic, retain) SAViewController *lockscreenCanvasViewController;
    %property (nonatomic, retain) SAViewController *homescreenCanvasViewController;

    - (id)initWithWindowScene:(id)scene
                  orientation:(long long)orientation
                      variant:(long long)variant
wallpaperConfigurationManager:(id)configurationManager
             cachingIdentifier:(id)identifier {
        [manager setupHaptic];
        return %orig;
    }

    %new
    - (UIView *)sa_newWallpaperViewCreated:(UIView *)wallpaperView
                                   variant:(long long)variant
                                    shared:(BOOL)shared {
        manager.isSharedWallpaper = shared;

        if (shared) {
            if (manager.enabledMode == LockscreenMode) {
                [_self updateLockscreenCanvasViewControllerWithWallpaperView:wallpaperView];
                [manager updateInControlViewControllerVisibility];
            } else {
                /* We only need to clear the lockscreen view controller and never
                   the homescreen one simply because the latter is used in all
                   cases but for the case where only the lockscreen is enabled.
                   If that's the case, such change requires a respring regardless,
                   so no need to implement anything dynamic for it. */
                [_self destroyLockscreenCanvasViewController];
                [_self updateHomescreenCanvasViewControllerWithWallpaperView:wallpaperView];
            }
        } else { // No need to set the properties to nil here as both will be set
            BOOL homescreen = variant == 1;
            if (homescreen) {
                if (manager.enabledMode != LockscreenMode)
                    [_self updateHomescreenCanvasViewControllerWithWallpaperView:wallpaperView];
            } else if (manager.enabledMode != HomescreenMode)
                [_self updateLockscreenCanvasViewControllerWithWallpaperView:wallpaperView];
        }
        return wallpaperView;
    }

    %new
    - (void)destroyLockscreenCanvasViewController {
        [manager removeViewController:_self.lockscreenCanvasViewController];
        _self.lockscreenCanvasViewController = nil;
    }

    %new
    - (void)updateHomescreenCanvasViewControllerWithWallpaperView:(UIView *)wallpaperView {
        if (!_self.homescreenCanvasViewController)
            _self.homescreenCanvasViewController = [[SAViewController alloc] initWithTargetView:wallpaperView
                                                                                        manager:manager
                                                                                       inCharge:YES];
        else
            [_self.homescreenCanvasViewController setTargetView:wallpaperView];
    }

    %new
    - (void)updateLockscreenCanvasViewControllerWithWallpaperView:(UIView *)wallpaperView {
        if (!_self.lockscreenCanvasViewController)
            _self.lockscreenCanvasViewController = [[SAViewController alloc] initWithTargetView:wallpaperView
                                                                                        manager:manager
                                                                                       inCharge:YES];
        else
            [_self.lockscreenCanvasViewController setTargetView:wallpaperView];
    }

    #undef _self
    %end


    /* Register shake gesture to play/pause canvas video */
    %hook UIApplication

    - (void)motionEnded:(UIEventSubtype)motion withEvent:(UIEvent *)event {
        %orig;

        if (event.subtype != UIEventSubtypeMotionShake ||
            !manager.shakeToPause ||
            ![manager hasPlayableContent] ||
            [manager isDirty])
            return;

        [manager togglePlayManually];
    }

    %end


    /* Both LS & HS */
    %hook SBWindowSceneStatusBarSettingsAssertion

    %property (nonatomic, retain) _UILegibilitySettings *sa_legibilitySettings;

    /* iOS 16 has one assertion manager per window scene and no sharedInstance,
       so remember the one that creates the assertions. */
    - (id)_initWithWindowSceneStatusBarAssertionManager:(id)assertionManager
                                                 settings:(id)settings
                                                  atLevel:(unsigned long long)level
                                                   reason:(id)reason {
        sa_statusBarAssertionManager = assertionManager;
        return %orig;
    }

    - (id)_initWithWindowSceneStatusBarAssertionManager:(id)assertionManager
                                         statusBarHidden:(BOOL)hidden
                                                 atLevel:(unsigned long long)level
                                                  reason:(id)reason {
        sa_statusBarAssertionManager = assertionManager;
        return %orig;
    }

    - (void)modifySettingsWithBlock:(void (^)(SBMutableAppStatusBarSettings *))completion {
        if (!self.sa_legibilitySettings)
            return %orig;

        if ((manager.enabledMode == HomescreenMode && self.level == FullscreenAlertAnimationAssertionLevel) ||
            (manager.enabledMode == LockscreenMode && self.level == HomescreenAssertionLevel))
            return %orig;

        __block _UILegibilitySettings *_settings = self.sa_legibilitySettings;

        void(^newCompletion)(SBMutableAppStatusBarSettings *) = ^(SBMutableAppStatusBarSettings *statusBarSettings) {
            if (completion)
                completion(statusBarSettings);

            [statusBarSettings setLegibilitySettings:_settings];
        };

        %orig(newCompletion);
    }

    %end
%end


@protocol SABundleIdentifying <NSObject>
@property (nonatomic, readonly) NSString *bundleIdentifier;
@end

@protocol SASceneClient <NSObject>
@optional
@property (nonatomic, readonly) id<SABundleIdentifying> clientProcess;
@property (nonatomic, readonly) id<SABundleIdentifying> clientHandle;
@end

@interface UIViewController (SABackgroundContent)
- (id<SASceneClient>)scene;
@end

static NSString *SASceneClientBundleIdentifier(id<SASceneClient> scene) {
    NSString *bundleID = nil;
    if ([scene respondsToSelector:@selector(clientProcess)])
        bundleID = scene.clientProcess.bundleIdentifier;
    if (!bundleID.length && [scene respondsToSelector:@selector(clientHandle)])
        bundleID = scene.clientHandle.bundleIdentifier;
    return bundleID.length ? bundleID : nil;
}

/* Reads the cover sheet's background content (the zoomed Now Playing artwork scene, iOS 16+)
   and tells the manager whether it is showing. */
static void SAUpdateNowPlayingArtworkExpanded(UIViewController *coverSheet, NSString *reason) {
    UIViewController *background = nil;
    if (class_getInstanceVariable(object_getClass(coverSheet), "_backgroundContentViewController"))
        background = MSHookIvar<UIViewController *>(coverSheet, "_backgroundContentViewController");

    NSString *clientBundleID = nil;
    if ([background respondsToSelector:@selector(scene)])
        clientBundleID = SASceneClientBundleIdentifier([background scene]);

    /* If the client can't be identified assume it is Now Playing: pausing for a moment
       costs less than leaving content running behind the artwork. */
    BOOL expanded = background &&
                    (!clientBundleID || [clientBundleID isEqualToString:@"com.apple.MediaRemoteUI"]);
    log(@"%@ (client=%@) -> %@", reason, clientBundleID ?: @"?", expanded ? @"expanded" : @"compact");
    manager.nowPlayingArtworkExpanded = expanded;
}

%group Lockscreen

    /* We need to manually resume the view controller that transitions
       to the lockscreen. Note that these methods are specific for the
       transition view controller and not should not be mixed up with
       the SBCoverSheetPrimarySlidingViewController's methods
       _finish and _begin down below. They are general ones to not only
       targetting the transition view controller. That one needs special
       patching. Canvas videos don't need this as they always play
       regardless if switching target view. */
    %hook SBLockScreenManager

    - (void)lockScreenViewControllerWillPresent {
        %orig;

        [self sa_playArtworkAnimation:YES];
    }

    - (void)lockScreenViewControllerDidPresent {
        %orig;

        [manager recomputeInsideApp];

        [self sa_playArtworkAnimation:NO];
    }

    - (void)lockScreenViewControllerWillDismiss {
        %orig;

        [self sa_playArtworkAnimation:YES];
    }

    - (void)lockScreenViewControllerDidDismiss {
        %orig;

        [manager recomputeInsideApp];

        [self sa_playArtworkAnimation:NO];
    }

    %new
    - (void)sa_playArtworkAnimation:(BOOL)play {
        if (![manager hasAnimatingArtwork])
            return;

        SBCoverSheetPrimarySlidingViewController *slidingViewController = getSlidingViewController();

        SAViewController *viewController = manager.insideApp ?
                                           slidingViewController.canvasNormalViewController :
                                           slidingViewController.canvasFadeOutViewController;
        if (play) {
            [viewController updateAnimationStartTime];
            /* If the user paused the animation by shaking, keep it paused. */
            if ([manager isManuallyPaused])
                [viewController addArtworkRotation];
            else
                [viewController addRunningArtworkRotation];
        } else {
            [viewController stopArtworkRotation];
        }
    }

    %end

    /* This allows content to play or pause when showing
       or returning from NC pulldown when inside an app. */
    %hook SBCoverSheetPrimarySlidingViewController

    %property (nonatomic, assign) BOOL pulling;

    - (void)_beginTransitionFromAppeared:(BOOL)fromLockscreen {
        if (!fromLockscreen && self.pulling && manager.insideApp)
            manager.lockscreenPulledDownInApp = YES;

        %orig;
    }

    - (void)_finishTransitionToPresented:(BOOL)presented
                                animated:(BOOL)animated
                          withCompletion:(id)completion {
        if (!presented && manager.lockscreenPulledDownInApp && manager.insideApp)
            manager.lockscreenPulledDownInApp = NO;

        %orig;
        [manager recomputeInsideApp];
    }

    /* This is to prevent setting lockscreenPulledDownInApp
       when locking the device when inside an app. */
    - (void)grabberTongueBeganPulling:(id)tongue
                         withDistance:(double)distance
                          andVelocity:(double)velocity {
        self.pulling = YES;
        %orig;
    }
    - (void)grabberTongueEndedPulling:(id)tongue
                         withDistance:(double)distance
                          andVelocity:(double)velocity {
        self.pulling = NO;
        %orig;
    }
    - (void)grabberTongueCanceledPulling:(id)tongue
                            withDistance:(double)distance
                             andVelocity:(double)velocity {
        self.pulling = NO;
        %orig;
    }

    %end


    /* Lockscreen background when transitioning to the camera. */
    %hook CoverSheetViewController
    #define _self ((UIViewController<CoverSheetViewController> *)self)

    - (void)loadView {
        %orig;

        UIView<CoverSheetView> *view = (UIView<CoverSheetView> *)_self.view;
        view.canvasViewController = [[SAViewController alloc] initWithManager:manager];
    }

    #undef _self
    %end

    %hook CoverSheetView
    #define _self ((UIView<CoverSheetView> *)self)
    %property (nonatomic, retain) SAViewController *canvasViewController;

    - (void)setWallpaperEffectView:(UIView *)effectView {
        %orig;

        [_self.canvasViewController setTargetView:effectView];
    }

    /* On iOS 16 the depth effect's floating layer is drawn above the wallpaper, which
       would also be drawn above our artwork. Hide it while we have something to show. */
    - (void)layoutSubviews {
        %orig;

        [_self sa_updateFloatingLayer];
    }

    %new
    - (void)sa_updateFloatingLayer {
        UIView *container = [self respondsToSelector:@selector(wallpaperFloatingLayerContainerView)] ?
                            [self valueForKey:@"wallpaperFloatingLayerContainerView"] : nil;
        BOOL hide = manager.enabledMode != HomescreenMode && [manager hasContent];
        if (container && container.hidden != hide)
            container.hidden = hide;
    }

    #undef _self
    %end
    // ---


    /* Lockscreen text coloring */
    %hook SBDashBoardLegibilityProvider

    - (_UILegibilitySettings *)currentLegibilitySettings {
        if (manager.enabledMode == HomescreenMode)
            return %orig;

        _UILegibilitySettings *settings = manager.legibilitySettings;
        return settings ? : %orig;
    }

    %end
    // ---


    /* Lockscreen statusbar */
    /* Fix for fake statusbar which is visible when bringing down the
       lockscreen from the homescreen. This is not perfect since it
       still has a black shadow that then jumps to a white one, but
       it's better than a complete white status bar. */
    %hook CoverSheetViewController

    /* Tapping the stock Now Playing artwork makes MediaRemoteUI draw the zoomed artwork
       in a scene that SpringBoard hosts as the cover sheet's background content, and
       drops it again when the artwork shrinks. Pause our content while that is shown. */
    - (void)_addBackgroundContentViewControllerForAction:(id)action {
        %orig;
        SAUpdateNowPlayingArtworkExpanded((UIViewController *)self, @"background content added");
    }

    - (void)_removeBackgroundContentViewController {
        %orig;
        SAUpdateNowPlayingArtworkExpanded((UIViewController *)self, @"background content removed");
    }

    /* The cover sheet is gone (unlock): never leave the expanded flag stuck on. */
    - (void)viewDidDisappear:(BOOL)animated {
        %orig;
        manager.nowPlayingArtworkExpanded = NO;
    }

    - (UIStatusBar *)_createFakeStatusBar {
        if (manager.enabledMode == HomescreenMode)
            return %orig;

        UIStatusBar *orig = %orig;

        SAColorInfo *info = manager.colorInfo;
        if (info)
            orig.foregroundColor = info.textColor;

        return orig;
    }

    %end
    // ---

    %hook SBCoverSheetPrimarySlidingViewController
    %property (nonatomic, retain) SAViewController *canvasNormalViewController;
    %property (nonatomic, retain) SAViewController *canvasFadeOutViewController;
    %end
%end


/* Lockscreen ("NC pulldown") */

/* The wallpaper views shown while the cover sheet is pulled down or the notification list is scrolled are
   SBWallpaperEffectViews that get created in several places and recreated all the time. Rather than hooking
   every creation path, share one controller per kind and move it to whichever of these views appears. */
static SAViewController *saPanelController;
static SAViewController *saFadeOutPanelController;

static SAViewController *getPanelController(BOOL fadeOut) {
    if (fadeOut) {
        if (!saFadeOutPanelController) {
            // The blur view does not rotate, so we should not counter-rotate our canvas view
            saFadeOutPanelController = [[SAViewController alloc] initWithTargetView:nil
                                                                            manager:manager
                                                                noAutomaticRotation:YES];
        }
        return saFadeOutPanelController;
    }

    if (!saPanelController)
        saPanelController = [[SAViewController alloc] initWithManager:manager];
    return saPanelController;
}

%group SlidingViewControllerPanels
%hook SBWallpaperEffectView

- (void)didMoveToWindow {
    %orig;

    if (!self.window)
        return;

    /* Prefer the effect view's own blur view, which does not depend on how the subviews are nested. */
    UIView *blurView = self.blurView;
    if (![NSStringFromClass(blurView.class) isEqualToString:@"PBUIFakeBlurView"]) {
        blurView = nil;
        for (UIView *subview in self.subviews) {
            if ([NSStringFromClass(subview.class) isEqualToString:@"PBUIFakeBlurView"]) {
                blurView = subview;
                break;
            }
        }
    }

    if (SADebugOn) {
        log(@"effect view %@ appeared: blurView=%@ transitionBlurView=%@ subviews=%@",
            self, self.blurView, self.transitionBlurView, self.subviews);
    }
    if (!blurView)
        return;

    /* Identify the kind of panel by the sliding view controller that owns it, falling back to the description. */
    SBCoverSheetPrimarySlidingViewController *slidingViewController = getSlidingViewController();
    BOOL fadeOut = self == slidingViewController.panelFadeOutWallpaperEffectView;
    if (!fadeOut && self != slidingViewController.panelWallpaperEffectView)
        fadeOut = [self.description containsString:@"startStyle"];

    SAViewController *controller = getPanelController(fadeOut);
    log(@"moving %@ (fadeOut: %d) into %@", controller, fadeOut, blurView);
    [controller setTargetView:blurView];
}

%end

%hook SBCoverSheetPrimarySlidingViewController

- (void)_createFadeOutWallpaperEffectViewIfNeeded {
    %orig;

    self.canvasFadeOutViewController = getPanelController(YES);
}

%new
- (void)sa_hideWallpaperView:(BOOL)hide {
    UIView *blurView = self.panelFadeOutWallpaperEffectView.blurView;
    if (blurView)
        MSHookIvar<UIView *>(blurView, "_wallpaperView").hidden = hide;
}

- (void)_createPanelWallpaperEffectViewIfNeeded {
    %orig;

    self.canvasNormalViewController = getPanelController(NO);
}

%end
%end
// ---


/* Homescreen down below */
/* Make app labels coloring persistent after unlock */
%group Homescreen
%hook SBIconController

- (void)setLegibilitySettings:(_UILegibilitySettings *)settings {
    _UILegibilitySettings *mSettings = manager.legibilitySettings;
    if (mSettings)
        return %orig(mSettings);
    %orig;
}

%end
%end

/* Folder icons */
%group FolderIcons
%hook SBFolderIconImageView

- (void)updateImageAnimated:(BOOL)animated {
    %orig;

    UIColor *color = self.icon ? manager.folderColor : nil;
    [self sa_colorizeFolderBackground:color];
}

%new
- (void)sa_colorizeFolderBackground:(UIColor *)color {
    SBWallpaperEffectView *backgroundView = [self backgroundView];
    if ([backgroundView isKindOfClass:%c(SBWallpaperEffectView)]) {
        backgroundView.blurView.hidden = color != nil;
        backgroundView.backgroundColor = color;
    }
}

%end

/* Background of an open folder */
%hook SBFloatyFolderView

- (void)enumeratePageBackgroundViewsUsingBlock:(void(^)(SBFloatyFolderBackgroundClipView *))block {
    UIColor *color = manager.folderBackgroundColor;
    if (!color)
        return %orig;

    void (^newBlock)(SBFloatyFolderBackgroundClipView *) = ^(SBFloatyFolderBackgroundClipView *clipView) {
        block(clipView);
        [clipView nu_colorizeFolderBackground:color];
    };

    %orig(newBlock);
}

%end

%hook SBFloatyFolderBackgroundClipView

%new
- (void)nu_colorizeFolderBackground:(UIColor *)color {
    SBFolderBackgroundView *backgroundView = self.backgroundView;

    // In case some other tweak removed this one
    if (!backgroundView)
        return;

    UIView *view = MSHookIvar<UIView *>(backgroundView, "_blurView");
    if (!view)
        view = MSHookIvar<UIView *>(backgroundView, "_tintView");
    view.backgroundColor = color;
}

%end
// ---
%end


%ctor {
    NSString *bundleID = [NSBundle mainBundle].bundleIdentifier;
    NSDictionary *preferences = [NSDictionary dictionaryWithContentsOfFile:kPrefPath];

    /* Don't inject this into Spotify. */
    if (![bundleID isEqualToString:kSpringBoardBundleID])
        return;

    manager = [[SAManager alloc] init];
    [manager setupWithPreferences:preferences];

    %init(PBUIWallpaperViewController);
    %init(SpringBoard);
    %init;

    /* The media widget inactivity hooks do not exist on iOS 16. Assume it is active. */
    [manager mediaWidgetDidActivate:YES];

    /* If something is already playing when SpringBoard starts (e.g. after a respring),
       the "now playing app changed" notification has already been posted. Replay it,
       but only once SpringBoard has finished launching: touching SBLockScreenManager
       earlier recursively locks its dispatch_once while it is being created. */
    __block id launchObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:UIApplicationDidFinishLaunchingNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        [[NSNotificationCenter defaultCenter] removeObserver:launchObserver];
        SBMediaController *mediaController = [%c(SBMediaController) sharedInstance];
        log(@"initial now playing app: %@", [mediaController nowPlayingApplication]);
        if ([mediaController nowPlayingApplication])
            [[NSNotificationCenter defaultCenter] postNotificationName:@"SBMediaNowPlayingAppChangedNotification"
                                                                object:mediaController];
    }];

    if (manager.enabledMode != HomescreenMode) {
        Class coverSheetViewControllerClass = %c(CSCoverSheetViewController);
        Class coverSheetViewClass = %c(CSCoverSheetView);
        %init(Lockscreen, CoverSheetViewController = coverSheetViewControllerClass,
                          CoverSheetView = coverSheetViewClass);
        %init(SlidingViewControllerPanels);
    }
    if (manager.enabledMode != LockscreenMode) {
        %init(Homescreen);
        %init(FolderIcons);
    }
}
