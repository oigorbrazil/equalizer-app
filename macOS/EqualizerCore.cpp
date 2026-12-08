#include "EqualizerCore.h"

#include <algorithm>
#include <charconv>
#include <cmath>
#include <complex>
#include <iomanip>
#include <numbers>
#include <locale>
#include <sstream>
#include <stdexcept>
#include <unordered_map>

namespace opus {
namespace {
constexpr std::array<double, 5> identity{1, 0, 0, 0, 0};
// The filter types of a .peace preset, in the order of its "Filter" values:
// PK, LPQ, HPQ, BP, LS, HS, NO, AP, LSC (slope in dB), HSC (slope in dB).
constexpr std::array<Shape, 10> filterShapes{
    Shape::Peak, Shape::LowPass, Shape::HighPass, Shape::BandPass,
    Shape::LowShelf, Shape::HighShelf, Shape::Notch, Shape::AllPass,
    Shape::LowShelf, Shape::HighShelf
};

std::string_view trimmed(std::string_view text)
{
    constexpr auto whitespace = " \t\r\n";
    const auto start = text.find_first_not_of(whitespace);
    if (start == std::string_view::npos)
        return {};
    return text.substr(start, text.find_last_not_of(whitespace) - start + 1);
}

std::string lowercase(std::string_view text)
{
    std::string result(text);
    for (auto& ch : result)
        if (ch >= 'A' && ch <= 'Z')
            ch = static_cast<char>(ch - 'A' + 'a');
    return result;
}

double number(std::string_view value)
{
    std::istringstream input{std::string(value)};
    input.imbue(std::locale::classic());
    double parsed = 0;
    if (!(input >> parsed) || !input.eof() || !std::isfinite(parsed))
        throw std::runtime_error("O preset contém um valor numérico inválido.");
    return parsed;
}

bool indexed(std::string_view name, std::string_view prefix)
{
    if (!name.starts_with(prefix) || name.size() == prefix.size())
        return false;
    const auto suffix = name.substr(prefix.size());
    return suffix.find_first_not_of("0123456789") == std::string_view::npos;
}

std::array<double, 5> coefficients(const Band& band, double rate)
{
    if (!band.enabled || band.frequency >= rate * 0.5 || band.filter < 0 ||
        band.filter >= static_cast<int>(filterShapes.size()))
        return identity;
    FilterSpec spec;
    spec.shape = filterShapes[band.filter];
    spec.frequency = band.frequency;
    spec.gain = hasGain(spec.shape) ? band.gain : 0;
    if (hasGain(spec.shape) && band.gain == 0)
        return identity;
    // Same values the Windows engine reads from the text the interface writes.
    if (spec.shape == Shape::LowShelf || spec.shape == Shape::HighShelf) {
        const bool slope = band.filter >= 8 && band.quality != 0;
        spec.widthKind = Width::Slope;
        spec.width = slope ? band.quality / 12 : 0.9;
    } else if (band.quality != 0) {
        spec.width = band.quality;
    } else if (spec.shape == Shape::Peak || spec.shape == Shape::AllPass) {
        return identity;
    } else {
        spec.width = spec.shape == Shape::Notch ? 30 : 0.7071067811865476;
    }
    const Coefficients c = design(spec, rate);
    return {c.b0, c.b1, c.b2, c.a1, c.a2};
}

// Every filter of a preset: the bands, then the bass and treble shelves.
std::vector<std::array<double, 5>> presetFilters(const Preset& preset, double rate)
{
    std::vector<std::array<double, 5>> result;
    for (const auto& band : preset.bands)
        result.push_back(coefficients(band, rate));
    result.push_back(coefficients({preset.bassFrequency, preset.bass, 0.707, 4}, rate));
    result.push_back(coefficients({preset.trebleFrequency, preset.treble, 0.707, 5}, rate));
    return result;
}

// Linear gain of a set of filters at one frequency; c = {b0, b1, b2, a1, a2}.
double gainAt(const std::vector<std::array<double, 5>>& filters, double frequency, double rate)
{
    const auto z = std::polar(1.0, -2 * std::numbers::pi * frequency / rate);
    double gain = 1;
    for (const auto& c : filters)
        if (c != identity)
            gain *= std::abs((c[0] + c[1] * z + c[2] * z * z) / (1.0 + c[3] * z + c[4] * z * z));
    return gain;
}

// Highest gain (linear) of all filters combined, sampled across the audible range.
// Boosts in neighbouring bands add up, so this is measured rather than taken
// from the largest slider.
double peakGain(const std::vector<std::array<double, 5>>& filters, double rate)
{
    constexpr int points = 480;
    const double low = 10, high = std::min(20000.0, rate * 0.49);
    double peak = 0;
    for (int p = 0; p < points; ++p)
        peak = std::max(peak, gainAt(filters, low * std::pow(high / low, p / double(points - 1)), rate));
    return peak;
}

// Passes everything below the knee untouched and bends the rest smoothly toward
// full scale, so peaks that still exceed it are rounded instead of chopped.
double softLimit(double sample)
{
    constexpr double knee = 0.891; // -1 dBFS
    const double level = std::abs(sample);
    if (level <= knee)
        return sample;
    return std::copysign(knee + (1 - knee) * std::tanh((level - knee) / (1 - knee)), sample);
}
}

Preset flatPreset()
{
    Preset result;
    for (double frequency : {10, 21, 42, 83, 166, 333, 577, 1000, 2000, 4000, 8000, 16000, 20000})
        result.bands.push_back({frequency});
    return result;
}

Preset readPeacePreset(std::string_view text)
{
    if (text.starts_with("\xef\xbb\xbf"))
        text.remove_prefix(3);
    const auto unsupported = [] {
        throw std::runtime_error("Este preset usa roteamento, efeitos ou filtros avançados do Peace. Importe um preset paramétrico estéreo.");
    };
    std::unordered_map<std::string, std::string> values;
    std::istringstream lines{std::string(text)};
    std::string line, section;
    while (std::getline(lines, line)) {
        const auto content = trimmed(line);
        if (content.empty() || content.front() == ';' || content.front() == '#')
            continue;
        if (content.starts_with('[') && content.ends_with(']')) {
            section = lowercase(trimmed(content.substr(1, content.size() - 2)));
            continue;
        }
        const auto separator = content.find('=');
        if (separator == std::string_view::npos)
            continue;
        const auto key = lowercase(trimmed(content.substr(0, separator)));
        const auto value = trimmed(content.substr(separator + 1));
        const bool channelFilter = indexed(section, "gains") || indexed(section, "filters") || indexed(section, "disabled");
        constexpr std::array<std::string_view, 20> effects{
            "graphiceq", "delay", "spatial balance", "reverse", "upmix",
            "downmix 5.1", "downmix 7.1", "stereo widening", "echo count", "fake stereo",
            "channels delay", "stereo shift", "spatial shift", "crossfeed simulation",
            "swap speakers", "stereo expanding", "mixing stage", "muting type", "bass target", "off"
        };
        const bool generalEffect = section == "general" &&
            (std::find(effects.begin(), effects.end(), key) != effects.end() || indexed(key, "preamp") ||
                indexed(key, "delay") || indexed(key, "graphiceq") || indexed(key, "off"));
        if ((channelFilter || generalEffect || section == "effects") && !value.empty() && number(value) != 0)
            unsupported();
        const bool routing = section == "general" && (key == "device" || key == "device guid" || key == "routing" || key == "muting");
        if ((routing || section.starts_with("commands") || (section == "speakers" && key == "speakertargets0")) &&
            !value.empty() && lowercase(value) != "all")
            unsupported();
        if (section == "surround" && key == "surround on" && number(value) != 0)
            unsupported();
        values.try_emplace(section + "/" + key, value);
    }

    const auto get = [&](const std::string& key, double fallback) {
        const auto it = values.find(key);
        return it == values.end() || it->second.empty() ? fallback : number(it->second);
    };
    Preset result;
    result.preamp = get("general/preamp", 0);
    if (std::abs(result.preamp) > 30)
        throw std::runtime_error("O pré-amplificador precisa estar entre -30 e +30 dB.");
    result.bass = get("general/bass gain", 0);
    result.bassFrequency = get("general/bass frequency", 100);
    result.treble = get("general/treble gain", 0);
    result.trebleFrequency = get("general/treble frequency", 6000);
    result.balance = get("general/stereo balance", 0);
    if (std::abs(result.bass) > 30 || std::abs(result.treble) > 30 || std::abs(result.balance) > 0.5 ||
        result.bassFrequency < 10 || result.bassFrequency > 20000 ||
        result.trebleFrequency < 10 || result.trebleFrequency > 20000)
        throw std::runtime_error("Graves, agudos ou balanço estão fora da faixa aceita.");
    for (const auto& [key, value] : values) {
        const std::string_view prefix = "frequencies/frequency";
        if (!indexed(key, prefix))
            continue;
        unsigned index = 0;
        const auto count = std::from_chars(key.data() + prefix.size(), key.data() + key.size(), index);
        if (count.ec != std::errc{} || (index > maxBands && number(value) != 0))
            throw std::runtime_error("Este preset excede o limite de 31 bandas.");
    }
    for (std::size_t index = 1; index <= maxBands; ++index) {
        const auto suffix = std::to_string(index);
        Band band{
            get("frequencies/frequency" + suffix, 0),
            get("gains/gain" + suffix, 0),
            get("qualities/quality" + suffix, 1.41)
        };
        if (band.frequency == 0)
            continue;
        const auto type = get("filters/filter" + suffix, 0);
        if (type < 0 || type >= filterShapes.size() || std::floor(type) != type)
            unsupported();
        band.filter = static_cast<int>(type);
        band.enabled = get("disabled/disabled" + suffix, 0) == 0;
        if (band.frequency < 1 || band.frequency > 22050 || std::abs(band.gain) > 30 ||
            band.quality <= 0 || band.quality > 100000)
            throw std::runtime_error("Há uma banda fora da faixa de frequência, ganho ou Q aceita.");
        result.bands.push_back(band);
    }
    if (result.bands.empty())
        throw std::runtime_error("Nenhuma banda foi encontrada neste preset do Peace.");
    return result;
}

std::string writePeacePreset(const Preset& preset)
{
    std::ostringstream stream;
    stream.imbue(std::locale::classic());
    stream << std::setprecision(12) << "[General]\nPreAmp=" << preset.preamp << '\n'
           << "Bass Gain=" << preset.bass << "\nBass Frequency=" << preset.bassFrequency << '\n'
           << "Treble Gain=" << preset.treble << "\nTreble Frequency=" << preset.trebleFrequency << '\n'
           << "Stereo Balance=" << preset.balance << '\n';
    const auto writeSection = [&](const char* section, const char* key, auto member) {
        stream << '[' << section << "]\n";
        for (std::size_t i = 0; i < preset.bands.size(); ++i)
            stream << key << i + 1 << '=' << member(preset.bands[i]) << '\n';
    };
    writeSection("Frequencies", "Frequency", [](const Band& band) { return band.frequency; });
    writeSection("Gains", "Gain", [](const Band& band) { return band.gain; });
    writeSection("Qualities", "Quality", [](const Band& band) { return band.quality; });
    writeSection("Filters", "Filter", [](const Band& band) { return band.filter; });
    writeSection("Disabled", "Disabled", [](const Band& band) { return !band.enabled; });
    return stream.str();
}

std::vector<double> responseCurve(const Preset& preset, double sampleRate, int points)
{
    const auto filters = presetFilters(preset, sampleRate);
    std::vector<double> result;
    for (int p = 0; p < points; ++p) {
        const double frequency = 20 * std::pow(1000.0, points > 1 ? p / double(points - 1) : 0);
        result.push_back(frequency < sampleRate * 0.5 ? 20 * std::log10(gainAt(filters, frequency, sampleRate)) : 0);
    }
    return result;
}

std::vector<double> responseAt(const Preset& preset, double sampleRate, const std::vector<double>& frequencies)
{
    const auto filters = presetFilters(preset, sampleRate);
    std::vector<double> result;
    result.reserve(frequencies.size());
    for (const double frequency : frequencies)
        result.push_back(frequency > 0 && frequency < sampleRate * 0.5 ? 20 * std::log10(gainAt(filters, frequency, sampleRate)) : 0);
    return result;
}

void Equalizer::configure(const Preset& preset, double sampleRate)
{
    // A single UI writer publishes a complete set of coefficients at a time.
    const auto filters = presetFilters(preset, sampleRate);
    std::array<std::array<double, 5>, slots> targets;
    targets.fill(identity);
    for (std::size_t i = 0; i < std::min(preset.bands.size(), maxBands); ++i)
        targets[i] = filters[i];
    targets[maxBands] = filters[filters.size() - 2];
    targets[maxBands + 1] = filters[filters.size() - 1];
    // Automatic headroom: lower the signal by as much as the filters boost it, so a
    // bass boost cannot push the music past full scale. The user's own preamp
    // still applies on top of that.
    const double headroom = 1 / std::max(1.0, peakGain(filters, sampleRate));

    revision.fetch_add(1);
    pendingPreamp.store(std::pow(10.0, preset.preamp / 20) * headroom);
    pendingBalance.store(std::clamp(preset.balance, -0.5, 0.5));
    for (std::size_t i = 0; i < pending.size(); ++i)
        for (std::size_t c = 0; c < targets[i].size(); ++c)
            pending[i][c].store(targets[i][c]);
    revision.fetch_add(1);
}

void Equalizer::beginBlock()
{
    static_assert(std::atomic<double>::is_always_lock_free);
    const auto before = revision.load();
    if (before != appliedRevision && (before & 1) == 0) {
        std::array<std::array<double, 5>, slots> next;
        const auto nextPreamp = pendingPreamp.load();
        const auto nextBalance = pendingBalance.load();
        for (std::size_t i = 0; i < next.size(); ++i)
            for (std::size_t c = 0; c < next[i].size(); ++c)
                next[i][c] = pending[i][c].load();
        if (before == revision.load()) {
            appliedRevision = before;
            preamp = nextPreamp;
            balance = nextBalance;
            for (std::size_t i = 0; i < next.size(); ++i) {
                auto& band = bands[i];
                if (band.coefficients == next[i])
                    continue;
                const bool active = next[i] != identity;
                if (!active || !band.active)
                    band.filters = {};
                band.active = active;
                band.coefficients = next[i];
                const Coefficients c{next[i][0], next[i][1], next[i][2], next[i][3], next[i][4]};
                for (auto& filter : band.filters)
                    filter.setCoefficients(c);
            }
        }
    }
    for (auto& band : bands)
        if (band.active)
            for (auto& filter : band.filters)
                filter.settle();
}

Frame Equalizer::process(Frame sample)
{
    double left = sample.left * preamp;
    double right = sample.right * preamp;
    for (auto& band : bands) {
        if (!band.active)
            continue;
        left = band.filters[0].process(left);
        right = band.filters[1].process(right);
    }
    // Balance as in the Windows version: the far side fades out and is mixed into the near side.
    if (balance < 0) {
        const double mixed = (1 + balance) * left - balance * right;
        right *= 1 + 2 * balance;
        left = mixed;
    } else if (balance > 0) {
        const double mixed = balance * left + (1 - balance) * right;
        left *= 1 - 2 * balance;
        right = mixed;
    }
    return {
        static_cast<float>(softLimit(left)),
        static_cast<float>(softLimit(right))
    };
}

void Equalizer::reset()
{
    bands = {};
    preamp = 1;
    balance = 0;
    appliedRevision = 0;
}

void AudioQueue::reset(double inputRate, double outputRate, unsigned inputBlockSize, unsigned outputBlockSize)
{
    writeIndex.store(0);
    readIndex.store(0);
    position = 0;
    primed = false;
    ratio = inputRate / outputRate;
    target = std::clamp(inputBlockSize + static_cast<unsigned>(outputBlockSize * ratio) + 4, 64u, capacity / 4);
}

void AudioQueue::push(Frame frame)
{
    const auto write = writeIndex.load(std::memory_order_relaxed);
    if (write - readIndex.load(std::memory_order_acquire) >= capacity)
        return;
    data[write % capacity] = frame;
    writeIndex.store(write + 1, std::memory_order_release);
}

Frame AudioQueue::pull()
{
    static_assert(std::atomic<uint64_t>::is_always_lock_free);
    auto read = readIndex.load(std::memory_order_relaxed);
    auto available = writeIndex.load(std::memory_order_acquire) - read;
    if (!primed) {
        if (available < target)
            return {};
        primed = true;
    }
    if (available > target * 3u) {
        read += available - target;
        available = target;
        position = 0;
    }
    const double drift = std::clamp((static_cast<double>(available) - target) / target * 0.001, -0.004, 0.004);
    const double next = position + ratio * (1 + drift);
    const auto advance = static_cast<uint64_t>(next);
    if (available < std::max<uint64_t>(2, advance + 1)) {
        primed = false;
        return {};
    }
    const auto a = data[read % capacity];
    const auto b = data[(read + 1) % capacity];
    const Frame value{
        static_cast<float>(a.left + (b.left - a.left) * position),
        static_cast<float>(a.right + (b.right - a.right) * position)
    };
    position = next - advance;
    readIndex.store(read + advance, std::memory_order_release);
    return value;
}

void SpectrumMeter::reset(double sampleRate)
{
    constexpr std::array<double, bandCount> centers{31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000};
    for (std::size_t band = 0; band < bandCount; ++band) {
        const double frequency = std::min(centers[band], sampleRate * 0.45);
        const double w = 2 * std::numbers::pi * frequency / sampleRate, alpha = std::sin(w) / (2 * 1.4), a0 = 1 + alpha;
        filters[band] = {alpha / a0, -alpha / a0, -2 * std::cos(w) / a0, (1 - alpha) / a0};
        energy[band] = 0;
        values[band].store(0, std::memory_order_relaxed);
    }
    counted = 0;
    window = std::max(1u, static_cast<unsigned>(sampleRate / 40));    // 25 ms per reading
}

void SpectrumMeter::push(Frame frame)
{
    const double sample = 0.5 * (frame.left + frame.right);
    for (std::size_t band = 0; band < bandCount; ++band) {
        auto& f = filters[band];
        const double y = f.b0 * sample + f.b2 * f.x2 - f.a1 * f.y1 - f.a2 * f.y2;
        f.x2 = f.x1;
        f.x1 = sample;
        f.y2 = f.y1;
        f.y1 = y;
        energy[band] += y * y;
    }
    if (++counted < window)
        return;
    for (std::size_t band = 0; band < bandCount; ++band) {
        const double rms = std::sqrt(energy[band] / counted);
        const double db = rms > 1e-9 ? 20 * std::log10(rms * 2.8) : -120;
        const float value = static_cast<float>(std::clamp((db + 42) / 42, 0.0, 1.0));
        const float previous = values[band].load(std::memory_order_relaxed);
        values[band].store(value > previous ? previous + (value - previous) * 0.6f : previous * 0.82f + value * 0.18f,
            std::memory_order_relaxed);
        energy[band] = 0;
    }
    counted = 0;
}

std::array<float, SpectrumMeter::bandCount> SpectrumMeter::levels() const
{
    std::array<float, bandCount> result{};
    for (std::size_t band = 0; band < bandCount; ++band)
        result[band] = values[band].load(std::memory_order_relaxed);
    return result;
}
}
