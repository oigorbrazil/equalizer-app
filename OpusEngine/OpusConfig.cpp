// System Sound engine: configuration reader.
#include "OpusConfig.h"

#include <algorithm>
#include <cctype>
#include <locale>
#include <regex>
#include <sstream>

namespace opus
{
	namespace
	{
		const int maxIncludeDepth = 16;

		std::string trim(const std::string& s)
		{
			size_t begin = 0, end = s.size();
			while (begin < end && std::isspace(static_cast<unsigned char>(s[begin])))
				begin++;
			while (end > begin && std::isspace(static_cast<unsigned char>(s[end - 1])))
				end--;
			return s.substr(begin, end - begin);
		}

		std::string lower(std::string s)
		{
			for (char& c : s)
				c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
			return s;
		}

		std::string upper(std::string s)
		{
			for (char& c : s)
				c = static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
			return s;
		}

		std::string replaceAll(std::string s, const std::string& from, const std::string& to)
		{
			size_t at = 0;
			while ((at = s.find(from, at)) != std::string::npos)
			{
				s.replace(at, from.size(), to);
				at += to.size();
			}
			return s;
		}

		// Reads the longest number at the start of the text, whatever the C locale is.
		double number(const std::string& text, bool* ok = nullptr)
		{
			std::istringstream stream(text);
			stream.imbue(std::locale::classic());
			double value = 0.0;
			stream >> value;
			const bool good = !stream.fail();
			if (ok)
				*ok = good;
			return good ? value : 0.0;
		}

		double frequency(std::string text)
		{
			bool ok = false;
			double value = number(text, &ok);
			if (!ok)
				return -1.0;
			// "1.000" written with a thousands separator by some measurement tools
			if (text.size() >= 5 && text.find_first_of("eE") == std::string::npos && text[text.size() - 4] == '.')
				value *= 1000.0;
			return value;
		}

		std::vector<std::string> words(const std::string& text)
		{
			std::vector<std::string> out;
			std::string word;
			for (char c : text)
			{
				if (c == ' ' || c == '\t')
				{
					if (!word.empty())
						out.push_back(word);
					word.clear();
				}
				else
					word += c;
			}
			if (!word.empty())
				out.push_back(word);
			return out;
		}

		std::string withoutGuids(const std::string& text)
		{
			std::string out;
			for (size_t i = 0; i < text.size(); i++)
			{
				if (text[i] == '{' && i + 37 < text.size() + 1)
				{
					size_t close = text.find('}', i);
					if (close != std::string::npos && close - i == 37)
					{
						i = close;
						continue;
					}
				}
				out += text[i];
			}
			return out;
		}

		bool absolutePath(const std::string& path)
		{
			return (path.size() > 1 && path[1] == ':') || (!path.empty() && (path[0] == '\\' || path[0] == '/'));
		}

		std::string directoryOf(const std::string& path)
		{
			const size_t slash = path.find_last_of("\\/");
			return slash == std::string::npos ? std::string() : path.substr(0, slash + 1);
		}

		struct Reader
		{
			const ConfigSource& source;
			std::vector<ChannelPlan> plan;
			std::vector<bool> selected;

			explicit Reader(const ConfigSource& s)
				: source(s), plan(s.channelNames.size()), selected(s.channelNames.size(), true)
			{
			}

			void selectChannels(const std::string& parameters)
			{
				std::fill(selected.begin(), selected.end(), false);
				const size_t count = source.channelNames.size();
				for (const std::string& raw : words(parameters))
				{
					const std::string word = upper(raw);
					if (word == "ALL")
					{
						std::fill(selected.begin(), selected.end(), true);
						continue;
					}
					bool numeric = !word.empty() && std::all_of(word.begin(), word.end(), [](char c) { return std::isdigit(static_cast<unsigned char>(c)) != 0; });
					if (numeric)
					{
						const size_t index = static_cast<size_t>(std::stoul(word));
						if (index >= 1 && index <= count)
							selected[index - 1] = true;
						continue;
					}
					auto find = [&](const std::string& name) {
						return std::find(source.channelNames.begin(), source.channelNames.end(), name);
					};
					auto at = find(word);
					// rear and side channels stand in for each other, as in 5.1 layouts
					if (at == source.channelNames.end())
					{
						if (word == "SL") at = find("RL");
						else if (word == "SR") at = find("RR");
						else if (word == "RL") at = find("SL");
						else if (word == "RR") at = find("SR");
						else if (word == "SUB") at = find("LFE");
					}
					if (at != source.channelNames.end())
						selected[static_cast<size_t>(at - source.channelNames.begin())] = true;
				}
			}

			void addPreamp(const std::string& parameters)
			{
				bool ok = false;
				const double db = number(trim(replaceAll(parameters, ",", ".")), &ok);
				if (!ok)
					return;
				for (size_t i = 0; i < plan.size(); i++)
					if (selected[i])
						plan[i].preampDb += db;
			}

			void addFilter(const std::string& parameters)
			{
				FilterSpec spec;
				if (!parseFilter(parameters, spec))
					return;
				for (size_t i = 0; i < plan.size(); i++)
					if (selected[i])
						plan[i].filters.push_back(spec);
			}

			void readText(const std::string& text, const std::string& path, int depth)
			{
				bool deviceMatches = true;
				std::istringstream lines(text);
				std::string line;
				bool first = true;
				while (std::getline(lines, line))
				{
					if (first && line.size() >= 3 && line.compare(0, 3, "\xEF\xBB\xBF") == 0)
						line = line.substr(3);
					first = false;
					if (!line.empty() && line.back() == '\r')
						line.pop_back();

					const size_t colon = line.find(':');
					if (colon == std::string::npos)
						continue;
					const std::string command = trim(line.substr(0, colon));
					const std::string parameters = line.substr(colon + 1);
					if (command.empty() || command[0] == '#')
						continue;

					if (command == "Device")
					{
						deviceMatches = matchDevice(source.deviceString, parameters);
						continue;
					}
					if (!deviceMatches)
						continue;

					if (command == "Channel")
						selectChannels(parameters);
					else if (command == "Preamp")
						addPreamp(parameters);
					else if (command.compare(0, 6, "Filter") == 0)
						addFilter(parameters);
					else if (command == "Include")
						include(trim(parameters), path, depth);
				}
			}

			void include(const std::string& name, const std::string& fromPath, int depth)
			{
				if (name.empty() || depth >= maxIncludeDepth || !source.readFile)
					return;
				const std::string path = absolutePath(name) ? name : directoryOf(fromPath) + name;
				std::string text;
				if (source.readFile(path, text))
					readText(text, path, depth + 1);
			}
		};
	}

	bool parseFilter(const std::string& rawParameters, FilterSpec& out)
	{
		static const std::regex typePattern("^\\s*ON\\s+([A-Za-z]+)");
		static const std::regex frequencyPattern("\\s+Fc\\s*([-+0-9.eE]+)\\s*H\\s*z");
		static const std::regex gainPattern("\\s+Gain\\s*([-+0-9.eE]+)\\s*dB");
		static const std::regex qPattern("\\s+Q\\s*([-+0-9.eE]+)");
		static const std::regex octavesPattern("\\s+BW\\s+Oct\\s*([-+0-9.eE]+)");
		static const std::regex slopePattern("^\\s*([-+0-9.eE]+)\\s*dB");

		// decimal comma, and the non-breaking space some locales use between thousands
		std::string parameters = replaceAll(replaceAll(rawParameters, ",", "."), "\xC2\xA0", "");

		std::smatch match;
		if (!std::regex_search(parameters, match, typePattern))
			return false;
		const std::string type = match.str(1);
		parameters = match.suffix().str();

		Shape shape;
		if (type == "PK" || type == "PEQ" || type == "Modal")
			shape = Shape::Peak;
		else if (type == "LP" || type == "LPQ")
			shape = Shape::LowPass;
		else if (type == "HP" || type == "HPQ")
			shape = Shape::HighPass;
		else if (type == "BP")
			shape = Shape::BandPass;
		else if (type == "LS" || type == "LSC")
			shape = Shape::LowShelf;
		else if (type == "HS" || type == "HSC")
			shape = Shape::HighShelf;
		else if (type == "NO")
			shape = Shape::Notch;
		else if (type == "AP")
			shape = Shape::AllPass;
		else
			return false;
		const bool shelf = shape == Shape::LowShelf || shape == Shape::HighShelf;

		FilterSpec spec;
		spec.shape = shape;

		if (!std::regex_search(parameters, match, frequencyPattern))
			return false;
		spec.frequency = frequency(match.str(1));

		const bool gainUsed = hasGain(shape) || shape == Shape::BandPass;
		if (std::regex_search(parameters, match, gainPattern))
		{
			if (gainUsed)
				spec.gain = number(match.str(1));
		}
		else if (hasGain(shape))
			return false;

		double width = 0.0;
		Width kind = Width::Q;
		if (std::regex_search(parameters, match, qPattern))
			width = number(match.str(1));
		if (!shelf && std::regex_search(parameters, match, octavesPattern))
		{
			width = number(match.str(1));
			kind = Width::Octaves;
		}
		if (shelf && std::regex_search(parameters, match, slopePattern))
		{
			width = number(match.str(1));
			kind = Width::Slope;
		}

		if (width == 0.0)
		{
			switch (shape)
			{
			case Shape::Peak:
			case Shape::AllPass:
				return false;
			case Shape::LowPass:
			case Shape::HighPass:
			case Shape::BandPass:
				width = 0.7071067811865476;
				kind = Width::Q;
				break;
			case Shape::LowShelf:
			case Shape::HighShelf:
				width = 0.9;
				kind = Width::Slope;
				break;
			case Shape::Notch:
				width = 30.0;
				kind = Width::Q;
				break;
			}
		}
		else if (shelf)
		{
			if (kind == Width::Slope)
				width /= 12.0; // 12 dB per octave is the steepest shelf
			spec.cornerFrequency = type.back() != 'C';
		}

		spec.width = width;
		spec.widthKind = kind;
		out = spec;
		return true;
	}

	bool matchDevice(const std::string& deviceString, const std::string& pattern)
	{
		const std::string full = lower(deviceString);
		const std::string noGuid = lower(withoutGuids(deviceString));

		std::string group;
		std::vector<std::string> groups;
		for (char c : trim(pattern) + ";")
		{
			if (c == ';')
			{
				if (!words(group).empty())
					groups.push_back(group);
				group.clear();
			}
			else
				group += c;
		}

		for (const std::string& g : groups)
		{
			const std::vector<std::string> list = words(g);
			if (list.size() == 1 && lower(list[0]) == "all")
				return true;
			bool all = true;
			for (const std::string& w : list)
			{
				const std::string word = lower(w);
				const std::string& target = word.find('{') == std::string::npos ? noGuid : full;
				if (target.find(word) == std::string::npos)
				{
					all = false;
					break;
				}
			}
			if (all)
				return true;
		}
		return false;
	}

	unsigned defaultChannelMask(unsigned channelCount)
	{
		switch (channelCount)
		{
		case 1: return 0x4;     // center
		case 2: return 0x3;     // L R
		case 3: return 0x7;     // L R C
		case 4: return 0x33;    // L R RL RR
		case 5: return 0x37;    // L R C RL RR
		case 6: return 0x3F;    // 5.1
		case 7: return 0x13F;   // 6.1
		case 8: return 0x63F;   // 7.1
		default: return 0;
		}
	}

	std::vector<std::string> channelNamesForMask(unsigned mask, unsigned channelCount)
	{
		static const char* names[] = {"L", "R", "C", "LFE", "RL", "RR", "FLC", "FRC", "RC", "SL", "SR",
			"TC", "TFL", "TFC", "TFR", "TRL", "TRC", "TRR"};
		if (mask == 0)
			mask = defaultChannelMask(channelCount);
		std::vector<std::string> out;
		for (unsigned bit = 0; bit < 18 && out.size() < channelCount; bit++)
			if (mask & (1u << bit))
				out.push_back(names[bit]);
		while (out.size() < channelCount)
			out.push_back(std::to_string(out.size() + 1));
		return out;
	}

	std::vector<ChannelPlan> parseConfigText(const ConfigSource& source, const std::string& text, const std::string& basePath)
	{
		Reader reader(source);
		reader.readText(text, basePath, 0);
		return reader.plan;
	}

	std::vector<ChannelPlan> loadConfig(const ConfigSource& source, const std::string& mainPath)
	{
		Reader reader(source);
		std::string text;
		if (source.readFile && source.readFile(mainPath, text))
			reader.readText(text, mainPath, 0);
		return reader.plan;
	}
}
