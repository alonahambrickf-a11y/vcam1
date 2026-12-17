
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <objc/runtime.h>

#pragma mark - VCam Camera Diagnostics

static NSString *VCamPixelFormatName(OSType format) {
    switch (format) {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
            return @"420v";
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
            return @"420f";
        case kCVPixelFormatType_32BGRA:
            return @"BGRA";
        case kCVPixelFormatType_32ARGB:
            return @"ARGB";
        default:
            return [NSString stringWithFormat:@"0x%08x",
                    (unsigned int)format];
    }
}

static void VCamLogOutputInfo(AVCaptureVideoDataOutput *output) {
    if (!output) return;

    id delegate = output.sampleBufferDelegate;

    NSLog(@"[VCam-CAMERA] VideoOutput=%p class=%@ delegate=%p delegateClass=%@ queue=%@",
          output,
          NSStringFromClass([output class]),
          delegate,
          delegate ? NSStringFromClass([delegate class]) : @"nil",
          output.sampleBufferCallbackQueue);

    NSLog(@"[VCam-CAMERA] PixelFormats=%@",
          output.availableVideoCVPixelFormatTypes);
}

static void VCamLogSessionInfo(AVCaptureSession *session) {
    if (!session) return;

    NSLog(@"[VCam-CAMERA] Session=%p class=%@ running=%d preset=%@ inputs=%lu outputs=%lu",
          session,
          NSStringFromClass([session class]),
          session.isRunning,
          session.sessionPreset,
          (unsigned long)session.inputs.count,
          (unsigned long)session.outputs.count);

    for (AVCaptureOutput *output in session.outputs) {
        if ([output isKindOfClass:[AVCaptureVideoDataOutput class]]) {
            VCamLogOutputInfo((AVCaptureVideoDataOutput *)output);
        } else {
            NSLog(@"[VCam-CAMERA] OtherOutput class=%@",
                  NSStringFromClass([output class]));
        }
    }
}

#pragma mark - AVCaptureSession

%hook AVCaptureSession

- (void)startRunning {
    NSLog(@"[VCam-CAMERA] AVCaptureSession startRunning");
    %orig;
    VCamLogSessionInfo(self);
}

- (void)addOutput:(AVCaptureOutput *)output {
    NSLog(@"[VCam-CAMERA] AVCaptureSession addOutput class=%@",
          output ? NSStringFromClass([output class]) : @"nil");

    %orig;

    if ([output isKindOfClass:[AVCaptureVideoDataOutput class]]) {
        VCamLogOutputInfo((AVCaptureVideoDataOutput *)output);
    }
}

- (BOOL)canAddOutput:(AVCaptureOutput *)output {
    BOOL result = %orig;

    NSLog(@"[VCam-CAMERA] canAddOutput class=%@ result=%d",
          output ? NSStringFromClass([output class]) : @"nil",
          result);

    return result;
}

%end

#pragma mark - AVCaptureVideoDataOutput

%hook AVCaptureVideoDataOutput

- (void)setSampleBufferDelegate:(id)delegate
                          queue:(dispatch_queue_t)queue {

    NSLog(@"[VCam-CAMERA] setSampleBufferDelegate output=%p delegate=%p class=%@ queue=%@",
          self,
          delegate,
          delegate ? NSStringFromClass([delegate class]) : @"nil",
          queue);

    %orig;

    VCamLogOutputInfo(self);
}

%end

#pragma mark - Constructor

%ctor {
    @autoreleasepool {
        NSLog(@"[VCam-CAMERA] Camera diagnostic module loaded");
    }
}
