
#import "MediaManager.h"
#import <CoreVideo/CoreVideo.h>
#import <math.h>
#import <string.h>

@interface MediaManager ()

@property (nonatomic, strong) dispatch_queue_t decodeQueue;
@property (nonatomic, strong, nullable) AVAssetReader *videoReader;
@property (nonatomic, strong, nullable) AVAssetReaderTrackOutput *videoOutput;

@property (nonatomic, strong, nullable) AVPlayer *audioPlayer;
@property (nonatomic, strong, nullable) AVPlayerLooper *audioLooper;

@property (nonatomic, copy, nullable) VCamVideoFrameHandler frameOutputHandler;
@property (nonatomic, assign) BOOL frameOutputActive;
@property (nonatomic, strong, nullable) dispatch_semaphore_t frameStopSemaphore;

- (void)startAudioPlaybackForURL:(NSURL *)url;
- (void)stopAudioPlayback;

@end

@implementation MediaManager

#pragma mark - Singleton

+ (instancetype)sharedManager {
    static MediaManager *instance;
    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{
        instance = [[MediaManager alloc] init];
    });

    return instance;
}

#pragma mark - Initialization

- (instancetype)init {
    self = [super init];

    if (self) {
        _mode = VCamModeBlack;
        _loopPlayback = YES;
        _isRunning = NO;
        _videoSize = CGSizeMake(1280, 720);
        _videoDuration = kCMTimeZero;
        _frameOutputActive = NO;

        _decodeQueue = dispatch_queue_create(
            "com.vcam.decode",
            DISPATCH_QUEUE_SERIAL
        );
    }

    return self;
}

#pragma mark - Reader Cleanup

- (void)cleanupReader {
    if (self.videoReader &&
        (self.videoReader.status == AVAssetReaderStatusReading ||
         self.videoReader.status == AVAssetReaderStatusUnknown)) {

        [self.videoReader cancelReading];
    }

    self.videoOutput = nil;
    self.videoReader = nil;
}

#pragma mark - Media Loading

- (void)loadMediaFromURL:(NSURL *)url {
    [self loadMediaFromURL:url completion:nil];
}

- (void)loadMediaFromURL:(NSURL *)url
              completion:(void (^)(BOOL success))completion {

    if (!url || !url.isFileURL) {
        self.mode = VCamModeBlack;
        self.isRunning = NO;

        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO);
            });
        }

        return;
    }

    [self stopFrameOutput];
    [self stopAudioPlayback];

    dispatch_async(self.decodeQueue, ^{

        [self cleanupReader];

        self.isRunning = NO;
        self.mode = VCamModeBlack;

        AVURLAsset *asset =
            [AVURLAsset URLAssetWithURL:url options:nil];

        NSArray<AVAssetTrack *> *tracks =
            [asset tracksWithMediaType:AVMediaTypeVideo];

        if (tracks.count == 0) {
            NSLog(@"[VCam] No video track found");

            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(NO);
                });
            }

            return;
        }

        AVAssetTrack *track = tracks.firstObject;

        CGSize size = CGSizeApplyAffineTransform(
            track.naturalSize,
            track.preferredTransform
        );

        size.width = fabs(size.width);
        size.height = fabs(size.height);

        if (size.width <= 0 || size.height <= 0) {
            NSLog(@"[VCam] Invalid video size");

            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(NO);
                });
            }

            return;
        }

        self.currentAsset = asset;
        self.videoSize = size;
        self.videoDuration = asset.duration;

        [self resetReaders];

        if (!self.videoReader ||
            self.videoReader.status != AVAssetReaderStatusReading) {

            NSLog(@"[VCam] AVAssetReader failed: %@",
                  self.videoReader.error);

            self.mode = VCamModeBlack;
            self.isRunning = NO;

            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(NO);
                });
            }

            return;
        }

        self.mode = VCamModeVideo;

        NSLog(@"[VCam] Video loaded successfully");
        NSLog(@"[VCam] Video size: %.0f x %.0f",
              size.width,
              size.height);

        dispatch_async(dispatch_get_main_queue(), ^{
            [self startAudioPlaybackForURL:url];

            if (completion) {
                completion(YES);
            }
        });
    });
}

#pragma mark - Audio Playback

- (void)startAudioPlaybackForURL:(NSURL *)url {

    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self startAudioPlaybackForURL:url];
        });
        return;
    }

    if (!url || !url.isFileURL) {
        NSLog(@"[VCam-AUDIO] Invalid media URL");
        return;
    }

    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    NSArray<AVAssetTrack *> *audioTracks =
        [asset tracksWithMediaType:AVMediaTypeAudio];

    if (audioTracks.count == 0) {
        NSLog(@"[VCam-AUDIO] No audio track found in selected video");
        return;
    }

    // AVPlayer 使用系统现有音频会话，避免在 TikTok 内强制切换
    // AudioSession 类别，从而影响麦克风或直播音频。
    AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:asset];

    if (self.loopPlayback) {
        AVQueuePlayer *queuePlayer =
            [[AVQueuePlayer alloc] initWithItems:@[]];

        queuePlayer.volume = 1.0;
        self.audioPlayer = queuePlayer;
        self.audioLooper =
            [AVPlayerLooper playerLooperWithPlayer:queuePlayer
                                      templateItem:item];
    } else {
        AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
        player.volume = 1.0;
        self.audioPlayer = player;
    }

    [self.audioPlayer play];

    NSLog(@"[VCam-AUDIO] Local audio playback started");
}

- (void)stopAudioPlayback {

    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self stopAudioPlayback];
        });
        return;
    }

    [self.audioPlayer pause];

    if ([self.audioPlayer isKindOfClass:[AVQueuePlayer class]]) {
        [(AVQueuePlayer *)self.audioPlayer removeAllItems];
    }

    self.audioLooper = nil;
    self.audioPlayer = nil;

    NSLog(@"[VCam-AUDIO] Local audio playback stopped");
}

#pragma mark - Reader Setup

- (void)resetReaders {
    [self cleanupReader];

    if (!self.currentAsset) {
        return;
    }

    NSError *error = nil;

    AVAssetReader *reader =
        [[AVAssetReader alloc] initWithAsset:self.currentAsset
                                      error:&error];

    if (!reader || error) {
        NSLog(@"[VCam] Reader creation failed: %@", error);
        return;
    }

    NSArray<AVAssetTrack *> *tracks =
        [self.currentAsset tracksWithMediaType:AVMediaTypeVideo];

    if (tracks.count == 0) {
        NSLog(@"[VCam] No video tracks available");
        return;
    }

    NSDictionary *settings = @{
        (NSString *)kCVPixelBufferPixelFormatTypeKey:
            @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
    };

    AVAssetReaderTrackOutput *output =
        [[AVAssetReaderTrackOutput alloc]
            initWithTrack:tracks.firstObject
            outputSettings:settings];

    if (!output || ![reader canAddOutput:output]) {
        NSLog(@"[VCam] Cannot add reader output");
        return;
    }

    output.alwaysCopiesSampleData = NO;

    [reader addOutput:output];

    if (![reader startReading]) {
        NSLog(@"[VCam] Reader start failed: %@", reader.error);
        [reader cancelReading];
        return;
    }

    self.videoReader = reader;
    self.videoOutput = output;
}

#pragma mark - Video Frames

- (CMSampleBufferRef)nextVideoFrame {

    if (!self.isRunning ||
        self.mode != VCamModeVideo ||
        !self.videoOutput) {

        return NULL;
    }

    CMSampleBufferRef sample =
        [self.videoOutput copyNextSampleBuffer];

    if (!sample &&
        self.loopPlayback &&
        self.videoReader.status == AVAssetReaderStatusCompleted) {

        NSLog(@"[VCam] Video reached end. Restarting reader.");

        [self resetReaders];

        if (self.videoReader &&
            self.videoReader.status == AVAssetReaderStatusReading) {

            sample = [self.videoOutput copyNextSampleBuffer];
        }
    }

    if (!sample) {
        return NULL;
    }

    return sample;
}

#pragma mark - Frame Output State

- (BOOL)shouldContinueFrameOutput {
    @synchronized (self) {
        return self.frameOutputActive && self.isRunning;
    }
}

#pragma mark - Continuous Frame Output

- (void)startFrameOutputWithHandler:(VCamVideoFrameHandler)handler {

    if (!handler) {
        NSLog(@"[VCam] Frame output handler is nil");
        return;
    }

    [self stopFrameOutput];

    dispatch_semaphore_t stopSemaphore =
        dispatch_semaphore_create(0);

    @synchronized (self) {
        self.frameOutputActive = YES;
        self.frameStopSemaphore = stopSemaphore;
        self.frameOutputHandler = [handler copy];
    }

    dispatch_async(self.decodeQueue, ^{

        if (!self.videoReader ||
            self.videoReader.status != AVAssetReaderStatusReading ||
            self.mode != VCamModeVideo) {

            NSLog(@"[VCam] Frame output cannot start: video not ready");

            [self stopFrameOutput];
            return;
        }

        [self start];

        NSLog(@"[VCam] Continuous frame output started");

        while ([self shouldContinueFrameOutput]) {

            CMSampleBufferRef sample = [self nextVideoFrame];

            if (!sample) {
                NSLog(@"[VCam] Frame output ended");
                break;
            }

            CMTime duration = CMSampleBufferGetDuration(sample);
            double seconds = CMTimeGetSeconds(duration);

            if (!isfinite(seconds) || seconds <= 0.0) {
                seconds = 1.0 / 30.0;
            }

            // 防止异常时间戳导致等待过长。
            seconds = MIN(MAX(seconds, 0.001), 1.0);

            VCamVideoFrameHandler callback = self.frameOutputHandler;

            if (callback && [self shouldContinueFrameOutput]) {
                /*
                 * sample 是 copyNextSampleBuffer 返回的已持有对象。
                 * 所有权交给回调接收方。
                 * 接收方处理完毕后必须 CFRelease(sample)。
                 */
                callback(sample);
            } else {
                CFRelease(sample);
            }

            // 根据源视频帧时长进行节奏控制。
            // stopFrameOutput 可以通过信号提前结束等待。
            dispatch_time_t deadline = dispatch_time(
                DISPATCH_TIME_NOW,
                (int64_t)(seconds * NSEC_PER_SEC)
            );

            long waitResult =
                dispatch_semaphore_wait(stopSemaphore, deadline);

            if (waitResult == 0) {
                break;
            }
        }

        @synchronized (self) {
            self.frameOutputActive = NO;
            self.isRunning = NO;
            self.frameOutputHandler = nil;

            if (self.frameStopSemaphore == stopSemaphore) {
                self.frameStopSemaphore = nil;
            }
        }

        NSLog(@"[VCam] Continuous frame output stopped");
    });
}

#pragma mark - Stop Frame Output

- (void)stopFrameOutput {

    dispatch_semaphore_t semaphore = nil;

    @synchronized (self) {
        self.frameOutputActive = NO;
        self.isRunning = NO;

        semaphore = self.frameStopSemaphore;
    }

    if (semaphore) {
        dispatch_semaphore_signal(semaphore);
    }
}

#pragma mark - Frame Reading Test

- (void)testVideoFrameReadingWithCompletion:
    (void (^)(NSUInteger frameCount, BOOL success))completion {

    [self stopFrameOutput];

    dispatch_async(self.decodeQueue, ^{

        NSUInteger frameCount = 0;
        BOOL previousLoopSetting = self.loopPlayback;

        self.loopPlayback = NO;
        self.isRunning = NO;

        [self resetReaders];

        if (!self.videoReader ||
            self.videoReader.status != AVAssetReaderStatusReading) {

            NSLog(@"[VCam] Frame test could not start");

            self.loopPlayback = previousLoopSetting;

            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(0, NO);
                });
            }

            return;
        }

        [self start];

        while (self.isRunning) {

            CMSampleBufferRef sample = [self nextVideoFrame];

            if (!sample) {
                break;
            }

            frameCount++;

            CFRelease(sample);
        }

        AVAssetReaderStatus finalStatus = self.videoReader.status;

        [self stop];

        BOOL success =
            (frameCount > 0 &&
             finalStatus == AVAssetReaderStatusCompleted);

        NSLog(@"[VCam] Frame test count: %lu",
              (unsigned long)frameCount);

        NSLog(@"[VCam] Frame test success: %@",
              success ? @"YES" : @"NO");

        self.loopPlayback = previousLoopSetting;

        [self resetReaders];

        if (self.videoReader &&
            self.videoReader.status == AVAssetReaderStatusReading) {
            [self start];
        }

        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(frameCount, success);
            });
        }
    });
}

#pragma mark - Audio

- (CMSampleBufferRef)nextAudioFrame {
    return NULL;
}

#pragma mark - Black Frame

- (CMSampleBufferRef)generateBlackFrameWithSize:(CGSize)size
                               presentationTime:(CMTime)pts {

    if (size.width <= 0 ||
        size.height <= 0 ||
        !isfinite(size.width) ||
        !isfinite(size.height)) {

        return NULL;
    }

    CVPixelBufferRef pixelBuffer = NULL;

    NSDictionary *attributes = @{
        (NSString *)kCVPixelBufferIOSurfacePropertiesKey: @{},
        (NSString *)kCVPixelBufferPixelFormatTypeKey:
            @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
    };

    CVReturn result = CVPixelBufferCreate(
        kCFAllocatorDefault,
        (size_t)size.width,
        (size_t)size.height,
        kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        (__bridge CFDictionaryRef)attributes,
        &pixelBuffer
    );

    if (result != kCVReturnSuccess || !pixelBuffer) {
        return NULL;
    }

    result = CVPixelBufferLockBaseAddress(pixelBuffer, 0);

    if (result != kCVReturnSuccess) {
        CVPixelBufferRelease(pixelBuffer);
        return NULL;
    }

    void *yPlane =
        CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0);

    void *uvPlane =
        CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1);

    if (!yPlane || !uvPlane) {
        CVPixelBufferUnlockBaseAddress(pixelBuffer, 0);
        CVPixelBufferRelease(pixelBuffer);
        return NULL;
    }

    memset(
        yPlane,
        0,
        CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0) *
        CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
    );

    memset(
        uvPlane,
        128,
        CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1) *
        CVPixelBufferGetHeightOfPlane(pixelBuffer, 1)
    );

    CVPixelBufferUnlockBaseAddress(pixelBuffer, 0);

    CMVideoFormatDescriptionRef format = NULL;

    result = CMVideoFormatDescriptionCreateForImageBuffer(
        kCFAllocatorDefault,
        pixelBuffer,
        &format
    );

    if (result != noErr || !format) {
        CVPixelBufferRelease(pixelBuffer);
        return NULL;
    }

    CMSampleTimingInfo timing = {
        .duration = CMTimeMake(1, 30),
        .presentationTimeStamp = pts,
        .decodeTimeStamp = kCMTimeInvalid
    };

    CMSampleBufferRef buffer = NULL;

    OSStatus status = CMSampleBufferCreateForImageBuffer(
        kCFAllocatorDefault,
        pixelBuffer,
        YES,
        NULL,
        NULL,
        format,
        &timing,
        &buffer
    );

    CFRelease(format);
    CVPixelBufferRelease(pixelBuffer);

    if (status != noErr) {
        return NULL;
    }

    return buffer;
}

#pragma mark - Lifecycle

- (void)start {

    if (self.mode == VCamModeVideo &&
        self.videoReader.status == AVAssetReaderStatusReading) {

        self.isRunning = YES;

        NSLog(@"[VCam] Playback started");

    } else {

        NSLog(@"[VCam] Cannot start: video is not ready");
    }
}

- (void)stop {
    [self stopFrameOutput];
    [self stopAudioPlayback];

    NSLog(@"[VCam] Playback stopped");
}

@end
