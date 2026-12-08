// System Sound for Windows: shared helpers of the interface.
#pragma once

#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <string>
#include <vector>

namespace ss
{
	// Messages posted to the main window.
	constexpr UINT WM_APP_SHOW = WM_APP + 1;        // another start of the program: show the window
	constexpr UINT WM_APP_TRAY = WM_APP + 2;        // notification area icon
	constexpr UINT WM_APP_DEVICES = WM_APP + 3;     // audio devices or the default output changed
	constexpr UINT WM_APP_ENGINE = WM_APP + 4;      // engine state of the devices was read
	constexpr UINT WM_APP_UPDATE = WM_APP + 5;      // result of an update check
	constexpr UINT WM_APP_EDIT = WM_APP + 6;        // text box: wParam 1 Enter, 0 Esc, 2 Tab, 3 Shift+Tab

	constexpr wchar_t mainClass[] = L"SystemSoundWindow";
	constexpr wchar_t appName[] = L"System Sound";

	extern bool portuguese;
	extern uint32_t accent;              // accent color chosen by the user (RGB)
	inline const wchar_t* T(const wchar_t* pt, const wchar_t* en) { return portuguese ? pt : en; }

	std::wstring widen(const std::string& text);
	std::string narrow(const std::wstring& text);

	// Shortest text of a number with at most `decimals` decimals; a decimal comma in Portuguese.
	std::wstring formatNumber(double value, int decimals);
	// Accepts a point or a comma; false when the text is not a number.
	bool parseNumber(std::wstring text, double& value);
	// Number for the configuration files (always a point, no exponent).
	std::string configNumber(double value);

	std::wstring exeFolder();
	std::wstring documentsFolder();
	std::wstring tempFolder();
	bool readFile(const std::wstring& path, std::string& data);
	bool writeFileAtomic(const std::wstring& path, const std::string& data);
	bool fileExists(const std::wstring& path);
	std::wstring programVersion();

	// Version "a.b.c.d" compared part by part: >0 when a is newer.
	int compareVersions(const std::wstring& a, const std::wstring& b);

	// The program's palette (RGB).
	namespace color
	{
		constexpr uint32_t window = 0x0E0F11;
		constexpr uint32_t surface = 0x16181B;
		constexpr uint32_t raised = 0x1E2125;
		constexpr uint32_t hover = 0x272B30;
		constexpr uint32_t line = 0x2A2D32;
		constexpr uint32_t text = 0xECEEF1;
		constexpr uint32_t muted = 0x8C9198;
		constexpr uint32_t faint = 0x5A5F66;
		constexpr uint32_t warning = 0xF2B84B;
		constexpr uint32_t defaultAccent = 0x2FD6A8;
	}

	inline uint32_t blend(uint32_t from, uint32_t to, double amount)
	{
		uint32_t result = 0;
		for (int shift = 0; shift <= 16; shift += 8) {
			const double a = (from >> shift) & 0xFF, b = (to >> shift) & 0xFF;
			result |= static_cast<uint32_t>(std::lround(a + (b - a) * amount)) << shift;
		}
		return result;
	}
}
