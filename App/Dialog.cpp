#include "Dialog.h"
#include "Widgets.h"

#include <algorithm>
#include <cmath>
#include <commctrl.h>
#include <cwctype>
#include <map>

#pragma comment(lib, "comctl32.lib")

namespace ss
{
	namespace
	{
		LRESULT CALLBACK textBoxProc(HWND box, UINT message, WPARAM wParam, LPARAM lParam, UINT_PTR, DWORD_PTR)
		{
			if (message == WM_GETDLGCODE)
				return DLGC_WANTALLKEYS | DefSubclassProc(box, message, wParam, lParam);
			if (message == WM_KEYDOWN && (wParam == VK_RETURN || wParam == VK_ESCAPE || wParam == VK_TAB)) {
				const WPARAM code = wParam == VK_RETURN ? 1 : wParam == VK_ESCAPE ? 0 : (GetKeyState(VK_SHIFT) < 0 ? 3 : 2);
				PostMessageW(GetParent(box), WM_APP_EDIT, code, reinterpret_cast<LPARAM>(box));
				return 0;
			}
			if (message == WM_CHAR && (wParam == VK_RETURN || wParam == VK_ESCAPE || wParam == VK_TAB))
				return 0;
			return DefSubclassProc(box, message, wParam, lParam);
		}

		HFONT fontFor(float scale)
		{
			static std::map<int, HFONT> fonts;
			const int height = -static_cast<int>(std::lround(13.5f * scale));
			auto& font = fonts[height];
			if (!font)
				font = CreateFontW(height, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
					CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
			return font;
		}

		struct DialogState
		{
			std::wstring title, message, action;
			bool danger = false, hasText = false, cancel = true;
			std::wstring* text = nullptr;
			Canvas canvas;
			HWND box = nullptr;
			int hover = 0;		// 1 action, 2 cancel, 3 close
			bool done = false, accepted = false;
			float width = 440, height = 200, messageHeight = 0;
			D2D1_RECT_F actionButton{}, cancelButton{}, closeButton{}, field{};
		};

		void layout(DialogState& s)
		{
			s.messageHeight = s.message.empty() ? 0 : s.canvas.paragraphHeight(s.message, s.width - 48, 13.5f);
			float y = 64 + s.messageHeight + (s.message.empty() ? 0 : 14);
			if (s.hasText) {
				s.field = rect(24, y, s.width - 48, 38);
				y += 38 + 22;
			} else {
				y += 10;
			}
			s.height = y + 36 + 22;
			s.actionButton = rect(s.width - 24 - 120, y, 120, 36);
			s.cancelButton = rect(s.width - 24 - 120 - 10 - 110, y, 110, 36);
			s.closeButton = rect(s.width - 46, 12, 32, 30);
		}

		void paint(DialogState& s)
		{
			Canvas& c = s.canvas;
			if (!c.begin(color::window))
				return;
			c.text(s.title, rect(24, 12, s.width - 90, 34), 15, color::text, Align::Left, DWRITE_FONT_WEIGHT_SEMI_BOLD);
			drawCloseGlyph(c, s.closeButton, s.hover == 3);
			if (!s.message.empty())
				c.paragraph(s.message, rect(24, 58, s.width - 48, s.messageHeight + 10), 13.5f, color::muted);
			if (s.hasText) {
				c.fillRound(s.field, 7, color::raised);
				c.strokeRound(s.field, 7, accent, 1.2f, 0.8f);
			}
			drawButton(c, s.actionButton, s.action, s.danger ? ButtonKind::Danger : ButtonKind::Primary, s.hover == 1);
			if (s.cancel)
				drawButton(c, s.cancelButton, T(L"Cancelar", L"Cancel"), ButtonKind::Secondary, s.hover == 2);
			c.end();
		}

		void finish(DialogState& s, bool accepted)
		{
			if (accepted && s.hasText && s.box) {
				const int length = GetWindowTextLengthW(s.box);
				std::wstring value(static_cast<size_t>(length), L'\0');
				GetWindowTextW(s.box, value.data(), length + 1);
				*s.text = value;
			}
			s.accepted = accepted;
			s.done = true;
		}

		LRESULT CALLBACK dialogProc(HWND window, UINT message, WPARAM wParam, LPARAM lParam)
		{
			auto* s = reinterpret_cast<DialogState*>(GetWindowLongPtrW(window, GWLP_USERDATA));
			if (!s)
				return DefWindowProcW(window, message, wParam, lParam);
			LRESULT result = 0;
			if (frameMessage(window, message, wParam, lParam, result, 52, 56))
				return result;
			const float scale = s->canvas.scale();
			switch (message) {
			case WM_PAINT: {
				PAINTSTRUCT ps;
				BeginPaint(window, &ps);
				paint(*s);
				EndPaint(window, &ps);
				return 0;
			}
			case WM_ERASEBKGND:
				return 1;
			case WM_CTLCOLOREDIT:
				return textBoxColors(reinterpret_cast<HDC>(wParam));
			case WM_MOUSEMOVE: {
				const float x = GET_X_LPARAM(lParam) / scale, y = GET_Y_LPARAM(lParam) / scale;
				const int over = inside(s->actionButton, x, y) ? 1 : (s->cancel && inside(s->cancelButton, x, y)) ? 2 : inside(s->closeButton, x, y) ? 3 : 0;
				if (over != s->hover) {
					s->hover = over;
					InvalidateRect(window, nullptr, FALSE);
				}
				TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, window, 0};
				TrackMouseEvent(&track);
				return 0;
			}
			case WM_MOUSELEAVE:
				s->hover = 0;
				InvalidateRect(window, nullptr, FALSE);
				return 0;
			case WM_LBUTTONUP: {
				const float x = GET_X_LPARAM(lParam) / scale, y = GET_Y_LPARAM(lParam) / scale;
				if (inside(s->actionButton, x, y))
					finish(*s, true);
				else if ((s->cancel && inside(s->cancelButton, x, y)) || inside(s->closeButton, x, y))
					finish(*s, false);
				return 0;
			}
			case WM_APP_EDIT:
				if (wParam == 1 || wParam == 0)
					finish(*s, wParam == 1);
				return 0;
			case WM_KEYDOWN:
				if (wParam == VK_RETURN)
					finish(*s, true);
				else if (wParam == VK_ESCAPE)
					finish(*s, false);
				return 0;
			case WM_CLOSE:
				finish(*s, false);
				return 0;
			}
			return DefWindowProcW(window, message, wParam, lParam);
		}

		bool run(HWND owner, DialogState& s)
		{
			static bool registered = false;
			if (!registered) {
				WNDCLASSEXW windowClass{sizeof(windowClass)};
				windowClass.lpfnWndProc = dialogProc;
				windowClass.hInstance = GetModuleHandleW(nullptr);
				windowClass.hCursor = LoadCursorW(nullptr, IDC_ARROW);
				windowClass.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(1));
				windowClass.lpszClassName = L"SystemSoundDialog";
				RegisterClassExW(&windowClass);
				registered = true;
			}
			HWND window = CreateWindowExW(WS_EX_DLGMODALFRAME, L"SystemSoundDialog", s.title.c_str(), WS_POPUP | WS_CAPTION | WS_SYSMENU | WS_CLIPCHILDREN,
				0, 0, 10, 10, owner, nullptr, GetModuleHandleW(nullptr), nullptr);
			if (!window)
				return false;
			SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(&s));
			s.canvas.attach(window);
			setupFrame(window);
			layout(s);
			const float scale = static_cast<float>(GetDpiForWindow(window)) / 96.0f;
			const int width = static_cast<int>(s.width * scale), height = static_cast<int>(s.height * scale);
			RECT area{};
			if (owner && IsWindowVisible(owner) && !IsIconic(owner))
				GetWindowRect(owner, &area);
			else
				SystemParametersInfoW(SPI_GETWORKAREA, 0, &area, 0);
			SetWindowPos(window, nullptr, (area.left + area.right - width) / 2, (area.top + area.bottom - height) / 2, width, height, SWP_NOZORDER);
			if (s.hasText) {
				s.box = createTextBox(window, scale);
				SetWindowTextW(s.box, s.text->c_str());
				SetWindowPos(s.box, nullptr, static_cast<int>((s.field.left + 12) * scale), static_cast<int>((s.field.top + 9) * scale),
					static_cast<int>((s.field.right - s.field.left - 24) * scale), static_cast<int>(21 * scale), SWP_NOZORDER);
			}
			const bool ownerEnabled = owner && IsWindowEnabled(owner);
			if (ownerEnabled)
				EnableWindow(owner, FALSE);
			ShowWindow(window, SW_SHOW);
			SetForegroundWindow(window);
			if (s.box) {
				SetFocus(s.box);
				SendMessageW(s.box, EM_SETSEL, 0, -1);
			} else {
				SetFocus(window);
			}
			MSG message;
			while (!s.done) {
				const BOOL got = GetMessageW(&message, nullptr, 0, 0);
				if (got <= 0) {
					PostQuitMessage(static_cast<int>(message.wParam));
					break;
				}
				TranslateMessage(&message);
				DispatchMessageW(&message);
			}
			if (ownerEnabled)
				EnableWindow(owner, TRUE);
			SetWindowLongPtrW(window, GWLP_USERDATA, 0);
			DestroyWindow(window);
			if (owner && IsWindowVisible(owner))
				SetForegroundWindow(owner);
			return s.accepted;
		}
	}

	HWND createTextBox(HWND parent, float scale)
	{
		HWND box = CreateWindowExW(0, L"EDIT", L"", WS_CHILD | WS_VISIBLE | ES_AUTOHSCROLL, 0, 0, 10, 10, parent, nullptr, GetModuleHandleW(nullptr), nullptr);
		SendMessageW(box, WM_SETFONT, reinterpret_cast<WPARAM>(fontFor(scale)), TRUE);
		SendMessageW(box, EM_SETMARGINS, EC_LEFTMARGIN | EC_RIGHTMARGIN, 0);
		SetWindowSubclass(box, textBoxProc, 1, 0);
		return box;
	}

	HBRUSH textBoxBrush()
	{
		static HBRUSH brush = CreateSolidBrush(RGB((color::raised >> 16) & 0xFF, (color::raised >> 8) & 0xFF, color::raised & 0xFF));
		return brush;
	}

	LRESULT textBoxColors(HDC dc)
	{
		SetTextColor(dc, RGB((color::text >> 16) & 0xFF, (color::text >> 8) & 0xFF, color::text & 0xFF));
		SetBkColor(dc, RGB((color::raised >> 16) & 0xFF, (color::raised >> 8) & 0xFF, color::raised & 0xFF));
		return reinterpret_cast<LRESULT>(textBoxBrush());
	}

	void inform(HWND owner, const std::wstring& title, const std::wstring& message)
	{
		DialogState s;
		s.title = title;
		s.message = message;
		s.action = L"OK";
		s.cancel = false;
		run(owner, s);
	}

	bool confirm(HWND owner, const std::wstring& title, const std::wstring& message, const std::wstring& action, bool danger)
	{
		DialogState s;
		s.title = title;
		s.message = message;
		s.action = action;
		s.danger = danger;
		return run(owner, s);
	}

	bool askText(HWND owner, const std::wstring& title, const std::wstring& message, std::wstring& text, const std::wstring& action)
	{
		DialogState s;
		s.title = title;
		s.message = message;
		s.action = action;
		s.hasText = true;
		s.text = &text;
		return run(owner, s);
	}

	// ---- color picker ----

	namespace
	{
		struct Hsv { float h = 0, s = 0, v = 1; };	// hue 0..360, saturation and value 0..1

		uint32_t rgbOf(const Hsv& c)
		{
			const float h = std::fmod(c.h < 0 ? c.h + 360 : c.h, 360.0f) / 60.0f;
			const float chroma = c.v * c.s, x = chroma * (1 - std::abs(std::fmod(h, 2.0f) - 1)), m = c.v - chroma;
			float r = 0, g = 0, b = 0;
			switch (static_cast<int>(h)) {
			case 0: r = chroma, g = x; break;
			case 1: r = x, g = chroma; break;
			case 2: g = chroma, b = x; break;
			case 3: g = x, b = chroma; break;
			case 4: r = x, b = chroma; break;
			default: r = chroma, b = x; break;
			}
			const auto byte = [m](float v) { return static_cast<uint32_t>(std::lround(std::clamp(v + m, 0.0f, 1.0f) * 255)); };
			return (byte(r) << 16) | (byte(g) << 8) | byte(b);
		}

		Hsv hsvOf(uint32_t rgb, float keepHue)
		{
			const float r = ((rgb >> 16) & 0xFF) / 255.0f, g = ((rgb >> 8) & 0xFF) / 255.0f, b = (rgb & 0xFF) / 255.0f;
			const float high = std::max({r, g, b}), low = std::min({r, g, b}), delta = high - low;
			Hsv c;
			c.v = high;
			c.s = high > 0 ? delta / high : 0;
			if (delta <= 0)
				c.h = keepHue;		// greys have no hue: keep the one on the bar
			else if (high == r)
				c.h = 60 * std::fmod((g - b) / delta + 6, 6.0f);
			else if (high == g)
				c.h = 60 * ((b - r) / delta + 2);
			else
				c.h = 60 * ((r - g) / delta + 4);
			return c;
		}

		std::wstring hexOf(uint32_t rgb)
		{
			wchar_t text[16];
			swprintf_s(text, L"#%06X", rgb & 0xFFFFFF);
			return text;
		}

		bool parseHex(std::wstring text, uint32_t& rgb)
		{
			text.erase(std::remove_if(text.begin(), text.end(), [](wchar_t ch) { return ch == L'#' || iswspace(ch); }), text.end());
			if (text.size() == 3)
				text = {text[0], text[0], text[1], text[1], text[2], text[2]};
			if (text.size() != 6 || !std::all_of(text.begin(), text.end(), [](wchar_t ch) { return iswxdigit(ch) != 0; }))
				return false;
			rgb = static_cast<uint32_t>(std::wcstoul(text.c_str(), nullptr, 16));
			return true;
		}

		const uint32_t suggestions[] = {0xE8E8E8, 0xB8C0CC, 0xF5C542, 0xFFA94D, 0xFF7A59, 0xFF6B8B,
			0xE879F9, 0x8F7BFF, 0x4C9EFF, 0x4CC9F0, 0x2EC4B6, 0x2FD6A8, 0x8BD346, 0xC9E265};

		struct PickerState
		{
			Canvas canvas;
			HWND box = nullptr;
			uint32_t original = 0, rgb = 0;
			Hsv hsv;
			int drag = 0;		// 1 square, 2 hue bar
			int hover = 0;		// 1 apply, 2 cancel, 3 close, 10+ suggestion
			bool done = false, accepted = false, typing = false;
			static constexpr float width = 420, height = 506;
			const D2D1_RECT_F square = rect(24, 64, 372, 196);
			const D2D1_RECT_F hueBar = rect(24, 276, 372, 14);
			const D2D1_RECT_F preview = rect(24, 312, 96, 40);
			const D2D1_RECT_F field = rect(136, 312, 132, 40);
			const D2D1_RECT_F closeButton = rect(width - 46, 12, 32, 30);
			const D2D1_RECT_F applyButton = rect(width - 24 - 120, height - 58, 120, 36);
			const D2D1_RECT_F cancelButton = rect(width - 24 - 120 - 10 - 110, height - 58, 110, 36);
		};

		// the suggestions, on one row under the code
		D2D1_RECT_F suggestionRect(int i) { return rect(24 + i * 26.7f, 404, 24, 24); }

		void fillGradient(Canvas& c, D2D1_RECT_F r, float radius, const std::vector<std::pair<float, D2D1_COLOR_F>>& stops, D2D1_POINT_2F from, D2D1_POINT_2F to)
		{
			auto* target = c.target();
			std::vector<D2D1_GRADIENT_STOP> list;
			for (const auto& [position, color] : stops)
				list.push_back({position, color});
			ID2D1GradientStopCollection* collection = nullptr;
			if (FAILED(target->CreateGradientStopCollection(list.data(), static_cast<UINT32>(list.size()), &collection)))
				return;
			ID2D1LinearGradientBrush* brush = nullptr;
			if (SUCCEEDED(target->CreateLinearGradientBrush(D2D1::LinearGradientBrushProperties(from, to), collection, &brush))) {
				target->FillRoundedRectangle(D2D1::RoundedRect(r, radius, radius), brush);
				brush->Release();
			}
			collection->Release();
		}

		D2D1_COLOR_F colorF(uint32_t rgb, float alpha = 1)
		{
			return D2D1::ColorF(((rgb >> 16) & 0xFF) / 255.0f, ((rgb >> 8) & 0xFF) / 255.0f, (rgb & 0xFF) / 255.0f, alpha);
		}

		void paintPicker(PickerState& s)
		{
			Canvas& c = s.canvas;
			if (!c.begin(color::window))
				return;
			c.text(T(L"Cor personalizada", L"Custom color"), rect(24, 12, s.width - 90, 34), 15, color::text, Align::Left, DWRITE_FONT_WEIGHT_SEMI_BOLD);
			drawCloseGlyph(c, s.closeButton, s.hover == 3);

			// saturation (across) and brightness (down) of the hue on the bar
			const auto& q = s.square;
			c.fillRound(q, 8, rgbOf({s.hsv.h, 1, 1}));
			fillGradient(c, q, 8, {{0.0f, colorF(0xFFFFFF)}, {1.0f, colorF(0xFFFFFF, 0)}}, D2D1::Point2F(q.left, q.top), D2D1::Point2F(q.right, q.top));
			fillGradient(c, q, 8, {{0.0f, colorF(0, 0)}, {1.0f, colorF(0)}}, D2D1::Point2F(q.left, q.top), D2D1::Point2F(q.left, q.bottom));
			c.strokeRound(q, 8, color::line, 1);
			const float px = q.left + s.hsv.s * (q.right - q.left), py = q.top + (1 - s.hsv.v) * (q.bottom - q.top);
			c.strokeCircle(px, py, 8, 0x000000, 3, 0.35f);
			c.strokeCircle(px, py, 8, 0xFFFFFF, 2);
			c.fillCircle(px, py, 6, s.rgb);

			// hue
			const auto& h = s.hueBar;
			std::vector<std::pair<float, D2D1_COLOR_F>> hues;
			for (int i = 0; i <= 6; ++i)
				hues.push_back({i / 6.0f, colorF(rgbOf({i * 60.0f, 1, 1}))});
			fillGradient(c, h, 7, hues, D2D1::Point2F(h.left, h.top), D2D1::Point2F(h.right, h.top));
			const float hx = h.left + s.hsv.h / 360 * (h.right - h.left), hy = (h.top + h.bottom) / 2;
			c.fillCircle(hx, hy, 10, 0x000000, 0.35f);
			c.fillCircle(hx, hy, 9, 0xFFFFFF);
			c.fillCircle(hx, hy, 6.5f, rgbOf({s.hsv.h, 1, 1}));

			// before and after, and the hexadecimal code
			const auto& p = s.preview;
			const float middle = (p.left + p.right) / 2;
			c.fillRound(p, 8, s.original);
			c.fillRound(D2D1::RectF(middle, p.top, p.right, p.bottom), 8, s.rgb);
			c.fill(D2D1::RectF(middle, p.top, middle + 8, p.bottom), s.rgb);
			c.strokeRound(p, 8, color::line, 1);
			c.text(T(L"atual", L"current"), rect(p.left, p.bottom + 4, middle - p.left, 16), 10.5f, color::faint, Align::Center);
			c.text(T(L"nova", L"new"), rect(middle, p.bottom + 4, p.right - middle, 16), 10.5f, color::faint, Align::Center);
			c.fillRound(s.field, 7, color::raised);
			c.strokeRound(s.field, 7, s.typing ? s.rgb : color::line, s.typing ? 1.4f : 1, s.typing ? 0.9f : 1);
			c.text(T(L"Código hexadecimal", L"Hexadecimal code"), rect(s.field.right + 14, s.field.top, 140, s.field.bottom - s.field.top), 12, color::faint);

			// suggestions
			c.text(T(L"Sugestões", L"Suggestions"), rect(24, 380, 200, 18), 12, color::muted);
			for (int i = 0; i < static_cast<int>(std::size(suggestions)); ++i) {
				const auto r = suggestionRect(i);
				const float cx = (r.left + r.right) / 2, cy = (r.top + r.bottom) / 2;
				if (suggestions[i] == s.rgb)
					c.strokeCircle(cx, cy, 12, color::text, 2);
				else if (s.hover == 10 + i)
					c.strokeCircle(cx, cy, 12, color::muted, 1.5f);
				c.fillCircle(cx, cy, 9, suggestions[i]);
			}

			drawButton(c, s.applyButton, T(L"Aplicar", L"Apply"), ButtonKind::Primary, s.hover == 1);
			drawButton(c, s.cancelButton, T(L"Cancelar", L"Cancel"), ButtonKind::Secondary, s.hover == 2);
			c.end();
		}

		void showHex(PickerState& s)
		{
			if (s.box && GetFocus() != s.box)
				SetWindowTextW(s.box, hexOf(s.rgb).c_str());
		}

		void pickAt(PickerState& s, float x, float y)
		{
			if (s.drag == 1) {
				s.hsv.s = std::clamp((x - s.square.left) / (s.square.right - s.square.left), 0.0f, 1.0f);
				s.hsv.v = 1 - std::clamp((y - s.square.top) / (s.square.bottom - s.square.top), 0.0f, 1.0f);
			} else if (s.drag == 2) {
				s.hsv.h = std::clamp((x - s.hueBar.left) / (s.hueBar.right - s.hueBar.left), 0.0f, 1.0f) * 360;
			}
			s.rgb = rgbOf(s.hsv);
			showHex(s);
		}

		void setColor(PickerState& s, uint32_t rgb)
		{
			s.rgb = rgb;
			s.hsv = hsvOf(rgb, s.hsv.h);
		}

		int pickerHover(const PickerState& s, float x, float y)
		{
			if (inside(s.applyButton, x, y))
				return 1;
			if (inside(s.cancelButton, x, y))
				return 2;
			if (inside(s.closeButton, x, y))
				return 3;
			for (int i = 0; i < static_cast<int>(std::size(suggestions)); ++i)
				if (inside(suggestionRect(i), x, y))
					return 10 + i;
			return 0;
		}

		LRESULT CALLBACK pickerProc(HWND window, UINT message, WPARAM wParam, LPARAM lParam)
		{
			auto* s = reinterpret_cast<PickerState*>(GetWindowLongPtrW(window, GWLP_USERDATA));
			if (!s)
				return DefWindowProcW(window, message, wParam, lParam);
			LRESULT result = 0;
			if (frameMessage(window, message, wParam, lParam, result, 52, 56))
				return result;
			const float scale = s->canvas.scale();
			const float x = GET_X_LPARAM(lParam) / scale, y = GET_Y_LPARAM(lParam) / scale;
			switch (message) {
			case WM_PAINT: {
				PAINTSTRUCT ps;
				BeginPaint(window, &ps);
				paintPicker(*s);
				EndPaint(window, &ps);
				return 0;
			}
			case WM_ERASEBKGND:
				return 1;
			case WM_CTLCOLOREDIT:
				return textBoxColors(reinterpret_cast<HDC>(wParam));
			case WM_COMMAND:
				if (reinterpret_cast<HWND>(lParam) == s->box) {
					const int code = HIWORD(wParam);
					if (code == EN_SETFOCUS || code == EN_KILLFOCUS) {
						s->typing = code == EN_SETFOCUS;
						if (!s->typing)
							SetWindowTextW(s->box, hexOf(s->rgb).c_str());
						InvalidateRect(window, nullptr, FALSE);
					} else if (code == EN_CHANGE && GetFocus() == s->box) {
						wchar_t text[32] = L"";
						GetWindowTextW(s->box, text, 32);
						uint32_t typed = 0;
						if (parseHex(text, typed)) {
							setColor(*s, typed);
							InvalidateRect(window, nullptr, FALSE);
						}
					}
				}
				return 0;
			case WM_LBUTTONDOWN:
				SetFocus(window);
				if (inside(s->square, x, y) || inside(D2D1::RectF(s->square.left - 6, s->square.top - 6, s->square.right + 6, s->square.bottom + 6), x, y))
					s->drag = 1;
				else if (inside(D2D1::RectF(s->hueBar.left - 8, s->hueBar.top - 8, s->hueBar.right + 8, s->hueBar.bottom + 8), x, y))
					s->drag = 2;
				if (s->drag) {
					SetCapture(window);
					pickAt(*s, x, y);
					InvalidateRect(window, nullptr, FALSE);
				}
				return 0;
			case WM_MOUSEMOVE: {
				if (s->drag) {
					pickAt(*s, x, y);
					InvalidateRect(window, nullptr, FALSE);
					return 0;
				}
				const int over = pickerHover(*s, x, y);
				if (over != s->hover) {
					s->hover = over;
					InvalidateRect(window, nullptr, FALSE);
				}
				const bool hand = inside(s->square, x, y) || inside(s->hueBar, x, y) || over >= 10;
				SetCursor(LoadCursorW(nullptr, hand ? IDC_HAND : IDC_ARROW));
				TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, window, 0};
				TrackMouseEvent(&track);
				return 0;
			}
			case WM_SETCURSOR:
				if (LOWORD(lParam) == HTCLIENT)
					return TRUE;	// set on mouse move
				break;
			case WM_MOUSELEAVE:
				s->hover = 0;
				InvalidateRect(window, nullptr, FALSE);
				return 0;
			case WM_LBUTTONUP:
				if (s->drag) {
					s->drag = 0;
					ReleaseCapture();
					return 0;
				}
				if (const int over = pickerHover(*s, x, y); over == 1) {
					s->accepted = s->done = true;
				} else if (over == 2 || over == 3) {
					s->done = true;
				} else if (over >= 10) {
					setColor(*s, suggestions[over - 10]);
					showHex(*s);
					InvalidateRect(window, nullptr, FALSE);
				}
				return 0;
			case WM_CAPTURECHANGED:
				s->drag = 0;
				return 0;
			case WM_APP_EDIT:		// Enter, Esc or Tab in the hexadecimal box
				if (wParam == 1)
					s->accepted = s->done = true;
				else if (wParam == 0)
					s->done = true;
				else
					SetFocus(window);
				return 0;
			case WM_KEYDOWN:
				if (wParam == VK_RETURN)
					s->accepted = s->done = true;
				else if (wParam == VK_ESCAPE)
					s->done = true;
				return 0;
			case WM_CLOSE:
				s->done = true;
				return 0;
			}
			return DefWindowProcW(window, message, wParam, lParam);
		}
	}

	bool pickColor(HWND owner, uint32_t& rgb)
	{
		static bool registered = false;
		if (!registered) {
			WNDCLASSEXW windowClass{sizeof(windowClass)};
			windowClass.lpfnWndProc = pickerProc;
			windowClass.hInstance = GetModuleHandleW(nullptr);
			windowClass.hCursor = LoadCursorW(nullptr, IDC_ARROW);
			windowClass.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(1));
			windowClass.lpszClassName = L"SystemSoundColorPicker";
			RegisterClassExW(&windowClass);
			registered = true;
		}
		PickerState s;
		s.original = rgb & 0xFFFFFF;
		setColor(s, s.original);
		HWND window = CreateWindowExW(WS_EX_DLGMODALFRAME, L"SystemSoundColorPicker", T(L"Cor personalizada", L"Custom color"),
			WS_POPUP | WS_CAPTION | WS_SYSMENU | WS_CLIPCHILDREN, 0, 0, 10, 10, owner, nullptr, GetModuleHandleW(nullptr), nullptr);
		if (!window)
			return false;
		SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(&s));
		s.canvas.attach(window);
		setupFrame(window);
		const float scale = static_cast<float>(GetDpiForWindow(window)) / 96.0f;
		const int width = static_cast<int>(s.width * scale), height = static_cast<int>(s.height * scale);
		RECT area{};
		if (owner && IsWindowVisible(owner) && !IsIconic(owner))
			GetWindowRect(owner, &area);
		else
			SystemParametersInfoW(SPI_GETWORKAREA, 0, &area, 0);
		SetWindowPos(window, nullptr, (area.left + area.right - width) / 2, (area.top + area.bottom - height) / 2, width, height, SWP_NOZORDER);
		s.box = createTextBox(window, scale);
		SendMessageW(s.box, EM_SETLIMITTEXT, 7, 0);
		SetWindowTextW(s.box, hexOf(s.rgb).c_str());
		SetWindowPos(s.box, nullptr, static_cast<int>((s.field.left + 12) * scale), static_cast<int>((s.field.top + 10) * scale),
			static_cast<int>((s.field.right - s.field.left - 24) * scale), static_cast<int>(21 * scale), SWP_NOZORDER);

		const bool ownerEnabled = owner && IsWindowEnabled(owner);
		if (ownerEnabled)
			EnableWindow(owner, FALSE);
		ShowWindow(window, SW_SHOW);
		SetForegroundWindow(window);
		SetFocus(window);
		MSG message;
		while (!s.done) {
			const BOOL got = GetMessageW(&message, nullptr, 0, 0);
			if (got <= 0) {
				PostQuitMessage(static_cast<int>(message.wParam));
				break;
			}
			TranslateMessage(&message);
			DispatchMessageW(&message);
		}
		if (ownerEnabled)
			EnableWindow(owner, TRUE);
		SetWindowLongPtrW(window, GWLP_USERDATA, 0);
		DestroyWindow(window);
		if (owner && IsWindowVisible(owner))
			SetForegroundWindow(owner);
		if (s.accepted)
			rgb = s.rgb;
		return s.accepted;
	}
}
