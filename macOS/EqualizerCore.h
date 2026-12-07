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

// Bass and treble are the shelf shortcuts of the Windows effects panel ("Bass Gain",
// "Treble Gain" in a .peace file); balance is "Stereo Balance", -0.5 (left) to 0.5 (right).
struct Preset {
    double preamp = 0;
    std::vector<Band> bands;
    double bass = 0;
    double bassFrequency = 100;
    double treble = 0;
    double trebleFrequency = 6000;
    double balance = 0;
};

Preset flatPreset();
Preset readPeacePreset(std::string_view text);
std::string writePeacePreset(const Preset& preset);

// Combined gain in dB of the bands and the shelves at `points` frequencies spaced
// logarithmically from 20 Hz to 20 kHz (the preamp and the balance are left out).
std::vector<double> responseCurve(const Preset& preset, double sampleRate, int points);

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
    static constexpr std::size_t slots = maxBands + 2;   // the bands, then the bass and treble shelves
    struct BandState {
        std::array<double, 5> coefficients{1, 0, 0, 0, 0};
        std::array<BiQuad, 2> filters;
        bool active = false;
    };

    std::array<std::array<std::atomic<double>, 5>, slots> pending{};
    std::atomic<double> pendingPreamp{1};
    std::atomic<double> pendingBalance{0};
    std::atomic<unsigned> revision{0};
    unsigned appliedRevision = 0;
    std::array<BandState, slots> bands;
    double preamp = 1;
    double balance = 0;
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
