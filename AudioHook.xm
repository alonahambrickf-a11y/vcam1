
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#import <stdarg.h>

#pragma mark - Diagnostic Logger

static void VCamAudioDiag(NSString *format, ...)
{
    va_list args;
    va_start(args, format);

    NSString *message =
        [[NSString alloc] initWithFormat:format arguments:args];

    va_end(args);

    NSString *line =
        [NSString stringWithFormat:@"[VCamAudioDiag] %@\n", message];

    NSLog(@"%@", line);

    NSString *path =
        [NSHomeDirectory() stringByAppendingPathComponent:
         @"Documents/VCamAudioDiag.log"];

    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];

    @synchronized([NSFileManager class]) {
        NSFileManager *manager = [NSFileManager defaultManager];

        if (![manager fileExistsAtPath:path]) {
            [manager createFileAtPath:path
                             contents:nil
                           attributes:nil];
        }

        NSFileHandle *file =
            [NSFileHandle fileHandleForWritingAtPath:path];

        if (file) {
            [file seekToEndOfFile];
            [file writeData:data];
            [file closeFile];
        }
    }
}

#pragma mark - AudioUnit Identification

static NSMutableSet *VCamAudioSeenUnits;

static void VCamLogAudioUnit(NSString *event,
                             AudioUnit unit,
                             UInt32 bus,
                             BOOL hasBus)
{
    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{
        VCamAudioSeenUnits = [NSMutableSet set];
    });

    NSString *key = hasBus
        ? [NSString stringWithFormat:@"%p-%@-%u",
           unit, event, bus]
        : [NSString stringWithFormat:@"%p-%@",
           unit, event];

    @synchronized(VCamAudioSeenUnits) {
        if ([VCamAudioSeenUnits containsObject:key]) {
            return;
        }

        [VCamAudioSeenUnits addObject:key];
    }

    AudioComponent component =
        AudioComponentInstanceGetComponent(unit);

    AudioComponentDescription desc = {0};

    if (component) {
        AudioComponentGetDescription(component, &desc);
    }

    if (hasBus) {
        VCamAudioDiag(
            @"AudioUnit %@ unit=%p bus=%u type=0x%08X subtype=0x%08X manufacturer=0x%08X",
            event,
            unit,
            (unsigned int)bus,
            (unsigned int)desc.componentType,
            (unsigned int)desc.componentSubType,
            (unsigned int)desc.componentManufacturer
        );
    } else {
        VCamAudioDiag(
            @"AudioUnit %@ unit=%p type=0x%08X subtype=0x%08X manufacturer=0x%08X",
            event,
            unit,
            (unsigned int)desc.componentType,
            (unsigned int)desc.componentSubType,
            (unsigned int)desc.componentManufacturer
        );
    }
}

#pragma mark - AVAudioSession Diagnostics

%hook AVAudioSession

- (BOOL)setCategory:(AVAudioSessionCategory)category
              error:(NSError **)outError
{
    VCamAudioDiag(@"AVAudioSession setCategory=%@", category);

    BOOL result = %orig;

    VCamAudioDiag(@"setCategory result=%d", result);

    return result;
}

- (BOOL)setCategory:(AVAudioSessionCategory)category
        withOptions:(AVAudioSessionCategoryOptions)options
              error:(NSError **)outError
{
    VCamAudioDiag(
        @"AVAudioSession setCategory=%@ options=0x%lx",
        category,
        (unsigned long)options
    );

    BOOL result = %orig;

    VCamAudioDiag(@"setCategoryWithOptions result=%d", result);

    return result;
}

- (BOOL)setMode:(AVAudioSessionMode)mode
          error:(NSError **)outError
{
    VCamAudioDiag(@"AVAudioSession setMode=%@", mode);

    BOOL result = %orig;

    VCamAudioDiag(@"setMode result=%d", result);

    return result;
}

- (BOOL)setActive:(BOOL)active
            error:(NSError **)outError
{
    VCamAudioDiag(@"AVAudioSession setActive=%d", active);

    BOOL result = %orig;

    VCamAudioDiag(@"setActive result=%d", result);

    return result;
}

- (BOOL)setActive:(BOOL)active
      withOptions:(AVAudioSessionSetActiveOptions)options
            error:(NSError **)outError
{
    VCamAudioDiag(
        @"AVAudioSession setActive=%d options=0x%lx",
        active,
        (unsigned long)options
    );

    BOOL result = %orig;

    VCamAudioDiag(@"setActiveWithOptions result=%d", result);

    return result;
}

- (BOOL)setPreferredInput:(AVAudioSessionPortDescription *)input
                    error:(NSError **)outError
{
    VCamAudioDiag(
        @"AVAudioSession preferredInput=%@",
        input.portType
    );

    BOOL result = %orig;

    VCamAudioDiag(@"setPreferredInput result=%d", result);

    return result;
}

%end

#pragma mark - AVAudioEngine Diagnostics

%hook AVAudioEngine

- (BOOL)startAndReturnError:(NSError **)outError
{
    VCamAudioDiag(@"AVAudioEngine start requested");

    BOOL result = %orig;

    VCamAudioDiag(
        @"AVAudioEngine start result=%d error=%@",
        result,
        outError ? *outError : nil
    );

    return result;
}

- (void)prepare
{
    VCamAudioDiag(@"AVAudioEngine prepare");

    %orig;
}

- (AVAudioInputNode *)inputNode
{
    AVAudioInputNode *node = %orig;

    VCamAudioDiag(@"AVAudioEngine inputNode=%@", node);

    return node;
}

%end

#pragma mark - AVAudioInputNode Tap Diagnostics

%hook AVAudioInputNode

- (void)installTapOnBus:(AVAudioNodeBus)bus
             bufferSize:(AVAudioFrameCount)bufferSize
                 format:(AVAudioFormat *)format
                  block:(AVAudioNodeTapBlock)tapBlock
{
    VCamAudioDiag(
        @"AVAudioInputNode installTap bus=%u bufferSize=%u format=%@",
        (unsigned int)bus,
        (unsigned int)bufferSize,
        format
    );

    %orig;
}

%end

#pragma mark - AVCapture Audio Diagnostics

%hook AVCaptureAudioDataOutput

- (void)setSampleBufferDelegate:
    (id<AVCaptureAudioDataOutputSampleBufferDelegate>)delegate
                            queue:(dispatch_queue_t)queue
{
    VCamAudioDiag(
        @"AVCaptureAudioDataOutput delegate=%@ queue=%@",
        delegate ? NSStringFromClass([delegate class]) : @"nil",
        queue
    );

    %orig;
}

%end

#pragma mark - AudioUnit Diagnostics

%hookf(OSStatus, AudioUnitInitialize, AudioUnit inUnit)
{
    OSStatus result = %orig(inUnit);

    VCamLogAudioUnit(@"Initialize", inUnit, 0, NO);

    VCamAudioDiag(
        @"AudioUnitInitialize status=%d",
        (int)result
    );

    return result;
}

%hookf(OSStatus, AudioOutputUnitStart, AudioUnit inUnit)
{
    OSStatus result = %orig(inUnit);

    VCamLogAudioUnit(@"OutputUnitStart", inUnit, 0, NO);

    VCamAudioDiag(
        @"AudioOutputUnitStart status=%d",
        (int)result
    );

    return result;
}

%hookf(OSStatus,
       AudioUnitRender,
       AudioUnit inUnit,
       AudioUnitRenderActionFlags *ioActionFlags,
       const AudioTimeStamp *inTimeStamp,
       UInt32 inOutputBusNumber,
       UInt32 inNumberFrames,
       AudioBufferList *ioData)
{
    VCamLogAudioUnit(
        @"Render",
        inUnit,
        inOutputBusNumber,
        YES
    );

    return %orig(
        inUnit,
        ioActionFlags,
        inTimeStamp,
        inOutputBusNumber,
        inNumberFrames,
        ioData
    );
}

#pragma mark - Constructor

%ctor
{
    VCamAudioDiag(
        @"========== VCam Audio Diagnostic Started =========="
    );

    VCamAudioDiag(
        @"Process=%@",
        [[NSProcessInfo processInfo] processName]
    );

    VCamAudioDiag(
        @"iOS=%@",
        [[UIDevice currentDevice] systemVersion]
    );
}
