// System Sound for Windows: popup menus drawn by the program (no Windows menu frame).
#pragma once

#include "Common.h"

namespace ss
{
	struct MenuItem
	{
		int id = 0;                 // 0 = separator
		std::wstring text;
		bool checked = false;
		bool enabled = true;
		std::wstring detail;        // grey text on the right
		std::vector<float> shape;   // small picture on the left (filterShape), drawn in the accent color
		float shapeZero = 0.4f;
		std::wstring shapeBadge;
	};

	// Shows the menu with its top-left corner at a screen point (pixels), or above `avoidTop`
	// when there is no room below. Returns the chosen id or 0. `minWidth` in DIPs.
	int showMenu(HWND owner, POINT at, const std::vector<MenuItem>& items, float minWidth = 0, int avoidTop = -1);
}
