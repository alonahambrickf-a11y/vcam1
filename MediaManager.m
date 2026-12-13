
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

+ (instancetype)sharedManager {
    static MediaManager *instance;
    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{
        instance = [[MediaManager alloc] init];
    });

    return instance;
}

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
    if (!url || !url.isFileURL) {
        return;
    }

    dispatch_async(self.decodeQueue, ^{
        [self cleanupReader];

        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];

        NSArray<AVAssetTrack *> *tracks =
            [asset tracksWithMediaType:AVMediaTypeVideo];

        if (tracks.count == 0) {
            self.mode = VCamModeBlack;
            self.isRunning = NO;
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
            self.mode = VCamModeBlack;
            self.isRunning = NO;
            return;
        }

        self.currentAsset = asset;
        self.videoSize = size;
        self.videoDuration = asset.duration;

        [self resetReaders];

        if (self.videoReader.status != AVAssetReaderStatusReading) {
            self.mode = VCamModeBlack;
            self.isRunning = NO;
            return;
        }

        self.mode = VCamModeVideo;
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
        [[AVAssetReader alloc] initWithAsset:self.currentAsset error:&error];

    if (!reader || error) {
        return;
    }

    NSArray<AVAssetTrack *> *tracks =
        [self.currentAsset tracksWithMediaType:AVMediaTypeVideo];

    if (tracks.count == 0) {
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
        return;
    }

    output.alwaysCopiesSampleData = NO;

    [reader addOutput:output];

    if (![reader startReading]) {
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

        if (self.videoReader.status == AVAssetReaderStatusReading) {
            sample = [self.videoOutput copyNextSampleBuffer];
        }
    }

    if (!sample) {
        return NULL;
    }

    return sample;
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

    void *yPlane = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0);
    void *uvPlane = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1);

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
    self.isRunning = YES;
}

- (void)stop {
    self.isRunning = NO;
}

@end
