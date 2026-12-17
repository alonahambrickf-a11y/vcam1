
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreImage/CoreImage.h>
#import <objc/runtime.h>

#import "MediaManager.h"

#pragma mark - Diagnostics

static uint64_t VCamCameraCallbackCount = 0;
static uint64_t VCamReplacementCount = 0;
static OSType VCamLastUnsupportedFormat = 0;

#pragma mark - Core Image

static CIContext *VCamCameraCIContext = nil;
static CGColorSpaceRef VCamCameraColorSpace = NULL;

static void VCamInitializeCameraRenderer(void) {

    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{

        VCamCameraCIContext =
            [CIContext contextWithOptions:nil];

        VCamCameraColorSpace =
            CGColorSpaceCreateDeviceRGB();

        NSLog(@"[VCam-CAMERA] Renderer initialized context=%d colorSpace=%d",
              VCamCameraCIContext != nil,
              VCamCameraColorSpace != NULL);
    });
}

#pragma mark - Render MP4 Into Camera Pixel Buffer

static BOOL VCamRenderVideoIntoCameraBuffer(
    CVPixelBufferRef source,
    CVPixelBufferRef destination
) {

    if (!source || !destination) {
        return NO;
    }

    if (!VCamCameraCIContext || !VCamCameraColorSpace) {
        VCamInitializeCameraRenderer();
    }

    if (!VCamCameraCIContext || !VCamCameraColorSpace) {
        return NO;
    }

    size_t destinationWidth =
        CVPixelBufferGetWidth(destination);

    size_t destinationHeight =
        CVPixelBufferGetHeight(destination);

    OSType destinationFormat =
        CVPixelBufferGetPixelFormatType(destination);

    if (destinationWidth == 0 ||
        destinationHeight == 0) {
        return NO;
    }

    // 第一阶段只允许处理常见的 NV12 摄像头格式。
    // 不支持的格式保持原始摄像头画面，不强行写入。
    BOOL supportedFormat =
        destinationFormat ==
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
        destinationFormat ==
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;

    if (!supportedFormat ||
        !CVPixelBufferIsPlanar(destination)) {

        if (VCamLastUnsupportedFormat != destinationFormat) {

            VCamLastUnsupportedFormat = destinationFormat;

            NSLog(@"[VCam-CAMERA] Unsupported camera format=%u planar=%d",
                  (unsigned int)destinationFormat,
                  CVPixelBufferIsPlanar(destination));
        }

        return NO;
    }

    @try {

        CIImage *videoImage =
            [CIImage imageWithCVPixelBuffer:source];

        if (!videoImage) {
            NSLog(@"[VCam-CAMERA] Cannot create CIImage from MP4 frame");
            return NO;
        }

        CGRect sourceExtent = videoImage.extent;

        if (CGRectIsEmpty(sourceExtent) ||
            CGRectGetWidth(sourceExtent) <= 0 ||
            CGRectGetHeight(sourceExtent) <= 0) {

            NSLog(@"[VCam-CAMERA] Invalid MP4 image extent");
            return NO;
        }

        // 将源图像原点归一化到 (0, 0)。
        videoImage =
            [videoImage imageByApplyingTransform:
                CGAffineTransformMakeTranslation(
                    -CGRectGetMinX(sourceExtent),
                    -CGRectGetMinY(sourceExtent)
                )];

        CGFloat sourceWidth =
            CGRectGetWidth(sourceExtent);

        CGFloat sourceHeight =
            CGRectGetHeight(sourceExtent);

        CGFloat targetWidth =
            (CGFloat)destinationWidth;

        CGFloat targetHeight =
            (CGFloat)destinationHeight;

        // 等比例缩放，采用 Aspect Fill。
        // 保持视频比例，超出部分从中心裁剪。
        CGFloat scaleX = targetWidth / sourceWidth;
        CGFloat scaleY = targetHeight / sourceHeight;

        CGFloat scale = MAX(scaleX, scaleY);

        videoImage =
            [videoImage imageByApplyingTransform:
                CGAffineTransformMakeScale(scale, scale)];

        CGFloat scaledWidth = sourceWidth * scale;
        CGFloat scaledHeight = sourceHeight * scale;

        CGRect cropRect = CGRectMake(
            (scaledWidth - targetWidth) * 0.5,
            (scaledHeight - targetHeight) * 0.5,
            targetWidth,
            targetHeight
        );

        videoImage =
            [videoImage imageByCroppingToRect:cropRect];

        // 将裁剪后的图像原点重新移动到 (0, 0)。
        videoImage =
            [videoImage imageByApplyingTransform:
                CGAffineTransformMakeTranslation(
                    -CGRectGetMinX(cropRect),
                    -CGRectGetMinY(cropRect)
                )];

        CGRect targetRect = CGRectMake(
            0,
            0,
            targetWidth,
            targetHeight
        );

        // 直接将 MP4 图像渲染进 TikTok 原始摄像头 PixelBuffer。
        // 不创建新的 CMSampleBuffer，不改变摄像头时间戳。
        [VCamCameraCIContext render:videoImage
                    toCVPixelBuffer:destination
                             bounds:targetRect
                         colorSpace:VCamCameraColorSpace];

        return YES;

    } @catch (NSException *exception) {

        NSLog(@"[VCam-CAMERA] Render exception: %@",
              exception.reason ?: exception.name);

        return NO;
    }
}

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

        CMSampleBufferRef videoSample = NULL;

        @try {

            uint64_t callbackCount =
                __atomic_add_fetch(
                    &VCamCameraCallbackCount,
                    1,
                    __ATOMIC_RELAXED
                );

            if (callbackCount == 1 ||
                callbackCount % 300 == 0) {

                CVPixelBufferRef cameraPixelBuffer =
                    CMSampleBufferGetImageBuffer(cameraSample);

                size_t cameraWidth = cameraPixelBuffer
                    ? CVPixelBufferGetWidth(cameraPixelBuffer)
                    : 0;

                size_t cameraHeight = cameraPixelBuffer
                    ? CVPixelBufferGetHeight(cameraPixelBuffer)
                    : 0;

                OSType cameraFormat = cameraPixelBuffer
                    ? CVPixelBufferGetPixelFormatType(cameraPixelBuffer)
                    : 0;

                NSLog(@"[VCam-CAMERA] Callback=%llu camera=%zux%zu format=%u",
                      (unsigned long long)callbackCount,
                      cameraWidth,
                      cameraHeight,
                      (unsigned int)cameraFormat);
            }

            MediaManager *manager =
                [MediaManager sharedManager];

            BOOL replacing =
                manager.mode == VCamModeVideo &&
                manager.isRunning;

            if (replacing) {

                videoSample = [manager nextVideoFrame];

                if (videoSample) {

                    CVPixelBufferRef source =
                        CMSampleBufferGetImageBuffer(videoSample);

                    CVPixelBufferRef destination =
                        CMSampleBufferGetImageBuffer(cameraSample);

                    if (source && destination) {

                        BOOL rendered =
                            VCamRenderVideoIntoCameraBuffer(
                                source,
                                destination
                            );

                        if (rendered) {

                            uint64_t replacementCount =
                                __atomic_add_fetch(
                                    &VCamReplacementCount,
                                    1,
                                    __ATOMIC_RELAXED
                                );

                            if (replacementCount == 1 ||
                                replacementCount % 120 == 0) {

                                NSLog(@"[VCam-CAMERA] IN_PLACE_OK count=%llu source=%zux%zu destination=%zux%zu format=%u",
                                      (unsigned long long)replacementCount,
                                      CVPixelBufferGetWidth(source),
                                      CVPixelBufferGetHeight(source),
                                      CVPixelBufferGetWidth(destination),
                                      CVPixelBufferGetHeight(destination),
                                      (unsigned int)
                                          CVPixelBufferGetPixelFormatType(destination));
                            }

                        } else {

                            NSLog(@"[VCam-CAMERA] In-place rendering failed; original sample retained");
                        }

                    } else {

                        NSLog(@"[VCam-CAMERA] Missing source or destination PixelBuffer");
                    }

                } else {

                    // 当前 MP4 帧暂时不可用时，保留原始摄像头帧。
                    static BOOL loggedEmptyFrame = NO;

                    if (!loggedEmptyFrame) {

                        NSLog(@"[VCam-CAMERA] No MP4 frame available");

                        loggedEmptyFrame = YES;
                    }
                }
            }

            // 始终把 TikTok 原始摄像头 SampleBuffer 交给原始 Delegate。
            // 只修改其图像缓冲区，不替换 SampleBuffer。
            [delegate captureOutput:output
                didOutputSampleBuffer:cameraSample
                       fromConnection:connection];

        } @finally {

            if (videoSample) {
                CFRelease(videoSample);
            }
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

        VCamInitializeCameraRenderer();

        NSLog(@"[VCam-CAMERA] In-place frame replacement module loaded");
    }
}
