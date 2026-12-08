#include "Preset.h"
#include "Common.h"

#include "../OpusEngine/OpusConfig.h"
#include "../OpusEngine/OpusDsp.h"

#include <map>
#include <sstream>

namespace ss
{
	const FilterType filterTypes[18] = {
		{"PK", L"Pico", L"Peak", true, true},
		{"LPQ", L"Passa-baixa", L"Low-pass", false, true},
		{"HPQ", L"Passa-alta", L"High-pass", false, true},
		{"BP", L"Passa-banda", L"Band-pass", false, true},
		{"LS", L"Grave (prateleira)", L"Low shelf", true, false},
		{"HS", L"Agudo (prateleira)", L"High shelf", true, false},
		{"NO", L"Rejeita-faixa", L"Notch", false, true},
		{"AP", L"Passa-tudo", L"All-pass", false, true},
		{"LSC", L"Grave, inclinação em dB", L"Low shelf, slope in dB", true, true},
		{"HSC", L"Agudo, inclinação em dB", L"High shelf, slope in dB", true, true},
		{"BWLP", L"Passa-baixa Butterworth", L"Butterworth low-pass", false, true},
		{"BWHP", L"Passa-alta Butterworth", L"Butterworth high-pass", false, true},
		{"LRLP", L"Passa-baixa Linkwitz-Riley", L"Linkwitz-Riley low-pass", false, true},
		{"LRHP", L"Passa-alta Linkwitz-Riley", L"Linkwitz-Riley high-pass", false, true},
		{"LSCQ", L"Grave (canto) com Q", L"Low shelf (corner) with Q", true, true},
		{"HSCQ", L"Agudo (canto) com Q", L"High shelf (corner) with Q", true, true},
		{"LSQ", L"Grave com Q", L"Low shelf with Q", true, true},
		{"HSQ", L"Agudo com Q", L"High shelf with Q", true, true},
	};

	const wchar_t* filterName(int type)
	{
		if (type < 0 || type >= filterTypeCount)
			type = 0;
		return portuguese ? filterTypes[type].name : filterTypes[type].nameEn;
	}

	const wchar_t* qualityUnit(int type)
	{
		if (type == 8 || type == 9)
			return L"dB";
		if (type >= 10 && type <= 13)
			return portuguese ? L"ordem" : L"order";
		return L"Q";
	}

	double qualityFor(int type, double current)
	{
		if (type == 8 || type == 9)
			return (current >= 1 && current <= 48) ? std::round(current) : 12;
		if (type == 10 || type == 11)
			return std::clamp(std::round(current / 2) * 2, 2.0, 16.0);
		if (type == 12 || type == 13)
			return std::clamp(std::ceil(current / 4) * 4, 4.0, 16.0);
		if (current <= 0 || current > 30 || (current >= 2 && current == std::floor(current) && current > 10))
			return 1.41;
		return current;
	}

	Preset flatPreset()
	{
		Preset result;
		for (double frequency : {32.0, 64.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0}) {
			Band band;
			band.frequency = frequency;
			result.bands.push_back(band);
		}
		return result;
	}

	bool sameSettings(const Preset& a, const Preset& b)
	{
		if (a.preamp != b.preamp || a.bands.size() != b.bands.size())
			return false;
		for (size_t i = 0; i < a.bands.size(); ++i) {
			const Band &x = a.bands[i], &y = b.bands[i];
			if (x.frequency != y.frequency || x.gain != y.gain || x.quality != y.quality || x.type != y.type || x.enabled != y.enabled)
				return false;
		}
		return true;
	}

	namespace
	{
		std::string lower(std::string text)
		{
			for (auto& c : text)
				if (c >= 'A' && c <= 'Z')
					c = static_cast<char>(c - 'A' + 'a');
			return text;
		}

		std::string trim(const std::string& text)
		{
			const auto start = text.find_first_not_of(" \t\r\n");
			if (start == std::string::npos)
				return {};
			return text.substr(start, text.find_last_not_of(" \t\r\n") - start + 1);
		}

		double toNumber(const std::string& text, double fallback)
		{
			if (text.empty())
				return fallback;
			std::string copy = text;
			std::replace(copy.begin(), copy.end(), ',', '.');
			char* end = nullptr;
			const double value = strtod(copy.c_str(), &end);
			return (end && end != copy.c_str() && std::isfinite(value)) ? value : fallback;
		}

		// Q of a peak filter that reaches its neighbours (graphic EQ bands become peak bands).
		double spacingQuality(const std::vector<double>& frequencies, size_t index)
		{
			double octaves = 0;
			int sides = 0;
			if (index > 0 && frequencies[index - 1] > 0) {
				octaves += std::abs(std::log2(frequencies[index] / frequencies[index - 1]));
				++sides;
			}
			if (index + 1 < frequencies.size() && frequencies[index + 1] > 0) {
				octaves += std::abs(std::log2(frequencies[index + 1] / frequencies[index]));
				++sides;
			}
			if (!sides || octaves <= 0)
				return 1.41;
			octaves = std::clamp(octaves / sides, 0.05, 3.0);
			const double ratio = std::pow(2.0, octaves);
			return std::round(std::sqrt(ratio) / (ratio - 1) * 100) / 100;
		}

		void clampBand(Band& band)
		{
			band.frequency = std::clamp(band.frequency, minFrequency, maxFrequency);
			band.gain = std::clamp(band.gain, -gainLimit, gainLimit);
			if (band.type < 0 || band.type >= filterTypeCount)
				band.type = 0;
			if (!(band.quality > 0) || band.quality > 100000)
				band.quality = 1.41;
		}

		// Graphic EQ points (frequency, gain) to at most 31 peak bands spread in log frequency.
		std::vector<Band> graphicBands(std::vector<std::pair<double, double>> points)
		{
			std::sort(points.begin(), points.end());
			points.erase(std::remove_if(points.begin(), points.end(), [](const auto& p) { return p.first <= 0; }), points.end());
			std::vector<double> frequencies;
			if (points.size() <= static_cast<size_t>(maxBands)) {
				for (const auto& p : points)
					frequencies.push_back(p.first);
			} else {
				const double low = std::max(20.0, points.front().first), high = std::min(20000.0, points.back().first);
				const int count = 20;
				for (int i = 0; i < count; ++i)
					frequencies.push_back(std::round(low * std::pow(high / low, i / double(count - 1))));
			}
			const auto gainAt = [&](double frequency) {
				if (frequency <= points.front().first)
					return points.front().second;
				if (frequency >= points.back().first)
					return points.back().second;
				for (size_t i = 1; i < points.size(); ++i)
					if (frequency <= points[i].first) {
						const double t = std::log(frequency / points[i - 1].first) / std::log(points[i].first / points[i - 1].first);
						return points[i - 1].second + (points[i].second - points[i - 1].second) * t;
					}
				return 0.0;
			};
			std::vector<Band> bands;
			for (size_t i = 0; i < frequencies.size(); ++i) {
				Band band;
				band.frequency = frequencies[i];
				band.gain = std::round(gainAt(frequencies[i]) * 10) / 10;
				band.quality = spacingQuality(frequencies, i);
				clampBand(band);
				bands.push_back(band);
			}
			return bands;
		}
	}

	bool readPeace(const std::string& source, Preset& preset)
	{
		std::string text = source;
		if (text.rfind("\xEF\xBB\xBF", 0) == 0)
			text.erase(0, 3);
		std::map<std::string, std::string> values;		// "section/key" (lower case)
		std::istringstream lines(text);
		std::string line, section;
		while (std::getline(lines, line)) {
			line = trim(line);
			if (line.empty() || line[0] == ';' || line[0] == '#')
				continue;
			if (line.front() == '[' && line.back() == ']') {
				section = lower(trim(line.substr(1, line.size() - 2)));
				continue;
			}
			const auto equals = line.find('=');
			if (equals == std::string::npos)
				continue;
			values.emplace(section + "/" + lower(trim(line.substr(0, equals))), trim(line.substr(equals + 1)));
		}
		const auto get = [&](const std::string& key, double fallback) {
			const auto found = values.find(key);
			return found == values.end() ? fallback : toNumber(found->second, fallback);
		};

		// Speaker 0 (all channels) has sections without a number; use the first speaker that has bands.
		for (int speaker = 0; speaker <= 8; ++speaker) {
			const std::string suffix = speaker ? std::to_string(speaker) : "";
			std::vector<Band> bands;
			for (int index = 1; index <= 93 && static_cast<int>(bands.size()) < maxBands; ++index) {
				const std::string n = std::to_string(index);
				Band band;
				band.frequency = get("frequencies" + suffix + "/frequency" + n, 0);
				if (band.frequency <= 0)
					continue;
				band.gain = get("gains" + suffix + "/gain" + n, 0);
				band.quality = get("qualities" + suffix + "/quality" + n, 1.41);
				band.type = static_cast<int>(get("filters" + suffix + "/filter" + n, 0));
				band.enabled = get("disabled" + suffix + "/disabled" + n, 0) == 0;
				clampBand(band);
				bands.push_back(band);
			}
			if (bands.empty())
				continue;
			if (get("general/graphiceq" + suffix, 0) != 0) {		// graphic EQ: the bands have no type nor Q
				std::vector<std::pair<double, double>> points;
				for (const auto& band : bands)
					points.emplace_back(band.frequency, band.enabled ? band.gain : 0);
				bands = graphicBands(points);
			}
			preset.bands = bands;
			preset.preamp = std::clamp(get("general/preamp" + suffix, get("general/preamp", 0)), -gainLimit, gainLimit);
			return true;
		}
		return false;
	}

	std::string writePeace(const Preset& preset)
	{
		std::ostringstream out;
		out << "[General]\r\nPreAmp=" << configNumber(preset.preamp) << "\r\n";
		const auto section = [&](const char* name, const char* key, auto value) {
			out << '[' << name << "]\r\n";
			for (size_t i = 0; i < preset.bands.size(); ++i)
				out << key << i + 1 << '=' << value(preset.bands[i]) << "\r\n";
		};
		section("Frequencies", "Frequency", [](const Band& b) { return configNumber(b.frequency); });
		section("Gains", "Gain", [](const Band& b) { return configNumber(b.gain); });
		section("Qualities", "Quality", [](const Band& b) { return configNumber(b.quality); });
		section("Filters", "Filter", [](const Band& b) { return std::to_string(b.type); });
		section("Disabled", "Disabled", [](const Band& b) { return std::string(b.enabled ? "0" : "1"); });
		return out.str();
	}

	bool readEqualizerApo(const std::string& source, Preset& preset)
	{
		std::istringstream lines(source);
		std::string line;
		Preset result;
		result.bands.clear();
		std::vector<std::pair<double, double>> graphic;
		while (std::getline(lines, line)) {
			line = trim(line);
			const auto colon = line.find(':');
			if (colon == std::string::npos || line[0] == '#')
				continue;
			const std::string command = lower(trim(line.substr(0, colon)));
			const std::string rest = trim(line.substr(colon + 1));
			if (command == "preamp") {
				result.preamp = std::clamp(toNumber(rest.substr(0, rest.find(' ')), 0), -gainLimit, gainLimit);
			} else if (command == "graphiceq") {
				std::istringstream points(rest);
				std::string point;
				while (std::getline(points, point, ';')) {
					std::istringstream pair(point);
					double frequency = 0, gain = 0;
					if (pair >> frequency >> gain)
						graphic.emplace_back(frequency, gain);
				}
			} else if (command.rfind("filter", 0) == 0 && static_cast<int>(result.bands.size()) < maxBands) {
				std::istringstream words(rest);
				std::vector<std::string> tokens;
				for (std::string word; words >> word;)
					tokens.push_back(word);
				if (tokens.size() < 2 || lower(tokens[0]) != "on")
					continue;
				const std::string code = lower(tokens[1]);
				Band band;
				double slope = 0, octaves = 0;
				bool hasQ = false;
				for (size_t i = 2; i + 1 < tokens.size(); ++i) {
					const std::string word = lower(tokens[i]);
					if (word == "fc")
						band.frequency = toNumber(tokens[i + 1], 0);
					else if (word == "gain")
						band.gain = toNumber(tokens[i + 1], 0);
					else if (word == "q") {
						band.quality = toNumber(tokens[i + 1], 1.41);
						hasQ = true;
					} else if (word == "bw" && i + 2 < tokens.size())
						octaves = toNumber(tokens[i + 2], 0);
					else if (i == 2 && lower(tokens[i + 1]) == "db")
						slope = toNumber(tokens[i], 0);
				}
				if (octaves > 0) {
					const double ratio = std::pow(2.0, octaves);
					band.quality = std::sqrt(ratio) / (ratio - 1);
					hasQ = true;
				}
				if (code == "pk" || code == "peq" || code == "modal") band.type = 0;
				else if (code == "lp" || code == "lpq") { band.type = 1; if (!hasQ) band.quality = 0.707; }
				else if (code == "hp" || code == "hpq") { band.type = 2; if (!hasQ) band.quality = 0.707; }
				else if (code == "bp") band.type = 3;
				else if (code == "no") { band.type = 6; if (!hasQ) band.quality = 30; }
				else if (code == "ap") band.type = 7;
				else if (code == "ls" || code == "lsc" || code == "hs" || code == "hsc") {
					const bool low = code[0] == 'l', corner = code.size() == 3;
					if (slope > 0) { band.type = low ? 8 : 9; band.quality = slope; }
					else if (hasQ) band.type = corner ? (low ? 14 : 15) : (low ? 16 : 17);
					else if (corner) { band.type = low ? 14 : 15; band.quality = 0.707; }
					else band.type = low ? 4 : 5;
				} else continue;
				if (band.frequency <= 0)
					continue;
				clampBand(band);
				result.bands.push_back(band);
			}
		}
		if (result.bands.empty() && !graphic.empty())
			result.bands = graphicBands(graphic);
		if (result.bands.empty())
			return false;
		preset = result;
		return true;
	}

	std::vector<std::string> engineFilters(const Preset& preset)
	{
		std::vector<std::string> lines;
		for (size_t index = 0; index < preset.bands.size(); ++index) {
			const Band& band = preset.bands[index];
			const int type = std::clamp(band.type, 0, filterTypeCount - 1);
			const FilterType& info = filterTypes[type];
			if (!band.enabled || band.frequency <= 0 || (info.gain && band.gain == 0))
				continue;
			const std::string prefix = "Filter " + std::to_string(index + 1) + ": ON ";
			const std::string frequency = configNumber(std::min(band.frequency, 22500.0));
			if (type >= 10 && type <= 13) {		// Butterworth and Linkwitz-Riley: cascades of second-order sections
				const bool lowPass = type == 10 || type == 12;
				double order = std::max(1.0, std::round(band.quality));
				int cascade = 1, factors = static_cast<int>(std::floor(order / 2)), firstOrder = 0;
				if (type >= 12) {
					cascade = 2;
					firstOrder = factors % 2;
					factors /= 2;
					order /= 2;
				}
				if (firstOrder)
					lines.push_back(prefix + (lowPass ? "LPQ" : "HPQ") + " Fc " + frequency + " Hz Q 0.5");
				for (int k = factors; k >= 1; --k)
					for (int c = 0; c < cascade; ++c) {
						const double quality = 1 / (-2 * std::cos(3.14159265358979323846 * (2 * k + order - 1) / (2 * order)));
						lines.push_back(prefix + (lowPass ? "LPQ" : "HPQ") + " Fc " + frequency + " Hz Q " + configNumber(quality));
					}
				continue;
			}
			std::string code = info.code;
			if (type == 14 || type == 15)
				code = code.substr(0, 3);
			else if (type == 16 || type == 17)
				code = code.substr(0, 2);
			std::string line = prefix + code;
			if (type == 8 || type == 9)
				line += " " + configNumber(band.quality) + " dB";
			line += " Fc " + frequency + " Hz";
			if (info.gain)
				line += " Gain " + configNumber(band.gain) + " dB";
			if (info.quality && type != 8 && type != 9)
				line += " Q " + configNumber(band.quality);
			lines.push_back(line);
		}
		return lines;
	}

	std::string engineText(const Preset& preset, const std::wstring& device, bool on)
	{
		std::string text = "# System Sound: gravado pelo aplicativo.\r\n";
		if (!on)
			return text + "# Equalizador desligado.\r\n";
		text += "Device: " + (device.empty() ? std::string("all") : narrow(device)) + "\r\nChannel: all\r\n";
		if (preset.preamp != 0)
			text += "Preamp: " + configNumber(preset.preamp) + " dB\r\n";
		for (const auto& line : engineFilters(preset))
			text += line + "\r\n";
		return text;
	}

	namespace
	{
		std::vector<opus::Coefficients> designed(const std::vector<std::string>& lines, double rate)
		{
			std::vector<opus::Coefficients> result;
			for (const auto& line : lines) {
				const auto colon = line.find(':');
				opus::FilterSpec spec;
				if (colon != std::string::npos && opus::parseFilter(line.substr(colon + 1), spec))
					result.push_back(opus::design(spec, rate));
			}
			return result;
		}

		std::vector<double> sum(const std::vector<opus::Coefficients>& filters, const std::vector<double>& frequencies, double rate)
		{
			std::vector<double> result;
			result.reserve(frequencies.size());
			for (double frequency : frequencies) {
				double total = 0;
				if (frequency < rate * 0.5)
					for (const auto& c : filters)
						total += opus::responseDb(c, frequency, rate);
				result.push_back(total);
			}
			return result;
		}
	}

	std::vector<double> response(const Preset& preset, const std::vector<double>& frequencies, double sampleRate)
	{
		return sum(designed(engineFilters(preset), sampleRate), frequencies, sampleRate);
	}

	const wchar_t* filterBadge(int type)
	{
		switch (type) {
		case 7:
			return L"φ";
		case 8:
		case 9:
			return L"dB";
		case 10:
		case 11:
			return L"BW";
		case 12:
		case 13:
			return L"LR";
		case 14:
		case 15:
			return L"QC";
		case 16:
		case 17:
			return L"Q";
		default:
			return L"";
		}
	}

	const std::vector<float>& filterShape(int type)
	{
		static std::vector<float> shapes[filterTypeCount];
		type = std::clamp(type, 0, filterTypeCount - 1);
		auto& shape = shapes[type];
		if (!shape.empty())
			return shape;
		constexpr int points = 40;
		std::vector<double> frequencies;
		for (int i = 0; i < points; ++i)
			frequencies.push_back(20.0 * std::pow(1000.0, i / double(points - 1)));
		if (type == 7) {		// all-pass: the phase turns from 0 to -360 degrees around the frequency
			for (int i = 0; i < points; ++i)
				shape.push_back(static_cast<float>(shapeZero + 0.42 * (1 + std::tanh((i - (points - 1) / 2.0) / 4.5)) / 2 - 0.05));
			return shape;
		}
		// a typical band of each type, centered at 1 kHz
		static const double qualities[filterTypeCount] = {1.2, 0.71, 0.71, 2.0, 0.71, 0.71, 1.4, 0.71, 12, 12, 4, 4, 4, 4, 0.71, 0.71, 0.71, 0.71};
		Band band;
		band.frequency = 1000;
		band.type = type;
		band.gain = filterTypes[type].gain ? 10.0 : 0.0;
		band.quality = qualities[type];
		for (double db : bandResponse(band, frequencies))
			shape.push_back(static_cast<float>((12.0 - std::clamp(db, -18.0, 12.0)) / 30.0));
		return shape;
	}

	std::vector<double> bandResponse(const Band& band, const std::vector<double>& frequencies, double sampleRate)
	{
		Preset single;
		single.bands.push_back(band);
		single.bands.back().enabled = true;
		return response(single, frequencies, sampleRate);
	}
}
