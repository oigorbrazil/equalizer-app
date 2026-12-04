#pragma once

#include "../filters/BiQuad.h"
#include <array>
#include <atomic>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace opus {
inline constexpr std::size_t maxBands = 31;

struct Band {
    double frequency;
    double gain = 0;
    double quality = 1.41;
    int filter = 0;
    bool enabled = true;
};

struct Preset {
    double preamp = 0;
    std::vector<Band> bands;
};

Preset flatPreset();
Preset readPeacePreset(std::string_view text);
std::string writePeacePreset(const Preset& preset);

struct Frame {
    float left = 0;
    float right = 0;
};

class Equalizer {
public:
    void configure(const Preset& preset, double sampleRate);
    void beginBlock();
    Frame process(Frame sample);
    void reset();

private:
    struct BandState {
        std::array<double, 5> coefficients{1, 0, 0, 0, 0};
        std::array<BiQuad, 2> filters;
        bool active = false;
    };

    std::array<std::array<std::atomic<double>, 5>, maxBands> pending{};
    std::atomic<double> pendingPreamp{1};
    std::atomic<unsigned> revision{0};
    unsigned appliedRevision = 0;
    std::array<BandState, maxBands> bands;
    double preamp = 1;
};

class AudioQueue {
public:
    void reset(double inputRate, double outputRate, unsigned inputBlockSize, unsigned outputBlockSize);
    void push(Frame frame);
    Frame pull();

private:
    static constexpr unsigned capacity = 32768;
    std::array<Frame, capacity> data{};
    std::atomic<uint64_t> writeIndex{0};
    std::atomic<uint64_t> readIndex{0};
    double position = 0;
    double ratio = 1;
    unsigned target = 512;
    bool primed = false;
};
}
