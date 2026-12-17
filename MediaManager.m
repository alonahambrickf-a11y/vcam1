
#import "MediaManager.h"
#import <CoreVideo/CoreVideo.h>
#import <math.h>
#import <string.h>

@interface MediaManager ()

@property (nonatomic, strong) dispatch_queue_t decodeQueue;

@property (nonatomic, strong, nullable) AVAssetReader *videoReader;
@property (nonatomic, strong, nullable) AVAssetReaderTrackOutput *videoOutput;

// 保护 Reader 的读取、重置和释放。
// 使用递归锁，因为 nextVideoFrame 在循环播放时需要调用 resetReaders。
@property (nonatomic, strong) NSRecursiveLock *readerLock;

@property (nonatomic, strong, nullable) AVPlayer *audioPlayer;
@property (nonatomic, strong, nullable) AVPlayerLooper *audioLooper;

@property (nonatomic, copy, nullable) VCamVideoFrameHandler frameOutputHandler;
@property (nonatomic, assign) BOOL frameOutputActive;
@property (nonatomic, strong, nullable) dispatch_semaphore_t frameStopSemaphore;

- (void)startAudioPlaybackForURL:(NSURL *)url;
- (void)stopAudioPlayback;
- (void)cleanupReader;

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

        _readerLock = [[NSRecursiveLock alloc] init];
    }

    return self;
}

#pragma mark - Reader Lock

- (void)lockReader {
    [self.readerLock lock];
}

- (void)unlockReader {
    [self.readerLock unlock];
}

#pragma mark - Reader Cleanup

- (void)cleanupReader {
    [self lockReader];

    @try {
        AVAssetReader *reader = self.videoReader;

        if (reader &&
            (reader.status == AVAssetReaderStatusReading ||
             reader.status == AVAssetReaderStatusUnknown)) {

            [reader cancelReading];
        }

        self.videoOutput = nil;
        self.videoReader = nil;

    } @finally {
        [self unlockReader];
    }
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

        if (!isfinite(size.width) ||
            !isfinite(size.height) ||
            size.width <= 0 ||
            size.height <= 0) {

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

        [self lockReader];

        BOOL readerReady =
            self.videoReader &&
            self.videoReader.status == AVAssetReaderStatusReading &&
            self.videoOutput != nil;

        NSError *readerError = self.videoReader.error;

        [self unlockReader];

        if (!readerReady) {
            NSLog(@"[VCam] AVAssetReader failed: %@",
                  readerError);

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

    AVURLAsset *asset =
        [AVURLAsset URLAssetWithURL:url options:nil];

    NSArray<AVAssetTrack *> *audioTracks =
        [asset tracksWithMediaType:AVMediaTypeAudio];

    if (audioTracks.count == 0) {
        NSLog(@"[VCam-AUDIO] No audio track found in selected video");
        return;
    }

    // 保留现有 AVPlayer 本地音频播放方式。
    // 不主动切换 TikTok 的 AudioSession 类别。

    AVPlayerItem *item =
        [AVPlayerItem playerItemWithAsset:asset];

    if (self.loopPlayback) {

        AVQueuePlayer *queuePlayer =
            [[AVQueuePlayer alloc] initWithItems:@[]];

        queuePlayer.volume = 1.0;

        self.audioPlayer = queuePlayer;

        self.audioLooper =
            [AVPlayerLooper playerLooperWithPlayer:queuePlayer
                                      templateItem:item];

    } else {

        AVPlayer *player =
            [AVPlayer playerWithPlayerItem:item];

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

    [self lockReader];

    @try {

        [self cleanupReader];

        AVAsset *asset = self.currentAsset;

        if (!asset) {
            return;
        }

        NSError *error = nil;

        AVAssetReader *reader =
            [[AVAssetReader alloc] initWithAsset:asset
                                          error:&error];

        if (!reader || error) {
            NSLog(@"[VCam] Reader creation failed: %@", error);
            return;
        }

        NSArray<AVAssetTrack *> *tracks =
            [asset tracksWithMediaType:AVMediaTypeVideo];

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
            NSLog(@"[VCam] Reader start failed: %@",
                  reader.error);

            [reader cancelReading];
            return;
        }

        self.videoReader = reader;
        self.videoOutput = output;

        NSLog(@"[VCam] Reader started successfully");

    } @finally {
        [self unlockReader];
    }
}

#pragma mark - Video Frames

- (CMSampleBufferRef)nextVideoFrame {

    [self lockReader];

    CMSampleBufferRef sample = NULL;

    @try {

        if (!self.isRunning ||
            self.mode != VCamModeVideo ||
            !self.videoReader ||
            !self.videoOutput) {

            return NULL;
        }

        if (self.videoReader.status != AVAssetReaderStatusReading) {

            if (!(self.loopPlayback &&
                  self.videoReader.status == AVAssetReaderStatusCompleted)) {

                return NULL;
            }
        }

        sample = [self.videoOutput copyNextSampleBuffer];

        if (!sample &&
            self.loopPlayback &&
            self.videoReader.status == AVAssetReaderStatusCompleted) {

            NSLog(@"[VCam] Video reached end. Restarting reader.");

            [self resetReaders];

            if (self.videoReader &&
                self.videoOutput &&
                self.videoReader.status == AVAssetReaderStatusReading) {

                sample = [self.videoOutput copyNextSampleBuffer];
            }
        }

        if (!sample) {
            return NULL;
        }

        return sample;

    } @finally {
        [self unlockReader];
    }
}

#pragma mark - Frame Output State

- (BOOL)shouldContinueFrameOutput {

    @synchronized (self) {
        return self.frameOutputActive;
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

        if (![self shouldContinueFrameOutput]) {
            return;
        }

        [self lockReader];

        BOOL readerReady =
            self.videoReader &&
            self.videoReader.status == AVAssetReaderStatusReading &&
            self.videoOutput != nil &&
            self.mode == VCamModeVideo;

        [self unlockReader];

        if (!readerReady) {
            NSLog(@"[VCam] Frame output cannot start: video not ready");

            [self stopFrameOutput];
            return;
        }

        BOOL wasAlreadyRunning = self.isRunning;

        [self start];

        if (!self.isRunning) {
            [self stopFrameOutput];
            return;
        }

        NSLog(@"[VCam] Continuous frame output started");

        while ([self shouldContinueFrameOutput] && self.isRunning) {

            CMSampleBufferRef sample = [self nextVideoFrame];

            if (!sample) {
                NSLog(@"[VCam] Frame output ended");
                break;
            }

            CMTime duration =
                CMSampleBufferGetDuration(sample);

            double seconds = CMTimeGetSeconds(duration);

            if (!isfinite(seconds) || seconds <= 0.0) {
                seconds = 1.0 / 30.0;
            }

            seconds = MIN(MAX(seconds, 0.001), 1.0);

            VCamVideoFrameHandler callback = nil;

            @synchronized (self) {
                callback = [self.frameOutputHandler copy];
            }

            if (callback && [self shouldContinueFrameOutput]) {

                // 所有权交给回调接收方。
                // 接收方处理完毕后必须 CFRelease(sample)。

                callback(sample);

            } else {

                CFRelease(sample);
            }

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
            self.frameOutputHandler = nil;

            if (self.frameStopSemaphore == stopSemaphore) {
                self.frameStopSemaphore = nil;
            }
        }

        // 只有本次持续输出自己启动的播放，
        // 才在结束时关闭播放状态。
        if (!wasAlreadyRunning) {
            self.isRunning = NO;
        }

        NSLog(@"[VCam] Continuous frame output stopped");
    });
}

#pragma mark - Stop Frame Output

- (void)stopFrameOutput {

    dispatch_semaphore_t semaphore = nil;

    @synchronized (self) {

        self.frameOutputActive = NO;

        semaphore = self.frameStopSemaphore;
    }

    if (semaphore) {
        dispatch_semaphore_signal(semaphore);
    }

    // 注意：
    // 这里只停止持续输出循环。
    // 不再直接修改 isRunning。
    // 摄像头 Hook 使用的播放状态由 start/stop 管理。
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

        [self lockReader];

        BOOL readerReady =
            self.videoReader &&
            self.videoReader.status == AVAssetReaderStatusReading &&
            self.videoOutput != nil;

        [self unlockReader];

        if (!readerReady) {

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

            CMSampleBufferRef sample =
                [self nextVideoFrame];

            if (!sample) {
                break;
            }

            frameCount++;

            CFRelease(sample);
        }

        [self lockReader];

        AVAssetReaderStatus finalStatus =
            self.videoReader.status;

        [self unlockReader];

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

        [self lockReader];

        BOOL restarted =
            self.videoReader &&
            self.videoReader.status == AVAssetReaderStatusReading &&
            self.videoOutput != nil;

        [self unlockReader];

        if (restarted) {
            [self start];
        }

        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(frameCount, success);
            });
        }
    });
}

#pragma mark - Audio Sample Buffer

- (CMSampleBufferRef)nextAudioFrame {
    return NULL;
}

#pragma mark - Black Frame

- (CMSampleBufferRef)generateBlackFrameWithSize:(CGSize)size
                               presentationTime:(CMTime)pts {

    if (!isfinite(size.width) ||
        !isfinite(size.height) ||
        size.width < 2 ||
        size.height < 2) {

        return NULL;
    }

    size_t width = (size_t)size.width;
    size_t height = (size_t)size.height;

    // NV12 的宽高需要为偶数。
    width &= ~((size_t)1);
    height &= ~((size_t)1);

    if (width < 2 || height < 2) {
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
        width,
        height,
        kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        (__bridge CFDictionaryRef)attributes,
        &pixelBuffer
    );

    if (result != kCVReturnSuccess || !pixelBuffer) {
        NSLog(@"[VCam] Black frame pixel buffer creation failed: %d",
              (int)result);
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

    if (status != noErr || !buffer) {
        NSLog(@"[VCam] Black frame sample creation failed: %d",
              (int)status);
        return NULL;
    }

    return buffer;
}

#pragma mark - Lifecycle

- (void)start {

    [self lockReader];

    @try {

        if (self.mode == VCamModeVideo &&
            self.videoReader &&
            self.videoOutput &&
            self.videoReader.status == AVAssetReaderStatusReading) {

            self.isRunning = YES;

            NSLog(@"[VCam] Playback started");

        } else {

            NSLog(@"[VCam] Cannot start: video is not ready");
        }

    } @finally {
        [self unlockReader];
    }
}

- (void)stop {

    self.isRunning = NO;

    [self stopFrameOutput];
    [self stopAudioPlayback];

    NSLog(@"[VCam] Playback stopped");
}

@end
