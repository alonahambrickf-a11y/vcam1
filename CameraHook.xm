
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreImage/CoreImage.h>
#import <objc/runtime.h>
#import <string.h>

#import "MediaManager.h"

#pragma mark - Diagnostics

static uint64_t VCamCameraCallbackCount = 0;
static uint64_t VCamReplacementCount = 0;
static OSType VCamLastUnsupportedFormat = 0;

#pragma mark - Renderer State

static CIContext *VCamCameraCIContext = nil;
static CGColorSpaceRef VCamCameraColorSpace = NULL;
static CVPixelBufferPoolRef VCamCameraPixelBufferPool = NULL;

static NSLock *VCamCameraRenderLock = nil;
static NSLock *VCamCameraPoolLock = nil;

static float VCamVideoOpacity = 1.0f;

void VCamSetVideoOpacity(float opacity) {
    if (opacity < 0.0f) opacity = 0.0f;
    if (opacity > 1.0f) opacity = 1.0f;

    __atomic_store_n(&VCamVideoOpacity, opacity, __ATOMIC_RELEASE);
}

float VCamGetVideoOpacity(void) {
    return __atomic_load_n(&VCamVideoOpacity, __ATOMIC_ACQUIRE);
}

static void VCamInitializeCameraRenderer(void) {
    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{
        VCamCameraCIContext = [CIContext contextWithOptions:nil];
        VCamCameraColorSpace = CGColorSpaceCreateDeviceRGB();
        VCamCameraRenderLock = [[NSLock alloc] init];
        VCamCameraPoolLock = [[NSLock alloc] init];

        NSLog(@"[VCam-CAMERA] Renderer initialized context=%d colorSpace=%d",
              VCamCameraCIContext != nil,
              VCamCameraColorSpace != NULL);
    });
}

#pragma mark - Pixel Buffer Pool

static CVPixelBufferPoolRef VCamGetCameraPixelBufferPool(
    size_t width,
    size_t height,
    OSType pixelFormat
) {
    [VCamCameraPoolLock lock];

    BOOL needsNewPool = NO;

    if (!VCamCameraPixelBufferPool) {
        needsNewPool = YES;
    } else {
        NSDictionary *attributes =
            (__bridge NSDictionary *)
            CVPixelBufferPoolGetPixelBufferAttributes(
                VCamCameraPixelBufferPool
            );

        NSNumber *oldWidth = attributes[(id)kCVPixelBufferWidthKey];
        NSNumber *oldHeight = attributes[(id)kCVPixelBufferHeightKey];
        NSNumber *oldFormat =
            attributes[(id)kCVPixelBufferPixelFormatTypeKey];

        if (oldWidth.unsignedLongValue != width ||
            oldHeight.unsignedLongValue != height ||
            oldFormat.unsignedIntValue != pixelFormat) {
            needsNewPool = YES;
        }
    }

    if (needsNewPool) {
        if (VCamCameraPixelBufferPool) {
            CFRelease(VCamCameraPixelBufferPool);
            VCamCameraPixelBufferPool = NULL;
        }

        NSDictionary *pixelBufferAttributes = @{
            (id)kCVPixelBufferPixelFormatTypeKey: @(pixelFormat),
            (id)kCVPixelBufferWidthKey: @(width),
            (id)kCVPixelBufferHeightKey: @(height),
            (id)kCVPixelBufferIOSurfacePropertiesKey: @{},
            (id)kCVPixelBufferMetalCompatibilityKey: @YES
        };

        NSDictionary *poolAttributes = @{
            (id)kCVPixelBufferPoolMinimumBufferCountKey: @3
        };

        CVReturn result = CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            (__bridge CFDictionaryRef)poolAttributes,
            (__bridge CFDictionaryRef)pixelBufferAttributes,
            &VCamCameraPixelBufferPool
        );

        if (result != kCVReturnSuccess) {
            NSLog(@"[VCam-CAMERA] PixelBufferPool create failed=%d",
                  (int)result);
            VCamCameraPixelBufferPool = NULL;
        } else {
            NSLog(@"[VCam-CAMERA] PixelBufferPool created %zux%zu format=%u",
                  width, height, (unsigned int)pixelFormat);
        }
    }

    CVPixelBufferPoolRef pool = VCamCameraPixelBufferPool;

    [VCamCameraPoolLock unlock];

    return pool;
}

static CVPixelBufferRef VCamCreateCameraFrameCopy(
    CVPixelBufferRef source
) {
    if (!source) return NULL;

    size_t width = CVPixelBufferGetWidth(source);
    size_t height = CVPixelBufferGetHeight(source);
    OSType format = CVPixelBufferGetPixelFormatType(source);

    CVPixelBufferPoolRef pool =
        VCamGetCameraPixelBufferPool(width, height, format);

    if (!pool) return NULL;

    CVPixelBufferRef copyBuffer = NULL;

    CVReturn createResult =
        CVPixelBufferPoolCreatePixelBuffer(
            kCFAllocatorDefault,
            pool,
            &copyBuffer
        );

    if (createResult != kCVReturnSuccess || !copyBuffer) {
        NSLog(@"[VCam-CAMERA] Pool allocation failed=%d",
              (int)createResult);
        return NULL;
    }

    CVReturn sourceLock =
        CVPixelBufferLockBaseAddress(source, kCVPixelBufferLock_ReadOnly);

    if (sourceLock != kCVReturnSuccess) {
        CFRelease(copyBuffer);
        return NULL;
    }

    CVReturn destinationLock =
        CVPixelBufferLockBaseAddress(copyBuffer, 0);

    if (destinationLock != kCVReturnSuccess) {
        CVPixelBufferUnlockBaseAddress(
            source,
            kCVPixelBufferLock_ReadOnly
        );
        CFRelease(copyBuffer);
        return NULL;
    }

    BOOL copied = YES;

    if (CVPixelBufferIsPlanar(source) &&
        CVPixelBufferIsPlanar(copyBuffer)) {

        size_t planeCount = CVPixelBufferGetPlaneCount(source);

        if (planeCount != CVPixelBufferGetPlaneCount(copyBuffer)) {
            copied = NO;
        } else {
            for (size_t plane = 0; plane < planeCount; plane++) {
                void *sourceAddress =
                    CVPixelBufferGetBaseAddressOfPlane(source, plane);

                void *destinationAddress =
                    CVPixelBufferGetBaseAddressOfPlane(copyBuffer, plane);

                size_t sourceBytesPerRow =
                    CVPixelBufferGetBytesPerRowOfPlane(source, plane);

                size_t destinationBytesPerRow =
                    CVPixelBufferGetBytesPerRowOfPlane(copyBuffer, plane);

                size_t planeHeight =
                    CVPixelBufferGetHeightOfPlane(source, plane);

                if (!sourceAddress || !destinationAddress ||
                    sourceBytesPerRow == 0 ||
                    destinationBytesPerRow == 0 ||
                    planeHeight == 0) {
                    copied = NO;
                    break;
                }

                size_t bytesToCopy =
                    MIN(sourceBytesPerRow, destinationBytesPerRow);

                for (size_t row = 0; row < planeHeight; row++) {
                    memcpy(
                        (uint8_t *)destinationAddress +
                            row * destinationBytesPerRow,
                        (uint8_t *)sourceAddress +
                            row * sourceBytesPerRow,
                        bytesToCopy
                    );
                }
            }
        }

    } else {
        void *sourceAddress = CVPixelBufferGetBaseAddress(source);
        void *destinationAddress =
            CVPixelBufferGetBaseAddress(copyBuffer);

        size_t sourceBytesPerRow =
            CVPixelBufferGetBytesPerRow(source);

        size_t destinationBytesPerRow =
            CVPixelBufferGetBytesPerRow(copyBuffer);

        size_t sourceHeight = CVPixelBufferGetHeight(source);

        if (!sourceAddress || !destinationAddress ||
            sourceBytesPerRow == 0 ||
            destinationBytesPerRow == 0) {
            copied = NO;
        } else {
            size_t bytesToCopy =
                MIN(sourceBytesPerRow, destinationBytesPerRow);

            for (size_t row = 0; row < sourceHeight; row++) {
                memcpy(
                    (uint8_t *)destinationAddress +
                        row * destinationBytesPerRow,
                    (uint8_t *)sourceAddress +
                        row * sourceBytesPerRow,
                    bytesToCopy
                );
            }
        }
    }

    CVPixelBufferUnlockBaseAddress(copyBuffer, 0);
    CVPixelBufferUnlockBaseAddress(
        source,
        kCVPixelBufferLock_ReadOnly
    );

    if (!copied) {
        CFRelease(copyBuffer);
        return NULL;
    }

    return copyBuffer;
}

#pragma mark - Render MP4 Over Original Camera Frame

static BOOL VCamRenderVideoIntoCameraBuffer(
    CVPixelBufferRef source,
    CVPixelBufferRef destination
) {
    if (!source || !destination) return NO;

    if (!VCamCameraCIContext ||
        !VCamCameraColorSpace ||
        !VCamCameraRenderLock) {
        VCamInitializeCameraRenderer();
    }

    if (!VCamCameraCIContext ||
        !VCamCameraColorSpace ||
        !VCamCameraRenderLock) {
        return NO;
    }

    float opacity = VCamGetVideoOpacity();

    if (opacity <= 0.001f) {
        // 0%：不修改摄像头缓冲区，保留原始摄像头画面。
        return YES;
    }

    size_t destinationWidth =
        CVPixelBufferGetWidth(destination);

    size_t destinationHeight =
        CVPixelBufferGetHeight(destination);

    OSType destinationFormat =
        CVPixelBufferGetPixelFormatType(destination);

    if (destinationWidth == 0 || destinationHeight == 0) {
        return NO;
    }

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

    [VCamCameraRenderLock lock];

    CVPixelBufferRef cameraCopy = NULL;

    @try {
        // 先复制原始摄像头帧，避免 CIImage 从 destination 读取时
        // 又同时向 destination 写入，产生读写别名问题。
        cameraCopy = VCamCreateCameraFrameCopy(destination);

        if (!cameraCopy) {
            NSLog(@"[VCam-CAMERA] Camera frame copy failed");
            return NO;
        }

        CIImage *cameraImage =
            [CIImage imageWithCVPixelBuffer:cameraCopy];

        CIImage *videoImage =
            [CIImage imageWithCVPixelBuffer:source];

        if (!cameraImage || !videoImage) {
            NSLog(@"[VCam-CAMERA] CIImage creation failed");
            return NO;
        }

        CGRect sourceExtent = videoImage.extent;

        if (CGRectIsEmpty(sourceExtent) ||
            CGRectGetWidth(sourceExtent) <= 0 ||
            CGRectGetHeight(sourceExtent) <= 0) {
            NSLog(@"[VCam-CAMERA] Invalid MP4 image extent");
            return NO;
        }

        // 将视频源图像原点归一化到 (0, 0)。
        videoImage =
            [videoImage imageByApplyingTransform:
                CGAffineTransformMakeTranslation(
                    -CGRectGetMinX(sourceExtent),
                    -CGRectGetMinY(sourceExtent)
                )];

        CGFloat sourceWidth = CGRectGetWidth(sourceExtent);
        CGFloat sourceHeight = CGRectGetHeight(sourceExtent);

        CGFloat targetWidth = (CGFloat)destinationWidth;
        CGFloat targetHeight = (CGFloat)destinationHeight;

        // Aspect Fill：保持比例，中心裁剪。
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

        CIImage *outputImage = videoImage;

        if (opacity < 0.999f) {
            // 中间透明度：MP4 作为上层，真实摄像头作为底层。
            CIImage *overlay =
                [videoImage imageByApplyingAlpha:opacity];

            outputImage =
                [overlay imageByCompositingOverImage:cameraImage];
        }

        [VCamCameraCIContext render:outputImage
                    toCVPixelBuffer:destination
                             bounds:targetRect
                         colorSpace:VCamCameraColorSpace];

        return YES;

    } @catch (NSException *exception) {
        NSLog(@"[VCam-CAMERA] Render exception: %@",
              exception.reason ?: exception.name);
        return NO;

    } @finally {
        if (cameraCopy) {
            CFRelease(cameraCopy);
            cameraCopy = NULL;
        }

        [VCamCameraRenderLock unlock];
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
                    ? CVPixelBufferGetWidth(cameraPixelBuffer) : 0;

                size_t cameraHeight = cameraPixelBuffer
                    ? CVPixelBufferGetHeight(cameraPixelBuffer) : 0;

                OSType cameraFormat = cameraPixelBuffer
                    ? CVPixelBufferGetPixelFormatType(cameraPixelBuffer) : 0;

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
                                NSLog(@"[VCam-CAMERA] IN_PLACE_OK count=%llu opacity=%.2f source=%zux%zu destination=%zux%zu format=%u",
                                      (unsigned long long)replacementCount,
                                      VCamGetVideoOpacity(),
                                      CVPixelBufferGetWidth(source),
                                      CVPixelBufferGetHeight(source),
                                      CVPixelBufferGetWidth(destination),
                                      CVPixelBufferGetHeight(destination),
                                      (unsigned int)
                                          CVPixelBufferGetPixelFormatType(destination));
                            }
                        } else {
                            NSLog(@"[VCam-CAMERA] Rendering failed; original sample retained");
                        }
                    } else {
                        NSLog(@"[VCam-CAMERA] Missing source or destination PixelBuffer");
                    }
                } else {
                    static BOOL loggedEmptyFrame = NO;

                    if (!loggedEmptyFrame) {
                        NSLog(@"[VCam-CAMERA] No MP4 frame available");
                        loggedEmptyFrame = YES;
                    }
                }
            }

            // 始终将原始摄像头 SampleBuffer 交给 TikTok 原 Delegate。
            [delegate captureOutput:output
                didOutputSampleBuffer:cameraSample
                       fromConnection:connection];

        } @finally {
            if (videoSample) {
                CFRelease(videoSample);
                videoSample = NULL;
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

        NSLog(@"[VCam-CAMERA] Alpha composite camera module loaded opacity=%.2f",
              VCamGetVideoOpacity());
    }
}
