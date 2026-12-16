#import "AetherPiPSurface.h"
#include <limits.h>

@interface AetherPiPSurface ()
@property(atomic, weak) id<VLCPictureInPictureWindowControlling> pipController;
@property(atomic) BOOL detached;
@end

@implementation AetherPiPSurface

- (id<VLCPictureInPictureMediaControlling>)mediaController { return self; }

- (void (^)(id<VLCPictureInPictureWindowControlling>))pictureInPictureReady {
    __weak typeof(self) weakSelf = self;
    return ^(id<VLCPictureInPictureWindowControlling> controller) {
        // VideoLAN can create the video output off the main thread.
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.detached) return;
            self.pipController = controller;
            controller.stateChangeEventHandler = ^(BOOL active) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) self = weakSelf;
                    if (self && !self.detached && self.onPiPState) self.onPiPState(active);
                });
            };
            if (self.onPiPReady) self.onPiPReady(controller != nil);
        });
    };
}

- (BOOL)pipReady { return self.pipController != nil && !self.detached; }
- (void)startPiP { [self.pipController startPictureInPicture]; }
- (void)stopPiP { [self.pipController stopPictureInPicture]; }
- (void)invalidatePiP { [self.pipController invalidatePlaybackState]; }

- (void)detachPiP {
    self.detached = YES;
    [self.pipController stopPictureInPicture];
    self.pipController.stateChangeEventHandler = nil;
    self.pipController = nil;
    self.onPiPReady = nil;
    self.onPiPState = nil;
    self.onPiPPlay = nil;
    self.onPiPPause = nil;
    self.mediaPlayer = nil;
}

- (void)play {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.detached && self.onPiPPlay) self.onPiPPlay();
    });
}

- (void)pause {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.detached && self.onPiPPause) self.onPiPPause();
    });
}

- (void)seekBy:(int64_t)offset completion:(dispatch_block_t)completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        VLCMediaPlayer *player = self.mediaPlayer;
        if (self.detached || !player || !player.isSeekable) {
            if (completion) completion();
            return;
        }
        int interval = (int)MAX(INT_MIN, MIN(INT_MAX, offset));
        BOOL accepted = [player jumpWithOffset:interval completion:completion];
        if (!accepted && completion) completion();
    });
}

- (int64_t)mediaLength { return self.mediaPlayer.media.length.value.longLongValue; }
- (int64_t)mediaTime { return self.mediaPlayer.time.value.longLongValue; }
- (BOOL)isMediaSeekable { return self.mediaPlayer.isSeekable; }
- (BOOL)isMediaPlaying { return self.mediaPlayer.isPlaying; }
@end
