
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreMedia/CoreMedia.h>
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#import <stdarg.h>
#include <stdint.h>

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

    VCamAudioDiag(
        @"AudioUnit %@ unit=%p bus=%u type=0x%08X subtype=0x%08X manufacturer=0x%08X",
        event,
        unit,
        (unsigned int)bus,
        (unsigned int)desc.componentType,
        (unsigned int)desc.componentSubType,
        (unsigned int)desc.componentManufacturer
    );
}

#pragma mark - AudioUnit Stream Format

static NSMutableSet *VCamAudioSeenFormats;

static void VCamLogStreamFormat(AudioUnit unit,
                                AudioUnitScope scope,
                                AudioUnitElement element,
                                NSString *label)
{
    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{
        VCamAudioSeenFormats = [NSMutableSet set];
    });

    NSString *key = [NSString stringWithFormat:
                     @"%p-%u-%u",
                     unit,
                     (unsigned int)scope,
                     (unsigned int)element];

    @synchronized(VCamAudioSeenFormats) {
        if ([VCamAudioSeenFormats containsObject:key]) {
            return;
        }

        [VCamAudioSeenFormats addObject:key];
    }

    AudioStreamBasicDescription format = {0};
    UInt32 size = sizeof(format);

    OSStatus status = AudioUnitGetProperty(
        unit,
        kAudioUnitProperty_StreamFormat,
        scope,
        element,
        &format,
        &size
    );

    if (status != noErr) {
        VCamAudioDiag(
            @"StreamFormat %@ scope=%u element=%u status=%d",
            label,
            (unsigned int)scope,
            (unsigned int)element,
            (int)status
        );
        return;
    }

    VCamAudioDiag(
        @"StreamFormat %@ scope=%u element=%u rate=%.1f formatID=0x%08X flags=0x%08X channels=%u bits=%u bytesPerFrame=%u bytesPerPacket=%u",
        label,
        (unsigned int)scope,
        (unsigned int)element,
        format.mSampleRate,
        (unsigned int)format.mFormatID,
        (unsigned int)format.mFormatFlags,
        (unsigned int)format.mChannelsPerFrame,
        (unsigned int)format.mBitsPerChannel,
        (unsigned int)format.mBytesPerFrame,
        (unsigned int)format.mBytesPerPacket
    );
}

#pragma mark - AudioUnit Render Counters

static NSMutableDictionary *VCamAudioRenderCounters;

static uint64_t VCamNextRenderCount(AudioUnit unit, UInt32 bus)
{
    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{
        VCamAudioRenderCounters = [NSMutableDictionary dictionary];
    });

    NSString *key = [NSString stringWithFormat:@"%p-%u", unit, bus];

    @synchronized(VCamAudioRenderCounters) {
        NSNumber *oldValue = VCamAudioRenderCounters[key];

        uint64_t count = oldValue
            ? oldValue.unsignedLongLongValue + 1
            : 1;

        VCamAudioRenderCounters[key] = @(count);

        return count;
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
        @"AVAudioInputNode installTap bus=%u bufferSize=%u format=%@ block=%@",
        (unsigned int)bus,
        (unsigned int)bufferSize,
        format,
        tapBlock ? @"YES" : @"NO"
    );

    if (!tapBlock) {
        %orig;
        return;
    }

    __block uint64_t tapCount = 0;

    AVAudioNodeTapBlock wrappedBlock =
    ^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {

        tapCount++;

        if (tapCount <= 3 || tapCount % 500 == 0) {
            VCamAudioDiag(
                @"AVAudioInputNode TAP callback count=%llu frames=%u channels=%u sampleRate=%.1f format=%@",
                (unsigned long long)tapCount,
                buffer ? (unsigned int)buffer.frameLength : 0,
                buffer ? (unsigned int)buffer.format.channelCount : 0,
                buffer ? buffer.format.sampleRate : 0,
                buffer ? buffer.format : nil
            );
        }

        tapBlock(buffer, when);
    };

    %orig(bus, bufferSize, format, wrappedBlock);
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

#pragma mark - AudioUnit Property Diagnostics

%hookf(OSStatus,
       AudioUnitSetProperty,
       AudioUnit inUnit,
       AudioUnitPropertyID inID,
       AudioUnitScope inScope,
       AudioUnitElement inElement,
       const void *inData,
       UInt32 inDataSize)
{
    if (inID == kAudioOutputUnitProperty_EnableIO &&
        inData &&
        inDataSize >= sizeof(UInt32)) {

        UInt32 enabled = *((const UInt32 *)inData);

        VCamLogAudioUnit(
            @"SetProperty EnableIO",
            inUnit,
            inElement,
            YES
        );

        VCamAudioDiag(
            @"AudioUnit EnableIO scope=%u element=%u enabled=%u",
            (unsigned int)inScope,
            (unsigned int)inElement,
            (unsigned int)enabled
        );
    }

    if (inID == kAudioUnitProperty_StreamFormat &&
        inData &&
        inDataSize >= sizeof(AudioStreamBasicDescription)) {

        const AudioStreamBasicDescription *format =
            (const AudioStreamBasicDescription *)inData;

        VCamAudioDiag(
            @"AudioUnit SetStreamFormat scope=%u element=%u rate=%.1f formatID=0x%08X channels=%u bits=%u",
            (unsigned int)inScope,
            (unsigned int)inElement,
            format->mSampleRate,
            (unsigned int)format->mFormatID,
            (unsigned int)format->mChannelsPerFrame,
            (unsigned int)format->mBitsPerChannel
        );
    }

    return %orig(
        inUnit,
        inID,
        inScope,
        inElement,
        inData,
        inDataSize
    );
}

#pragma mark - AudioUnit Initialization

%hookf(OSStatus, AudioUnitInitialize, AudioUnit inUnit)
{
    OSStatus result = %orig(inUnit);

    VCamLogAudioUnit(@"Initialize", inUnit, 0, NO);

    VCamAudioDiag(
        @"AudioUnitInitialize status=%d",
        (int)result
    );

    VCamLogStreamFormat(
        inUnit,
        kAudioUnitScope_Output,
        1,
        @"OutputBus1"
    );

    VCamLogStreamFormat(
        inUnit,
        kAudioUnitScope_Input,
        0,
        @"InputBus0"
    );

    return result;
}

#pragma mark - AudioUnit Start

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

#pragma mark - AudioUnit Render Diagnostics

%hookf(OSStatus,
       AudioUnitRender,
       AudioUnit inUnit,
       AudioUnitRenderActionFlags *ioActionFlags,
       const AudioTimeStamp *inTimeStamp,
       UInt32 inOutputBusNumber,
       UInt32 inNumberFrames,
       AudioBufferList *ioData)
{
    OSStatus result = %orig(
        inUnit,
        ioActionFlags,
        inTimeStamp,
        inOutputBusNumber,
        inNumberFrames,
        ioData
    );

    if (inOutputBusNumber == 1) {
        VCamLogAudioUnit(
            @"Render",
            inUnit,
            inOutputBusNumber,
            YES
        );

        uint64_t count =
            VCamNextRenderCount(inUnit, inOutputBusNumber);

        if (count <= 3 || count % 500 == 0) {
            VCamAudioDiag(
                @"AudioUnitRender bus=%u frames=%u status=%d actionFlags=0x%08X buffers=%u",
                (unsigned int)inOutputBusNumber,
                (unsigned int)inNumberFrames,
                (int)result,
                ioActionFlags ? (unsigned int)*ioActionFlags : 0,
                ioData ? (unsigned int)ioData->mNumberBuffers : 0
            );

            if (ioData) {
                for (UInt32 i = 0; i < ioData->mNumberBuffers; i++) {
                    AudioBuffer buffer = ioData->mBuffers[i];

                    VCamAudioDiag(
                        @"AudioUnitRender buffer[%u] channels=%u bytes=%u data=%@",
                        (unsigned int)i,
                        (unsigned int)buffer.mNumberChannels,
                        (unsigned int)buffer.mDataByteSize,
                        buffer.mData ? @"YES" : @"NO"
                    );
                }
            }
        }
    }

    return result;
}

#pragma mark - Constructor

%ctor
{
    VCamAudioDiag(
        @"========== VCam Audio Diagnostic V2 Started =========="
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
