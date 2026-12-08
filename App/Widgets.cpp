#include "Widgets.h"

#include <dwmapi.h>

#pragma comment(lib, "dwmapi.lib")

namespace ss
{
	void setupFrame(HWND window)
	{
		const BOOL dark = TRUE;
		DwmSetWindowAttribute(window, 20, &dark, sizeof(dark));			// DWMWA_USE_IMMERSIVE_DARK_MODE
		const DWORD corners = 2;
		DwmSetWindowAttribute(window, 33, &corners, sizeof(corners));		// DWMWA_WINDOW_CORNER_PREFERENCE: round
		const COLORREF edge = RGB(0x2A, 0x2D, 0x32);
		DwmSetWindowAttribute(window, 34, &edge, sizeof(edge));				// DWMWA_BORDER_COLOR: dark, never light
		const MARGINS margins{0, 0, 0, 1};
		DwmExtendFrameIntoClientArea(window, &margins);
		SetWindowPos(window, nullptr, 0, 0, 0, 0, SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
	}

	bool frameMessage(HWND window, UINT message, WPARAM wParam, LPARAM lParam, LRESULT& result, float captionHeight, float captionRightGap)
	{
		switch (message) {
		case WM_NCCALCSIZE:
			if (wParam) {		// the whole window is client area
				result = 0;
				return true;
			}
			return false;
		case WM_NCACTIVATE:
			result = DefWindowProcW(window, message, wParam, -1);	// no caption repaint
			return true;
		case WM_NCHITTEST: {
			POINT point{GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam)};
			ScreenToClient(window, &point);
			RECT client;
			GetClientRect(window, &client);
			const float scale = static_cast<float>(GetDpiForWindow(window)) / 96.0f;
			const float x = point.x / scale, y = point.y / scale, width = client.right / scale;
			result = (y >= 0 && y < captionHeight && x < width - captionRightGap) ? HTCAPTION : HTCLIENT;
			return true;
		}
		}
		return false;
	}

	void drawButton(Canvas& c, D2D1_RECT_F r, const std::wstring& text, ButtonKind kind, bool hover, bool enabled)
	{
		uint32_t fill = color::raised, ink = color::text;
		switch (kind) {
		case ButtonKind::Primary:
			fill = hover ? blend(accent, 0xFFFFFF, 0.12) : accent;
			ink = 0x0B0C0E;
			break;
		case ButtonKind::Secondary:
			fill = hover ? color::hover : color::raised;
			break;
		case ButtonKind::Quiet:
			fill = hover ? color::raised : color::surface;
			break;
		case ButtonKind::Danger:
			fill = hover ? 0x6B2A2A : 0x4A2124;
			ink = 0xFFD9D9;
			break;
		}
		if (!enabled) {
			fill = color::surface;
			ink = color::faint;
		}
		c.fillRound(r, 7, fill);
		c.text(text, r, 13, ink, Align::Center, kind == ButtonKind::Primary ? DWRITE_FONT_WEIGHT_SEMI_BOLD : DWRITE_FONT_WEIGHT_NORMAL);
	}

	void drawToggle(Canvas& c, float x, float y, bool on, bool hover, bool enabled)
	{
		const auto track = rect(x, y, 40, 22);
		uint32_t fill = on ? accent : (hover ? 0x3A3E45 : 0x30343A);
		if (!enabled)
			fill = color::raised;
		c.fillRound(track, 11, fill);
		c.fillCircle(on ? x + 29 : x + 11, y + 11, 8, enabled ? (on ? 0x0B0C0E : color::text) : color::faint);
	}

	void drawChevron(Canvas& c, float x, float y, uint32_t rgb, float size)
	{
		c.line(x - size, y - size / 2, x, y + size / 2, rgb, 1.6f);
		c.line(x, y + size / 2, x + size, y - size / 2, rgb, 1.6f);
	}

	void drawDropdown(Canvas& c, D2D1_RECT_F r, const std::wstring& text, bool hover, bool placeholder)
	{
		c.fillRound(r, 7, hover ? color::hover : color::raised);
		c.text(text, D2D1::RectF(r.left + 12, r.top, r.right - 30, r.bottom), 13, placeholder ? color::muted : color::text);
		drawChevron(c, r.right - 16, (r.top + r.bottom) / 2, color::muted);
	}

	void drawCloseGlyph(Canvas& c, D2D1_RECT_F r, bool hover)
	{
		if (hover)
			c.fillRound(r, 6, 0xC42B1C);
		const float x = (r.left + r.right) / 2, y = (r.top + r.bottom) / 2, s = 5;
		const uint32_t ink = hover ? 0xFFFFFF : color::muted;
		c.line(x - s, y - s, x + s, y + s, ink, 1.4f);
		c.line(x + s, y - s, x - s, y + s, ink, 1.4f);
	}

	void drawMinimizeGlyph(Canvas& c, D2D1_RECT_F r, bool hover)
	{
		if (hover)
			c.fillRound(r, 6, color::raised);
		const float x = (r.left + r.right) / 2, y = (r.top + r.bottom) / 2;
		c.line(x - 5, y, x + 5, y, hover ? color::text : color::muted, 1.4f);
	}

	void drawLogo(Canvas& c, float x, float y, float size, uint32_t rgb)
	{
		// Three rounded bars of an equalizer, the middle one tallest.
		const float bar = size * 0.2f, gap = size * 0.2f;
		const float heights[3] = {0.55f, 1.0f, 0.75f};
		for (int i = 0; i < 3; ++i) {
			const float h = size * heights[i];
			const float left = x + i * (bar + gap);
			c.fillRound(rect(left, y + size - h, bar, h), bar / 2, rgb);
		}
	}

	void drawGear(Canvas& c, float x, float y, uint32_t rgb)
	{
		c.strokeCircle(x, y, 4.2f, rgb, 1.6f);
		for (int tooth = 0; tooth < 8; ++tooth) {
			const float angle = tooth * 3.14159265f / 4;
			c.line(x + std::cos(angle) * 6.2f, y + std::sin(angle) * 6.2f, x + std::cos(angle) * 8.6f, y + std::sin(angle) * 8.6f, rgb, 2.0f);
		}
	}

	void drawPower(Canvas& c, float x, float y, float radius, uint32_t rgb)
	{
		// Open ring with a bar at the top.
		std::vector<D2D1_POINT_2F> points;
		for (int step = 0; step <= 40; ++step) {
			const float angle = (-60.0f + step * 300.0f / 40) * 3.14159265f / 180;
			points.push_back(D2D1::Point2F(x + std::sin(angle) * radius, y - std::cos(angle) * radius));
		}
		c.polyline(points, rgb, 1.7f);
		c.line(x, y - radius - 1.5f, x, y - radius * 0.2f, rgb, 1.7f);
	}

	void drawDots(Canvas& c, D2D1_RECT_F r, uint32_t rgb)
	{
		const float x = (r.left + r.right) / 2, y = (r.top + r.bottom) / 2;
		for (int i = -1; i <= 1; ++i)
			c.fillCircle(x + i * 5.5f, y, 1.7f, rgb);
	}

	void drawShape(Canvas& c, D2D1_RECT_F r, const std::vector<float>& shape, float zero, uint32_t rgb, float alpha, const std::wstring& badge)
	{
		if (shape.size() < 2)
			return;
		c.fillRound(r, 4, color::window, alpha);		// dark tile: the curve stands out on any background
		const auto in = D2D1::RectF(r.left + 3, r.top + 3, r.right - 3, r.bottom - 3);
		const float width = in.right - in.left, height = in.bottom - in.top, baseline = in.top + zero * height;
		c.line(in.left, baseline, in.right, baseline, color::faint, 1, 0.7f * alpha);
		std::vector<D2D1_POINT_2F> points;
		for (size_t i = 0; i < shape.size(); ++i)
			points.push_back(D2D1::Point2F(in.left + width * i / (shape.size() - 1), in.top + shape[i] * height));
		c.area(points, baseline, rgb, 0.22f * alpha);
		c.polyline(points, rgb, 1.6f, alpha);
		if (!badge.empty()) {
			// in the free top corner: on the left when the right end of the curve is raised
			const float size = std::max(7.5f, (r.bottom - r.top) * 0.38f);
			const bool left = shape.back() < zero - 0.05f;
			const auto box = D2D1::RectF(r.left + 3, r.top + 1, r.right - 3, r.top + size + 4);
			c.text(badge, box, size, color::muted, left ? Align::Left : Align::Right, DWRITE_FONT_WEIGHT_SEMI_BOLD, alpha);
		}
	}

	POINT below(HWND window, const D2D1_RECT_F& r, float scale)
	{
		POINT point{static_cast<LONG>(r.left * scale), static_cast<LONG>((r.bottom + 4) * scale)};
		ClientToScreen(window, &point);
		return point;
	}

	int topOf(HWND window, const D2D1_RECT_F& r, float scale)
	{
		POINT point{0, static_cast<LONG>((r.top - 4) * scale)};
		ClientToScreen(window, &point);
		return point.y;
	}
}
