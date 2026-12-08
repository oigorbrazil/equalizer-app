// System Sound for Windows: program settings (SystemSound.ini next to the program).
#pragma once

#include "Common.h"

#include <climits>
#include <map>

namespace ss
{
	struct Settings
	{
		uint32_t accent = color::defaultAccent;
		std::wstring profilesFolder;               // presets (*.peace)
		bool on = true;                            // equalizer switched on
		bool trayNotifications = true;
		bool checkUpdates = true;
		std::wstring lastUpdateCheck;              // yyyymmdd
		std::wstring preset;                       // name of the preset the settings came from ("" = none)
		std::wstring target;                       // output guid the equalizer applies to ("" = all outputs)
		std::map<std::wstring, std::wstring> links;// output guid -> preset applied when it becomes the default output
		int windowX = INT_MIN, windowY = INT_MIN;
		bool trayHintShown = false;
		bool curveView = false;                    // graph: response curve over frequency instead of one column per band

		// Reads SystemSound.ini; on the first run, takes over what the old interface stored in peace.ini.
		void load();
		void save() const;
		std::wstring presetPath(const std::wstring& name) const;
		std::wstring statePath() const;            // the settings in use ("Last Configuration.peace")
	};

	constexpr wchar_t stateName[] = L"Last Configuration";
}
