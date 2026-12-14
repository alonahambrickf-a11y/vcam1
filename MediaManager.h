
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

@interface MediaManager : NSObject

#pragma mark - Properties

@property (nonatomic, assign) VCamMode mode;

@property (nonatomic, strong, nullable) AVAsset *currentAsset;

@property (nonatomic, assign) CGSize videoSize;

@property (nonatomic, assign) CMTime videoDuration;

@property (nonatomic, assign) BOOL loopPlayback;

@property (nonatomic, assign) BOOL isRunning;

#pragma mark - Singleton

+ (nonnull instancetype)sharedManager;

#pragma mark - Media Loading

- (void)loadMediaFromURL:(nonnull NSURL *)url;

- (void)loadMediaFromURL:(nonnull NSURL *)url
              completion:(nullable void (^)(BOOL success))completion;

#pragma mark - Reader Control

- (void)resetReaders;

- (void)start;

- (void)stop;

#pragma mark - Video Frame Reading

- (nullable CMSampleBufferRef)nextVideoFrame
    CF_RETURNS_RETAINED;

- (nullable CMSampleBufferRef)nextAudioFrame
    CF_RETURNS_RETAINED;

#pragma mark - Frame Reading Test

- (void)testVideoFrameReadingWithCompletion:
    (nullable void (^)(NSUInteger frameCount, BOOL success))completion;

#pragma mark - Black Frame Generation

- (nullable CMSampleBufferRef)generateBlackFrameWithSize:(CGSize)size
                                         presentationTime:(CMTime)pts
    CF_RETURNS_RETAINED;

@end

NS_ASSUME_NONNULL_END

