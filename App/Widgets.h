// System Sound for Windows: frame of the program's windows and the controls drawn in them.
#pragma once

#include "Canvas.h"

namespace ss
{
	// Borderless look with the system shadow, dark edge and rounded corners (Windows 11).
	void setupFrame(HWND window);
	// Handles the frame messages of such a window (call first in its procedure); true when handled.
	bool frameMessage(HWND window, UINT message, WPARAM wParam, LPARAM lParam, LRESULT& result, float captionHeight, float captionRightGap);

	enum class ButtonKind { Primary, Secondary, Quiet, Danger };
	void drawButton(Canvas& c, D2D1_RECT_F r, const std::wstring& text, ButtonKind kind, bool hover, bool enabled = true);
	void drawToggle(Canvas& c, float x, float y, bool on, bool hover, bool enabled = true);	// 40 x 22
	void drawDropdown(Canvas& c, D2D1_RECT_F r, const std::wstring& text, bool hover, bool placeholder = false);
	void drawChevron(Canvas& c, float x, float y, uint32_t rgb, float size = 4.5f);
	void drawCloseGlyph(Canvas& c, D2D1_RECT_F r, bool hover);
	void drawMinimizeGlyph(Canvas& c, D2D1_RECT_F r, bool hover);
	void drawLogo(Canvas& c, float x, float y, float size, uint32_t rgb);
	void drawGear(Canvas& c, float x, float y, uint32_t rgb);
	void drawPower(Canvas& c, float x, float y, float radius, uint32_t rgb);
	void drawDots(Canvas& c, D2D1_RECT_F r, uint32_t rgb);

	// Picture of a filter type (see filterShape) inside a rectangle.
	void drawShape(Canvas& c, D2D1_RECT_F r, const std::vector<float>& shape, float zero, uint32_t rgb, float alpha = 1.0f, const std::wstring& badge = L"");

	// Screen point (pixels) under a DIP rectangle of a window: where a menu opens.
	POINT below(HWND window, const D2D1_RECT_F& r, float scale);
	int topOf(HWND window, const D2D1_RECT_F& r, float scale);
}
