#import <AVFoundation/AVFoundation.h>
#import "SAViewControllerManager.h"
#import "SAAnimatingViewController.h"

@interface SAViewController : UIViewController<SAContentViewController, SAAnimatingViewController>
/* Public */
- (id)initWithManager:(id)manager;
- (id)initWithTargetView:(UIView *)targetView
                 manager:(id<SAViewControllerManager>)manager;
- (id)initWithTargetView:(UIView *)targetView
                 manager:(id<SAViewControllerManager>)manager
                inCharge:(BOOL)inCharge;
- (id)initWithTargetView:(UIView *)targetView
                 manager:(id<SAViewControllerManager>)manager
     noAutomaticRotation:(BOOL)noAutomaticRotation;
- (void)setTargetView:(UIView *)targetView;
- (void)updateArtworkRotationSpeed;
@end


@interface AVAudioSessionMediaPlayerOnly : NSObject
- (BOOL)setCategory:(NSString *)category error:(NSError **)error;
@end

@interface AVPlayer (Private)
- (AVAudioSessionMediaPlayerOnly *)playerAVAudioSession; // iOS 16
- (AVAudioSessionMediaPlayerOnly *)audioSession; // iOS 17
- (void)_setPreventsSleepDuringVideoPlayback:(BOOL)preventSleep;
- (void)_setParticipatesInAudioSession:(BOOL)participates;
@end
