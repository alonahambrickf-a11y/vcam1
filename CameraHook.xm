
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <objc/runtime.h>

#import "MediaManager.h"

#pragma mark - VCam Delegate Proxy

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
    if ([self.originalDelegate respondsToSelector:selector]) {
        return self.originalDelegate;
    }

    return [super forwardingTargetForSelector:selector];
}

- (void)captureOutput:(AVCaptureOutput *)output
didOutputSampleBuffer:(CMSampleBufferRef)cameraSample
       fromConnection:(AVCaptureConnection *)connection {

    id delegate = self.originalDelegate;

    if (!delegate ||
        ![delegate respondsToSelector:
          @selector(captureOutput:didOutputSampleBuffer:fromConnection:)]) {
        return;
    }

    MediaManager *manager = [MediaManager sharedManager];

    CMSampleBufferRef videoSample = NULL;
    CMSampleBufferRef deliverySample = cameraSample;

    BOOL replacing =
        manager.mode == VCamModeVideo &&
        manager.isRunning;

    if (replacing) {
        videoSample = [manager nextVideoFrame];

        if (videoSample) {
            CMSampleTimingInfo timing;

            OSStatus timingStatus =
                CMSampleBufferGetSampleTimingInfo(
                    cameraSample,
                    0,
                    &timing
                );

            if (timingStatus == noErr) {
                CMSampleBufferRef retimedSample = NULL;

                OSStatus copyStatus =
                    CMSampleBufferCreateCopyWithNewTiming(
                        kCFAllocatorDefault,
                        videoSample,
                        1,
                        &timing,
                        &retimedSample
                    );

                if (copyStatus == noErr && retimedSample) {
                    deliverySample = retimedSample;
                } else {
                    NSLog(@"[VCam-CAMERA] Retiming failed: %d",
                          (int)copyStatus);
                }
            }

            static NSUInteger replacementCount = 0;
            replacementCount++;

            if (replacementCount == 1 ||
                replacementCount % 120 == 0) {
                CVPixelBufferRef pixelBuffer =
                    CMSampleBufferGetImageBuffer(videoSample);

                NSLog(@"[VCam-CAMERA] Replacement frame=%lu size=%zux%zu",
                      (unsigned long)replacementCount,
                      pixelBuffer ?
                      CVPixelBufferGetWidth(pixelBuffer) : 0,
                      pixelBuffer ?
                      CVPixelBufferGetHeight(pixelBuffer) : 0);
            }
        } else {
            static BOOL loggedEmpty = NO;

            if (!loggedEmpty) {
                NSLog(@"[VCam-CAMERA] No MP4 frame available; using camera frame");
                loggedEmpty = YES;
            }
        }
    }

    [delegate captureOutput:output
     didOutputSampleBuffer:deliverySample
            fromConnection:connection];

    if (deliverySample != cameraSample &&
        deliverySample != videoSample) {
        CFRelease(deliverySample);
    }

    if (videoSample) {
        CFRelease(videoSample);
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

#pragma mark - Session Diagnostics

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
