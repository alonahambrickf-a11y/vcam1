
#import "MediaManager.h"
#import <CoreVideo/CoreVideo.h>
#import <math.h>
#import <string.h>

@interface MediaManager ()

@property (nonatomic, strong) dispatch_queue_t decodeQueue;
@property (nonatomic, strong, nullable) AVAssetReader *videoReader;
@property (nonatomic, strong, nullable) AVAssetReaderTrackOutput *videoOutput;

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

        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(YES);
            });
        }
    });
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

#pragma mark - Frame Reading Test

- (void)testVideoFrameReadingWithCompletion:
    (void (^)(NSUInteger frameCount, BOOL success))completion {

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
    self.isRunning = NO;

    NSLog(@"[VCam] Playback stopped");
}

@end




