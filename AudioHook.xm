
#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <AVFoundation/AVFoundation.h>
#import <string.h>

#pragma mark - VCam Microphone Input Mute

/*
 * 仅屏蔽标准 iOS 麦克风输入：
 *
 * RemoteIO
 * VoiceProcessingIO
 *
 * 输入总线：Bus 1
 * 输出总线：Bus 0
 *
 * 不修改 AVAudioSession。
 * 不关闭麦克风权限。
 * 不处理音频输出。
 */

static BOOL VCamIsMicrophoneInputUnit(AudioUnit unit)
{
    if (!unit) {
        return NO;
    }

    AudioComponent component =
        AudioComponentInstanceGetComponent(unit);

    if (!component) {
        return NO;
    }

    AudioComponentDescription desc = {0};

    OSStatus status =
        AudioComponentGetDescription(component, &desc);

    if (status != noErr) {
        return NO;
    }

    // 只处理输出类型 AudioUnit 中的输入采集单元
    if (desc.componentType != kAudioUnitType_Output) {
        return NO;
    }

    // 标准 RemoteIO 麦克风采集
    if (desc.componentSubType == kAudioUnitSubType_RemoteIO) {
        return YES;
    }

    // 语音处理型麦克风采集
    if (desc.componentSubType == kAudioUnitSubType_VoiceProcessingIO) {
        return YES;
    }

    return NO;
}

#pragma mark - Clear Microphone PCM

static void VCamClearInputAudio(AudioBufferList *ioData)
{
    if (!ioData) {
        return;
    }

    UInt32 count = ioData->mNumberBuffers;

    for (UInt32 i = 0; i < count; i++) {
        AudioBuffer *buffer = &ioData->mBuffers[i];

        if (buffer->mData && buffer->mDataByteSize > 0) {
            memset(
                buffer->mData,
                0,
                buffer->mDataByteSize
            );
        }
    }
}

#pragma mark - AudioUnitRender Hook

%hookf(OSStatus,
       AudioUnitRender,
       AudioUnit inUnit,
       AudioUnitRenderActionFlags *ioActionFlags,
       const AudioTimeStamp *inTimeStamp,
       UInt32 inOutputBusNumber,
       UInt32 inNumberFrames,
       AudioBufferList *ioData)
{
    // 先让系统正常读取音频
    OSStatus result = %orig(
        inUnit,
        ioActionFlags,
        inTimeStamp,
        inOutputBusNumber,
        inNumberFrames,
        ioData
    );

    // 只处理成功读取的麦克风输入数据
    if (result == noErr &&
        inOutputBusNumber == 1 &&
        VCamIsMicrophoneInputUnit(inUnit)) {

        // 清空输入 PCM，阻止麦克风声音继续传递
        VCamClearInputAudio(ioData);
    }

    // 保持原始 AudioUnitRender 返回状态
    return result;
}

#pragma mark - Constructor

%ctor
{
    NSLog(@"[VCam] Microphone input mute hook loaded");

    NSLog(
        @"[VCam] Target: RemoteIO / VoiceProcessingIO input bus 1"
    );

    NSLog(
        @"[VCam] Output audio bus 0 is not modified"
    );
}
