#include "EqualizerCore.h"

#include <algorithm>
#include <cmath>
#include <fstream>
#include <iostream>
#include <iterator>
#include <numbers>
#include <stdexcept>

namespace {
void require(bool condition, const char* failure)
{
    if (!condition)
        throw std::runtime_error(failure);
}

double measuredGain(const opus::Preset& preset, double rate, double frequency)
{
    opus::Equalizer equalizer;
    equalizer.configure(preset, rate);
    double inputEnergy = 0, outputEnergy = 0;
    const unsigned frames = static_cast<unsigned>(rate);
    for (unsigned i = 0; i < frames; ++i) {
        if (i % 256 == 0)
            equalizer.beginBlock();
        const float signal = static_cast<float>(0.1 * std::sin(i * frequency * 2 * std::numbers::pi / rate));
        const auto processed = equalizer.process({signal, -signal});
        require(std::abs(processed.left + processed.right) < 1e-6, "Stereo states leaked into one another");
        if (i > frames / 2) {
            inputEnergy += signal * signal;
            outputEnergy += processed.left * processed.left;
        }
    }
    return 10 * std::log10(outputEnergy / inputEnergy);
}
}

int main(int argc, char** argv)
{
    try {
        auto flat = opus::flatPreset();
        require(flat.bands.size() == 13, "The default preset needs thirteen bands");
        require(std::abs(measuredGain(flat, 48000, 1000)) < 0.01, "Flat preset must have unity gain");
        flat.preamp = -6;
        require(std::abs(measuredGain(flat, 48000, 1000) + 6) < 0.01, "Preamp attenuation was incorrect");
        // A +6 dB band gets 6 dB of automatic headroom: the boosted frequency stays
        // at unity and everything else drops by 6 dB, keeping the same curve.
        opus::Preset peak{0, {{1000, 6, 1.41}}};
        require(std::abs(measuredGain(peak, 48000, 1000)) < 0.05, "Automatic headroom did not cancel the peak");
        require(std::abs(measuredGain(peak, 44100, 1000)) < 0.05, "Automatic headroom was incorrect at 44.1 kHz");
        require(std::abs(measuredGain(peak, 48000, 100) + 6) < 0.1, "The peaking curve was not preserved");
        opus::Preset cut{0, {{1000, -6, 1.41}}};
        require(std::abs(measuredGain(cut, 48000, 1000) + 6) < 0.01, "Cuts must not change the headroom");

        // Heavy bass boost on a full-scale bass tone: nothing may be chopped.
        opus::Preset bass{0, {{60, 12, 1.41}, {120, 9, 1.41}}};
        {
            opus::Equalizer equalizer;
            equalizer.configure(bass, 48000);
            double peakOut = 0;
            for (unsigned i = 0; i < 48000; ++i) {
                if (i % 256 == 0)
                    equalizer.beginBlock();
                const float signal = static_cast<float>(0.99 * std::sin(i * 70 * 2 * std::numbers::pi / 48000));
                const auto out = equalizer.process({signal, signal});
                if (i > 24000)
                    peakOut = std::max(peakOut, double(std::abs(out.left)));
            }
            require(peakOut < 0.95, "Bass boost still reached full scale");
        }

        // Positive preamp past full scale is rounded by the limiter, never above 1.
        opus::Preset loud{12, {}};
        {
            opus::Equalizer equalizer;
            equalizer.configure(loud, 48000);
            equalizer.beginBlock();
            float previous = 0;
            for (int i = 0; i <= 100; ++i) {
                const float out = equalizer.process({i / 100.0f, 0}).left;
                require(out <= 1.0f && out >= previous, "Limiter must stay within full scale and keep order");
                previous = out;
            }
        }
        peak.bands[0].enabled = false;
        require(std::abs(measuredGain(peak, 48000, 1000)) < 0.01, "Disabled filters must pass the signal");

        // Bass and treble shortcuts are shelves at 100 Hz and 6 kHz, shown in the response curve.
        opus::Preset shelves = opus::flatPreset();
        shelves.bass = 6;
        shelves.treble = -6;
        const auto curve = opus::responseCurve(shelves, 48000, 301);
        require(std::abs(curve.front() - 6) < 0.5, "The bass shelf did not lift 20 Hz");
        require(std::abs(curve[150]) < 0.5, "The shelves changed 632 Hz");
        require(std::abs(curve.back() + 6) < 0.5, "The treble shelf did not cut 20 kHz");
        require(std::abs(measuredGain(shelves, 48000, 30)) < 0.2, "Bass shelf headroom was incorrect");

        // Balance follows the Windows matrix: fully left mixes both sides into the left.
        opus::Preset left = opus::flatPreset();
        left.balance = -0.5;
        {
            opus::Equalizer equalizer;
            equalizer.configure(left, 48000);
            equalizer.beginBlock();
            const auto out = equalizer.process({0.2f, 0.4f});
            require(std::abs(out.left - 0.3f) < 1e-6 && std::abs(out.right) < 1e-6, "Balance to the left was incorrect");
        }

        flat.bass = 4.5;
        flat.trebleFrequency = 8000;
        flat.balance = 0.25;
        const auto roundTrip = opus::readPeacePreset(opus::writePeacePreset(flat));
        require(roundTrip.preamp == flat.preamp && roundTrip.bands.back().frequency == flat.bands.back().frequency &&
            roundTrip.bass == 4.5 && roundTrip.trebleFrequency == 8000 && roundTrip.balance == 0.25,
            "Preset values did not survive a round trip");
        bool refusedEffects = false;
        try {
            opus::readPeacePreset("[General]\nFake Stereo=1\n[Frequencies]\nFrequency1=90");
        } catch (const std::exception&) {
            refusedEffects = true;
        }
        require(refusedEffects, "Import must report unsupported processing");
        for (int i = 1; i < argc; ++i) {
            std::ifstream file(argv[i], std::ios::binary);
            require(file.good(), "Could not open the actual bundled preset");
            const std::string contents((std::istreambuf_iterator<char>(file)), {});
            require(!opus::readPeacePreset(contents).bands.empty(), "A bundled Peace preset was invalid");
        }

        opus::AudioQueue queue;
        queue.reset(48000, 44100, 128, 128);
        require(queue.pull().left == 0, "Unprimed queue must render silence");
        for (int i = 0; i < 320; ++i)
            queue.push({0.25f, -0.5f});
        for (int i = 0; i < 128; ++i) {
            const auto frame = queue.pull();
            require(frame.left == 0.25f && frame.right == -0.5f, "Resampling did not preserve the stereo frame");
        }
        for (int i = 0; i < 400; ++i)
            queue.pull();
        require(queue.pull().left == 0, "Underrun must render silence");

        opus::SpectrumMeter meter;                 // a 1 kHz tone lights the 1 kHz band most
        meter.reset(48000);
        for (unsigned i = 0; i < 48000; ++i) {
            const float signal = static_cast<float>(0.5 * std::sin(i * 1000 * 2 * std::numbers::pi / 48000));
            meter.push({signal, signal});
        }
        const auto levels = meter.levels();
        require(std::max_element(levels.begin(), levels.end()) - levels.begin() == 5, "The spectrum meter missed the 1 kHz band");
        require(levels[5] > 0.9f && levels[0] < 0.35f, "The spectrum meter levels were out of range");
        std::cout << "Equalizer, Peace presets, stereo queue and spectrum meter passed.\n";
    } catch (const std::exception& failure) {
        std::cerr << failure.what() << '\n';
        return 1;
    }
}
