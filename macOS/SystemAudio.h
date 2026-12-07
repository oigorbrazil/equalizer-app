#pragma once

#include "EqualizerCore.h"
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>

namespace opus {
class SystemAudio {
public:
    ~SystemAudio();
    void start(const Preset& preset);
    void stop();
    void configure(const Preset& preset);
    bool routeChanged() const;
    bool receivedAudio() const { return captureCount.load(std::memory_order_relaxed) != 0; }
    bool formatChanged() const { return invalidBuffer.load(std::memory_order_relaxed); }
    bool running() const { return captureStarted; }
    std::string outputName() const;
    std::array<float, SpectrumMeter::bandCount> spectrum() const { return captureStarted ? meter.levels() : std::array<float, SpectrumMeter::bandCount>{}; }

    SystemAudio() = default;
    SystemAudio(const SystemAudio&) = delete;
    SystemAudio& operator=(const SystemAudio&) = delete;

private:
    static OSStatus capture(AudioObjectID, const AudioTimeStamp*, const AudioBufferList*,
        const AudioTimeStamp*, AudioBufferList*, const AudioTimeStamp*, void*);
    static OSStatus render(void*, AudioUnitRenderActionFlags*, const AudioTimeStamp*,
        UInt32, UInt32, AudioBufferList*);

    AudioObjectID outputDevice = kAudioObjectUnknown;
    AudioObjectID tap = kAudioObjectUnknown;
    AudioObjectID captureDevice = kAudioObjectUnknown;
    AudioDeviceIOProcID captureCallback = nullptr;
    AudioUnit playback = nullptr;
    double inputRate = 0;
    double outputRate = 0;
    bool outputStarted = false;
    bool captureStarted = false;
    AudioQueue queue;
    Equalizer equalizer;
    SpectrumMeter meter;     // what is played, after the equalizer
    std::atomic<unsigned> captureCount{0};
    std::atomic<bool> invalidBuffer{false};
};
}
