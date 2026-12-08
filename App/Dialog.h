// System Sound for Windows: small modal windows drawn like the rest of the program.
#pragma once

#include "Common.h"

namespace ss
{
	void inform(HWND owner, const std::wstring& title, const std::wstring& message);
	bool confirm(HWND owner, const std::wstring& title, const std::wstring& message, const std::wstring& action, bool danger = false);
	// A line of text, such as a preset name; false when cancelled.
	bool askText(HWND owner, const std::wstring& title, const std::wstring& message, std::wstring& text, const std::wstring& action);
	// Accent color picker (0xRRGGBB); false when cancelled.
	bool pickColor(HWND owner, uint32_t& rgb);

	// Single-line dark text box used by the windows (Enter commits, Esc cancels).
	HWND createTextBox(HWND parent, float scale);
	HBRUSH textBoxBrush();
	LRESULT textBoxColors(HDC dc);
}
