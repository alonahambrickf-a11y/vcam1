
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <objc/runtime.h>

#import "MediaManager.h"

#pragma mark - Diagnostics

static NSUInteger VCamCameraCallbackCount = 0;
static NSUInteger VCamReplacementCount = 0;
static BOOL VCamLoggedEmptyFrame = NO;

#pragma mark - Delegate Proxy

@interface VCamCaptureDelegateProxy : NSObject
<AVCaptureVideoDataOutputSampleBufferDelegate>

@property (nonatomic, weak) id originalDelegate;

- (instancetype)initWithDelegate:(id)delegate;

@end

@implementation VCamCaptureDelegateProxy

- (instancetype)initWithDelegate:(id)delegate {

    self = [super init];

    if (self) {
        _originalDelegate = delegate;
    }

    return self;
}

- (BOOL)respondsToSelector:(SEL)selector {

    if ([super respondsToSelector:selector]) {
        return YES;
    }

    return [self.originalDelegate respondsToSelector:selector];
}

- (id)forwardingTargetForSelector:(SEL)selector {

    id delegate = self.originalDelegate;

    if (delegate &&
        [delegate respondsToSelector:selector]) {

        return delegate;
    }

    return [super forwardingTargetForSelector:selector];
}

#pragma mark - Camera Callback

- (void)captureOutput:(AVCaptureOutput *)output
didOutputSampleBuffer:(CMSampleBufferRef)cameraSample
       fromConnection:(AVCaptureConnection *)connection {

    @autoreleasepool {

        id delegate = self.originalDelegate;

        if (!delegate ||
            ![delegate respondsToSelector:
              @selector(captureOutput:didOutputSampleBuffer:fromConnection:)]) {

            return;
        }

        VCamCameraCallbackCount++;

        if (VCamCameraCallbackCount == 1 ||
            VCamCameraCallbackCount % 300 == 0) {

            CVPixelBufferRef cameraPixelBuffer =
                CMSampleBufferGetImageBuffer(cameraSample);

            OSType cameraFormat = cameraPixelBuffer
                ? CVPixelBufferGetPixelFormatType(cameraPixelBuffer)
                : 0;

            size_t cameraWidth = cameraPixelBuffer
                ? CVPixelBufferGetWidth(cameraPixelBuffer)
                : 0;

            size_t cameraHeight = cameraPixelBuffer
                ? CVPixelBufferGetHeight(cameraPixelBuffer)
                : 0;

            NSLog(@"[VCam-CAMERA] Callback=%lu camera=%zux%zu format=%u",
                  (unsigned long)VCamCameraCallbackCount,
                  cameraWidth,
                  cameraHeight,
                  (unsigned int)cameraFormat);
        }

        MediaManager *manager = [MediaManager sharedManager];

        CMSampleBufferRef videoSample = NULL;
        CMSampleBufferRef replacementSample = NULL;

        CMSampleBufferRef deliverySample = cameraSample;

        BOOL replacing =
            manager.mode == VCamModeVideo &&
            manager.isRunning;

        if (replacing) {

            videoSample = [manager nextVideoFrame];

            if (videoSample) {

                CVPixelBufferRef videoPixelBuffer =
                    CMSampleBufferGetImageBuffer(videoSample);

                if (videoPixelBuffer) {

                    size_t videoWidth =
                        CVPixelBufferGetWidth(videoPixelBuffer);

                    size_t videoHeight =
                        CVPixelBufferGetHeight(videoPixelBuffer);

                    OSType videoFormat =
                        CVPixelBufferGetPixelFormatType(videoPixelBuffer);

                    CMSampleTimingInfo timing;
                    OSStatus timingStatus = noErr;

                    // 优先使用 TikTok 当前摄像头帧的时间戳。
                    timingStatus =
                        CMSampleBufferGetSampleTimingInfo(
                            cameraSample,
                            0,
                            &timing
                        );

                    // 如果摄像头帧时间信息不可用，
                    // 尝试使用 MP4 帧自身的时间信息。
                    if (timingStatus != noErr) {

                        timingStatus =
                            CMSampleBufferGetSampleTimingInfo(
                                videoSample,
                                0,
                                &timing
                            );

                        if (timingStatus != noErr) {
                            NSLog(@"[VCam-CAMERA] Cannot obtain sample timing: %d",
                                  (int)timingStatus);
                        }
                    }

                    if (timingStatus == noErr) {

                        OSStatus copyStatus =
                            CMSampleBufferCreateCopyWithNewTiming(
                                kCFAllocatorDefault,
                                videoSample,
                                1,
                                &timing,
                                &replacementSample
                            );

                        if (copyStatus == noErr &&
                            replacementSample) {

                            deliverySample = replacementSample;

                            VCamReplacementCount++;

                            if (VCamReplacementCount == 1 ||
                                VCamReplacementCount % 120 == 0) {

                                NSLog(@"[VCam-CAMERA] REPLACED frame=%lu size=%zux%zu format=%u",
                                      (unsigned long)VCamReplacementCount,
                                      videoWidth,
                                      videoHeight,
                                      (unsigned int)videoFormat);
                            }

                            VCamLoggedEmptyFrame = NO;

                        } else {

                            NSLog(@"[VCam-CAMERA] CreateCopyWithNewTiming failed: %d",
                                  (int)copyStatus);
                        }
                    }

                } else {

                    NSLog(@"[VCam-CAMERA] MP4 sample has no image buffer");
                }

            } else {

                if (!VCamLoggedEmptyFrame) {

                    NSLog(@"[VCam-CAMERA] No MP4 frame available; using camera frame");

                    VCamLoggedEmptyFrame = YES;
                }
            }
        }

        // 将替换帧或原始摄像头帧交给 TikTok 原始 Delegate。
        [delegate captureOutput:output
          didOutputSampleBuffer:deliverySample
                 fromConnection:connection];

        // 释放我们创建的替换 SampleBuffer。
        if (replacementSample) {
            CFRelease(replacementSample);
        }

        // nextVideoFrame 返回的是 retained 对象。
        if (videoSample) {
            CFRelease(videoSample);
        }
    }
}

@end

#pragma mark - Delegate Installation

static const void *VCamProxyAssociationKey =
    &VCamProxyAssociationKey;

%hook AVCaptureVideoDataOutput

- (void)setSampleBufferDelegate:(id)delegate
                          queue:(dispatch_queue_t)queue {

    if (!delegate) {

        objc_setAssociatedObject(
            self,
            VCamProxyAssociationKey,
            nil,
            OBJC_ASSOCIATION_RETAIN_NONATOMIC
        );

        NSLog(@"[VCam-CAMERA] Original delegate cleared");

        %orig(nil, queue);

        return;
    }

    if ([delegate isKindOfClass:
         [VCamCaptureDelegateProxy class]]) {

        %orig(delegate, queue);
        return;
    }

    VCamCaptureDelegateProxy *proxy =
        [[VCamCaptureDelegateProxy alloc]
            initWithDelegate:delegate];

    // 由 AVCaptureVideoDataOutput 持有代理对象。
    objc_setAssociatedObject(
        self,
        VCamProxyAssociationKey,
        proxy,
        OBJC_ASSOCIATION_RETAIN_NONATOMIC
    );

    NSLog(@"[VCam-CAMERA] Installing proxy original=%@",
          NSStringFromClass([delegate class]));

    %orig(proxy, queue);
}

%end

#pragma mark - Capture Session Diagnostics

%hook AVCaptureSession

- (void)startRunning {

    NSLog(@"[VCam-CAMERA] Session startRunning");

    %orig;

    NSLog(@"[VCam-CAMERA] Session running=%d outputs=%lu",
          self.isRunning,
          (unsigned long)self.outputs.count);
}

%end

#pragma mark - Constructor

%ctor {

    @autoreleasepool {

        NSLog(@"[VCam-CAMERA] Frame replacement module loaded");
    }
}
