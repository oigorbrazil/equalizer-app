#include "Dialog.h"
#include "Widgets.h"

#include <commctrl.h>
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
}
