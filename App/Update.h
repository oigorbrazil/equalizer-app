// System Sound for Windows: newer releases on GitHub.
#pragma once

#include "Common.h"

namespace ss
{
	constexpr wchar_t projectPage[] = L"https://github.com/oigorbrazil/system-sound";
	constexpr wchar_t releasesPage[] = L"https://github.com/oigorbrazil/system-sound/releases";

	struct Release
	{
		bool ok = false;           // GitHub answered
		std::wstring version;      // "2.0.1"
		std::wstring setupUrl;     // SystemSound-Setup*.exe
		std::wstring page;         // release page
	};

	Release latestRelease();
	// Downloads the installer to the temporary folder; returns its path or "".
	std::wstring downloadSetup(const std::wstring& url);
}
