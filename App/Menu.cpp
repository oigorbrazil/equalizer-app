#include "Menu.h"
#include "Canvas.h"
#include "Widgets.h"

#include <dwmapi.h>

#pragma comment(lib, "dwmapi.lib")

namespace ss
{
	extern uint32_t accent;

	namespace
	{
		constexpr float pad = 6, itemHeight = 30, separatorHeight = 9;

		struct MenuState
		{
			const std::vector<MenuItem>* items = nullptr;
			Canvas canvas;
			std::vector<D2D1_RECT_F> boxes;		// DIPs, one per item
			int hover = -1;
			int result = 0;
			bool done = false;
			bool pressed = false;			// a button went down inside the menu
			ULONGLONG opened = 0;
		};

		bool selectable(const MenuState& state, int index)
		{
			const auto& item = (*state.items)[static_cast<size_t>(index)];
			return item.id != 0 && item.enabled;
		}

		int itemAt(const MenuState& state, float x, float y)
		{
			for (size_t i = 0; i < state.boxes.size(); ++i)
				if (inside(state.boxes[i], x, y) && selectable(state, static_cast<int>(i)))
					return static_cast<int>(i);
			return -1;
		}

		void paint(MenuState& state)
		{
			Canvas& c = state.canvas;
			if (!c.begin(0x1B1D21))
				return;
			for (size_t i = 0; i < state.boxes.size(); ++i) {
				const auto& item = (*state.items)[i];
				const auto& box = state.boxes[i];
				if (item.id == 0) {
					const float y = (box.top + box.bottom) / 2;
					c.line(box.left + 8, y, box.right - 8, y, color::line);
					continue;
				}
				if (static_cast<int>(i) == state.hover)
					c.fillRound(box, 5, color::hover);
				if (item.checked)
					c.fillCircle(box.left + 14, (box.top + box.bottom) / 2, 3.5f, accent);
				const uint32_t ink = item.enabled ? color::text : color::faint;
				float textLeft = box.left + 28;
				if (!item.shape.empty()) {
					drawShape(c, D2D1::RectF(box.left + 26, box.top + 3, box.left + 72, box.bottom - 3), item.shape, item.shapeZero, accent,
						item.enabled ? 1.0f : 0.4f, item.shapeBadge);
					textLeft += 56;
				}
				c.text(item.text, D2D1::RectF(textLeft, box.top, box.right - 10, box.bottom), 13, ink);
				if (!item.detail.empty())
					c.text(item.detail, D2D1::RectF(box.left + 28, box.top, box.right - 12, box.bottom), 12, color::muted, Align::Right);
			}
			c.end();
		}

		LRESULT CALLBACK menuProc(HWND window, UINT message, WPARAM wParam, LPARAM lParam)
		{
			auto* state = reinterpret_cast<MenuState*>(GetWindowLongPtrW(window, GWLP_USERDATA));
			if (!state)
				return DefWindowProcW(window, message, wParam, lParam);
			const float scale = state->canvas.scale();
			switch (message) {
			case WM_PAINT: {
				PAINTSTRUCT ps;
				BeginPaint(window, &ps);
				paint(*state);
				EndPaint(window, &ps);
				return 0;
			}
			case WM_ERASEBKGND:
				return 1;
			case WM_MOUSEMOVE: {
				const int over = itemAt(*state, GET_X_LPARAM(lParam) / scale, GET_Y_LPARAM(lParam) / scale);
				if (over != state->hover) {
					state->hover = over;
					InvalidateRect(window, nullptr, FALSE);
				}
				return 0;
			}
			case WM_LBUTTONDOWN:
				state->pressed = true;
				return 0;
			case WM_LBUTTONUP: {
				// the release of the click that opened the menu is not a choice
				if (!state->pressed && GetTickCount64() - state->opened < 600)
					return 0;
				const int over = itemAt(*state, GET_X_LPARAM(lParam) / scale, GET_Y_LPARAM(lParam) / scale);
				if (over >= 0) {
					state->result = (*state->items)[static_cast<size_t>(over)].id;
					state->done = true;
				}
				return 0;
			}
			case WM_RBUTTONUP:
				return 0;
			case WM_KEYDOWN: {
				const int count = static_cast<int>(state->items->size());
				if (wParam == VK_ESCAPE) {
					state->done = true;
				} else if (wParam == VK_RETURN) {
					if (state->hover >= 0) {
						state->result = (*state->items)[static_cast<size_t>(state->hover)].id;
						state->done = true;
					}
				} else if (wParam == VK_UP || wParam == VK_DOWN) {
					const int step = wParam == VK_UP ? -1 : 1;
					int next = state->hover;
					for (int tries = 0; tries < count; ++tries) {
						next = next < 0 ? (step > 0 ? 0 : count - 1) : (next + step + count) % count;
						if (selectable(*state, next))
							break;
					}
					state->hover = next;
					InvalidateRect(window, nullptr, FALSE);
				}
				return 0;
			}
			case WM_ACTIVATE:
				if (LOWORD(wParam) == WA_INACTIVE)
					state->done = true;
				return 0;
			case WM_MOUSEACTIVATE:
				return MA_ACTIVATE;
			}
			return DefWindowProcW(window, message, wParam, lParam);
		}
	}

	int showMenu(HWND owner, POINT at, const std::vector<MenuItem>& items, float minWidth, int avoidTop)
	{
		if (items.empty())
			return 0;
		static bool registered = false;
		if (!registered) {
			WNDCLASSEXW windowClass{sizeof(windowClass)};
			windowClass.style = CS_DROPSHADOW;
			windowClass.lpfnWndProc = menuProc;
			windowClass.hInstance = GetModuleHandleW(nullptr);
			windowClass.hCursor = LoadCursorW(nullptr, IDC_ARROW);
			windowClass.lpszClassName = L"SystemSoundMenu";
			RegisterClassExW(&windowClass);
			registered = true;
		}
		MenuState state;
		state.items = &items;
		state.opened = GetTickCount64();

		// Size in DIPs: columns when the list is taller than the screen.
		HMONITOR monitor = MonitorFromPoint(at, MONITOR_DEFAULTTONEAREST);
		MONITORINFO info{sizeof(info)};
		GetMonitorInfoW(monitor, &info);
		const RECT work = info.rcWork;
		HWND window = CreateWindowExW(WS_EX_TOOLWINDOW, L"SystemSoundMenu", L"", WS_POPUP, at.x, at.y, 10, 10, owner, nullptr,
			GetModuleHandleW(nullptr), nullptr);
		if (!window)
			return 0;
		SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(&state));
		state.canvas.attach(window);
		const float scale = static_cast<float>(GetDpiForWindow(window)) / 96.0f;
		float width = minWidth;
		for (const auto& item : items) {
			const float wanted = state.canvas.textWidth(item.text, 13) + (item.detail.empty() ? 0 : state.canvas.textWidth(item.detail, 12) + 24) + 48 + (item.shape.empty() ? 0 : 56);
			width = std::max(width, wanted);
		}
		width = std::min(width, 420.0f);
		const float available = (work.bottom - work.top) / scale - 2 * pad - 16;
		float x = pad, y = pad, tallest = 0;
		int columns = 1;
		for (const auto& item : items) {
			const float height = item.id == 0 ? separatorHeight : itemHeight;
			if (y + height > available + pad && y > pad) {
				x += width;
				y = pad;
				++columns;
			}
			state.boxes.push_back(rect(x, y, width, height));
			y += height;
			tallest = std::max(tallest, y);
		}
		const int pixelWidth = static_cast<int>(std::ceil((columns * width + 2 * pad) * scale));
		const int pixelHeight = static_cast<int>(std::ceil((tallest + pad) * scale));
		int left = at.x, top = at.y;
		if (top + pixelHeight > work.bottom)
			top = avoidTop >= 0 && avoidTop - pixelHeight >= work.top ? avoidTop - pixelHeight : std::max<int>(work.top, work.bottom - pixelHeight);
		if (left + pixelWidth > work.right)
			left = std::max<int>(work.left, work.right - pixelWidth);
		SetWindowPos(window, nullptr, left, top, pixelWidth, pixelHeight, SWP_NOZORDER | SWP_NOACTIVATE);
		const DWORD corners = 3;	// small rounded corners (Windows 11)
		DwmSetWindowAttribute(window, 33, &corners, sizeof(corners));
		const COLORREF edge = RGB(0x33, 0x36, 0x3C);
		DwmSetWindowAttribute(window, 34, &edge, sizeof(edge));

		ShowWindow(window, SW_SHOW);
		SetForegroundWindow(window);
		MSG message;
		while (!state.done) {
			const BOOL got = GetMessageW(&message, nullptr, 0, 0);
			if (got <= 0) {
				PostQuitMessage(static_cast<int>(message.wParam));
				break;
			}
			if (message.message == WM_KEYDOWN && message.hwnd != window)	// keys go to the menu
				message.hwnd = window;
			TranslateMessage(&message);
			DispatchMessageW(&message);
		}
		SetWindowLongPtrW(window, GWLP_USERDATA, 0);
		DestroyWindow(window);
		if (owner && IsWindowVisible(owner))
			SetForegroundWindow(owner);
		return state.result;
	}
}
