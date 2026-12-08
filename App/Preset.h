// System Sound for Windows: the equalizer settings (a preset), its .peace file and the engine text.
#pragma once

#include <string>
#include <vector>

namespace ss
{
	constexpr int maxBands = 31;
	constexpr double gainLimit = 30.0;
	constexpr double minFrequency = 10.0, maxFrequency = 22000.0;

	// The filter types of a .peace file, by the number stored in "Filter<n>".
	struct FilterType
	{
		const char* code;        // text of the type in the engine line
		const wchar_t* name;     // Portuguese description
		const wchar_t* nameEn;   // English description
		bool gain;               // uses the gain
		bool quality;            // uses the Q (or the order/slope for some types)
	};
	extern const FilterType filterTypes[18];
	constexpr int filterTypeCount = 18;
	const wchar_t* filterName(int type);
	// What the Q field means for a type: L"Q", L"dB" (shelf slope) or L"ordem" (Butterworth / Linkwitz-Riley).
	const wchar_t* qualityUnit(int type);
	// A sensible Q when a band switches to this type.
	double qualityFor(int type, double current);

	struct Band
	{
		double frequency = 1000.0;
		double gain = 0.0;
		double quality = 1.41;
		int type = 0;
		bool enabled = true;
	};

	struct Preset
	{
		double preamp = 0.0;
		std::vector<Band> bands;
	};

	Preset flatPreset();
	bool sameSettings(const Preset& a, const Preset& b);

	// Reads a .peace file (only the settings this program uses: preamp and the bands of
	// all speakers; graphic EQ presets become peak bands). False when no band is found.
	bool readPeace(const std::string& text, Preset& preset);
	std::string writePeace(const Preset& preset);
	// Equalizer APO text ("Preamp:", "Filter:", "GraphicEQ:" lines), such as an AutoEq export.
	bool readEqualizerApo(const std::string& text, Preset& preset);

	// "Filter" lines for the engine, the same text the old interface wrote.
	std::vector<std::string> engineFilters(const Preset& preset);
	// Whole opus.txt: device ("all" or an endpoint id), preamp and filters; nothing when off.
	std::string engineText(const Preset& preset, const std::wstring& device, bool on);
	// Combined response in dB at `frequencies`, computed exactly as the engine does.
	std::vector<double> response(const Preset& preset, const std::vector<double>& frequencies, double sampleRate = 48000.0);
	// Small picture of a filter type: its response from 20 Hz to 20 kHz at 40 points, each 0 (top, +12 dB)
	// to 1 (bottom, -18 dB); `shapeZero` is where 0 dB lies. The all-pass filter, flat in level, shows its phase.
	constexpr float shapeZero = 0.4f;
	const std::vector<float>& filterShape(int type);
	// Mark that tells similar pictures apart ("BW", "LR", "dB", "Q", "φ"), or "".
	const wchar_t* filterBadge(int type);
	// Response of one band alone (for highlighting it).
	std::vector<double> bandResponse(const Band& band, const std::vector<double>& frequencies, double sampleRate = 48000.0);
}
