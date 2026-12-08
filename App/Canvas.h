// System Sound for Windows: drawing of a window with Direct2D and DirectWrite, in DIPs.
#pragma once

#include "Common.h"

#include <d2d1.h>
#include <dwrite.h>
#include <map>
#include <tuple>

namespace ss
{
	enum class Align { Left, Center, Right };

	class Canvas
	{
	public:
		~Canvas();
		void attach(HWND window);
		void resize();
		void discard();
		// Starts a frame; false when nothing can be drawn now.
		bool begin(uint32_t background);
		void end();
		float scale() const { return dpi / 96.0f; }
		HWND window() const { return hwnd; }

		void fill(D2D1_RECT_F rect, uint32_t rgb, float alpha = 1.0f);
		void fillRound(D2D1_RECT_F rect, float radius, uint32_t rgb, float alpha = 1.0f);
		void strokeRound(D2D1_RECT_F rect, float radius, uint32_t rgb, float width = 1.0f, float alpha = 1.0f);
		void fillCircle(float x, float y, float radius, uint32_t rgb, float alpha = 1.0f);
		void strokeCircle(float x, float y, float radius, uint32_t rgb, float width = 1.0f, float alpha = 1.0f);
		void line(float x1, float y1, float x2, float y2, uint32_t rgb, float width = 1.0f, float alpha = 1.0f, bool dashed = false);
		// Polyline through points; with `baseline` >= 0 the area down/up to it is filled too.
		void polyline(const std::vector<D2D1_POINT_2F>& points, uint32_t rgb, float width, float alpha = 1.0f);
		void area(const std::vector<D2D1_POINT_2F>& points, float baseline, uint32_t rgb, float alpha);
		void text(const std::wstring& text, D2D1_RECT_F rect, float size, uint32_t rgb, Align align = Align::Left,
			DWRITE_FONT_WEIGHT weight = DWRITE_FONT_WEIGHT_NORMAL, float alpha = 1.0f);
		float textWidth(const std::wstring& text, float size, DWRITE_FONT_WEIGHT weight = DWRITE_FONT_WEIGHT_NORMAL);
		// Wrapped text from the top of the rectangle, and the height it needs at a width.
		void paragraph(const std::wstring& text, D2D1_RECT_F rect, float size, uint32_t rgb);
		float paragraphHeight(const std::wstring& text, float width, float size);
		ID2D1RenderTarget* target() { return renderTarget; }

		static ID2D1Factory* factory();
		static IDWriteFactory* writer();

	private:
		IDWriteTextFormat* format(float size, DWRITE_FONT_WEIGHT weight, Align align);
		ID2D1SolidColorBrush* brush(uint32_t rgb, float alpha);
		ID2D1StrokeStyle* dash();

		HWND hwnd = nullptr;
		float dpi = 96.0f;
		ID2D1HwndRenderTarget* renderTarget = nullptr;
		ID2D1SolidColorBrush* solid = nullptr;
		ID2D1StrokeStyle* dashStyle = nullptr;
		std::map<std::tuple<int, int, int>, IDWriteTextFormat*> formats;
	};

	inline D2D1_RECT_F rect(float x, float y, float width, float height) { return D2D1::RectF(x, y, x + width, y + height); }
	inline bool inside(const D2D1_RECT_F& r, float x, float y) { return x >= r.left && x < r.right && y >= r.top && y < r.bottom; }
}
