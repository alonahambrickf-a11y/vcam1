
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>

typedef NS_ENUM(NSInteger, VCamMode) {
    VCamModeVideo,
    VCamModePhoto,
    VCamModeBlack,
};

@interface MediaManager : NSObject

@property (nonatomic, assign) VCamMode mode;
@property (nonatomic, strong, nullable) AVAsset *currentAsset;

@property (nonatomic, assign) CGSize videoSize;
@property (nonatomic, assign) CMTime videoDuration;
@property (nonatomic, assign) BOOL loopPlayback;
@property (nonatomic, assign) BOOL isRunning;

+ (instancetype)sharedManager;

- (void)loadMediaFromURL:(NSURL *)url;
- (void)resetReaders;

- (CMSampleBufferRef _Nullable)nextVideoFrame
    CF_RETURNS_RETAINED;

- (CMSampleBufferRef _Nullable)nextAudioFrame
    CF_RETURNS_RETAINED;

- (CMSampleBufferRef _Nullable)generateBlackFrameWithSize:(CGSize)size
                                         presentationTime:(CMTime)pts
    CF_RETURNS_RETAINED;

- (void)start;
- (void)stop;

@end
