#import <UIKit/UIKit.h>
#import <VLCKit/VLCKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Bridges VideoLAN's public dynamic PiP protocols without relying on Swift's
/// import of their unannotated Objective-C block nullability.
@interface AetherPiPSurface : UIView <VLCDrawable, VLCPictureInPictureDrawable, VLCPictureInPictureMediaControlling>
@property(nonatomic, weak, nullable) VLCMediaPlayer *mediaPlayer;
@property(nonatomic, copy, nullable) void (^onPiPReady)(BOOL ready);
@property(nonatomic, copy, nullable) void (^onPiPState)(BOOL active);
@property(nonatomic, copy, nullable) dispatch_block_t onPiPPlay;
@property(nonatomic, copy, nullable) dispatch_block_t onPiPPause;
@property(nonatomic, readonly) BOOL pipReady;
- (void)startPiP;
- (void)stopPiP;
- (void)invalidatePiP;
- (void)detachPiP;
@end
NS_ASSUME_NONNULL_END
