#include "Canvas.h"

#pragma comment(lib, "d2d1.lib")
#pragma comment(lib, "dwrite.lib")

namespace ss
{
	namespace
	{
		template <class T> void release(T*& pointer)
		{
			if (pointer) {
				pointer->Release();
				pointer = nullptr;
			}
		}

		D2D1_COLOR_F colorOf(uint32_t rgb, float alpha)
		{
			return D2D1::ColorF(((rgb >> 16) & 0xFF) / 255.0f, ((rgb >> 8) & 0xFF) / 255.0f, (rgb & 0xFF) / 255.0f, alpha);
		}
	}

	ID2D1Factory* Canvas::factory()
	{
		static ID2D1Factory* instance = [] {
			ID2D1Factory* created = nullptr;
			D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, &created);
			return created;
		}();
		return instance;
	}

	IDWriteFactory* Canvas::writer()
	{
		static IDWriteFactory* instance = [] {
			IDWriteFactory* created = nullptr;
			DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory), reinterpret_cast<IUnknown**>(&created));
			return created;
		}();
		return instance;
	}

	Canvas::~Canvas()
	{
		discard();
		for (auto& entry : formats)
			entry.second->Release();
		release(dashStyle);
	}

	void Canvas::attach(HWND window)
	{
		hwnd = window;
	}

	void Canvas::discard()
	{
		release(solid);
		release(renderTarget);
	}

	void Canvas::resize()
	{
		if (!renderTarget)
			return;
		RECT client;
		GetClientRect(hwnd, &client);
		renderTarget->Resize(D2D1::SizeU(client.right, client.bottom));
		const float current = static_cast<float>(GetDpiForWindow(hwnd));
		if (current != dpi) {
			dpi = current;
			renderTarget->SetDpi(dpi, dpi);
		}
	}

	bool Canvas::begin(uint32_t background)
	{
		if (!renderTarget) {
			RECT client;
			GetClientRect(hwnd, &client);
			dpi = static_cast<float>(GetDpiForWindow(hwnd));
			const auto properties = D2D1::RenderTargetProperties(D2D1_RENDER_TARGET_TYPE_DEFAULT,
				D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED), dpi, dpi);
			if (FAILED(factory()->CreateHwndRenderTarget(properties,
					D2D1::HwndRenderTargetProperties(hwnd, D2D1::SizeU(client.right, client.bottom)), &renderTarget)))
				return false;
			renderTarget->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
			renderTarget->CreateSolidColorBrush(colorOf(0, 1), &solid);
		}
		renderTarget->BeginDraw();
		renderTarget->Clear(colorOf(background, 1));
		return true;
	}

	void Canvas::end()
	{
		if (renderTarget && renderTarget->EndDraw() == D2DERR_RECREATE_TARGET)
			discard();
	}

	ID2D1SolidColorBrush* Canvas::brush(uint32_t rgb, float alpha)
	{
		solid->SetColor(colorOf(rgb, alpha));
		return solid;
	}

	ID2D1StrokeStyle* Canvas::dash()
	{
		if (!dashStyle) {
			const float dashes[] = {2.0f, 3.0f};
			factory()->CreateStrokeStyle(D2D1::StrokeStyleProperties(D2D1_CAP_STYLE_FLAT, D2D1_CAP_STYLE_FLAT, D2D1_CAP_STYLE_FLAT,
				D2D1_LINE_JOIN_MITER, 10.0f, D2D1_DASH_STYLE_CUSTOM, 0.0f), dashes, 2, &dashStyle);
		}
		return dashStyle;
	}

	void Canvas::fill(D2D1_RECT_F r, uint32_t rgb, float alpha) { renderTarget->FillRectangle(r, brush(rgb, alpha)); }

	void Canvas::fillRound(D2D1_RECT_F r, float radius, uint32_t rgb, float alpha)
	{
		renderTarget->FillRoundedRectangle(D2D1::RoundedRect(r, radius, radius), brush(rgb, alpha));
	}

	void Canvas::strokeRound(D2D1_RECT_F r, float radius, uint32_t rgb, float width, float alpha)
	{
		const float half = width / 2;
		renderTarget->DrawRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(r.left + half, r.top + half, r.right - half, r.bottom - half),
			radius, radius), brush(rgb, alpha), width);
	}

	void Canvas::fillCircle(float x, float y, float radius, uint32_t rgb, float alpha)
	{
		renderTarget->FillEllipse(D2D1::Ellipse(D2D1::Point2F(x, y), radius, radius), brush(rgb, alpha));
	}

	void Canvas::strokeCircle(float x, float y, float radius, uint32_t rgb, float width, float alpha)
	{
		renderTarget->DrawEllipse(D2D1::Ellipse(D2D1::Point2F(x, y), radius, radius), brush(rgb, alpha), width);
	}

	void Canvas::line(float x1, float y1, float x2, float y2, uint32_t rgb, float width, float alpha, bool dashed)
	{
		renderTarget->DrawLine(D2D1::Point2F(x1, y1), D2D1::Point2F(x2, y2), brush(rgb, alpha), width, dashed ? dash() : nullptr);
	}

	void Canvas::polyline(const std::vector<D2D1_POINT_2F>& points, uint32_t rgb, float width, float alpha)
	{
		if (points.size() < 2)
			return;
		ID2D1PathGeometry* path = nullptr;
		ID2D1GeometrySink* sink = nullptr;
		if (FAILED(factory()->CreatePathGeometry(&path)) || FAILED(path->Open(&sink))) {
			release(path);
			return;
		}
		sink->BeginFigure(points.front(), D2D1_FIGURE_BEGIN_HOLLOW);
		sink->AddLines(points.data() + 1, static_cast<UINT32>(points.size() - 1));
		sink->EndFigure(D2D1_FIGURE_END_OPEN);
		sink->Close();
		ID2D1StrokeStyle* round = nullptr;
		factory()->CreateStrokeStyle(D2D1::StrokeStyleProperties(D2D1_CAP_STYLE_ROUND, D2D1_CAP_STYLE_ROUND, D2D1_CAP_STYLE_ROUND,
			D2D1_LINE_JOIN_ROUND), nullptr, 0, &round);
		renderTarget->DrawGeometry(path, brush(rgb, alpha), width, round);
		release(round);
		release(sink);
		release(path);
	}

	void Canvas::area(const std::vector<D2D1_POINT_2F>& points, float baseline, uint32_t rgb, float alpha)
	{
		if (points.size() < 2)
			return;
		ID2D1PathGeometry* path = nullptr;
		ID2D1GeometrySink* sink = nullptr;
		if (FAILED(factory()->CreatePathGeometry(&path)) || FAILED(path->Open(&sink))) {
			release(path);
			return;
		}
		sink->BeginFigure(D2D1::Point2F(points.front().x, baseline), D2D1_FIGURE_BEGIN_FILLED);
		sink->AddLines(points.data(), static_cast<UINT32>(points.size()));
		sink->AddLine(D2D1::Point2F(points.back().x, baseline));
		sink->EndFigure(D2D1_FIGURE_END_CLOSED);
		sink->Close();
		renderTarget->FillGeometry(path, brush(rgb, alpha));
		release(sink);
		release(path);
	}

	IDWriteTextFormat* Canvas::format(float size, DWRITE_FONT_WEIGHT weight, Align align)
	{
		const auto key = std::make_tuple(static_cast<int>(size * 10), static_cast<int>(weight), static_cast<int>(align));
		const auto found = formats.find(key);
		if (found != formats.end())
			return found->second;
		IDWriteTextFormat* created = nullptr;
		writer()->CreateTextFormat(L"Segoe UI", nullptr, weight, DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, size,
			portuguese ? L"pt-br" : L"en-us", &created);
		if (!created)
			return nullptr;
		created->SetTextAlignment(align == Align::Left ? DWRITE_TEXT_ALIGNMENT_LEADING
			: align == Align::Center ? DWRITE_TEXT_ALIGNMENT_CENTER : DWRITE_TEXT_ALIGNMENT_TRAILING);
		created->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
		created->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
		DWRITE_TRIMMING trimming{DWRITE_TRIMMING_GRANULARITY_CHARACTER, 0, 0};
		IDWriteInlineObject* ellipsis = nullptr;
		writer()->CreateEllipsisTrimmingSign(created, &ellipsis);
		created->SetTrimming(&trimming, ellipsis);
		release(ellipsis);
		formats[key] = created;
		return created;
	}

	void Canvas::text(const std::wstring& value, D2D1_RECT_F r, float size, uint32_t rgb, Align align, DWRITE_FONT_WEIGHT weight, float alpha)
	{
		if (value.empty())
			return;
		if (IDWriteTextFormat* f = format(size, weight, align))
			renderTarget->DrawTextW(value.c_str(), static_cast<UINT32>(value.size()), f, r, brush(rgb, alpha), D2D1_DRAW_TEXT_OPTIONS_CLIP);
	}

	float Canvas::textWidth(const std::wstring& value, float size, DWRITE_FONT_WEIGHT weight)
	{
		IDWriteTextFormat* f = format(size, weight, Align::Left);
		IDWriteTextLayout* layout = nullptr;
		if (!f || FAILED(writer()->CreateTextLayout(value.c_str(), static_cast<UINT32>(value.size()), f, 10000, 100, &layout)))
			return 0;
		DWRITE_TEXT_METRICS metrics{};
		layout->GetMetrics(&metrics);
		layout->Release();
		return metrics.widthIncludingTrailingWhitespace;
	}

	namespace
	{
		IDWriteTextLayout* wrappedLayout(const std::wstring& value, float width, float size)
		{
			IDWriteTextFormat* format = nullptr;
			Canvas::writer()->CreateTextFormat(L"Segoe UI", nullptr, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL,
				size, portuguese ? L"pt-br" : L"en-us", &format);
			if (!format)
				return nullptr;
			format->SetWordWrapping(DWRITE_WORD_WRAPPING_WRAP);
			IDWriteTextLayout* layout = nullptr;
			Canvas::writer()->CreateTextLayout(value.c_str(), static_cast<UINT32>(value.size()), format, width, 10000, &layout);
			format->Release();
			if (layout)
				layout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, size * 1.45f, size * 1.1f);
			return layout;
		}
	}

	void Canvas::paragraph(const std::wstring& value, D2D1_RECT_F r, float size, uint32_t rgb)
	{
		if (IDWriteTextLayout* layout = wrappedLayout(value, r.right - r.left, size)) {
			renderTarget->DrawTextLayout(D2D1::Point2F(r.left, r.top), layout, brush(rgb, 1));
			layout->Release();
		}
	}

	float Canvas::paragraphHeight(const std::wstring& value, float width, float size)
	{
		float height = 0;
		if (IDWriteTextLayout* layout = wrappedLayout(value, width, size)) {
			DWRITE_TEXT_METRICS metrics{};
			layout->GetMetrics(&metrics);
			height = metrics.height;
			layout->Release();
		}
		return height;
	}
}
