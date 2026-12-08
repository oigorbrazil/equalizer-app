// System Sound engine: reads the text configuration written by the interface
// (config.txt and opus.txt) and turns it into a per-channel filter plan.
//
// Understood commands (one per line, "Command: parameters"):
//   Include: file.txt                   read another file (relative to this one)
//   Device: words; other words | all    following lines apply only to matching devices
//   Channel: all | L R C LFE RL RR ... | 1 2 ...
//   Preamp: -6 dB
//   Filter [N]: ON PK Fc 1000 Hz Gain 3 dB Q 1.41   (and the other filter types)
// Everything else is ignored.
#pragma once

#include <functional>
#include <string>
#include <vector>

#include "OpusDsp.h"

namespace opus
{
	struct ChannelPlan
	{
		double preampDb = 0.0;
		std::vector<FilterSpec> filters;
	};

	struct ConfigSource
	{
		// "<connection name> <device name> <{endpoint guid}>"
		std::string deviceString;
		// one upper-case name per channel of the stream ("L", "R", "C", "LFE", ...)
		std::vector<std::string> channelNames;
		// reads a whole file as UTF-8; returns false when it cannot be read
		std::function<bool(const std::string& path, std::string& text)> readFile;
	};

	std::vector<ChannelPlan> loadConfig(const ConfigSource& source, const std::string& mainPath);
	std::vector<ChannelPlan> parseConfigText(const ConfigSource& source, const std::string& text, const std::string& basePath);

	// Parameters of a "Filter" line, starting at "ON ...". False when the
	// filter is off, unknown or missing a required value.
	bool parseFilter(const std::string& parameters, FilterSpec& out);
	bool matchDevice(const std::string& deviceString, const std::string& pattern);
	std::vector<std::string> channelNamesForMask(unsigned mask, unsigned channelCount);
	unsigned defaultChannelMask(unsigned channelCount);
}
