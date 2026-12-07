#import <Foundation/Foundation.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>

#include "SystemAudio.h"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <stdexcept>
#include <unistd.h>

namespace opus {
namespace {
constexpr auto systemDevice = AudioObjectID(kAudioObjectSystemObject);

AudioObjectPropertyAddress property(AudioObjectPropertySelector selector)
{
    return {selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
}

void check(OSStatus status, const char* operation)
{
    if (status)
        throw std::runtime_error(std::string(operation) + " (Core Audio " + std::to_string(status) + ").");
}

template <typename T>
OSStatus readProperty(AudioObjectID object, AudioObjectPropertySelector selector, T& value)
{
    auto address = property(selector);
    UInt32 size = sizeof(value);
    return AudioObjectGetPropertyData(object, &address, 0, nullptr, &size, &value);
}

AudioObjectID defaultOutput()
{
    AudioObjectID output = kAudioObjectUnknown;
    readProperty(systemDevice, kAudioHardwarePropertyDefaultOutputDevice, output);
    return output;
}

AudioObjectID currentProcessObject()
{
    const pid_t pid = getpid();
    auto address = property(kAudioHardwarePropertyTranslatePIDToProcessObject);
    AudioObjectID process = kAudioObjectUnknown;
    UInt32 size = sizeof(process);
    check(AudioObjectGetPropertyData(systemDevice, &address, sizeof(pid), &pid, &size, &process),
        "Não foi possível identificar o áudio do Opus");
    if (process == kAudioObjectUnknown)
        throw std::runtime_error("O Core Audio não identificou o processo do Opus.");
    return process;
}
}

SystemAudio::~SystemAudio()
{
    stop();
}

void SystemAudio::start(const Preset& preset)
{
    stop();
    try {
        outputDevice = defaultOutput();
        if (outputDevice == kAudioObjectUnknown)
            throw std::runtime_error("Escolha uma saída de áudio nas configurações do Mac.");
        check(readProperty(outputDevice, kAudioDevicePropertyNominalSampleRate, outputRate),
            "Não foi possível ler a taxa da saída de áudio");
        if (!std::isfinite(outputRate) || outputRate < 8000 || outputRate > 384000)
            throw std::runtime_error("A saída usa uma taxa de amostragem fora da faixa aceita.");

        const AudioComponentDescription outputComponent{
            kAudioUnitType_Output, kAudioUnitSubType_HALOutput, kAudioUnitManufacturer_Apple, 0, 0
        };
        const auto component = AudioComponentFindNext(nullptr, &outputComponent);
        if (!component)
            throw std::runtime_error("A unidade de reprodução do Core Audio não está disponível.");
        check(AudioComponentInstanceNew(component, &playback), "Não foi possível criar a reprodução");
        const UInt32 disable = 0, enable = 1;
        check(AudioUnitSetProperty(playback, kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Input, 1, &disable, sizeof(disable)), "Não foi possível desativar a entrada de microfone");
        check(AudioUnitSetProperty(playback, kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Output, 0, &enable, sizeof(enable)), "Não foi possível preparar a saída de áudio");
        check(AudioUnitSetProperty(playback, kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global, 0, &outputDevice, sizeof(outputDevice)), "Não foi possível selecionar a saída de áudio");

        const AudioStreamBasicDescription format{
            outputRate, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked,
            2 * sizeof(float), 1, 2 * sizeof(float), 2, 8 * sizeof(float), 0
        };
        check(AudioUnitSetProperty(playback, kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input, 0, &format, sizeof(format)), "A saída precisa aceitar áudio estéreo");
        const AURenderCallbackStruct renderer{render, this};
        check(AudioUnitSetProperty(playback, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
            &renderer, sizeof(renderer)), "Não foi possível configurar a reprodução");
        check(AudioUnitInitialize(playback), "Não foi possível inicializar a saída");

        auto* tapDescription = [[CATapDescription alloc]
            initStereoGlobalTapButExcludeProcesses:@[@(currentProcessObject())]];
        tapDescription.name = @"System Sound";
        tapDescription.privateTap = YES;
        tapDescription.UUID = [NSUUID UUID];
        tapDescription.muteBehavior = CATapMutedWhenTapped;
        check(AudioHardwareCreateProcessTap(tapDescription, &tap),
            "Não foi possível capturar o áudio do sistema");

        NSDictionary* aggregate = @{
            @(kAudioAggregateDeviceNameKey): @"System Sound – Áudio do sistema",
            @(kAudioAggregateDeviceUIDKey): [NSUUID UUID].UUIDString,
            @(kAudioAggregateDeviceIsPrivateKey): @YES,
            @(kAudioAggregateDeviceTapAutoStartKey): @YES,
            @(kAudioAggregateDeviceTapListKey): @[@{
                @(kAudioSubTapUIDKey): tapDescription.UUID.UUIDString,
                @(kAudioSubTapDriftCompensationKey): @YES
            }]
        };
        check(AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)aggregate, &captureDevice),
            "Não foi possível preparar a captura do áudio");
        AudioStreamBasicDescription captured{};
        check(readProperty(tap, kAudioTapPropertyFormat, captured), "Não foi possível ler o formato do áudio do sistema");
        inputRate = captured.mSampleRate;
        if (captured.mFormatID != kAudioFormatLinearPCM || !(captured.mFormatFlags & kAudioFormatFlagIsFloat) ||
            captured.mBitsPerChannel != 32 || captured.mChannelsPerFrame != 2 ||
            !std::isfinite(inputRate) || inputRate < 8000 || inputRate > 384000)
            throw std::runtime_error("O formato estéreo do áudio do sistema não pôde ser usado.");

        UInt32 inputBlock = 512, outputBlock = 512;
        readProperty(captureDevice, kAudioDevicePropertyBufferFrameSize, inputBlock);
        readProperty(outputDevice, kAudioDevicePropertyBufferFrameSize, outputBlock);
        queue.reset(inputRate, outputRate, inputBlock, outputBlock);
        meter.reset(outputRate);
        equalizer.reset();
        configure(preset);
        captureCount.store(0, std::memory_order_relaxed);
        invalidBuffer.store(false, std::memory_order_relaxed);
        check(AudioDeviceCreateIOProcID(captureDevice, capture, this, &captureCallback),
            "Não foi possível preparar o fluxo de captura");
        check(AudioOutputUnitStart(playback), "Não foi possível iniciar a reprodução");
        outputStarted = true;
        check(AudioDeviceStart(captureDevice, captureCallback),
            "Permita a captura do áudio do sistema nas configurações de privacidade");
        captureStarted = true;
    } catch (...) {
        stop();
        throw;
    }
}

void SystemAudio::stop()
{
    if (captureStarted)
        AudioDeviceStop(captureDevice, captureCallback);
    captureStarted = false;
    if (captureCallback)
        AudioDeviceDestroyIOProcID(captureDevice, captureCallback);
    captureCallback = nullptr;
    if (captureDevice != kAudioObjectUnknown)
        AudioHardwareDestroyAggregateDevice(captureDevice);
    captureDevice = kAudioObjectUnknown;
    if (tap != kAudioObjectUnknown)
        AudioHardwareDestroyProcessTap(tap);
    tap = kAudioObjectUnknown;

    if (playback) {
        if (outputStarted)
            AudioOutputUnitStop(playback);
        AudioUnitUninitialize(playback);
        AudioComponentInstanceDispose(playback);
    }
    outputStarted = false;
    playback = nullptr;
    outputDevice = kAudioObjectUnknown;
}

void SystemAudio::configure(const Preset& preset)
{
    equalizer.configure(preset, inputRate);
}

bool SystemAudio::routeChanged() const
{
    if (defaultOutput() != outputDevice)
        return true;
    double currentRate = 0;
    AudioStreamBasicDescription captureFormat{};
    return readProperty(outputDevice, kAudioDevicePropertyNominalSampleRate, currentRate) != noErr ||
        currentRate != outputRate ||
        readProperty(tap, kAudioTapPropertyFormat, captureFormat) != noErr ||
        captureFormat.mSampleRate != inputRate;
}

std::string SystemAudio::outputName() const
{
    CFStringRef name = nullptr;
    if (readProperty(outputDevice, kAudioObjectPropertyName, name) != noErr || !name)
        return {};
    NSString* value = CFBridgingRelease(name);
    return value.UTF8String ?: "";
}

OSStatus SystemAudio::capture(AudioObjectID, const AudioTimeStamp*, const AudioBufferList* input,
    const AudioTimeStamp*, AudioBufferList*, const AudioTimeStamp*, void* context)
{
    auto& self = *static_cast<SystemAudio*>(context);
    if (!input || !input->mNumberBuffers)
        return noErr;
    const auto& first = input->mBuffers[0];
    const auto* samples = static_cast<const float*>(first.mData);
    if (!samples)
        return noErr;

    self.equalizer.beginBlock();
    if (first.mNumberChannels == 2) {
        const auto frames = first.mDataByteSize / (2 * sizeof(float));
        for (std::size_t i = 0; i < frames; ++i)
            self.queue.push(self.equalizer.process({samples[2 * i], samples[2 * i + 1]}));
    } else if (first.mNumberChannels == 1 && input->mNumberBuffers == 2 &&
        input->mBuffers[1].mNumberChannels == 1 && input->mBuffers[1].mData) {
        const auto& second = input->mBuffers[1];
        const auto* right = static_cast<const float*>(second.mData);
        const auto frames = std::min(first.mDataByteSize, second.mDataByteSize) / sizeof(float);
        for (std::size_t i = 0; i < frames; ++i)
            self.queue.push(self.equalizer.process({samples[i], right[i]}));
    } else {
        self.invalidBuffer.store(true, std::memory_order_relaxed);
        return noErr;
    }
    self.captureCount.fetch_add(1, std::memory_order_relaxed);
    return noErr;
}

OSStatus SystemAudio::render(void* context, AudioUnitRenderActionFlags*, const AudioTimeStamp*,
    UInt32, UInt32 frames, AudioBufferList* output)
{
    auto& self = *static_cast<SystemAudio*>(context);
    if (!output || !output->mNumberBuffers)
        return noErr;
    const auto& buffer = output->mBuffers[0];
    if (output->mNumberBuffers != 1 || buffer.mNumberChannels != 2 || !buffer.mData ||
        buffer.mDataByteSize < frames * 2 * sizeof(float)) {
        for (UInt32 i = 0; i < output->mNumberBuffers; ++i)
            if (output->mBuffers[i].mData)
                std::memset(output->mBuffers[i].mData, 0, output->mBuffers[i].mDataByteSize);
        self.invalidBuffer.store(true, std::memory_order_relaxed);
        return noErr;
    }
    auto* samples = static_cast<float*>(buffer.mData);
    for (UInt32 i = 0; i < frames; ++i) {
        const auto frame = self.queue.pull();
        samples[2 * i] = frame.left;
        samples[2 * i + 1] = frame.right;
        self.meter.push(frame);
    }
    return noErr;
}
}
