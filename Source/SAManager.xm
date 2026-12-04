#import "SAManager.h"
#import "Common.h"
#import <notify.h>
#import "SpringBoard.h"
#import "ApplicationProcesses.h"
#import <SpringBoard/SBMediaController.h>
#import <MediaRemote/MediaRemote.h>
#import "Artwork.h"
#import "PlaceholderImages.h"
#import <AVFoundation/AVAsset.h>
#import <AVFoundation/AVAssetImageGenerator.h>
#import "ColorFlow.h"
#import "WeatherLock.h"
#import <HBLog.h>

#define kNotificationNameDidChangeDisplayStatus "com.apple.iokit.hid.displayStatus"
#define kSBApplicationProcessStateDidChange @"SBApplicationProcessStateDidChange"
#define kSBMediaNowPlayingAppChangedNotification @"SBMediaNowPlayingAppChangedNotification"


@interface NSValue (Missing)
+ (NSValue *)valueWithCMTime:(CMTime)time;
@end

@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
@property (nonatomic, readonly) NSURL *dataContainerURL;
@end

extern SBWallpaperController *getWallpaperController();
extern SBCoverSheetPrimarySlidingViewController *getSlidingViewController();
extern SAManager *manager;


@implementation SAManager {
    int _canvasNotifyToken;
    BOOL _canvasNotifyRegistered;
    int _notifyTokenForDidChangeDisplayStatus;
    int _notifyTokenForSettingsChanged;

    BOOL _registeredAutoPlayPauseEvents;
    BOOL _subscribedToArtwork;
    NSSet *_enabledApps;

    BOOL _manuallyPaused;
    long long _posterVariant;
    BOOL _hasPosterVariant;
    BOOL _playing;
    UIImpactFeedbackGenerator *_hapticGenerator;

    NSString *_trackIdentifier;
    NSString *_artworkIdentifier;

    UIImage *_canvasArtworkImage;
    BOOL _useCanvasArtworkTimer;
    NSTimer *_canvasArtworkTimer;

    BOOL _didInit;
    BOOL _dockHidden;
    BOOL _screenTurnedOn;
    BOOL _mediaPlaying;
    BOOL _mediaWidgetActive;

    BOOL _colorFlowEnabled;

    /* This is used when using artwork animations.
       It isn't possible to change the artwork in
       the background when there are animations present.
       The solution is to mark the change as pending
       and check on every unlock, app exit. */
    BOOL _hasPendingArtworkChange;
    BOOL _shouldAddRotation;
    BOOL _shouldRemoveRotation;

    NSString *_canvasURL;

    /* The ones below exist because of Spotify Connect. If playing through
       Connect and then exiting the app, the now playing app will be removed.
       However, when opening the app again, it registers Spotify once again.
       It's just that there are no artwork or canvas events being fired by
       that point. */
    NSString *_bundleID;
    NSString *_previousCanvasURL;
    AVAsset *_previousCanvasAsset;
    // ---

    Mode _mode;
    Mode _previousMode;

    NSMutableArray *_viewControllers;

    NSArray<UIImage *> *_ignoredImages;
    NSTimer *_placeholderArtworkTimer;

    BOOL _tintFolderIcons;
    BOOL _artworkEnabled;
    ArtworkBackgroundMode _artworkBackgroundMode;
    UIColor *_staticColor;
    BlurColoringMode _blurColoringMode;
    OverrideTextColorMode _overrideTextColorMode;

    BOOL _animateArtwork;
    int _artworkRotationSpeed;
    BOOL _artworkCenterEnabled;
    int _artworkCenterSizePercentage;
    NSNumber *_blurRadius;
    int _artworkCornerRadiusPercentage;
    BOOL _canvasEnabled;
    BOOL _pauseContentWithMedia;

    /* Hide the content once the media has been paused for a while, show it again on play. */
    BOOL _hideArtworkWhenPaused;
    int _hideArtworkPauseDelay;
    NSTimer *_hideWhenPausedTimer;
    int _scheduledHideDelay;
    NSDate *_pausedSince; // Wall clock: timers don't count while the device sleeps
    BOOL _hiddenByPause;
    BOOL _showingAfterPause;
    BOOL _showingContent;   // Content is currently drawn
    BOOL _staleContent;     // Drawn content belongs to an app that is no longer the now playing one
    NSString *_hiddenTrackIdentifier;

    /* Decided once at launch: the hooks installed then can't change afterwards. */
    BOOL _didDecideLockscreen;
    BOOL _lockscreenSkipped;
}

#pragma mark Public

+ (instancetype)sharedManager {
    return manager;
}

- (void)setupWithPreferences:(NSDictionary *)preferences {
    _didInit = YES;
    _screenTurnedOn = YES;

    [self _fillPropertiesFromSettings:preferences];

    if (_animateArtwork)
        [self _registerAutoPlayPauseEvents];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_nowPlayingAppChanged:)
                                                 name:kSBMediaNowPlayingAppChangedNotification
                                               object:nil];

    /* While the tweak is disabled nothing may listen: _configureWithBundleID: (which filters by app)
       is never reached then, so a subscription made here would never be undone. */
    if (_enabled && _artworkEnabled)
        [self _subscribeToArtworkChanges];

    /* Needed by both pausing content with the media and hiding it after a pause. */
    [self _subscribeToMediaPlayPause];

    _viewControllers = [NSMutableArray new];

    notify_register_dispatch(kSettingsChanged,
        &_notifyTokenForSettingsChanged,
        dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0l),
        ^(int _) {
            [self _updateConfigurationWithDictionary:[NSDictionary dictionaryWithContentsOfFile:kPrefPath]];
        }
    );

    _colorFlowEnabled = %c(CFWPrefsManager) &&
                        ((CFWPrefsManager *)[%c(CFWPrefsManager) sharedInstance]).lockScreenEnabled;
}

- (void)wallpaperRotatedToOrientationInterface:(UIInterfaceOrientation)orientation duration:(CGFloat)duration {
    if (_lastRotatedInterfaceOrientation == orientation)
        return;

    _lastRotatedInterfaceOrientation = orientation;

    float rotation = 0.0;
    if (orientation == UIInterfaceOrientationPortraitUpsideDown) {
        rotation = M_PI;
    } else if (orientation == UIInterfaceOrientationLandscapeLeft) {
        rotation = M_PI / 2.0;
    } else if (orientation == UIInterfaceOrientationLandscapeRight) {
        rotation = M_PI / (- 2.0);
    }

    [self _rotateToRadians:rotation duration:duration];
}

- (void)_rotateToRadians:(float)rotation duration:(float)duration {
    dispatch_async(dispatch_get_main_queue(), ^{
        for (SAViewController *vc in _viewControllers) {
            [vc rotateToRadians:rotation duration:duration];
        }
    });
}

- (void)toggleEnabled {
    [self setEnabled:!_enabled];
}

- (void)setEnabled:(BOOL)enabled {
    _enabled = enabled;

    if (!enabled) {
        [self _configureWithBundleID:nil];
    } else if (_bundleID) {
        [self _configureWithBundleID:_bundleID];
    }
}

- (BOOL)hasContent {
    return [self isCanvasActive] || _artworkImage;
}

- (BOOL)hasPlayableContent {
    return [self isCanvasActive] || [self hasAnimatingArtwork];
}

- (BOOL)isCanvasActive {
    return _canvasURL != nil;
}

- (BOOL)hasAnimatingArtwork {
    return _mode == Artwork && _animateArtwork && !_onlyBackground && _artworkImage;
}

- (BOOL)isManuallyPaused {
    return _manuallyPaused;
}

- (BOOL)isDirty {
    return !_screenTurnedOn ||
           _nowPlayingArtworkExpanded ||
           (_insideApp && !_lockscreenPulledDownInApp);
}

- (void)setupHaptic {
    _hapticGenerator = [[%c(UIImpactFeedbackGenerator) alloc] initWithStyle:UIImpactFeedbackStyleMedium];
}

- (void)togglePlayManually {
    /* If animation was previously manually paused, we need
       to add it again if the artwork image changed. */
    if (_manuallyPaused && _shouldAddRotation)
        [self _addArtworkRotation];

    [_hapticGenerator impactOccurred];
    for (SAViewController *vc in _viewControllers)
        [vc togglePlayPause];

    if (_playing)
        _manuallyPaused = YES;

    _playing = !_playing;
}

- (void)addNewViewController:(SAViewController *)viewController {
    [_viewControllers addObject:viewController];
}

- (void)removeViewController:(SAViewController *)viewController {
    [_viewControllers removeObject:viewController];
}

- (void)updateInControlViewControllerVisibility {
    if (_enabledMode == HomescreenMode) {
        /* With a shared (poster) wallpaper the lockscreen and the homescreen are drawn by the same view,
           so the artwork has to be hidden whenever the lockscreen variant is the active one. */
        BOOL hide = _isSharedWallpaper && _hasPosterVariant && _posterVariant != 1;
        log(@"homescreen only: poster variant %lld (known: %d) -> artwork hidden %d", _posterVariant, _hasPosterVariant, hide);
        _inChargeController.view.hidden = hide;
    } else if (_enabledMode == LockscreenMode) {
        _inChargeController.view.hidden = YES;
    }
}

- (void)posterActiveVariantChanged:(long long)variant {
    dispatch_async(dispatch_get_main_queue(), ^{
        _posterVariant = variant;
        _hasPosterVariant = YES;
        [self updateInControlViewControllerVisibility];
    });
}

- (void)hide {
    [self _reset];
    [self _updateOnMainQueueWithContent:NO];
}

- (BOOL)changedContent {
    return _previousMode != None && _mode != _previousMode;
}

- (BOOL)useBackgroundColor {
    return ![self isCanvasActive] &&
           _artworkBackgroundMode != BlurredImage;
}

- (void)mediaWidgetDidActivate:(BOOL)activate {
    _mediaWidgetActive = activate;

    if ([self hasContent] || _previousCanvasURL) {
        BOOL _isSpotify = isSpotify(_bundleID);
        if (activate) {
            /* Restore canvas if any */
            if (_isSpotify && _previousCanvasURL) {
                _canvasURL = _previousCanvasURL;
                _canvasAsset = _previousCanvasAsset;
            }
            [self _updateOnMainQueueWithContent:YES];
        } else {
            /* Store canvas if any */
            if (_isSpotify) {
                _previousCanvasURL = _canvasURL;
                _previousCanvasAsset = _canvasAsset;
            }

            [self hide];
        }
    }
}

- (void)setLockscreenPulledDownInApp:(BOOL)down {
    _lockscreenPulledDownInApp = down;
    if (_playing != down) {
        if ([self _canAutoPlayPause]) {
            if (_hasPendingArtworkChange)
                [self _updateOnMainQueueWithContent:YES];
            else if (_shouldAddRotation)
                [self _addArtworkRotation];

            [self _setPlayPauseState:down];
        } else if (_shouldRemoveRotation) {
            [self _removeArtworkRotation];
        }
    }
}

- (void)setNowPlayingArtworkExpanded:(BOOL)expanded {
    if (_nowPlayingArtworkExpanded == expanded)
        return;

    _nowPlayingArtworkExpanded = expanded;
    log(@"now playing artwork %@ (playing=%d, playable=%d, canAutoPlayPause=%d)",
        expanded ? @"expanded -> pause" : @"collapsed -> resume",
        _playing, [self hasPlayableContent], [self _canAutoPlayPause]);

    if (![self hasPlayableContent])
        return;

    if (expanded) {
        [self _setPlayPauseState:NO];
        return;
    }

    /* Same resume path as turning the screen back on. */
    if (![self _canAutoPlayPause] || [self isDirty])
        return;

    if (_hasPendingArtworkChange)
        [self _updateOnMainQueueWithContent:YES];
    else if (_shouldAddRotation)
        [self _addArtworkRotation];

    [self _setPlayPauseState:YES];
}

- (CMTime)canvasCurrentTime {
    return [_inChargeController canvasCurrentTime];
}

- (NSNumber *)artworkAnimationTime {
    return [_inChargeController artworkAnimationTime];
}

- (void)videoEnded {
    for (SAViewController *vc in _viewControllers)
        [vc replayVideo];
}

- (int)artworkCornerRadiusPercentage {
    return _animateArtwork ? 100 : _artworkCornerRadiusPercentage;
}

- (void)setShouldAddRotation {
    _shouldAddRotation = YES;
}

#pragma mark Private

- (NSSet *)_getEnabledApps:(NSArray *)apps {
    return [NSSet setWithArray:apps ? : SADefaultEnabledApps()];
}

/* Load data from preferences. */
- (void)_fillPropertiesFromSettings:(NSDictionary *)preferences {
    id current = preferences[kEnabled];
    _enabled = !current | [current boolValue];

    current = preferences[kEnabledMode];
    _enabledMode = current ? (EnabledMode)[current intValue] : BothMode;

    current = preferences[kTintFolderIcons];
    _tintFolderIcons = !current || [current boolValue];

    current = preferences[kArtworkEnabled];
    _artworkEnabled = !current || [current boolValue];

    current = preferences[kEnabledApps];
    _enabledApps = [self _getEnabledApps:current];

    current = preferences[kArtworkBackgroundMode];
    if (current) {
        _artworkBackgroundMode = (ArtworkBackgroundMode)[current intValue];
        if (_artworkBackgroundMode == StaticColor)
            [self _updateStaticColor:preferences];
        else
            _staticColor = nil;
    } else {
        _artworkBackgroundMode = BlurredImage;
        _staticColor = nil;
    }

    current = preferences[kOnlyBackground];
    _onlyBackground = current && [current boolValue];

    current = preferences[kBlurColoringMode];
    _blurColoringMode = current ? (BlurColoringMode)[current intValue] :
                                  BasedOnArtwork;

    current = preferences[kOverrideTextColorMode];
    _overrideTextColorMode = current ? (OverrideTextColorMode)[current intValue] :
                                       InheritFromBlurMode;

    current = preferences[kBlurRadius];
    _blurRadius = current ? : @(22.0f);

    current = preferences[kAnimateArtwork];
    _animateArtwork = current && [current boolValue];

    current = preferences[kArtworkRotationSpeed];
    _artworkRotationSpeed = current ? MAX([current intValue], 1) : 100;

    current = preferences[kArtworkCenterEnabled];
    _artworkCenterEnabled = !current || [current boolValue];

    current = preferences[kArtworkCenterSizePercentage];
    _artworkCenterSizePercentage = current ? [current intValue] : kArtworkCenterSizeDefault;

    current = preferences[kArtworkCornerRadiusPercentage];
    _artworkCornerRadiusPercentage = current ? [current intValue] : 10;

    current = preferences[kArtworkWidthPercentage];
    _artworkWidthPercentage = current ? [current intValue] : 70;

    current = preferences[kArtworkYOffsetPercentage];
    _artworkYOffsetPercentage = current ? [current intValue] : 0;

    current = preferences[kCanvasEnabled];
    _canvasEnabled = !current || [current boolValue];

    current = preferences[kShakeToPause];
    _shakeToPause = !current || [current boolValue];

    if (_enabledMode != LockscreenMode) {
        current = preferences[kHideDockBackground];
        _hideDockBackground = !current || [current boolValue];
    }

    current = preferences[kPauseContentWithMedia];
    _pauseContentWithMedia = !current || [current boolValue];

    current = preferences[kHideArtworkWhenPaused];
    _hideArtworkWhenPaused = !current || [current boolValue];

    current = preferences[kHideArtworkPauseDelay];
    int delay = current ? [current intValue] : kHideArtworkPauseDelayDefault;
    _hideArtworkPauseDelay = MAX(kHideArtworkPauseDelayMin, MIN(kHideArtworkPauseDelayMax, delay));

    /* Since iOS 16 the stock Now Playing widget already zooms the artwork on the lockscreen, so the
       lockscreen is only worth taking over for what the stock one can't do: animated artwork and
       video artwork. Without either, behave as if only the homescreen had been chosen.
       Like the mode itself, this is decided once at launch (a change needs a respring). */
    if (!_didDecideLockscreen) {
        _didDecideLockscreen = YES;
        _lockscreenSkipped = _enabledMode == BothMode && !_animateArtwork && !_canvasEnabled;
        log(@"lockscreen skipped: %d (mode %d, animate %d, canvas %d)",
            _lockscreenSkipped, _enabledMode, _animateArtwork, _canvasEnabled);
    }
    if (_lockscreenSkipped && _enabledMode == BothMode)
        _enabledMode = HomescreenMode;
}

- (void)_updateStaticColor:(NSDictionary *)preferences {
    NSString *current = preferences[kStaticColor];
    _staticColor = SAColorFromString(current) ?: UIColor.blackColor;
}

/* Check if some changes are required because of a change in preferences. */
- (void)_updateConfigurationWithDictionary:(NSDictionary *)preferences {
    NSSet *newEnabledApps = [self _getEnabledApps:preferences[kEnabledApps]];
    if (_bundleID) {
        if (![_enabledApps containsObject:_bundleID] &&
            [newEnabledApps containsObject:_bundleID]) {
            [self _requestManualUpdateToSpotify:NO];
        } else if ([_enabledApps containsObject:_bundleID] &&
                   ![newEnabledApps containsObject:_bundleID]) {
            _artworkImage = nil;
            _canvasURL = nil;
            _canvasAsset = nil;
            [self _updateOnMainQueueWithContent:NO];
        }
    }

    NSNumber *current = preferences[kTintFolderIcons];
    if (current) {
        BOOL tintFolderIcons = [current boolValue];
        if (tintFolderIcons != _tintFolderIcons) {
            _tintFolderIcons = tintFolderIcons;

            dispatch_async(dispatch_get_main_queue(), ^{
                SBIconController *iconController = [%c(SBIconController) sharedInstance];
                [self _colorFolderIconsWithIconController:iconController
                                     rootFolderController:[iconController _rootFolderController]
                                                   revert:!tintFolderIcons];
            });
        }
    }

    current = preferences[kArtworkEnabled];
    if (current) {
        BOOL artworkEnabled = [current boolValue];
        if (artworkEnabled != _artworkEnabled) {
            if (!artworkEnabled) {
                [self _unsubscribeToArtworkChangesAndClean];
            } else if (_enabled) {
                [self _subscribeToArtworkChanges];
                [self _requestManualUpdateToSpotify:NO];
            }
        }
    }

    current = preferences[kOnlyBackground];
    if (current) {
        BOOL onlyBackground = current && [current boolValue];
        if (onlyBackground != _onlyBackground)
            [self _updateArtworkImage:onlyBackground];
    }

    current = preferences[kArtworkCornerRadiusPercentage];
    if (current) {
        int artworkCornerRadiusPercentage = [current intValue];
        if (artworkCornerRadiusPercentage != _artworkCornerRadiusPercentage) {
            _artworkCornerRadiusPercentage = artworkCornerRadiusPercentage;
            [self _updateArtworkCornerRadius];
        }
    }

    current = preferences[kArtworkRotationSpeed];
    if (current && MAX([current intValue], 1) != _artworkRotationSpeed) {
        _artworkRotationSpeed = MAX([current intValue], 1);
        dispatch_async(dispatch_get_main_queue(), ^{
            for (SAViewController *vc in _viewControllers)
                [vc updateArtworkRotationSpeed];
        });
    }

    current = preferences[kAnimateArtwork];
    BOOL animateArtwork = current && [current boolValue];
    current = preferences[kCanvasEnabled];
    BOOL canvasEnabled = !current || [current boolValue];

    if (current && canvasEnabled != _canvasEnabled) {
        if (!canvasEnabled) {
            _previousCanvasURL = _canvasURL;
            _previousCanvasAsset = _canvasAsset;

            _artworkImage = _canvasArtworkImage;
            _canvasURL = nil;
            _canvasAsset = nil;
            _canvasThumbnail = nil;
            _canvasArtworkImage = nil;
            [self _getColorInfoWithStaticColorForImage:_artworkImage];

            if (_mode == Canvas) {
                _mode = Artwork;
                _previousMode = Canvas;
            }

            /* Don't disable auto play pause events
               if artwork animation is enabled. */
            if (!animateArtwork)
                [self _unregisterAutoPlayPauseEvents];
        } else {
            if (_previousCanvasURL) {
                _canvasURL = _previousCanvasURL;
                _canvasAsset = _previousCanvasAsset;
                _canvasArtworkImage = _artworkImage;

                _mode = Canvas;
                _previousMode = Artwork;
            }
            if (_enabled)
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self _registerSpotifyNotifications];
                });
        }
    }

    if (_animateArtwork != animateArtwork) {
        _animateArtwork = animateArtwork;
        [self _updateArtworkCornerRadius];

        if (animateArtwork) {
            [self _registerAutoPlayPauseEvents];
        } else {
            // Restore views from previous animation
            _shouldRemoveRotation = YES;

            if (!canvasEnabled)
                [self _unregisterAutoPlayPauseEvents];
        }
    }

    current = preferences[kPauseContentWithMedia];
    if (current) {
        BOOL pauseContentWithMedia = [current boolValue];
        if (pauseContentWithMedia != _pauseContentWithMedia) {
            /* The play/pause notification stays subscribed, hiding after a pause needs it too. */
            if (pauseContentWithMedia && ![self isDirty])
                [self _setPlayPauseState:[[%c(SBMediaController) sharedInstance] isPlaying]];
        }
    }

    BOOL updateArtworkFrames = NO;

    /* The center hole is part of the mask that is rebuilt together with the frames. */
    current = preferences[kArtworkCenterSizePercentage];
    if (current)
        updateArtworkFrames = [current intValue] != _artworkCenterSizePercentage;

    current = preferences[kArtworkCenterEnabled];
    if (current && !updateArtworkFrames)
        updateArtworkFrames = [current boolValue] != _artworkCenterEnabled;

    current = preferences[kArtworkWidthPercentage];
    if (current) {
        int artworkWidthPercentage = [current intValue];
        if (!updateArtworkFrames)
            updateArtworkFrames = artworkWidthPercentage != _artworkWidthPercentage;
    }

    current = preferences[kArtworkYOffsetPercentage];
    if (current) {
        int artworkYOffsetPercentage = [current intValue];
        if (!updateArtworkFrames)
            updateArtworkFrames = artworkYOffsetPercentage != _artworkWidthPercentage;
    }

    current = preferences[kArtworkBackgroundMode];
    if (current) {
        ArtworkBackgroundMode artworkBackgroundMode = (ArtworkBackgroundMode)[current intValue];
        if (artworkBackgroundMode != _artworkBackgroundMode) {
            if (_artworkImage && !_canvasURL) {
                _blurredImage = nil;
                _colorInfo = nil;

                if (artworkBackgroundMode == StaticColor)
                    [self _updateStaticColor:preferences];

                // Updating these here as the updated values are required below
                _artworkBackgroundMode = artworkBackgroundMode;
                [self _getColorInfoWithStaticColorForImage:_artworkImage];

                // This requires the _colorInfo to be updated
                if (artworkBackgroundMode == BlurredImage)
                    [self _updateBlurEffect];
            }
        } else if (_artworkBackgroundMode == StaticColor) {
            // Static color might have changed, we have to read it to check
            UIColor *previousStaticColor = _staticColor;
            [self _updateStaticColor:preferences];
            if (![previousStaticColor isEqual:_staticColor])
                [self _getColorInfoWithStaticColorForImage:_artworkImage];
        }
    }

    if (_artworkBackgroundMode == BlurredImage) {
        current = preferences[kBlurRadius];
        BOOL shouldUpdateBlur = NO;
        if (current && ![current isEqualToNumber:_blurRadius] && _artworkImage) {
            _blurRadius = current;
            shouldUpdateBlur = YES;
        } else {
            current = preferences[kBlurColoringMode];
            if (current) {
                BlurColoringMode blurColoringMode = (BlurColoringMode)[current intValue];
                if (blurColoringMode != _blurColoringMode) {
                    _blurColoringMode = blurColoringMode;
                    shouldUpdateBlur = YES;
                }
            }
        }

        if (shouldUpdateBlur) {
            [self _updateBlurEffect];
            [self _updateBlur];
        }
    }

    current = preferences[kEnabled];
    BOOL enabled = !current | [current boolValue];
    if (_enabled != enabled) {
        [self setEnabled:enabled];
    }

    [self _fillPropertiesFromSettings:preferences];
    [self _updateHideWhenPausedWithPlaying:[[%c(SBMediaController) sharedInstance] isPlaying]];

    if (updateArtworkFrames)
        [self _updateArtworkFrames];

    if ([self _allowActivate])
        [self _updateOnMainQueueWithContent:[self hasContent]];
}

- (void)_updateBlur {
    BOOL blur = ![_blurRadius isEqualToNumber:@0];
    dispatch_async(dispatch_get_main_queue(), ^{
        for (SAViewController *vc in _viewControllers)
            [vc updateBlurEffect:blur];
    });
}

- (void)_updateArtworkCornerRadius {
    int cornerRadiusPercentage = [self artworkCornerRadiusPercentage];
    dispatch_async(dispatch_get_main_queue(), ^{
        for (SAViewController *vc in _viewControllers)
            [vc updateArtworkCornerRadius:cornerRadiusPercentage];
    });
}

- (void)_updateArtworkFrames {
    dispatch_async(dispatch_get_main_queue(), ^{
        for (SAViewController *vc in _viewControllers)
            [vc updateArtworkWidthPercentage:_artworkWidthPercentage
                           yOffsetPercentage:_artworkYOffsetPercentage];
    });
}

- (void)_updateArtworkImage:(BOOL)onlyBackground {
    UIImage *artwork = onlyBackground ? nil : _artworkImage;

    if (_animateArtwork) {
        if (onlyBackground) {
            _shouldAddRotation = NO;
            _shouldRemoveRotation = YES;
        } else {
            _shouldRemoveRotation = NO;
            _shouldAddRotation = YES;
        }
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        for (SAViewController *vc in _viewControllers)
            [vc setArtwork:artwork];
    });
}

- (void)_subscribeToMediaPlayPause {
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_playPauseChanged:)
                                                 name:(__bridge NSString *)kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification
                                               object:nil];
}

- (void)_subscribeToArtworkChanges {
    if (_subscribedToArtwork)
        return;

    _subscribedToArtwork = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_nowPlayingChanged:)
                                                 name:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoDidChangeNotification
                                               object:nil];
}

- (void)_unsubscribeToArtworkChanges {
    if (!_subscribedToArtwork)
        return;

    _subscribedToArtwork = NO;
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoDidChangeNotification
                                                  object:nil];
}

- (void)_unsubscribeToArtworkChangesAndClean {
    [self _unsubscribeToArtworkChanges];
    _ignoredImages = nil;
    _artworkIdentifier = nil;
    _artworkImage = nil;
}

- (void)_registerAutoPlayPauseEvents {
    if (_registeredAutoPlayPauseEvents)
        return;
    _registeredAutoPlayPauseEvents = YES;

    [self _registerScreenEvent];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_handleCurrentAppChanged:)
                                                 name:kSBApplicationProcessStateDidChange
                                               object:nil];
}

- (void)_unregisterAutoPlayPauseEvents {
    if (!_registeredAutoPlayPauseEvents)
        return;
    _registeredAutoPlayPauseEvents = NO;

    [self _unregisterScreenEvent];

    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:kSBApplicationProcessStateDidChange
                                                  object:nil];
}

// Should only be called if _canvasEnabled is set
- (void)_registerSpotifyNotifications {
    if (!_canvasNotifyRegistered) {
        _canvasNotifyRegistered = YES;
        notify_register_dispatch(kCanvasChangedNotification,
            &_canvasNotifyToken,
            dispatch_get_main_queue(),
            ^(int _) {
                [self _readCanvasInfoFromSpotify];
            });
        log(@"registered for canvas notifications");

        /* Spotify only reports a Canvas when it starts loading it, so after a respring
           (or when enabling the tweak) pick up the last one it wrote. */
        dispatch_async(dispatch_get_main_queue(), ^{
            [self _readCanvasInfoFromSpotify];
        });
    }

    [self _registerAutoPlayPauseEvents];
}

- (void)_unregisterSpotifyNotifications {
    if (_canvasNotifyRegistered) {
        notify_cancel(_canvasNotifyToken);
        _canvasNotifyRegistered = NO;
    }
}

/* Spotify is sandboxed and cannot talk to SpringBoard directly. It writes the info to a file in its
   own container and posts a notification, SpringBoard is allowed to read the container. */
- (void)_readCanvasInfoFromSpotify {
    NSString *bundleID = _bundleID;
    if (!_enabled || !isSpotify(bundleID))
        return;

    NSURL *container = [[%c(LSApplicationProxy) applicationProxyForIdentifier:bundleID] dataContainerURL];
    NSString *path = [[container.path stringByAppendingPathComponent:@"tmp"] stringByAppendingPathComponent:kCanvasInfoFileName];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:path];
    log(@"canvas notification, bundle %@, file %@ -> %@", bundleID, path, info);
    if (info)
        [self _handleIncomingMessage:kCanvasMessage withUserInfo:info];
}

- (BOOL)_registerScreenEvent {
    uint32_t result = notify_register_dispatch(kNotificationNameDidChangeDisplayStatus,
        &_notifyTokenForDidChangeDisplayStatus,
        dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0l),
        ^(int _) {
            uint64_t state;
            notify_get_state(_notifyTokenForDidChangeDisplayStatus, &state);
            _screenTurnedOn = BOOL(state);

            if (_screenTurnedOn) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self _resyncHideWhenPaused];
                });
            }

            /* If going to the lockscreen when only homescreen is enabled,
               we need to hide the view if using a shared wallpaper. */
            if (_enabledMode == HomescreenMode && _isSharedWallpaper) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (_screenTurnedOn)
                        [self updateInControlViewControllerVisibility];
                    else
                        _inChargeController.view.hidden = YES;
                });
            }

            /* The app that was in front when the device got locked is still considered to be
               in the foreground, but the wallpaper is what the user sees on the lockscreen. */
            BOOL locked = [self _isDeviceLocked];
            BOOL insideApp = _insideApp && !locked;
            BOOL contentVisible = _screenTurnedOn && !insideApp;
            log(@"display status %llu: screenOn=%d insideApp=%d locked=%d canAutoPlayPause=%d hasContent=%d",
                state, _screenTurnedOn, _insideApp, locked, [self _canAutoPlayPause], [self hasContent]);

            if (![self _canAutoPlayPause]) {
                // Check pending animation removal
                if (_shouldRemoveRotation && contentVisible)
                    [self _removeArtworkRotation];
                return;
            }

            /* If animation needs to be added, do that instead of resuming nothing */
            if (contentVisible && [self hasAnimatingArtwork]) {
                if (_hasPendingArtworkChange)
                    [self _updateOnMainQueueWithContent:YES];
                // Check pending animation addition
                else if (_shouldAddRotation)
                    [self _addArtworkRotation];
            }

            if (!insideApp && [self hasContent])
                [self _setPlayPauseState:_screenTurnedOn];
        });

    return result == NOTIFY_STATUS_OK;
}

- (BOOL)_unregisterScreenEvent {
    return notify_cancel(_notifyTokenForDidChangeDisplayStatus) == NOTIFY_STATUS_OK;
}

- (void)_setPlayPauseState:(BOOL)newState {
    log(@"setPlayPauseState %d (was %d), canAutoPlayPause=%d mediaPlaying=%d mediaWidgetActive=%d", newState, _playing, [self _canAutoPlayPause], _mediaPlaying, _mediaWidgetActive);
    if (_playing == newState)
        return;

    _manuallyPaused = NO;
    _playing = newState;

    dispatch_async(dispatch_get_main_queue(), ^{
        for (SAViewController *vc in _viewControllers)
            [vc togglePlayPauseWithState:newState];
    });
}

- (void)_sendCanvasUpdatedEvent {
    if (_canvasURL) {
        [self _thumbnailFromAsset:_canvasAsset withCompletion:^(UIImage *image) {
            _canvasThumbnail = image;

            if (![self _allowActivate]) {
                if (image)
                    _colorInfo = [SAImageHelper colorsForImage:image];
            } else {
                _colorInfo = image ? [SAImageHelper colorsForImage:image] : nil;
                [self _updateOnMainQueueWithContent:YES];
            }
        }];
        return;
    } else {
        [self _updateOnMainQueueWithContent:NO];
    }
}

- (void)_tryHideDock:(BOOL)hide {
    if (hide == _dockHidden)
        return;

    [self _hideDock:hide];
}

- (void)_hideDock:(BOOL)hide {
    _dockHidden = hide;

    UIView *backgroundView;
    SBIconController *iconController = [%c(SBIconController) sharedInstance];

    /* The floating dock controller is only reachable through APIs that exist on older iOS versions
       (SBIconController.floatingDockController is iOS 13 only), so fall back to the normal dock. */
    SBFloatingDockController *floatingDockController = nil;
    if ([%c(SBFloatingDockController) isFloatingDockSupported]) {
        if ([%c(SBFloatingDockController) respondsToSelector:@selector(sharedInstance)])
            floatingDockController = [%c(SBFloatingDockController) sharedInstance];
        else if ([iconController respondsToSelector:@selector(floatingDockController)])
            floatingDockController = iconController.floatingDockController;
    }

    if (floatingDockController) {
        SBFloatingDockRootViewController *rootDockViewController = (SBFloatingDockRootViewController *)floatingDockController.viewController;
        SBFloatingDockView *floatingDockView = rootDockViewController.floatingDockViewController.dockView;
        backgroundView = floatingDockView.mainPlatterView.backgroundView;
    } else {
        SBRootFolderController *rootFolderController = [iconController _rootFolderController];
        SBDockView *dockView = [rootFolderController.contentView dockView];
        if (!dockView)
            return;

        backgroundView = MSHookIvar<UIView *>(dockView, "_backgroundView");
    }

    if (!hide)
        backgroundView.hidden = NO;

    [self _animateView:backgroundView hide:hide];
}

- (void)_animateView:(UIView *)view hide:(BOOL)hide {
    if (!hide)
        view.hidden = NO;
    [_inChargeController performLayerOpacityAnimation:view.layer
                                                 show:!hide
                                           completion:^{
        if (hide)
            view.hidden = YES;
    }];
}

- (void)_enableWeatherLockViews:(BOOL)enable {
    WeatherLockManager *weatherLockManager = [%c(WeatherLockManager) sharedInstance];

    if (_enabledMode != LockscreenMode) {
        [self _animateView:weatherLockManager.homeWeather hide:!enable];
    }

    if (_enabledMode != HomescreenMode) {
        [self _animateView:weatherLockManager.lockWeather hide:!enable];
    }
}

- (void)_updateWithContent:(BOOL)content {
    /* While hidden because of the pause, refreshes of the very same track (metadata, wallpaper, app changes)
       must not bring the content back. A new track or playing again does. */
    if (content && _hiddenByPause && _hideArtworkWhenPaused && !_showingAfterPause &&
        (_staleContent || ![[%c(SBMediaController) sharedInstance] isPlaying]) &&
        (_trackIdentifier == _hiddenTrackIdentifier || [_trackIdentifier isEqualToString:_hiddenTrackIdentifier])) {
        log(@"hide when paused: ignoring refresh of the hidden track");
        return;
    }

    _hasPendingArtworkChange = NO;
    _showingContent = content;
    if (content) {
        /* Brought back with new content: count the pause from scratch. */
        if (_hiddenByPause)
            _pausedSince = nil;
        _hiddenByPause = NO;
    }

    id object = nil;
    if (content) {
        object = self;
        [self _overrideLabels];
    } else {
        [self _revertLabels];
    }

    if (%c(WeatherLockManager)) {
        [self _enableWeatherLockViews:!content];
    }

    if (_enabledMode != HomescreenMode) {
        [self _enableLivePhotoGesture:!content];

        // This method is only initiated on some firmwares
        SBCoverSheetPrimarySlidingViewController *slidingViewController = getSlidingViewController();
        if ([slidingViewController respondsToSelector:@selector(sa_hideWallpaperView)])
            [slidingViewController sa_hideWallpaperView:content];
    }

    if (_hideDockBackground)
        [self _tryHideDock:content];

    for (SAViewController *vc in _viewControllers)
        [vc artworkUpdated:object];

    /* New content while the media is paused: the countdown to hide it starts over. */
    if (content)
        [self _updateHideWhenPausedWithPlaying:[[%c(SBMediaController) sharedInstance] isPlaying]];
}

- (void)_updateOnMainQueueWithContent:(BOOL)content {
    if ([NSThread isMainThread]) {
        [self _updateWithContent:content];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self _updateWithContent:content];
        });
    }
}

/* Only allow activate when the media widget is showing */
- (BOOL)_allowActivate {
    return _mediaWidgetActive;
}

- (BOOL)_canAutoPlayPause {
    if (![self hasPlayableContent])
        return NO;

    /* If the user manually paused the video,
       do not resume on screen turn on event */
    if (!_playing && _manuallyPaused)
        return NO;

    /* The stock artwork is covering us, nothing to play. */
    if (_nowPlayingArtworkExpanded)
        return NO;

    if (_pauseContentWithMedia && !_mediaPlaying)
        return NO;

    if (![self _allowActivate])
        return NO;

    return YES;
}

- (void)_handleCurrentAppChanged:(NSNotification *)notification {
    SBApplication *app = notification.object;
    [self _currentAppChanged:app];
}


/* The process state notifications are posted for every app, not only for the one the user is looking at,
   so ask what is actually on screen. Being on the lockscreen or the cover sheet counts as not being in an app. */
- (BOOL)_isActuallyInsideApp {
    SBCoverSheetPresentationManager *coverSheet = [%c(SBCoverSheetPresentationManager) sharedInstance];
    if ([coverSheet isPresented] || [coverSheet isVisible] || [self _isDeviceLocked])
        return NO;

    SpringBoard *springBoard = (SpringBoard *)[%c(SpringBoard) sharedApplication];
    return [springBoard _accessibilityFrontMostApplication] != nil;
}

- (void)recomputeInsideApp {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self _currentAppChanged:nil];
    });
}

- (void)_currentAppChanged:(SBApplication *)app {
    if ([app.bundleIdentifier isEqualToString:@"com.apple.MusicUIService"])
        return;

    BOOL insideApp = [self _isActuallyInsideApp];
    log(@"currentAppChanged %@ -> insideApp %d (was %d)", app.bundleIdentifier, insideApp, _insideApp);

    /* Don't update if nothing changed */
    if (_insideApp == insideApp)
        return;
    _insideApp = insideApp;

    BOOL contentVisible = !_insideApp && ![self _isDeviceLocked];

    if (![self _canAutoPlayPause]) {
        if (_shouldRemoveRotation)
            [self _removeArtworkRotation];
        return;
    }

    /* If animation needs to be added, do that instead of resuming nothing */
    if (contentVisible && [self hasAnimatingArtwork]) {
        if (_hasPendingArtworkChange)
            [self _updateOnMainQueueWithContent:YES];
        else if (_shouldAddRotation)
            [self _addArtworkRotation];
    }

    [self _setPlayPauseState:!insideApp];
}

- (void)_addArtworkRotation {
    _shouldAddRotation = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        for (SAViewController *vc in _viewControllers)
            [vc addArtworkRotation];
    });
}

- (void)_removeArtworkRotation {
    _shouldRemoveRotation = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        for (SAViewController *vc in _viewControllers)
            [vc removeArtworkRotation];
    });
}

- (BOOL)_isDeviceLocked {
    /* Never create the manager from here: this can run while SpringBoard is still creating it. */
    return [%c(SBLockScreenManager) sharedInstanceIfExists].isUILocked;
}

- (void)_requestManualUpdateToSpotify:(BOOL)isSpotify {
    if (isSpotify) {
        notify_post(kManualSpotifyUpdate);
    } else {
        [self _fetchArtwork:^(UIImage *image, NSString *trackIdentifier, NSString *artworkIdentifier) {
            [self _updateArtworkWithImage:image];
        }];
    }
}

- (void)_nowPlayingAppChanged:(NSNotification *)notification {
    SBMediaController *mediaController = notification.object;
    _bundleID = mediaController.nowPlayingApplication.bundleIdentifier;
    log(@"nowPlayingAppChanged: %@ (enabled: %d)", _bundleID, _enabled);

    if (_enabled)
        [self _configureWithBundleID:_bundleID];
}

- (void)_configureWithBundleID:(NSString *)bundleID {
    log(@"configureWithBundleID: %@ artworkEnabled: %d enabledApps: %@", bundleID, _artworkEnabled, _enabledApps);
    if (!bundleID) {
        [self _reset];
        [self _updateOnMainQueueWithContent:NO];

        [self _unsubscribeToArtworkChangesAndClean];
        [self _unregisterSpotifyNotifications];
    } else {
        _artworkImage = nil;
        _staleContent = NO;

        BOOL shouldUseCanvasSupport = isSpotify(bundleID) && _canvasEnabled;
        if (shouldUseCanvasSupport) {
            [self _registerSpotifyNotifications];
        } else {
            [self _unregisterSpotifyNotifications];
            _canvasURL = nil;
            _canvasAsset = nil;
        }

        if (shouldUseCanvasSupport) {
            [self _unsubscribeToArtworkChangesAndClean];
        } else if (![_enabledApps containsObject:bundleID] || !_artworkEnabled) {
            [self _unsubscribeToArtworkChangesAndClean];

            /* The previous app's content stays on screen though nothing of it is playing anymore. It is
               treated like a pause, whatever the new app does. */
            if (_showingContent && _hideArtworkWhenPaused) {
                _staleContent = YES;
                [self _updateHideWhenPausedWithPlaying:NO];
            }
            return;
        } else {
            [self _subscribeToArtworkChanges];

            if ([bundleID isEqualToString:kDeezerBundleID])
                _ignoredImages = @[[SAImageHelper stringToImage:DEEZER_PLACEHOLDER_BASE64],
                                   [SAImageHelper stringToImage:DEEZER_PLACEHOLDER_iOS13_BASE64]];
            else
                _ignoredImages = nil;
        }

        [self _requestManualUpdateToSpotify:shouldUseCanvasSupport];
    }
}

- (void)_setModeToNone {
    _previousMode = _mode;
    _mode = None;
}

- (void)_reset {
    [self _setPlayPauseState:NO];

    [_hideWhenPausedTimer invalidate];
    _hideWhenPausedTimer = nil;
    _hiddenByPause = NO;
    _hiddenTrackIdentifier = nil;
    _pausedSince = nil;
    _staleContent = NO;

    [self _setModeToNone];
    _previousMode = None;

    _canvasURL = nil;
    _canvasAsset = nil;

    _colorInfo = nil;
    _blendedCDBackgroundColor = nil;
    _legibilitySettings = nil;

    _artworkImage = nil;
    _blurredImage = nil;

    _artworkIdentifier = nil;
    _trackIdentifier = nil;
    _ignoredImages = nil;
}

/* Backup mechanism to get the artwork data */
- (void)_getArtworkFromMediaRemote {
    [self _fetchArtwork:^(UIImage *image, NSString *trackIdentifier, NSString *artworkIdentifier) {
        if (![_artworkIdentifier isEqualToString:artworkIdentifier])
            [self _processImageCompletion:trackIdentifier artworkIdentifier:artworkIdentifier](image);
        else if (_placeholderArtworkTimer)
            [self _invalidatePlaceholderArtworkTimer];
    }];
}

- (void)_fetchArtwork:(void (^)(UIImage *, NSString *, NSString *))completion {
    MRMediaRemoteGetNowPlayingInfo(dispatch_get_main_queue(), ^(CFDictionaryRef information) {
        NSDictionary *dict = (__bridge NSDictionary *)information;

        NSData *imageData = dict[(__bridge NSString *)kMRMediaRemoteNowPlayingInfoArtworkData];
        log(@"fetchArtwork: %lu bytes, info keys: %@", (unsigned long)imageData.length, dict.allKeys);
        if (!imageData) {
            /* On iOS 16 the now playing info only contains the artwork identifier,
               the image itself has to be requested through MediaPlayerCore. */
            NSString *trackIdentifier = dict[kMRMediaRemoteNowPlayingInfoContentItemIdentifier];
            NSString *artworkIdentifier = dict[kMRMediaRemoteNowPlayingInfoArtworkIdentifier];
            if (trackIdentifier && artworkIdentifier) {
                [self _fetchArtworkFromMediaPlayerCore:trackIdentifier
                                     artworkIdentifier:artworkIdentifier
                                            completion:completion];
                return;
            }
            return completion(nil, nil, nil);
        }

        // log(@"We got the information: %@ – %@",
        //            dict[(__bridge NSString *)kMRMediaRemoteNowPlayingInfoTitle],
        //            dict[(__bridge NSString *)kMRMediaRemoteNowPlayingInfoArtist]);

        completion([UIImage imageWithData:imageData],
                   dict[kMRMediaRemoteNowPlayingInfoContentItemIdentifier],
                   dict[kMRMediaRemoteNowPlayingInfoArtworkIdentifier]);
    });
}

- (void)_fetchArtworkFromMediaPlayerCore:(NSString *)trackIdentifier
                      artworkIdentifier:(NSString *)artworkIdentifier
                             completion:(void (^)(UIImage *, NSString *, NSString *))completion {
    [[%c(MPCMediaRemoteController) controllerForPlayerPath:[%c(MPCPlayerPath) deviceActivePlayerPath]]
        onCompletion:^(MPCMediaRemoteController *controller) {
            float width = [UIScreen mainScreen].nativeBounds.size.width;
            MPCFuture *request;
            if ([controller respondsToSelector:@selector(contentItemArtworkForContentItemIdentifier:artworkIdentifier:size:)])
                request = [controller contentItemArtworkForContentItemIdentifier:trackIdentifier
                                                               artworkIdentifier:artworkIdentifier
                                                                            size:CGSizeMake(width, width)];
            else
                request = [controller contentItemArtworkForIdentifier:trackIdentifier
                                                                 size:CGSizeMake(width, width)];
            [request onCompletion:^(UIImage *image) {
                log(@"MPC artwork: %@", image);
                completion(image, trackIdentifier, artworkIdentifier);
            }];
        }
    ];
}

- (void)_startPlaceholderArtworkTimer {
    [_placeholderArtworkTimer invalidate];
    _placeholderArtworkTimer = [NSTimer scheduledTimerWithTimeInterval:5.0f
                                                                target:self
                                                              selector:@selector(hide)
                                                              userInfo:nil
                                                               repeats:NO];
}

- (void)_invalidatePlaceholderArtworkTimer {
    [_placeholderArtworkTimer invalidate];
    _placeholderArtworkTimer = nil;
}

- (void (^)(UIImage *))_processImageCompletion:(NSString *)trackIdentifier
                             artworkIdentifier:(NSString *)artworkIdentifier {
    return ^(UIImage *image) {
        // log(@"base64: %@, image: %@", [SAImageHelper imageToString:image], image);
        if (!image || [self _candidatePlaceholderImage:image]) {
            // In case listening to an item without artwork, there no real
            // artwork will follow the default placeholder. To solve that,
            // we need to start a timer here and if some other call was
            // received after that, cancel it. Otherwise hide all views.
            if ([self hasContent]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self _startPlaceholderArtworkTimer];
                });
            }
            return;
        } else if (_placeholderArtworkTimer) {
            [self _invalidatePlaceholderArtworkTimer];
        }

        if (_canvasURL) {
            _canvasArtworkImage = image;
            return;
        }

        [self _updateModeToArtworkWithTrackIdentifier:trackIdentifier];

        _trackIdentifier = trackIdentifier;
        /* Skip showing artwork for canvas track when switching
           (some weird bug that sends the old artwork when changing track) */

        // In case the previous canvas track has the same artwork as the next
        // non-canvas track, we need to hide the canvas stuff here. But we cannot do
        // that since we don't know if it is the bug, where the artwork for the
        // previous canvas track is sent, or not.

        // Solution:
        // The "real" artwork is sent very quickly after the "incorrect" one.
        // If we didn't receive a new (read: "real") artwork during some time period,
        // consider the first and only received artwork as real.
        // However, if another artwork (that's not same on the pixels) does come within
        // that time, discard the first artwork (read: "incorrect") and stop the timer.

        // The timer should only be used when changed content from canvas to artwork
        // (_canvasURL = nil => useTimer).
        if (_previousMode == Canvas && _canvasArtworkImage &&
            [SAImageHelper compareImage:_canvasArtworkImage withImage:image]) {

            if (_useCanvasArtworkTimer) {
                _useCanvasArtworkTimer = NO;
                dispatch_async(dispatch_get_main_queue(), ^{
                    // 0.5f was not enough
                    _canvasArtworkTimer = [NSTimer scheduledTimerWithTimeInterval:1.2f
                                                                           target:self
                                                                         selector:@selector(_canvasArtworkTimerFired:)
                                                                         userInfo:nil
                                                                          repeats:NO];
                });
            } else {
                _canvasArtworkImage = nil;
            }
            return;
        } else if (_canvasArtworkTimer) {
            // If a second new artwork event occurred before
            // the timer fired, cancel the timer.
            [_canvasArtworkTimer invalidate];
        }

        [self _secondPartForImage:image
                artworkIdentifier:artworkIdentifier];
    };
}

- (void)_nowPlayingChanged:(NSNotification *)notification {
    log(@"nowPlayingChanged: %@", notification.userInfo.allKeys);
    if (!_enabled || (_bundleID && ![_enabledApps containsObject:_bundleID]))
        return;

    // Reset these on track change
    _previousCanvasURL = nil;
    _previousCanvasAsset = nil;

    NSDictionary *userInfo = notification.userInfo;
    NSArray *contentItems = userInfo[@"kMRMediaRemoteUpdatedContentItemsUserInfoKey"];

    /* It seems that in the case of no contentItems available,
       invoking the media remote request down below once results
       in the next notification calls have provides them.
       This seems to happen on some 3rd party media clients on
       iOS 13. */
    if (!contentItems || contentItems.count == 0)
        return [self _getArtworkFromMediaRemote];

    MRContentItem *contentItem = contentItems[0];
    NSDictionary *info = [contentItem dictionaryRepresentation];

    NSString *trackIdentifier = info[@"identifier"];
    NSDictionary *metadata = info[@"metadata"];
    log(@"contentItem identifier=%@ metadata keys=%@", trackIdentifier, metadata.allKeys);

    if (!trackIdentifier || !metadata)
        return;

    /* Apple changed the structure in the iOS 13 Music app;
       the artworkIdentifier is not always included anymore.
       For some reason, if not always using the MediaRemote
       approach, concurrent calls occur despite comparing
       the _artworkImage, which result in no animation. */
    NSString *artworkIdentifier = metadata[@"artworkIdentifier"];
    if (!artworkIdentifier ||
        [_bundleID isEqualToString:kMusicBundleID])
        return [self _getArtworkFromMediaRemote];
    else if ([_artworkIdentifier isEqualToString:artworkIdentifier])
        return;

    [[%c(MPCMediaRemoteController) controllerForPlayerPath:[%c(MPCPlayerPath) deviceActivePlayerPath]]
        onCompletion:^(MPCMediaRemoteController *controller) {
            float width = [UIScreen mainScreen].nativeBounds.size.width;
            MPCFuture *request;
            if ([controller respondsToSelector:@selector(contentItemArtworkForContentItemIdentifier:artworkIdentifier:size:)])
                request = [controller contentItemArtworkForContentItemIdentifier:trackIdentifier
                                                               artworkIdentifier:artworkIdentifier
                                                                            size:CGSizeMake(width, width)];
            else
                request = [controller contentItemArtworkForIdentifier:trackIdentifier
                                                                 size:CGSizeMake(width, width)];
            [request onCompletion:[self _processImageCompletion:trackIdentifier
                                              artworkIdentifier:artworkIdentifier]];
        }
    ];
}

- (void)_secondPartForImage:(UIImage *)image
          artworkIdentifier:(NSString *)artworkIdentifier {
    if (_artworkImage && [self _candidateSameAsPreviousArtwork:image]) {
        if (![self changedContent])
            [self _updateModeToArtworkWithTrackIdentifier:_trackIdentifier];
        return;
    }

    [self _updateArtworkWithImage:image];
    _artworkIdentifier = artworkIdentifier;
}

- (void)_canvasArtworkTimerFired:(NSTimer *)timer {
    NSString *artworkIdentifier = timer.userInfo[@"artworkIdentifier"];
    [self _secondPartForImage:_canvasArtworkImage
            artworkIdentifier:artworkIdentifier];
    _canvasArtworkImage = nil;
    timer = nil;
}

/* Hides the content once the media has been paused for _hideArtworkPauseDelay seconds and shows it
   again as soon as it plays (or the option is turned off). The content is only hidden, not reset,
   so nothing has to be fetched again. */
- (void)_updateHideWhenPausedWithPlaying:(BOOL)playing {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self _updateHideWhenPausedWithPlaying:playing];
        });
        return;
    }

    if (_staleContent)
        playing = NO;

    if (playing || !_hideArtworkWhenPaused) {
        [_hideWhenPausedTimer invalidate];
        _hideWhenPausedTimer = nil;
        _pausedSince = nil;

        /* Nothing to show yet: the content for the new track will bring it back. */
        if (_hiddenByPause && [self hasContent]) {
            log(@"hide when paused: showing again (playing=%d, option=%d)", playing, _hideArtworkWhenPaused);
            _showingAfterPause = YES;
            [self _updateOnMainQueueWithContent:YES];
            _showingAfterPause = NO;
        }
        return;
    }

    if (_hiddenByPause || (![self hasContent] && !_staleContent))
        return;

    if (!_pausedSince)
        _pausedSince = [NSDate date];

    /* Metadata updates keep arriving while paused. Don't let them push the countdown back. */
    if (_hideWhenPausedTimer.isValid && _scheduledHideDelay == _hideArtworkPauseDelay)
        return;

    [_hideWhenPausedTimer invalidate];
    _hideWhenPausedTimer = nil;
    _scheduledHideDelay = _hideArtworkPauseDelay;

    /* The timer stops while the device sleeps, so the time left comes from the wall clock. */
    NSTimeInterval remaining = _hideArtworkPauseDelay + [_pausedSince timeIntervalSinceNow];
    if (remaining <= 0) {
        log(@"hide when paused: paused for %.0fs already", -[_pausedSince timeIntervalSinceNow]);
        [self _hideWhenPausedTimerFired:nil];
        return;
    }

    log(@"hide when paused: hiding in %.0fs", remaining);
    _hideWhenPausedTimer = [NSTimer scheduledTimerWithTimeInterval:remaining
                                                            target:self
                                                          selector:@selector(_hideWhenPausedTimerFired:)
                                                          userInfo:nil
                                                           repeats:NO];
}

/* The screen turned on: a sleeping device doesn't run the timer, so check the time spent paused again. */
- (void)_resyncHideWhenPaused {
    [_hideWhenPausedTimer invalidate];
    _hideWhenPausedTimer = nil;
    [self _updateHideWhenPausedWithPlaying:[[%c(SBMediaController) sharedInstance] isPlaying]];
}

- (void)_hideWhenPausedTimerFired:(NSTimer *)timer {
    _hideWhenPausedTimer = nil;

    if (!_hideArtworkWhenPaused ||
        (!_staleContent && [[%c(SBMediaController) sharedInstance] isPlaying]) ||
        (!_staleContent && ![self hasContent]))
        return;

    log(@"hide when paused: hiding content now (track %@)", _trackIdentifier);
    _hiddenTrackIdentifier = _trackIdentifier;
    _hiddenByPause = YES;
    [self _updateOnMainQueueWithContent:NO];
}

- (void)_playPauseChanged:(NSNotification *)notification {
    NSString *key = CFBridgingRelease(kMRMediaRemoteNowPlayingApplicationIsPlayingUserInfoKey);
    _mediaPlaying = [notification.userInfo[key] boolValue];

    [self _updateHideWhenPausedWithPlaying:_mediaPlaying];

    /* Only pausing the content with the media is optional. */
    if (!_pauseContentWithMedia || ![self hasPlayableContent])
        return;

    if ([self isDirty])
        return;

    /* If the user manually paused the video,
       do not resume on media playback state change */
    if (!_playing && _manuallyPaused)
        return;

    [self _setPlayPauseState:_mediaPlaying];
}

- (void)_updateModeToArtworkWithTrackIdentifier:(NSString *)trackIdentifier {
    if (_mode == Artwork && ![_trackIdentifier isEqualToString:trackIdentifier])
        _previousMode = None;
    else {
        if (_mode == Canvas)
            _previousMode = Canvas;
        _mode = Artwork;
    }
}

- (void)_thumbnailFromAsset:(AVAsset *)asset withCompletion:(void(^)(UIImage *))completion {
    AVAssetImageGenerator *imageGenerator = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];

    [imageGenerator generateCGImagesAsynchronouslyForTimes:@[[NSValue valueWithCMTime:kCMTimeZero]]
                                         completionHandler:^(CMTime requestedTime,
                                                             CGImageRef cgImage,
                                                             CMTime actualTime,
                                                             AVAssetImageGeneratorResult result,
                                                             NSError *error) {
        if (result == AVAssetImageGeneratorSucceeded) {
            completion([UIImage imageWithCGImage:cgImage]);
        } else {
            #ifdef DEBUG
            log(@"Error retrieving video placeholder: %@", error.localizedDescription);
            #endif
            completion(nil);
        }
    }];
}

- (BOOL)_candidateSameAsPreviousArtwork:(UIImage *)candidate {
    return [UIImagePNGRepresentation(_artworkImage) isEqualToData:UIImagePNGRepresentation(candidate)];
}

- (BOOL)_candidatePlaceholderImage:(UIImage *)candidate {
    // All placeholder images are squared
    if (candidate.size.width != candidate.size.height)
        return NO;

    if (_ignoredImages) {
        for (UIImage *ignoredImage in _ignoredImages)
            if ([SAImageHelper compareImage:candidate withImage:ignoredImage])
                return YES;
    }
    return NO;
}

- (UIColor *)_getColorFlowBackgroundColor:(UIImage *)image {
    if (![%c(CFWColorInfo) respondsToSelector:@selector(colorInfoWithAnalyzedInfo:)] ||
        ![%c(CFWBucket) respondsToSelector:@selector(analyzeImage:resize:)]) {
        return nil;
    }

    AnalyzedInfo info = [%c(CFWBucket) analyzeImage:image resize:YES];
    CFWColorInfo *colorInfo = [%c(CFWColorInfo) colorInfoWithAnalyzedInfo:info];
    return colorInfo.backgroundColor;
}

- (void)_getColorInfoWithStaticColorForImage:(UIImage *)image {
    UIColor *customColor = nil;
    if (_artworkBackgroundMode == StaticColor)
        customColor = _staticColor;
    else if (_artworkBackgroundMode == MatchingColor && _colorFlowEnabled)
        customColor = [self _getColorFlowBackgroundColor:image];

    _colorInfo = [SAImageHelper colorsForImage:_artworkImage
                     withStaticBackgroundColor:customColor];

    UIColor *toMixColor = [SAImageHelper colorIsLight:_colorInfo.backgroundColor] ?
                          UIColor.blackColor : UIColor.whiteColor;
    _blendedCDBackgroundColor = [[SAImageHelper blendColor:_colorInfo.backgroundColor
                                                 withColor:toMixColor
                                                percentage:0.5] colorWithAlphaComponent:0.8];
}

- (void)_updateArtworkWithImage:(UIImage *)image {
    log(@"updateArtworkWithImage: %@", image);
    BOOL coldArtworkStart = _artworkImage = nil;
    _artworkImage = image;

    if (image) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            [self _getColorInfoWithStaticColorForImage:image];

            if (_artworkBackgroundMode == BlurredImage)
                [self _updateBlurEffect];

            if ([self _allowActivate]) {
                /* If this is the not first artwork that's being shown,
                   we need to wait with the change of artwork if animiating. */
                if (!coldArtworkStart &&
                    ![self changedContent] &&
                    [self hasAnimatingArtwork] &&
                    [self isDirty]) {
                    _hasPendingArtworkChange = YES;
                } else {
                    [self _updateOnMainQueueWithContent:YES];
                }
            }
        });
        return;
    }

    [self _updateOnMainQueueWithContent:NO];
}

- (void)_updateLegibilitySettings {
    _legibilitySettings = [self _createLegibilitySettings];
}

- (BOOL)_shouldUseDarkText {
    if (_overrideTextColorMode != InheritFromBlurMode) {
        switch (_overrideTextColorMode) {
            case ForceDarkText:
                return YES;
            case ForceWhiteText:
            default:
                return NO;
        }
    }

    switch (_blurColoringMode) {
        case BasedOnDarkMode:
            return [UIScreen mainScreen].traitCollection.userInterfaceStyle != UIUserInterfaceStyleDark;

        case BasedOnArtwork:
            return _colorInfo.hasDarkTextColor;

        case LightBlurBlackText:
            return YES;

        case DarkBlurWhiteText:
        default:
            return NO;
    }
}

- (_UILegibilitySettings *)_createLegibilitySettings {
    if (_artworkBackgroundMode == BlurredImage)
        return [self _legibilitySettingsForDarkText:[self _shouldUseDarkText]];

    SAColorInfo *info = _colorInfo;
    return info ? [self _legibilitySettingsForDarkText:info.hasDarkTextColor] : nil;
}

- (_UILegibilitySettings *)_legibilitySettingsForDarkText:(BOOL)darkText {
    return [_UILegibilitySettings sharedInstanceForStyle:darkText ? 2 : 1];
}

- (void)_enableLivePhotoGesture:(BOOL)enable {
    /* Live Photo wallpapers do not exist on iOS 16. */
    UIViewController<CoverSheetViewController> *viewController = [%c(SBLockScreenManager) sharedInstanceIfExists].coverSheetViewController;
    if ([viewController respondsToSelector:@selector(irisWallpaperView)])
        [viewController.irisWallpaperView irisGestureRecognizer].enabled = enable;
}

- (void)_overrideLabels {
    if (!_colorInfo)
        return [self _revertLabels];

    [self _updateLegibilitySettings];

    if (_enabledMode != LockscreenMode)
        [self _setAppLabelsLegibilitySettingsAndRevert:NO];

    [self _overrideStatusBar];

    if (_enabledMode != HomescreenMode)
        [self _updateLockscreenLabels];
}

- (void)_revertLabels {
    _legibilitySettings = nil;

    if (_enabledMode != LockscreenMode)
        [self _setAppLabelsLegibilitySettingsAndRevert:YES];

    [self _revertStatusBar];

    if (_enabledMode != HomescreenMode)
        [self _updateLockscreenLabels];
}

- (_UILegibilitySettings *)_getOriginalHomescreenLegibilitySettings {
    return [getWallpaperController() legibilitySettingsForVariant:1];
}

- (_UILegibilitySettings *)_getOriginalLockscreenLegibilitySettings {
    return [[%c(SBLockScreenManager) sharedInstanceIfExists].coverSheetViewController.legibilityProvider currentLegibilitySettings];
}

- (void)_setAppLabelsLegibilitySettingsAndRevert:(BOOL)revert {
    SBIconController *iconController = [%c(SBIconController) sharedInstance];
    _UILegibilitySettings *legibilitySettings = revert ?
                                                [self _getOriginalHomescreenLegibilitySettings] :
                                                _legibilitySettings;

    [iconController setLegibilitySettings:legibilitySettings];

    SBRootFolderController *rootFolderController = [iconController _rootFolderController];
    [rootFolderController.contentView.pageControl setLegibilitySettings:legibilitySettings];
    [self _colorFolderIconsWithIconController:iconController
                         rootFolderController:rootFolderController
                                       revert:revert];
}

- (void)_colorFolderIconsWithIconController:(SBIconController *)iconController
                       rootFolderController:(SBRootFolderController *)rootFolderController
                                     revert:(BOOL)revert {
    if (!revert && (_canvasThumbnail || _artworkImage) && _tintFolderIcons) {
        UIColor *color = _colorInfo.backgroundColor;
        if ([SAImageHelper colorIsLight:color])
            color = [SAImageHelper darkerColorForColor:color];
        else
            color = [SAImageHelper lighterColorForColor:color];
        _folderColor = [color colorWithAlphaComponent:0.8];
        _folderBackgroundColor = [color colorWithAlphaComponent:0.6];
    } else if (!_folderColor) {
        return; // If we haven't already colorized, don't bother reverting it
    } else {
        _folderColor = nil;
        _folderBackgroundColor = nil;
        if (%c(_SBIconWallpaperBackgroundProvider))
            [[%c(_SBIconWallpaperBackgroundProvider) sharedInstance] _updateAllClients];
    }

    if ([%c(SBFolderIconImageView) instancesRespondToSelector:@selector(sa_colorizeFolderBackground:)])
        [self _colorizeVisibleFolderIcons:rootFolderController.currentIconListView
                                    color:_folderColor
                                  animate:YES];
    else
        [self _colorizeFolderIcons:rootFolderController.iconListViews
                             color:_folderColor
                           animate:YES];

    // If there is any open folder, colorize the background
    SBFolderController *openedFolder = [iconController _openFolderController];
    if (openedFolder) {
        SBFloatyFolderView *folderView = openedFolder.contentView;
        SBFloatyFolderBackgroundClipView *clipView = MSHookIvar<SBFloatyFolderBackgroundClipView *>(folderView,
                                                                                                    "_scrollClipView");
        [clipView nu_colorizeFolderBackground:_folderBackgroundColor];
    }
}

// iOS 13
- (void)_colorizeVisibleFolderIcons:(SBIconListView *)listView
                              color:(UIColor *)color
                            animate:(BOOL)animate {
    [listView enumerateIconsUsingBlock:^(SBIcon *icon) {
        if (![icon isKindOfClass:%c(SBFolderIcon)])
            return;

        SBIconView *iconView = [listView iconViewForIcon:icon];
        SBFolderIconImageView *folderIconImageView = [iconView _folderIconImageView];
        if (![folderIconImageView respondsToSelector:@selector(sa_colorizeFolderBackground:)]) {
            log(@"%@ (supposed to be %@) does not respond to sa_colorizeFolderBackground:",
                       folderIconImageView, %c(SBFolderIconImageView));
            return;
        }

        if (animate) {
            [UIView transitionWithView:iconView.folderIconBackgroundView
                              duration:ANIMATION_DURATION
                               options:UIViewAnimationOptionTransitionCrossDissolve
                            animations:^{
                                [folderIconImageView sa_colorizeFolderBackground:color];
                            }
                            completion:nil];
        } else {
            [folderIconImageView sa_colorizeFolderBackground:color];
        }
    }];
}

// iOS 12
- (void)_colorizeFolderIcons:(NSArray<SBRootIconListView *> *)iconListViews
                       color:(UIColor *)color
                     animate:(BOOL)animate {
    for (SBRootIconListView *listView in iconListViews) {
        SBIconViewMap *viewMap = listView.viewMap;
        SBIconListModel *listModel = listView.model;

        [listModel enumerateFolderIconsUsingBlock:^(SBFolderIcon *folderIcon) {
            SBFolderIconView *iconView = (SBFolderIconView *)[viewMap mappedIconViewForIcon:folderIcon];
            SBFolderIconBackgroundView *backgroundView = [iconView iconBackgroundView];

            if (animate) {
                [UIView transitionWithView:backgroundView
                                  duration:ANIMATION_DURATION
                                   options:UIViewAnimationOptionTransitionCrossDissolve
                                animations:^{
                                    [iconView sa_colorizeFolderBackground:backgroundView color:color];
                                }
                                completion:nil];
            } else {
                [iconView sa_colorizeFolderBackground:backgroundView color:color];
            }
        }];
    }
}

- (void)_overrideStatusBar {
    _UILegibilitySettings *homescreenSettings = nil;
    _UILegibilitySettings *lockscreenSettings = nil;
    if (_enabledMode == BothMode)
        lockscreenSettings = homescreenSettings = _legibilitySettings;
    else if (_enabledMode == LockscreenMode)
        lockscreenSettings = _legibilitySettings;
    else
        homescreenSettings = _legibilitySettings;

    [self _setStatusBarHomescreenSettings:homescreenSettings lockscreenSettings:lockscreenSettings];
}

- (void)_revertStatusBar {
    _UILegibilitySettings *originalHomescreenSettings = nil;
    _UILegibilitySettings *originalLockscreenSettings = nil;

    if (_enabledMode == BothMode)
        originalLockscreenSettings = originalHomescreenSettings = [self _getOriginalHomescreenLegibilitySettings];
    else if (_enabledMode == LockscreenMode)
        originalLockscreenSettings = [self _getOriginalLockscreenLegibilitySettings];
    else
        originalHomescreenSettings = [self _getOriginalHomescreenLegibilitySettings];

    [self _setStatusBarHomescreenSettings:originalHomescreenSettings lockscreenSettings:originalLockscreenSettings];
}

- (void)_setStatusBarHomescreenSettings:(_UILegibilitySettings *)homescreenSettings
                     lockscreenSettings:(_UILegibilitySettings *)lockscreenSettings {
    SBWindowSceneStatusBarAssertionManager *assertionManager = sa_statusBarAssertionManager;
    if (!assertionManager)
        return;

    void (^homescreenCompletion)(SBWindowSceneStatusBarSettingsAssertion *) = nil;
    void (^lockscreenCompletion)(SBWindowSceneStatusBarSettingsAssertion *) = nil;

    if (homescreenSettings)
         homescreenCompletion = [self _assertionCompletionWithSettings:homescreenSettings];

    if (homescreenSettings == lockscreenSettings)
        lockscreenCompletion = homescreenCompletion;
    else if (lockscreenSettings)
        lockscreenCompletion = [self _assertionCompletionWithSettings:lockscreenSettings];

    if (_enabledMode == BothMode) {
        [assertionManager _enumerateAssertionsToLevel:HomescreenAssertionLevel
                                            withBlock:homescreenCompletion];
        [assertionManager _enumerateAssertionsToLevel:FullscreenAlertAnimationAssertionLevel
                                            withBlock:lockscreenCompletion];
    } else if (_enabledMode == LockscreenMode) {
        [assertionManager _enumerateAssertionsToLevel:FullscreenAlertAnimationAssertionLevel
                                            withBlock:lockscreenCompletion];
    } else {
        [assertionManager _enumerateAssertionsToLevel:HomescreenAssertionLevel
                                            withBlock:homescreenCompletion];
    }
}

- (void (^)(SBWindowSceneStatusBarSettingsAssertion *))_assertionCompletionWithSettings:(_UILegibilitySettings *)settings {
    return ^(SBWindowSceneStatusBarSettingsAssertion *assertion) {
        assertion.sa_legibilitySettings = settings;
        // This method is hooked in Tweak.xm and will change the color from there.
        [assertion modifySettingsWithBlock:nil];
    };
}

- (void)_updateLockscreenLabels {
    [[%c(SBLockScreenManager) sharedInstanceIfExists].coverSheetViewController.view setNeedsLayout];
    [[%c(SBLockScreenManager) sharedInstanceIfExists].coverSheetViewController _updateActiveAppearanceForReason:nil];
}

- (UIBlurEffectStyle)_getBlurStyle {
    if (_artworkBackgroundMode == BlurredImage && _overrideTextColorMode == InheritFromBlurMode) {
        return [self _shouldUseDarkText] ?
               UIBlurEffectStyleLight : UIBlurEffectStyleDark;
    }

    return [SAImageHelper colorIsLight:_colorInfo.backgroundColor] ?
           UIBlurEffectStyleLight : UIBlurEffectStyleDark;
}

- (void)_updateBlurEffect {
    _blurredImage = _artworkImage;

    UIBlurEffectStyle style = [self _getBlurStyle];

    // Only update blur effect if a change was detected
    if (_blurEffect._style != style || ![_blurRadius isEqualToNumber:_blurEffect.blurRadius])
        _blurEffect = [SABlurEffect effectWithStyle:style blurRadius:_blurRadius];
}

- (void)_changeModeToCanvas {
    if (_mode == Canvas)
        _previousMode = None;
    else {
        if (_mode == Artwork)
            _previousMode = Artwork;
        _mode = Canvas;
    }
}

- (void)_handleIncomingMessage:(NSString *)name withUserInfo:(NSDictionary *)dict {
    log(@"incoming message %@: %@", name, dict.allKeys);
    log(@"  canvasURL=%@ bundle=%@", dict[kCanvasURL], dict[kBundleID]);
    NSString *urlString = dict[kCanvasURL];
    if (!urlString) {
        _canvasURL = nil;
        _canvasAsset = nil;

        if (dict[kArtwork]) {
            _useCanvasArtworkTimer = YES;

            UIImage *image;
            if (_artworkEnabled) {
                [self _updateModeToArtworkWithTrackIdentifier:dict[kTrackIdentifier]];
                image = [UIImage imageWithData:dict[kArtwork]];
            } else if (_mode == None) {
                // In case we already changed to none, don't do anything
                return;
            } else {
                [self _setModeToNone];
            }
            [self _updateArtworkWithImage:image];
        } else if (dict[kBundleID] && ![_enabledApps containsObject:dict[kBundleID]]) {
            [self _sendCanvasUpdatedEvent];
        }
        return;
    }

    if (_placeholderArtworkTimer) {
        [_placeholderArtworkTimer invalidate];
        _placeholderArtworkTimer = nil;
    }

    _useCanvasArtworkTimer = NO;
    if (_canvasArtworkTimer) {
        [_canvasArtworkTimer invalidate];
        _canvasArtworkTimer = nil;
    }

    _artworkImage = nil;
    _trackIdentifier = nil;
    _artworkIdentifier = nil;

    if (![urlString isEqualToString:_canvasURL]) {
        _canvasURL = urlString;
        _canvasAsset = [AVAsset assetWithURL:[NSURL URLWithString:urlString]];

        [self _changeModeToCanvas];
        [self _sendCanvasUpdatedEvent];
    }
}

@end
