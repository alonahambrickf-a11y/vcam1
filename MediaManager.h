
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, VCamMode) {
    VCamModeVideo = 0,
    VCamModePhoto = 1,
    VCamModeBlack = 2
};

// 视频帧输出回调。
// 回调收到的 CMSampleBufferRef 由调用方持有，使用完毕必须 CFRelease。
typedef void (^VCamVideoFrameHandler)(CMSampleBufferRef sampleBuffer);

@interface MediaManager : NSObject

@property (nonatomic, assign) VCamMode mode;
@property (nonatomic, strong, nullable) AVAsset *currentAsset;

@property (nonatomic, assign) CGSize videoSize;
@property (nonatomic, assign) CMTime videoDuration;

@property (nonatomic, assign) BOOL loopPlayback;
@property (nonatomic, assign) BOOL isRunning;

+ (nonnull instancetype)sharedManager;

- (void)loadMediaFromURL:(nonnull NSURL *)url;

- (void)loadMediaFromURL:(nonnull NSURL *)url
              completion:(nullable void (^)(BOOL success))completion;

- (void)resetReaders;

- (void)start;
- (void)stop;

- (nullable CMSampleBufferRef)nextVideoFrame CF_RETURNS_RETAINED;

- (nullable CMSampleBufferRef)nextAudioFrame CF_RETURNS_RETAINED;

- (void)testVideoFrameReadingWithCompletion:
    (nullable void (^)(NSUInteger frameCount, BOOL success))completion;

// 持续输出视频帧
- (void)startFrameOutputWithHandler:(VCamVideoFrameHandler)handler;

// 停止持续输出
- (void)stopFrameOutput;

- (nullable CMSampleBufferRef)generateBlackFrameWithSize:(CGSize)size
                                       presentationTime:(CMTime)pts
    CF_RETURNS_RETAINED;

@end

NS_ASSUME_NONNULL_END
