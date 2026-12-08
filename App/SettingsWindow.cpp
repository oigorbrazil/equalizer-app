// System Sound for Windows: the settings window (outputs, general options and about).
#include "App.h"
#include "Menu.h"
#include "Widgets.h"

#include <commdlg.h>

namespace ss
{
	namespace
	{
		constexpr float W = 720, H = 540, captionHeight = 52;
		enum Kind { None, Close, Tab, EngineToggle, LinkBox, Startup, Notifications, Updates, Swatch, CustomColor, CheckNow, Install, News, Project, Folder };
		const uint32_t swatches[] = {0x2FD6A8, 0x4C9EFF, 0x8F7BFF, 0xFF6B8B, 0xFFA94D, 0xE8E8E8};

		struct Hit
		{
			D2D1_RECT_F r;
			int kind;
			int index;
		};

		struct State
		{
			App* app = nullptr;
			Canvas canvas;
			int page = 0;
			std::vector<Hit> hits;
			int hoverKind = 0, hoverIndex = -1;
			float scroll = 0, contentHeight = 0;
			bool tracked = false;
		};

		HWND settingsWindow = nullptr;

		State* stateOf(HWND window)
		{
			return reinterpret_cast<State*>(GetWindowLongPtrW(window, GWLP_USERDATA));
		}

		bool hover(const State& s, int kind, int index = -1)
		{
			return s.hoverKind == kind && s.hoverIndex == index;
		}

		void toggleRow(State& s, Canvas& c, float y, const std::wstring& title, const std::wstring& detail, bool on, int kind)
		{
			c.text(title, rect(32, y, W - 160, 24), 13.5f, color::text, Align::Left, DWRITE_FONT_WEIGHT_SEMI_BOLD);
			c.text(detail, rect(32, y + 22, W - 160, 22), 12.5f, color::muted);
			drawToggle(c, W - 32 - 40, y + 11, on, hover(s, kind));
			s.hits.push_back({rect(W - 32 - 48, y + 4, 56, 36), kind, -1});
		}

		void paintAudio(State& s, Canvas& c, float top)
		{
			App& app = *s.app;
			c.text(T(L"Saídas de áudio", L"Audio outputs"), rect(32, top, 300, 22), 12.5f, color::muted, Align::Left, DWRITE_FONT_WEIGHT_SEMI_BOLD);
			c.text(T(L"Equalizador", L"Equalizer"), rect(W - 32 - 120, top, 120, 22), 12.5f, color::muted, Align::Right, DWRITE_FONT_WEIGHT_SEMI_BOLD);
			c.text(T(L"Preset automático", L"Automatic preset"), rect(W - 32 - 70 - 230, top, 230, 22), 12.5f, color::muted, Align::Left, DWRITE_FONT_WEIGHT_SEMI_BOLD);
			float y = top + 30 - s.scroll;
			const float listTop = top + 26, listBottom = H - 64;
			c.target()->PushAxisAlignedClip(D2D1::RectF(0, listTop, W, listBottom), D2D1_ANTIALIAS_MODE_ALIASED);
			if (app.outputs.empty())
				c.text(T(L"Nenhuma saída de áudio ativa.", L"No active audio output."), rect(32, y, W - 64, 40), 13, color::muted);
			for (size_t i = 0; i < app.outputs.size(); ++i) {
				const Output& output = app.outputs[i];
				const auto row = rect(20, y, W - 40, 60);
				c.fillRound(row, 9, color::surface);
				const float nameWidth = std::min(c.textWidth(output.name, 13.5f, DWRITE_FONT_WEIGHT_SEMI_BOLD), 300.0f);
				c.text(output.name, rect(36, y + 10, 300, 22), 13.5f, color::text, Align::Left, DWRITE_FONT_WEIGHT_SEMI_BOLD);
				if (output.isDefault) {
					const auto tag = rect(36 + nameWidth + 8, y + 12, 52, 18);
					c.fillRound(tag, 9, blend(color::surface, accent, 0.22));
					c.text(T(L"padrão", L"default"), tag, 11, accent, Align::Center, DWRITE_FONT_WEIGHT_SEMI_BOLD);
				}
				c.text(output.adapter, rect(36, y + 31, 320, 20), 12, color::muted);

				std::wstring linked;
				for (const auto& [guid, name] : app.settings.links)
					if (_wcsicmp(guid.c_str(), output.guid.c_str()) == 0)
						linked = name;
				const auto box = rect(W - 32 - 70 - 230, y + 13, 220, 34);
				drawDropdown(c, box, linked.empty() ? T(L"Nenhum", L"None") : linked, hover(s, LinkBox, static_cast<int>(i)), linked.empty());
				if (y + 13 >= listTop && y + 47 <= listBottom)
					s.hits.push_back({box, LinkBox, static_cast<int>(i)});

				if (app.enginePath.empty()) {
					c.text(L"—", rect(W - 32 - 56, y, 40, 60), 13, color::faint, Align::Center);
				} else if (app.engineUpstream(output.guid)) {
					c.text(L"APO", rect(W - 32 - 60, y, 50, 60), 12, color::warning, Align::Center, DWRITE_FONT_WEIGHT_SEMI_BOLD);
				} else {
					drawToggle(c, W - 32 - 52, y + 19, app.engineOn(output.guid), hover(s, EngineToggle, static_cast<int>(i)), app.engineRead);
					if (app.engineRead && y + 13 >= listTop && y + 47 <= listBottom)
						s.hits.push_back({rect(W - 32 - 58, y + 12, 52, 36), EngineToggle, static_cast<int>(i)});
				}
				y += 68;
			}
			c.target()->PopAxisAlignedClip();
			s.contentHeight = app.outputs.size() * 68.0f;
			std::wstring note = app.enginePath.empty()
				? T(L"O motor de áudio não está instalado: reinstale o System Sound.", L"The audio engine is not installed: reinstall System Sound.")
				: T(L"Ligar o equalizador numa saída pede permissão de administrador. O preset automático entra quando a saída vira a padrão do Windows.",
					L"Turning the equalizer on for an output asks for administrator rights. The automatic preset applies when the output becomes the Windows default.");
			c.paragraph(note, rect(32, H - 56, W - 64, 44), 12, color::muted);
		}

		void paintGeneral(State& s, Canvas& c, float top)
		{
			App& app = *s.app;
			float y = top;
			toggleRow(s, c, y, T(L"Iniciar com o Windows", L"Start with Windows"),
				T(L"Abre escondido na área de notificação ao entrar no Windows.", L"Opens hidden in the notification area when you sign in."), app.startupEnabled(), Startup);
			y += 64;
			toggleRow(s, c, y, T(L"Notificações", L"Notifications"),
				T(L"Avisa quando um preset automático entra ou há versão nova.", L"Tells you when an automatic preset applies or a new version is out."),
				app.settings.trayNotifications, Notifications);
			y += 64;
			toggleRow(s, c, y, T(L"Procurar atualizações", L"Check for updates"),
				T(L"Consulta o GitHub uma vez por dia.", L"Asks GitHub once a day."), app.settings.checkUpdates, Updates);
			y += 64;
			c.line(32, y, W - 32, y, color::line);
			y += 18;
			c.text(T(L"Cor de destaque", L"Accent color"), rect(32, y, 300, 24), 13.5f, color::text, Align::Left, DWRITE_FONT_WEIGHT_SEMI_BOLD);
			y += 34;
			float x = 32;
			bool known = false;
			for (int i = 0; i < static_cast<int>(std::size(swatches)); ++i) {
				const bool current = swatches[i] == accent;
				known = known || current;
				if (current)
					c.strokeCircle(x + 16, y + 16, 16, color::text, 2);
				else if (hover(s, Swatch, i))
					c.strokeCircle(x + 16, y + 16, 16, color::muted, 1.5f);
				c.fillCircle(x + 16, y + 16, 12, swatches[i]);
				s.hits.push_back({rect(x, y, 32, 32), Swatch, i});
				x += 44;
			}
			if (!known) {
				c.strokeCircle(x + 16, y + 16, 16, color::text, 2);
				c.fillCircle(x + 16, y + 16, 12, accent);
				x += 44;
			}
			const auto custom = rect(x + 8, y, 130, 32);
			drawButton(c, custom, T(L"Personalizar…", L"Custom…"), ButtonKind::Secondary, hover(s, CustomColor));
			s.hits.push_back({custom, CustomColor, -1});
		}

		void paintAbout(State& s, Canvas& c, float top)
		{
			App& app = *s.app;
			float y = top + 8;
			drawLogo(c, 34, y + 4, 34, accent);
			c.text(appName, rect(84, y, 400, 26), 19, color::text, Align::Left, DWRITE_FONT_WEIGHT_SEMI_BOLD);
			c.text(T(L"Versão ", L"Version ") + programVersion(), rect(84, y + 26, 400, 20), 12.5f, color::muted);
			y += 76;

			std::wstring status;
			uint32_t ink = color::muted;
			if (app.downloading)
				status = T(L"Baixando o instalador…", L"Downloading the installer…");
			else if (app.checking)
				status = T(L"Procurando atualizações…", L"Checking for updates…");
			else if (app.updateAvailable()) {
				status = T(L"A versão ", L"Version ") + app.release.version + T(L" está disponível.", L" is available.");
				ink = accent;
			} else if (app.releaseChecked)
				status = app.release.ok ? T(L"Você está na versão mais recente.", L"You have the latest version.")
										: T(L"Não foi possível consultar o GitHub.", L"Could not reach GitHub.");
			c.text(status, rect(32, y, W - 64, 22), 13, ink);
			y += 32;
			const auto check = rect(32, y, 190, 36);
			const bool busy = app.checking || app.downloading;
			drawButton(c, check, T(L"Procurar atualizações", L"Check for updates"), ButtonKind::Secondary, hover(s, CheckNow) && !busy, !busy);
			if (!busy)
				s.hits.push_back({check, CheckNow, -1});
			if (app.updateAvailable() && !app.release.setupUrl.empty()) {
				const auto install = rect(232, y, 170, 36);
				drawButton(c, install, T(L"Baixar e instalar", L"Download and install"), ButtonKind::Primary, hover(s, Install) && !busy, !busy);
				if (!busy)
					s.hits.push_back({install, Install, -1});
			}
			y += 60;
			c.line(32, y, W - 32, y, color::line);
			y += 20;
			const D2D1_RECT_F links[3] = {rect(32, y, 150, 36), rect(192, y, 170, 36), rect(372, y, 200, 36)};
			const wchar_t* labels[3] = {T(L"Novidades", L"What's new"), T(L"Página do projeto", L"Project page"), T(L"Abrir pasta de presets", L"Open presets folder")};
			const int kinds[3] = {News, Project, Folder};
			for (int i = 0; i < 3; ++i) {
				drawButton(c, links[i], labels[i], ButtonKind::Quiet, hover(s, kinds[i]));
				s.hits.push_back({links[i], kinds[i], -1});
			}
			y += 58;
			const std::wstring engine = app.enginePath.empty() ? T(L"Motor de áudio: não instalado.", L"Audio engine: not installed.")
																: T(L"Motor de áudio: ", L"Audio engine: ") + app.enginePath;
			c.text(engine, rect(32, y, W - 64, 20), 12, color::faint);
			c.text(T(L"Presets: ", L"Presets: ") + app.settings.profilesFolder, rect(32, y + 22, W - 64, 20), 12, color::faint);
		}

		void paint(State& s)
		{
			Canvas& c = s.canvas;
			if (!c.begin(color::window))
				return;
			s.hits.clear();
			c.text(T(L"Configurações", L"Settings"), rect(24, 0, 300, captionHeight), 15, color::text, Align::Left, DWRITE_FONT_WEIGHT_SEMI_BOLD);
			const auto close = rect(W - 46, 10, 36, 32);
			drawCloseGlyph(c, close, hover(s, Close));
			s.hits.push_back({close, Close, -1});

			const wchar_t* tabs[3] = {T(L"Áudio", L"Audio"), T(L"Geral", L"General"), T(L"Sobre", L"About")};
			float x = 24;
			for (int i = 0; i < 3; ++i) {
				const float width = c.textWidth(tabs[i], 13.5f, DWRITE_FONT_WEIGHT_SEMI_BOLD) + 24;
				const auto tab = rect(x, 56, width, 34);
				if (hover(s, Tab, i) && i != s.page)
					c.fillRound(tab, 7, color::surface);
				c.text(tabs[i], tab, 13.5f, i == s.page ? color::text : color::muted, Align::Center, DWRITE_FONT_WEIGHT_SEMI_BOLD);
				if (i == s.page)
					c.fillRound(rect(x + 12, 88, width - 24, 3), 1.5f, accent);
				s.hits.push_back({tab, Tab, i});
				x += width + 4;
			}
			c.line(0, 92, W, 92, color::line);

			const float top = 112;
			if (s.page == 0)
				paintAudio(s, c, top);
			else if (s.page == 1)
				paintGeneral(s, c, top);
			else
				paintAbout(s, c, top);
			c.end();
		}

		void pickLink(State& s, int index, const D2D1_RECT_F& r)
		{
			App& app = *s.app;
			const Output output = app.outputs[static_cast<size_t>(index)];
			std::wstring current;
			for (const auto& [guid, name] : app.settings.links)
				if (_wcsicmp(guid.c_str(), output.guid.c_str()) == 0)
					current = name;
			std::vector<MenuItem> items{{1, T(L"Nenhum", L"None"), current.empty()}, {}};
			for (size_t i = 0; i < app.presetNames.size(); ++i)
				items.push_back({100 + static_cast<int>(i), app.presetNames[i], app.presetNames[i] == current});
			HWND window = s.canvas.window();
			const float scale = s.canvas.scale();
			const int chosen = showMenu(window, below(window, r, scale), items, r.right - r.left, topOf(window, r, scale));
			if (chosen <= 0)
				return;
			for (auto it = app.settings.links.begin(); it != app.settings.links.end();)
				it = _wcsicmp(it->first.c_str(), output.guid.c_str()) == 0 ? app.settings.links.erase(it) : std::next(it);
			if (chosen >= 100)
				app.settings.links[output.guid] = app.presetNames[static_cast<size_t>(chosen - 100)];
			app.settings.save();
			InvalidateRect(window, nullptr, FALSE);
		}

		void customColor(State& s)
		{
			static COLORREF custom[16] = {};
			CHOOSECOLORW dialog{sizeof(dialog)};
			dialog.hwndOwner = s.canvas.window();
			dialog.rgbResult = RGB((accent >> 16) & 0xFF, (accent >> 8) & 0xFF, accent & 0xFF);
			dialog.lpCustColors = custom;
			dialog.Flags = CC_FULLOPEN | CC_RGBINIT;
			if (ChooseColorW(&dialog))
				s.app->applyAccent((GetRValue(dialog.rgbResult) << 16) | (GetGValue(dialog.rgbResult) << 8) | GetBValue(dialog.rgbResult));
		}

		void click(State& s, const Hit& hit)
		{
			App& app = *s.app;
			HWND window = s.canvas.window();
			switch (hit.kind) {
			case Close:
				DestroyWindow(window);
				return;
			case Tab:
				s.page = hit.index;
				s.scroll = 0;
				break;
			case EngineToggle: {
				const auto guid = app.outputs[static_cast<size_t>(hit.index)].guid;
				app.activateEngine(guid, !app.engineOn(guid));
				break;
			}
			case LinkBox:
				pickLink(s, hit.index, hit.r);
				break;
			case Startup:
				app.setStartup(!app.startupEnabled());
				break;
			case Notifications:
				app.settings.trayNotifications = !app.settings.trayNotifications;
				app.settings.save();
				break;
			case Updates:
				app.settings.checkUpdates = !app.settings.checkUpdates;
				app.settings.save();
				break;
			case Swatch:
				app.applyAccent(swatches[hit.index]);
				break;
			case CustomColor:
				customColor(s);
				break;
			case CheckNow:
				app.checkUpdates(true);
				break;
			case Install:
				app.installUpdate();
				break;
			case News:
				ShellExecuteW(window, L"open", app.release.page.empty() ? releasesPage : app.release.page.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
				break;
			case Project:
				ShellExecuteW(window, L"open", projectPage, nullptr, nullptr, SW_SHOWNORMAL);
				break;
			case Folder:
				app.openPresetFolder();
				break;
			}
			if (IsWindow(window))
				InvalidateRect(window, nullptr, FALSE);
		}

		LRESULT CALLBACK settingsProc(HWND window, UINT message, WPARAM wParam, LPARAM lParam)
		{
			State* s = stateOf(window);
			LRESULT result = 0;
			if (frameMessage(window, message, wParam, lParam, result, captionHeight, 60))
				return result;
			if (!s)
				return DefWindowProcW(window, message, wParam, lParam);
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
			case WM_SIZE:
				s->canvas.resize();
				return 0;
			case WM_DPICHANGED: {
				const RECT* r = reinterpret_cast<RECT*>(lParam);
				SetWindowPos(window, nullptr, r->left, r->top, r->right - r->left, r->bottom - r->top, SWP_NOZORDER | SWP_NOACTIVATE);
				s->canvas.resize();
				InvalidateRect(window, nullptr, FALSE);
				return 0;
			}
			case WM_MOUSEMOVE: {
				if (!s->tracked) {
					TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, window, 0};
					TrackMouseEvent(&track);
					s->tracked = true;
				}
				const float x = GET_X_LPARAM(lParam) / scale, y = GET_Y_LPARAM(lParam) / scale;
				int kind = 0, index = -1;
				for (auto it = s->hits.rbegin(); it != s->hits.rend(); ++it)
					if (inside(it->r, x, y)) {
						kind = it->kind;
						index = it->index;
						break;
					}
				if (kind != s->hoverKind || index != s->hoverIndex) {
					s->hoverKind = kind;
					s->hoverIndex = index;
					InvalidateRect(window, nullptr, FALSE);
				}
				return 0;
			}
			case WM_MOUSELEAVE:
				s->tracked = false;
				s->hoverKind = 0;
				s->hoverIndex = -1;
				InvalidateRect(window, nullptr, FALSE);
				return 0;
			case WM_LBUTTONDOWN: {
				const float x = GET_X_LPARAM(lParam) / scale, y = GET_Y_LPARAM(lParam) / scale;
				for (auto it = s->hits.rbegin(); it != s->hits.rend(); ++it)
					if (inside(it->r, x, y)) {
						const Hit hit = *it;
						click(*s, hit);
						break;
					}
				return 0;
			}
			case WM_MOUSEWHEEL:
				if (s->page == 0) {
					const float visible = H - 64 - 138;
					s->scroll = std::clamp(s->scroll - GET_WHEEL_DELTA_WPARAM(wParam) / 120.0f * 68, 0.0f, std::max(0.0f, s->contentHeight - visible));
					InvalidateRect(window, nullptr, FALSE);
				}
				return 0;
			case WM_KEYDOWN:
				if (wParam == VK_ESCAPE)
					DestroyWindow(window);
				return 0;
			case WM_CLOSE:
				DestroyWindow(window);
				return 0;
			case WM_DESTROY:
				SetWindowLongPtrW(window, GWLP_USERDATA, 0);
				delete s;
				settingsWindow = nullptr;
				return 0;
			}
			return DefWindowProcW(window, message, wParam, lParam);
		}
	}

	void showSettings(App& app, int page)
	{
		if (settingsWindow) {
			if (State* s = stateOf(settingsWindow)) {
				s->page = page;
				InvalidateRect(settingsWindow, nullptr, FALSE);
			}
			ShowWindow(settingsWindow, SW_SHOW);
			SetForegroundWindow(settingsWindow);
			return;
		}
		static bool registered = false;
		const HINSTANCE module = GetModuleHandleW(nullptr);
		if (!registered) {
			WNDCLASSEXW windowClass{sizeof(windowClass)};
			windowClass.lpfnWndProc = settingsProc;
			windowClass.hInstance = module;
			windowClass.hIcon = LoadIconW(module, MAKEINTRESOURCEW(1));
			windowClass.hCursor = LoadCursorW(nullptr, IDC_ARROW);
			windowClass.lpszClassName = L"SystemSoundSettings";
			RegisterClassExW(&windowClass);
			registered = true;
		}
		HWND window = CreateWindowExW(0, L"SystemSoundSettings", T(L"Configurações — System Sound", L"Settings — System Sound"),
			WS_POPUP | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX, CW_USEDEFAULT, CW_USEDEFAULT, 200, 200,
			IsWindowVisible(app.hwnd) ? app.hwnd : nullptr, nullptr, module, nullptr);
		if (!window)
			return;
		auto* s = new State;
		s->app = &app;
		s->page = page;
		s->canvas.attach(window);
		SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(s));
		settingsWindow = window;
		setupFrame(window);

		// centered over the main window (or the screen)
		const float scale = static_cast<float>(GetDpiForWindow(window)) / 96.0f;
		const int width = static_cast<int>(std::ceil(W * scale)), height = static_cast<int>(std::ceil(H * scale));
		RECT around{};
		if (IsWindowVisible(app.hwnd) && !IsIconic(app.hwnd)) {
			GetWindowRect(app.hwnd, &around);
		} else {
			MONITORINFO info{sizeof(info)};
			POINT cursor;
			GetCursorPos(&cursor);
			GetMonitorInfoW(MonitorFromPoint(cursor, MONITOR_DEFAULTTOPRIMARY), &info);
			around = info.rcWork;
		}
		SetWindowPos(window, nullptr, (around.left + around.right - width) / 2, (around.top + around.bottom - height) / 2, width, height, SWP_NOZORDER);
		ShowWindow(window, SW_SHOW);
		SetForegroundWindow(window);
		if (!app.releaseChecked && !app.checking && page == 2)
			app.checkUpdates(true);
	}

	void refreshSettingsWindow()
	{
		if (settingsWindow)
			InvalidateRect(settingsWindow, nullptr, FALSE);
	}
}
