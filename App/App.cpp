#include "App.h"
#include "Dialog.h"
#include "Factory.h"
#include "Menu.h"
#include "Widgets.h"

#include <commctrl.h>
#include <commdlg.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <thread>

#pragma comment(lib, "comdlg32.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "ole32.lib")

namespace ss
{
	namespace
	{
		constexpr float W = 1040, H = 660;
		constexpr float captionHeight = 52, captionGap = 260;
		constexpr UINT_PTR timerFrame = 1, timerEngine = 2, timerState = 3, timerDevices = 4;
		constexpr float labelColumn = 64, column = 90, addColumn = 46, headerHeight = 30, rowHeight = 34;
		constexpr float tableHeight = headerHeight + 4 * rowHeight + 16;
		constexpr int preampRow = 9;
		constexpr double lowestShown = 10.0, highestShown = 22000.0;	// the graph covers every frequency a band can have
		const D2D1_RECT_F presetBox = rect(20, 64, 260, 36), saveButton = rect(288, 64, 86, 36), moreButton = rect(382, 64, 36, 36),
			preampBox = rect(426, 64, 156, 36), viewBox = rect(592, 64, 122, 36), targetBox = rect(W - 20 - 300, 64, 300, 36);

		enum Kind { None, Close, Minimize, Gear, Power, PresetBox, Save, More, Preamp, Target, BannerAction, Cell, AddColumn, Header, RemoveBand, View };

		const wchar_t* const shortNames[18][2] = {
			{L"Pico", L"Peak"}, {L"P-baixa", L"Low-pass"}, {L"P-alta", L"High-pass"}, {L"P-banda", L"Band"},
			{L"Grave", L"Low"}, {L"Agudo", L"High"}, {L"Rejeita", L"Notch"}, {L"P-tudo", L"All-pass"},
			{L"Grave", L"Low dB"}, {L"Agudo", L"High dB"}, {L"BW PB", L"BW LP"}, {L"BW PA", L"BW HP"},
			{L"LR PB", L"LR LP"}, {L"LR PA", L"LR HP"}, {L"Grave", L"Low"}, {L"Agudo", L"High"},
			{L"Grave Q", L"Low Q"}, {L"Agudo Q", L"High Q"}};

		App* instance = nullptr;

		std::wstring hzText(double f)
		{
			if (f >= 1000)
				return formatNumber(f / 1000, f >= 10000 ? 1 : 2) + L"k";
			return formatNumber(f, f < 100 ? 1 : 0);
		}

		std::wstring dbText(double db)
		{
			return (db > 0.0001 ? L"+" : L"") + formatNumber(db, 1);
		}

		std::wstring qualityText(const Band& band)
		{
			if (band.type == 8 || band.type == 9)
				return formatNumber(band.quality, 0) + L" dB";
			if (band.type >= 10 && band.type <= 13)
				return T(L"ordem ", L"order ") + formatNumber(band.quality, 0);
			return formatNumber(band.quality, 2);
		}

		bool applicable(const Band& band, int row)
		{
			if (row == 1)
				return filterTypes[band.type].gain;
			if (row == 2)
				return filterTypes[band.type].quality;
			return true;
		}

		double roundFrequency(double f)
		{
			if (f < 100)
				return std::round(f * 10) / 10;
			if (f < 1000)
				return std::round(f);
			return std::round(f / 10) * 10;
		}

		std::wstring today()
		{
			SYSTEMTIME now;
			GetLocalTime(&now);
			wchar_t text[16];
			swprintf_s(text, L"%04u%02u%02u", now.wYear, now.wMonth, now.wDay);
			return text;
		}

		std::wstring startupLink()
		{
			PWSTR path = nullptr;
			std::wstring result;
			if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_Startup, 0, nullptr, &path)))
				result = std::wstring(path) + L"\\System Sound.lnk";
			CoTaskMemFree(path);
			return result;
		}

		std::wstring exePath()
		{
			wchar_t path[MAX_PATH * 2];
			const DWORD length = GetModuleFileNameW(nullptr, path, MAX_PATH * 2);
			return std::wstring(path, length);
		}

		// full, long form of a path (no 8.3 names, no trailing backslash), for comparing
		std::wstring normalPath(const std::wstring& path)
		{
			wchar_t buffer[MAX_PATH * 2];
			std::wstring result = path;
			DWORD length = GetFullPathNameW(path.c_str(), MAX_PATH * 2, buffer, nullptr);
			if (length > 0 && length < MAX_PATH * 2)
				result.assign(buffer, length);
			length = GetLongPathNameW(result.c_str(), buffer, MAX_PATH * 2);
			if (length > 0 && length < MAX_PATH * 2)
				result.assign(buffer, length);
			while (result.size() > 3 && result.back() == L'\\')
				result.pop_back();
			return result;
		}

		bool samePath(const std::wstring& a, const std::wstring& b)
		{
			return !a.empty() && !b.empty() && _wcsicmp(normalPath(a).c_str(), normalPath(b).c_str()) == 0;
		}

		// the program a shortcut opens; empty when it can't be read
		std::wstring shortcutTarget(const std::wstring& link)
		{
			std::wstring result;
			IShellLinkW* shell = nullptr;
			if (FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&shell))))
				return result;
			IPersistFile* file = nullptr;
			if (SUCCEEDED(shell->QueryInterface(IID_PPV_ARGS(&file)))) {
				wchar_t path[MAX_PATH * 2] = L"";
				if (SUCCEEDED(file->Load(link.c_str(), STGM_READ)) && SUCCEEDED(shell->GetPath(path, MAX_PATH * 2, nullptr, SLGP_RAWPATH)))
					result = path;
				file->Release();
			}
			shell->Release();
			return result;
		}

		// this copy is the one the installer put in place (and not a portable or test copy)
		bool installedCopy()
		{
			wchar_t location[MAX_PATH * 2] = L"";
			DWORD size = sizeof(location);
			if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\SystemSound", L"InstallLocation",
					RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ, nullptr, location, &size) != ERROR_SUCCESS)
				return false;
			return samePath(location, exeFolder());
		}

		bool validName(const std::wstring& name)
		{
			if (name.empty() || name.size() > 120 || name == stateName)
				return false;
			return name.find_first_of(L"\\/:*?\"<>|") == std::wstring::npos && name.back() != L'.' && name.back() != L' ';
		}
	}

	// ---- state ---------------------------------------------------------------

	void App::refreshPresetNames()
	{
		presetNames.clear();
		WIN32_FIND_DATAW found;
		HANDLE search = FindFirstFileW((settings.profilesFolder + L"\\*.peace").c_str(), &found);
		if (search != INVALID_HANDLE_VALUE) {
			do {
				if (found.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)
					continue;
				std::wstring name = found.cFileName;
				name.resize(name.size() - 6);
				if (_wcsicmp(name.c_str(), stateName) != 0)
					presetNames.push_back(name);
			} while (FindNextFileW(search, &found));
			FindClose(search);
		}
		std::sort(presetNames.begin(), presetNames.end(), [](const std::wstring& a, const std::wstring& b) {
			return CompareStringEx(LOCALE_NAME_USER_DEFAULT, LINGUISTIC_IGNORECASE | SORT_DIGITSASNUMBERS, a.c_str(), -1, b.c_str(), -1, nullptr, nullptr, 0) == CSTR_LESS_THAN;
		});
	}

	void App::loadPreset(const std::wstring& name, bool announce)
	{
		std::string data;
		Preset loaded;
		if (!readFile(settings.presetPath(name), data) || !(readPeace(data, loaded) || readEqualizerApo(data, loaded))) {
			if (!announce)
				inform(hwnd, T(L"Preset", L"Preset"), T(L"Não foi possível ler o preset ", L"Could not read the preset ") + name + L".");
			return;
		}
		endEdit(false);
		preset = loaded;
		savedPreset = loaded;
		settings.preset = name;
		selected = preset.bands.empty() ? -1 : 0;
		tableScroll = 0;
		changed();
		updateRange();
		if (announce && settings.trayNotifications)
			notify(appName, T(L"Preset aplicado: ", L"Preset applied: ") + name);
		refreshSettingsWindow();
	}

	bool App::modified() const
	{
		return !settings.preset.empty() && !sameSettings(preset, savedPreset);
	}

	bool App::discardChanges()
	{
		if (!modified())
			return true;
		return confirm(hwnd, T(L"Alterações não salvas", L"Unsaved changes"),
			T(L"As alterações em ", L"The changes to ") + settings.preset + T(L" não foram salvas. Descartar e trocar de preset?", L" were not saved. Discard them and switch presets?"),
			T(L"Descartar", L"Discard"), true);
	}

	void App::changed(bool curveChanged)
	{
		if (curveChanged)
			recomputeCurve();
		if (hwnd) {
			SetTimer(hwnd, timerEngine, 60, nullptr);
			SetTimer(hwnd, timerState, 600, nullptr);
		}
		redraw();
	}

	void App::recomputeCurve()
	{
		if (curveFrequencies.empty()) {
			for (int i = 0; i < 260; ++i)
				curveFrequencies.push_back(lowestShown * std::pow(highestShown / lowestShown, i / 259.0));
		}
		curve = response(preset, curveFrequencies);	// the equalizer alone; the preamp is shown apart
		std::vector<double> bandFrequencies;
		for (const auto& band : preset.bands)
			bandFrequencies.push_back(band.frequency);
		nodeLevels = bandFrequencies.empty() ? std::vector<double>{} : response(preset, bandFrequencies);
		if (selected >= 0 && selected < static_cast<int>(preset.bands.size()) && preset.bands[selected].enabled)
			selectedCurve = bandResponse(preset.bands[selected], curveFrequencies);
		else
			selectedCurve.clear();
	}

	void App::updateRange()
	{
		double highest = 0;
		for (const auto& band : preset.bands)
			if (band.enabled && filterTypes[band.type].gain)
				highest = std::max(highest, std::abs(band.gain));
		for (double value : curve)
			highest = std::max(highest, std::abs(value));
		const float ranges[] = {12, 18, 24, 30};
		range = 30;
		for (float r : ranges)
			if (highest + 1 <= r) {
				range = r;
				break;
			}
		redraw();
	}

	void App::applyAccent(uint32_t rgb)
	{
		accent = rgb;
		settings.accent = rgb;
		settings.save();
		redraw();
		refreshSettingsWindow();
	}

	void App::writeEngine()
	{
		const auto folder = engineConfigFolder();
		if (folder.empty()) {
			engineWriteFailed = false;
			return;
		}
		const auto config = folder + L"\\config.txt";
		if (!fileExists(config))
			writeFileAtomic(config, "Include: opus.txt\r\n");
		const bool failed = !writeFileAtomic(folder + L"\\opus.txt", engineText(preset, settings.target, settings.on));
		if (failed != engineWriteFailed) {
			engineWriteFailed = failed;
			redraw();
		}
	}

	void App::saveState()
	{
		writeFileAtomic(settings.statePath(), writePeace(preset));
		settings.save();
	}

	void App::readEngineAsync()
	{
		HWND window = hwnd;
		std::thread([window] {
			auto* devices = new std::vector<EngineDevice>(readEngineDevices());
			if (!PostMessageW(window, WM_APP_ENGINE, 0, reinterpret_cast<LPARAM>(devices)))
				delete devices;
		}).detach();
	}

	bool App::engineOn(const std::wstring& guid) const
	{
		for (const auto& device : engineDevices)
			if (_wcsicmp(device.guid.c_str(), guid.c_str()) == 0)
				return device.installed;
		return false;
	}

	bool App::engineUpstream(const std::wstring& guid) const
	{
		for (const auto& device : engineDevices)
			if (_wcsicmp(device.guid.c_str(), guid.c_str()) == 0)
				return device.upstream;
		return false;
	}

	void App::activateEngine(const std::wstring& guid, bool on)
	{
		const int code = setEngineOnDevice(hwnd, guid, on);
		if (code == 0) {
			readEngineAsync();
			writeEngine();
		} else if (code == 3) {
			inform(hwnd, T(L"Equalizer APO encontrado", L"Equalizer APO found"),
				T(L"O Equalizer APO original está instalado nesta saída. Desinstale-o (ou desative-o nela pelo Configurator dele) e tente de novo.",
					L"The original Equalizer APO is installed on this output. Uninstall it (or turn it off there with its Configurator) and try again."));
		} else if (code != -1) {
			inform(hwnd, appName, T(L"Não foi possível alterar o motor de áudio nesta saída (código ", L"Could not change the audio engine on this output (code ") +
				std::to_wstring(code) + L").");
		}
	}

	const Output* App::defaultOutput() const
	{
		for (const auto& output : outputs)
			if (output.isDefault)
				return &output;
		return nullptr;
	}

	std::wstring App::outputName(const std::wstring& guid) const
	{
		if (guid.empty())
			return T(L"Todos os dispositivos", L"All devices");
		for (const auto& output : outputs)
			if (_wcsicmp(output.guid.c_str(), guid.c_str()) == 0)
				return output.name.empty() ? output.adapter : output.name;
		return T(L"Dispositivo desconectado", L"Disconnected device");
	}

	void App::onDevices(bool first)
	{
		outputs = activeOutputs();
		const Output* current = defaultOutput();
		const std::wstring now = current ? current->guid : L"";
		if (_wcsicmp(now.c_str(), defaultGuid.c_str()) != 0) {
			defaultGuid = now;
			if (!first) {
				for (const auto& [guid, name] : settings.links) {
					if (_wcsicmp(guid.c_str(), now.c_str()) == 0 && !name.empty() && fileExists(settings.presetPath(name)) && name != settings.preset) {
						loadPreset(name, true);
						break;
					}
				}
			}
		}
		readEngineAsync();
		redraw();
		refreshSettingsWindow();
	}

	void App::notify(const std::wstring& title, const std::wstring& text)
	{
		if (!tray.hWnd)
			return;
		NOTIFYICONDATAW data = tray;
		data.uFlags = NIF_INFO;
		wcsncpy_s(data.szInfoTitle, title.c_str(), _TRUNCATE);
		wcsncpy_s(data.szInfo, text.c_str(), _TRUNCATE);
		data.dwInfoFlags = NIIF_USER | NIIF_LARGE_ICON | NIIF_RESPECT_QUIET_TIME;
		data.hBalloonIcon = tray.hIcon;
		Shell_NotifyIconW(NIM_MODIFY, &data);
	}

	void App::updateTray(bool add)
	{
		if (add || !tray.hWnd) {
			tray = {};
			tray.cbSize = sizeof(tray);
			tray.hWnd = hwnd;
			tray.uID = 1;
			tray.uCallbackMessage = WM_APP_TRAY;
			LoadIconMetric(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(1), LIM_SMALL, &tray.hIcon);
			if (!tray.hIcon)
				tray.hIcon = LoadIconW(nullptr, IDI_APPLICATION);
		}
		tray.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
		const std::wstring tip = std::wstring(appName) + L" — " + (settings.on ? T(L"ligado", L"on") : T(L"desligado", L"off")) +
			(settings.preset.empty() ? L"" : L"\n" + settings.preset);
		wcsncpy_s(tray.szTip, tip.c_str(), _TRUNCATE);
		if (add) {
			Shell_NotifyIconW(NIM_DELETE, &tray);
			Shell_NotifyIconW(NIM_ADD, &tray);
			tray.uVersion = NOTIFYICON_VERSION_4;
			Shell_NotifyIconW(NIM_SETVERSION, &tray);
		} else {
			Shell_NotifyIconW(NIM_MODIFY, &tray);
		}
	}

	void App::restoreFactoryPresets(bool overwrite)
	{
		CreateDirectoryW(settings.profilesFolder.c_str(), nullptr);
		for (int i = 0; i < factoryPresetCount; ++i) {
			const auto path = settings.presetPath(factoryPresets[i].name);
			Preset factory;
			if ((overwrite || !fileExists(path)) && readPeace(factoryPresets[i].text, factory))
				writeFileAtomic(path, writePeace(factory));
		}
		refreshPresetNames();
		redraw();
	}

	bool App::startupEnabled() const
	{
		// on only when the shortcut opens this very copy
		const auto link = startupLink();
		return !link.empty() && fileExists(link) && samePath(shortcutTarget(link), exePath());
	}

	void App::setStartup(bool on)
	{
		const auto link = startupLink();
		if (link.empty())
			return;
		if (!on) {
			DeleteFileW(link.c_str());
			return;
		}
		IShellLinkW* shell = nullptr;
		if (FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&shell))))
			return;
		shell->SetPath(exePath().c_str());
		shell->SetArguments(L"--hidden");
		shell->SetWorkingDirectory(exeFolder().c_str());
		shell->SetDescription(appName);
		IPersistFile* file = nullptr;
		if (SUCCEEDED(shell->QueryInterface(IID_PPV_ARGS(&file)))) {
			file->Save(link.c_str(), TRUE);
			file->Release();
		}
		shell->Release();
	}

	void App::checkUpdates(bool manual)
	{
		if (checking)
			return;
		checking = true;
		refreshSettingsWindow();
		HWND window = hwnd;
		std::thread([window, manual] {
			auto* found = new Release(latestRelease());
			if (!PostMessageW(window, WM_APP_UPDATE, manual ? 1 : 0, reinterpret_cast<LPARAM>(found)))
				delete found;
		}).detach();
	}

	bool App::updateAvailable() const
	{
		return release.ok && !release.version.empty() && compareVersions(release.version, programVersion()) > 0;
	}

	void App::installUpdate()
	{
		if (downloading || release.setupUrl.empty())
			return;
		downloading = true;
		refreshSettingsWindow();
		HWND window = hwnd;
		const std::wstring url = release.setupUrl;
		std::thread([window, url] {
			auto* path = new std::wstring(downloadSetup(url));
			if (!PostMessageW(window, WM_APP_UPDATE, 2, reinterpret_cast<LPARAM>(path)))
				delete path;
		}).detach();
	}

	void App::openPresetFolder()
	{
		CreateDirectoryW(settings.profilesFolder.c_str(), nullptr);
		ShellExecuteW(hwnd, L"open", settings.profilesFolder.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
	}

	// ---- presets ---------------------------------------------------------------

	void App::savePreset(bool askName)
	{
		endEdit(true);
		std::wstring name = settings.preset;
		if (askName || name.empty()) {
			if (name.empty())
				name = T(L"Meu preset", L"My preset");
			for (;;) {
				if (!askText(hwnd, T(L"Salvar preset", L"Save preset"), T(L"Nome do preset:", L"Preset name:"), name, T(L"Salvar", L"Save")))
					return;
				while (!name.empty() && name.back() == L' ')
					name.pop_back();
				if (!validName(name)) {
					inform(hwnd, T(L"Nome inválido", L"Invalid name"), T(L"Use um nome sem os caracteres \\ / : * ? \" < > |.", L"Use a name without the characters \\ / : * ? \" < > |."));
					continue;
				}
				if (name != settings.preset && fileExists(settings.presetPath(name)) &&
					!confirm(hwnd, T(L"Substituir preset", L"Replace preset"), T(L"Já existe um preset chamado ", L"There is already a preset named ") + name +
						T(L". Substituir?", L". Replace it?"), T(L"Substituir", L"Replace"), true))
					continue;
				break;
			}
		}
		CreateDirectoryW(settings.profilesFolder.c_str(), nullptr);
		if (!writeFileAtomic(settings.presetPath(name), writePeace(preset))) {
			inform(hwnd, T(L"Salvar preset", L"Save preset"), T(L"Não foi possível gravar o arquivo do preset.", L"Could not write the preset file."));
			return;
		}
		settings.preset = name;
		savedPreset = preset;
		refreshPresetNames();
		saveState();
		updateTray();
		redraw();
		refreshSettingsWindow();
	}

	void App::renamePreset()
	{
		if (settings.preset.empty())
			return;
		std::wstring name = settings.preset;
		for (;;) {
			if (!askText(hwnd, T(L"Renomear preset", L"Rename preset"), T(L"Novo nome:", L"New name:"), name, T(L"Renomear", L"Rename")) || name == settings.preset)
				return;
			if (!validName(name)) {
				inform(hwnd, T(L"Nome inválido", L"Invalid name"), T(L"Use um nome sem os caracteres \\ / : * ? \" < > |.", L"Use a name without the characters \\ / : * ? \" < > |."));
				continue;
			}
			if (fileExists(settings.presetPath(name)) && _wcsicmp(name.c_str(), settings.preset.c_str()) != 0) {
				inform(hwnd, T(L"Renomear preset", L"Rename preset"), T(L"Já existe um preset com esse nome.", L"A preset with this name already exists."));
				continue;
			}
			break;
		}
		if (!MoveFileExW(settings.presetPath(settings.preset).c_str(), settings.presetPath(name).c_str(), 0)) {
			inform(hwnd, T(L"Renomear preset", L"Rename preset"), T(L"Não foi possível renomear o arquivo.", L"Could not rename the file."));
			return;
		}
		for (auto& [guid, linked] : settings.links)
			if (linked == settings.preset)
				linked = name;
		settings.preset = name;
		refreshPresetNames();
		saveState();
		updateTray();
		redraw();
		refreshSettingsWindow();
	}

	void App::deletePreset()
	{
		if (settings.preset.empty())
			return;
		if (!confirm(hwnd, T(L"Excluir preset", L"Delete preset"), T(L"Mover o preset ", L"Move the preset ") + settings.preset +
				T(L" para a Lixeira? O som atual continua como está.", L" to the Recycle Bin? The current sound stays as it is."), T(L"Excluir", L"Delete"), true))
			return;
		std::wstring from = settings.presetPath(settings.preset);
		from.push_back(L'\0');		// double-null terminated list
		SHFILEOPSTRUCTW operation{};
		operation.hwnd = hwnd;
		operation.wFunc = FO_DELETE;
		operation.pFrom = from.c_str();
		operation.fFlags = FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT | FOF_NOERRORUI;
		if (SHFileOperationW(&operation) != 0 || operation.fAnyOperationsAborted) {
			inform(hwnd, T(L"Excluir preset", L"Delete preset"), T(L"Não foi possível excluir o arquivo.", L"Could not delete the file."));
			return;
		}
		for (auto it = settings.links.begin(); it != settings.links.end();)
			it = it->second == settings.preset ? settings.links.erase(it) : std::next(it);
		settings.preset.clear();
		refreshPresetNames();
		saveState();
		updateTray();
		redraw();
		refreshSettingsWindow();
	}

	void App::importPreset()
	{
		wchar_t file[MAX_PATH * 2] = L"";
		OPENFILENAMEW dialog{sizeof(dialog)};
		dialog.hwndOwner = hwnd;
		const std::wstring filter = std::wstring(T(L"Presets (*.peace, *.txt)", L"Presets (*.peace, *.txt)")) + L'\0' + L"*.peace;*.txt" + L'\0' +
			T(L"Todos os arquivos", L"All files") + L'\0' + L"*.*" + L'\0';
		dialog.lpstrFilter = filter.c_str();
		dialog.lpstrFile = file;
		dialog.nMaxFile = MAX_PATH * 2;
		dialog.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_HIDEREADONLY;
		if (!GetOpenFileNameW(&dialog))
			return;
		std::string data;
		Preset loaded;
		if (!readFile(file, data) || !(readPeace(data, loaded) || readEqualizerApo(data, loaded))) {
			inform(hwnd, T(L"Importar preset", L"Import preset"), T(L"O arquivo não tem bandas de equalizador que o System Sound entenda.",
				L"The file has no equalizer bands System Sound understands."));
			return;
		}
		std::wstring base = file;
		base = base.substr(base.find_last_of(L"\\/") + 1);
		if (const auto dot = base.find_last_of(L'.'); dot != std::wstring::npos)
			base.resize(dot);
		if (!validName(base))
			base = T(L"Preset importado", L"Imported preset");
		std::wstring name = base;
		for (int n = 2; fileExists(settings.presetPath(name)); ++n)
			name = base + L" (" + std::to_wstring(n) + L")";
		CreateDirectoryW(settings.profilesFolder.c_str(), nullptr);
		writeFileAtomic(settings.presetPath(name), writePeace(loaded));
		refreshPresetNames();
		loadPreset(name);
	}

	void App::exportPreset()
	{
		wchar_t file[MAX_PATH * 2] = L"";
		wcsncpy_s(file, settings.preset.empty() ? L"System Sound" : settings.preset.c_str(), _TRUNCATE);
		OPENFILENAMEW dialog{sizeof(dialog)};
		dialog.hwndOwner = hwnd;
		const std::wstring filter = std::wstring(L"System Sound / Peace (*.peace)") + L'\0' + L"*.peace" + L'\0' +
			L"Equalizer APO (*.txt)" + L'\0' + L"*.txt" + L'\0';
		dialog.lpstrFilter = filter.c_str();
		dialog.lpstrFile = file;
		dialog.nMaxFile = MAX_PATH * 2;
		dialog.lpstrDefExt = L"peace";
		dialog.Flags = OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_HIDEREADONLY;
		if (!GetSaveFileNameW(&dialog))
			return;
		std::string text;
		if (dialog.nFilterIndex == 2) {
			if (preset.preamp != 0)
				text += "Preamp: " + configNumber(preset.preamp) + " dB\r\n";
			for (const auto& line : engineFilters(preset))
				text += line + "\r\n";
		} else {
			text = writePeace(preset);
		}
		if (!writeFileAtomic(file, text))
			inform(hwnd, T(L"Exportar preset", L"Export preset"), T(L"Não foi possível gravar o arquivo.", L"Could not write the file."));
	}

	// ---- bands -----------------------------------------------------------------

	void App::select(int band)
	{
		if (band < 0 || band >= static_cast<int>(preset.bands.size()))
			band = preset.bands.empty() ? -1 : std::clamp(band, 0, static_cast<int>(preset.bands.size()) - 1);
		if (band != selected) {
			selected = band;
			recomputeCurve();
			showColumn(band);
			redraw();
		}
	}

	void App::addBand(double frequency, double gain)
	{
		if (static_cast<int>(preset.bands.size()) >= maxBands)
			return;
		if (frequency <= 0) {
			// the middle of the widest free stretch of the spectrum
			std::vector<double> points{20.0, 20000.0};
			for (const auto& band : preset.bands)
				points.push_back(std::clamp(band.frequency, 20.0, 20000.0));
			std::sort(points.begin(), points.end());
			double widest = 0;
			frequency = 1000;
			for (size_t i = 1; i < points.size(); ++i) {
				const double gap = std::log(points[i] / points[i - 1]);
				if (gap > widest) {
					widest = gap;
					frequency = std::sqrt(points[i] * points[i - 1]);
				}
			}
		}
		Band band;
		band.frequency = roundFrequency(std::clamp(frequency, minFrequency, maxFrequency));
		band.gain = std::round(std::clamp(gain, -gainLimit, gainLimit) * 10) / 10;
		preset.bands.push_back(band);
		selected = -1;
		select(static_cast<int>(preset.bands.size()) - 1);
		changed();
	}

	void App::removeBand(int band)
	{
		if (band < 0 || band >= static_cast<int>(preset.bands.size()))
			return;
		endEdit(false);
		preset.bands.erase(preset.bands.begin() + band);
		const int next = std::min(band, static_cast<int>(preset.bands.size()) - 1);
		selected = -2;
		select(next);
		clampScroll();
		changed();
		updateRange();
	}

	void App::stepQuality(Band& band, double steps)
	{
		if (band.type == 8 || band.type == 9)
			band.quality = std::clamp(std::round(band.quality + steps), 1.0, 48.0);
		else if (band.type == 10 || band.type == 11)
			band.quality = std::clamp(std::round(band.quality / 2 + steps) * 2, 2.0, 16.0);
		else if (band.type >= 12 && band.type <= 13)
			band.quality = std::clamp(std::round(band.quality / 4 + steps) * 4, 4.0, 16.0);
		else if (filterTypes[band.type].quality)
			band.quality = std::clamp(std::round(band.quality * std::pow(1.12, steps) * 100) / 100, 0.1, 30.0);
	}

	void App::applyValue(int band, int row, double value)
	{
		if (row == preampRow) {
			preset.preamp = std::round(std::clamp(value, -gainLimit, gainLimit) * 10) / 10;
		} else {
			if (band < 0 || band >= static_cast<int>(preset.bands.size()))
				return;
			Band& b = preset.bands[band];
			if (row == 0) {
				b.frequency = std::clamp(value, minFrequency, maxFrequency);
			} else if (row == 1) {
				b.gain = std::round(std::clamp(value, -gainLimit, gainLimit) * 100) / 100;
			} else if (row == 2) {
				if (b.type == 8 || b.type == 9)
					b.quality = std::clamp(std::round(value), 1.0, 48.0);
				else if (b.type >= 10 && b.type <= 13)
					b.quality = qualityFor(b.type, value);
				else
					b.quality = std::clamp(value, 0.05, 30.0);
			}
		}
		changed();
		updateRange();
	}

	// ---- editing ---------------------------------------------------------------

	D2D1_RECT_F App::cellRect(int band, int row) const
	{
		const auto t = tableArea();
		const float x = t.left + labelColumn + band * column - tableScroll;
		const float y = t.top + headerHeight + row * rowHeight;
		return rect(x + 3, y + 3, column - 10, rowHeight - 6);
	}

	void App::beginEdit(int band, int row)
	{
		endEdit(true);
		D2D1_RECT_F r;
		std::wstring value;
		if (row == preampRow) {
			r = D2D1::RectF(preampBox.left + 78, preampBox.top + 4, preampBox.right - 34, preampBox.bottom - 4);
			value = formatNumber(preset.preamp, 1);
		} else {
			if (band < 0 || band >= static_cast<int>(preset.bands.size()) || row < 0 || row > 2 || !applicable(preset.bands[band], row))
				return;
			select(band);
			showColumn(band);
			r = cellRect(band, row);
			const Band& b = preset.bands[band];
			value = formatNumber(row == 0 ? b.frequency : row == 1 ? b.gain : b.quality, row == 0 ? 1 : 2);
		}
		const float s = canvas.scale();
		edit = createTextBox(hwnd, s);
		editBand = band;
		editRow = row;
		const float middle = (r.top + r.bottom) / 2;
		SetWindowPos(edit, HWND_TOP, static_cast<int>((r.left + 8) * s), static_cast<int>((middle - 10) * s), static_cast<int>((r.right - r.left - 14) * s),
			static_cast<int>(20 * s), SWP_SHOWWINDOW);
		SetWindowTextW(edit, value.c_str());
		SetFocus(edit);
		SendMessageW(edit, EM_SETSEL, 0, -1);
		redraw();
	}

	void App::endEdit(bool commit, int move)
	{
		if (!edit)
			return;
		HWND box = edit;
		edit = nullptr;
		wchar_t text[64] = L"";
		GetWindowTextW(box, text, 64);
		const int band = editBand, row = editRow;
		editBand = editRow = -1;
		DestroyWindow(box);
		SetFocus(hwnd);
		double value;
		if (commit && parseNumber(text, value))
			applyValue(band, row, value);
		if (move && row != preampRow && !preset.bands.empty()) {
			const int count = static_cast<int>(preset.bands.size());
			int b = band, r = row;
			for (int tries = 0; tries < count * 3; ++tries) {
				b += move;
				if (b >= count) {
					b = 0;
					r = (r + 1) % 3;
				} else if (b < 0) {
					b = count - 1;
					r = (r + 2) % 3;
				}
				if (applicable(preset.bands[b], r)) {
					beginEdit(b, r);
					return;
				}
			}
		}
		redraw();
	}

	// ---- layout ----------------------------------------------------------------

	D2D1_RECT_F App::tableArea() const
	{
		return rect(20, H - 20 - tableHeight, W - 40, tableHeight);
	}

	D2D1_RECT_F App::graphArea() const
	{
		const float top = 112 + (bannerVisible ? 52.0f : 0.0f);
		return D2D1::RectF(20, top, W - 20, tableArea().top - 14);
	}

	D2D1_RECT_F App::plotArea() const
	{
		const auto g = graphArea();
		return D2D1::RectF(g.left + 44, g.top + 16, g.right - 16, g.bottom - 28);
	}

	float App::xOf(double frequency) const
	{
		const auto p = plotArea();
		return p.left + static_cast<float>(std::log(frequency / lowestShown) / std::log(highestShown / lowestShown)) * (p.right - p.left);
	}

	double App::frequencyAt(float x) const
	{
		const auto p = plotArea();
		return lowestShown * std::pow(highestShown / lowestShown, (x - p.left) / (p.right - p.left));
	}

	float App::yOf(double db) const
	{
		const auto p = plotArea();
		return p.top + static_cast<float>((range - db) / (2 * range)) * (p.bottom - p.top);
	}

	double App::dbAt(float y) const
	{
		const auto p = plotArea();
		return range - (y - p.top) / (p.bottom - p.top) * 2 * range;
	}

	D2D1_RECT_F App::slotRect(int band) const
	{
		const auto p = plotArea();
		const int count = std::max(1, static_cast<int>(preset.bands.size()));
		const float width = std::min(88.0f, (p.right - p.left) / count);
		const float left = p.left + ((p.right - p.left) - width * count) / 2 + band * width;
		return D2D1::RectF(left, p.top, left + width, p.bottom);
	}

	D2D1_POINT_2F App::nodePoint(int band) const
	{
		const auto p = plotArea();
		const Band& b = preset.bands[band];
		if (slotView()) {
			// band view: the point is the height of the band's own gain, in its column
			const auto slot = slotRect(band);
			const float y = filterTypes[b.type].gain ? std::clamp(yOf(b.gain), p.top, p.bottom) : yOf(0);
			return D2D1::Point2F((slot.left + slot.right) / 2, y);
		}
		// curve view: every point sits on the curve, at its band's frequency
		const double level = band < static_cast<int>(nodeLevels.size()) ? nodeLevels[band] : 0.0;
		return D2D1::Point2F(std::clamp(xOf(b.frequency), p.left, p.right), std::clamp(yOf(level), p.top, p.bottom));
	}

	double App::levelAt(double frequency, int without) const
	{
		Preset others = preset;
		if (without >= 0 && without < static_cast<int>(others.bands.size()))
			others.bands.erase(others.bands.begin() + without);
		return others.bands.empty() ? 0.0 : response(others, {frequency})[0];
	}

	double App::gainFor(int band, double level) const
	{
		// what this band must add at its frequency, divided by how much of its gain shows there
		// (all of it for a peak, about half for a shelf)
		Band probe = preset.bands[band];
		probe.gain = 10;
		probe.enabled = true;
		const double share = bandResponse(probe, {probe.frequency})[0] / 10;
		const double needed = level - levelAt(probe.frequency, band);
		const double gain = std::abs(share) > 0.1 ? needed / share : needed;
		return std::round(std::clamp(gain, -gainLimit, gainLimit) * 10) / 10;
	}

	int App::nodeAt(float x, float y) const
	{
		if (slotView()) {
			const auto p = plotArea();
			if (y < p.top - 12 || y > p.bottom + 12)
				return -1;
			for (int i = 0; i < static_cast<int>(preset.bands.size()); ++i) {
				const auto slot = slotRect(i);
				if (x >= slot.left && x < slot.right)
					return i;
			}
			return -1;
		}
		int best = -1;
		float bestDistance = 13 * 13;
		for (int i = static_cast<int>(preset.bands.size()) - 1; i >= 0; --i) {
			const auto point = nodePoint(i);
			const float distance = (point.x - x) * (point.x - x) + (point.y - y) * (point.y - y);
			if (distance < bestDistance) {
				bestDistance = distance;
				best = i;
			}
		}
		return best;
	}

	float App::contentWidth() const
	{
		const int count = static_cast<int>(preset.bands.size());
		return labelColumn + count * column + (count < maxBands ? addColumn : 0);
	}

	void App::clampScroll()
	{
		const auto t = tableArea();
		const float visible = t.right - t.left - 8;
		tableScroll = std::clamp(tableScroll, 0.0f, std::max(0.0f, contentWidth() - visible));
	}

	void App::showColumn(int band)
	{
		if (band < 0)
			return;
		const auto t = tableArea();
		const float visible = t.right - t.left - 8 - labelColumn;
		const float left = band * column, right = left + column;
		if (left < tableScroll)
			tableScroll = left;
		else if (right > tableScroll + visible)
			tableScroll = right - visible + (band == static_cast<int>(preset.bands.size()) - 1 ? addColumn : 0);
		clampScroll();
	}

	const App::Hit* App::hitAt(float x, float y) const
	{
		for (auto it = hits.rbegin(); it != hits.rend(); ++it)
			if (inside(it->r, x, y))
				return &*it;
		return nullptr;
	}

	bool App::isHover(int kind, int band, int row) const
	{
		return hoverKind == kind && hoverBand == band && hoverRow == row;
	}

	std::wstring App::bannerText(int& action) const
	{
		action = 0;
		if (enginePath.empty()) {
			action = 2;
			return T(L"O motor de áudio do System Sound não está instalado. Reinstale o programa para ouvir o equalizador.",
				L"The System Sound audio engine is not installed. Reinstall the program to hear the equalizer.");
		}
		if (engineWriteFailed)
			return T(L"Não foi possível gravar a configuração do motor de áudio. Reinstale o programa.",
				L"Could not write the audio engine configuration. Reinstall the program.");
		if (!engineRead)
			return L"";
		const std::wstring guid = settings.target.empty() ? defaultGuid : settings.target;
		if (guid.empty() || engineOn(guid))
			return L"";
		bool present = false;
		for (const auto& output : outputs)
			present = present || _wcsicmp(output.guid.c_str(), guid.c_str()) == 0;
		if (!present)
			return L"";
		const std::wstring name = outputName(guid);
		if (engineUpstream(guid))
			return T(L"O Equalizer APO original controla ", L"The original Equalizer APO controls ") + name +
				T(L". Remova-o desta saída para usar o System Sound.", L". Remove it from this output to use System Sound.");
		action = 1;
		return T(L"O equalizador ainda não está ativo em ", L"The equalizer is not active yet on ") + name + L".";
	}

	// ---- drawing ---------------------------------------------------------------

	void App::paint()
	{
		if (!canvas.begin(color::window))
			return;
		hits.clear();
		paintTitle(canvas);
		paintToolbar(canvas);
		paintBanner(canvas);
		paintGraph(canvas);
		paintTable(canvas);
		canvas.end();
	}

	void App::paintTitle(Canvas& c)
	{
		drawLogo(c, 21, 17, 18, accent);
		c.text(appName, rect(50, 0, 300, captionHeight), 14.5f, color::text, Align::Left, DWRITE_FONT_WEIGHT_SEMI_BOLD);

		const auto pill = rect(W - 252, 12, 112, 28);
		const bool hover = isHover(Power);
		c.fillRound(pill, 14, settings.on ? blend(color::window, accent, hover ? 0.30 : 0.20) : (hover ? color::hover : color::raised));
		drawPower(c, pill.left + 18, pill.top + 14.5f, 6, settings.on ? accent : color::muted);
		c.text(settings.on ? T(L"Ligado", L"On") : T(L"Desligado", L"Off"), rect(pill.left + 32, pill.top, 78, 28), 13,
			settings.on ? color::text : color::muted, Align::Left, DWRITE_FONT_WEIGHT_SEMI_BOLD);
		hits.push_back({pill, Power, -1, -1});

		const auto gear = rect(W - 126, 10, 36, 32);
		if (isHover(Gear))
			c.fillRound(gear, 6, color::raised);
		drawGear(c, gear.left + 18, gear.top + 16, isHover(Gear) ? color::text : color::muted);
		if (updateAvailable())
			c.fillCircle(gear.right - 7, gear.top + 7, 3.5f, accent);
		hits.push_back({gear, Gear, -1, -1});

		const auto minimize = rect(W - 86, 10, 36, 32), close = rect(W - 46, 10, 36, 32);
		drawMinimizeGlyph(c, minimize, isHover(Minimize));
		drawCloseGlyph(c, close, isHover(Close));
		hits.push_back({minimize, Minimize, -1, -1});
		hits.push_back({close, Close, -1, -1});
	}

	void App::paintToolbar(Canvas& c)
	{
		const bool unnamed = settings.preset.empty();
		drawDropdown(c, presetBox, unnamed ? T(L"Sem preset salvo", L"No saved preset") : settings.preset, isHover(PresetBox), unnamed);
		if (modified())
			c.fillCircle(presetBox.right - 34, (presetBox.top + presetBox.bottom) / 2, 3.5f, color::warning);
		hits.push_back({presetBox, PresetBox, -1, -1});

		const bool canSave = unnamed || modified();
		drawButton(c, saveButton, T(L"Salvar", L"Save"), modified() ? ButtonKind::Primary : ButtonKind::Secondary, isHover(Save) && canSave, canSave);
		if (canSave)
			hits.push_back({saveButton, Save, -1, -1});

		c.fillRound(moreButton, 7, isHover(More) ? color::hover : color::raised);
		drawDots(c, moreButton, color::text);
		hits.push_back({moreButton, More, -1, -1});

		const bool editingPreamp = edit && editRow == preampRow;
		c.fillRound(preampBox, 7, editingPreamp ? color::raised : (isHover(Preamp) ? color::hover : color::raised));
		if (editingPreamp)
			c.strokeRound(preampBox, 7, accent, 1.2f, 0.8f);
		c.text(T(L"Pré-amp.", L"Preamp"), rect(preampBox.left + 12, preampBox.top, 70, 36), 12.5f, color::muted);
		if (!editingPreamp)
			c.text(dbText(preset.preamp), D2D1::RectF(preampBox.left + 78, preampBox.top, preampBox.right - 34, preampBox.bottom), 13,
				preset.preamp > 0 ? color::warning : color::text, Align::Right, DWRITE_FONT_WEIGHT_SEMI_BOLD);
		c.text(L"dB", D2D1::RectF(preampBox.right - 30, preampBox.top, preampBox.right - 10, preampBox.bottom), 12.5f, color::muted, Align::Right);
		hits.push_back({preampBox, Preamp, -1, -1});

		drawDropdown(c, targetBox, std::wstring(T(L"Saída: ", L"Output: ")) + outputName(settings.target), isHover(Target));
		hits.push_back({targetBox, Target, -1, -1});

		// band view or curve view
		c.fillRound(viewBox, 7, color::raised);
		const wchar_t* views[2] = {T(L"Faixas", L"Bands"), T(L"Curva", L"Curve")};
		for (int i = 0; i < 2; ++i) {
			const auto half = rect(viewBox.left + 3 + i * 58, viewBox.top + 3, 58, 30);
			const bool current = (i == 1) == settings.curveView;
			if (current)
				c.fillRound(half, 5, color::hover);
			else if (isHover(View, i))
				c.fillRound(half, 5, color::hover, 0.5f);
			c.text(views[i], half, 12.5f, current ? color::text : color::muted, Align::Center, current ? DWRITE_FONT_WEIGHT_SEMI_BOLD : DWRITE_FONT_WEIGHT_NORMAL);
			hits.push_back({half, View, i, -1});
		}
	}

	void App::paintBanner(Canvas& c)
	{
		int action = 0;
		const auto message = bannerText(action);
		const bool visible = !message.empty();
		if (visible != bannerVisible) {
			bannerVisible = visible;
			if (edit && editRow != preampRow)
				endEdit(true);
		}
		if (!visible)
			return;
		const auto r = rect(20, 112, W - 40, 42);
		c.fillRound(r, 9, blend(color::window, color::warning, 0.13));
		c.fillCircle(r.left + 18, r.top + 21, 4, color::warning);
		c.text(message, D2D1::RectF(r.left + 32, r.top, r.right - (action ? 130.0f : 16.0f), r.bottom), 13, color::text);
		if (action) {
			const auto button = rect(r.right - 118, r.top + 6, 110, 30);
			drawButton(c, button, action == 1 ? T(L"Ativar", L"Turn on") : T(L"Baixar", L"Download"), ButtonKind::Primary, isHover(BannerAction));
			hits.push_back({button, BannerAction, action, -1});
		}
	}

	void App::paintGraph(Canvas& c)
	{
		const auto g = graphArea();
		const auto p = plotArea();
		c.fillRound(g, 10, color::surface);
		if (slotView()) {
			paintSlots(c);
			return;
		}

		// frequency grid
		for (double decade = 10; decade <= 10000; decade *= 10) {
			for (int digit = 1; digit <= 9; ++digit) {
				const double f = decade * digit;
				if (f < lowestShown || f > highestShown)
					continue;
				const bool major = digit == 1 || digit == 2 || digit == 5;
				const float x = xOf(f);
				c.line(x, p.top, x, p.bottom, color::line, 1, major ? 0.9f : 0.4f);
				if (major)
					c.text(f >= 1000 ? formatNumber(f / 1000, 0) + L"k" : formatNumber(f, 0), rect(x - 24, p.bottom + 6, 48, 18), 11, color::faint, Align::Center);
			}
		}

		// level grid
		const int step = range <= 18 ? 6 : (range == 24 ? 12 : 10);
		for (int db = -static_cast<int>(range); db <= static_cast<int>(range); db += step) {
			const float y = yOf(db);
			c.line(p.left, y, p.right, y, db == 0 ? 0x3A3F46 : color::line, 1, db == 0 ? 1.0f : 0.7f);
			c.text((db > 0 ? L"+" : L"") + std::to_wstring(db), rect(g.left + 4, y - 9, 34, 18), 11, color::faint, Align::Right);
		}

		// what plays now
		bool sound = false;
		for (float level : shown)
			sound = sound || level > 0.01f;
		if (sound && IsWindowVisible(hwnd)) {
			// measured from 25 Hz to 18 kHz; beyond that the level fades smoothly to the edges of the graph
			const float height = (p.bottom - p.top) * 0.85f;
			const auto fade = [](double t) { return static_cast<float>(t * t * (3 - 2 * t)); };
			std::vector<D2D1_POINT_2F> points;
			constexpr int fadeSteps = 8;
			const double first = Spectrum::centerOf(0), last = Spectrum::centerOf(Spectrum::bandCount - 1);
			for (int i = 0; i < fadeSteps; ++i) {
				const double t = i / double(fadeSteps);
				const double f = lowestShown * std::pow(first / lowestShown, t);
				points.push_back(D2D1::Point2F(xOf(f), p.bottom - shown.front() * fade(t) * height));
			}
			for (int i = 0; i < Spectrum::bandCount; ++i)
				points.push_back(D2D1::Point2F(xOf(Spectrum::centerOf(i)), p.bottom - shown[static_cast<size_t>(i)] * height));
			for (int i = 1; i <= fadeSteps; ++i) {
				const double t = i / double(fadeSteps);
				const double f = last * std::pow(highestShown / last, t);
				points.push_back(D2D1::Point2F(xOf(f), p.bottom - shown.back() * fade(1 - t) * height));
			}
			c.area(points, p.bottom, accent, 0.07f);
			c.polyline(points, accent, 1.2f, 0.22f);
		}

		// response
		const uint32_t ink = settings.on ? accent : color::faint;
		const float zero = yOf(0);
		auto* target = c.target();
		target->PushAxisAlignedClip(p, D2D1_ANTIALIAS_MODE_ALIASED);
		if (!selectedCurve.empty() && settings.on) {
			std::vector<D2D1_POINT_2F> points;
			for (size_t i = 0; i < curveFrequencies.size(); ++i)
				points.push_back(D2D1::Point2F(xOf(curveFrequencies[i]), yOf(selectedCurve[i])));
			c.area(points, zero, 0xFFFFFF, 0.05f);
			c.polyline(points, 0xFFFFFF, 1.2f, 0.35f);
		}
		std::vector<D2D1_POINT_2F> points;
		for (size_t i = 0; i < curveFrequencies.size() && i < curve.size(); ++i)
			points.push_back(D2D1::Point2F(xOf(curveFrequencies[i]), yOf(curve[i])));
		c.area(points, zero, ink, 0.12f);
		c.polyline(points, ink, 2.2f);
		target->PopAxisAlignedClip();

		// bands
		for (int i = 0; i < static_cast<int>(preset.bands.size()); ++i) {
			const Band& band = preset.bands[i];
			const auto point = nodePoint(i);
			const bool hot = hoverNode == i || dragBand == i;
			const float radius = (i == selected ? 9.5f : 8.5f) + (hot ? 1.0f : 0.0f);
			uint32_t fill = color::window, edge = ink, label = color::text;
			if (!band.enabled) {
				edge = color::faint;
				label = color::faint;
			} else if (i == selected) {
				fill = ink;
				label = 0x0B0C0E;
			}
			c.fillCircle(point.x, point.y, radius, fill);
			c.strokeCircle(point.x, point.y, radius, edge, 1.8f);
			c.text(std::to_wstring(i + 1), rect(point.x - 14, point.y - 10, 28, 20), 10, label, Align::Center, DWRITE_FONT_WEIGHT_SEMI_BOLD);
		}

		// reading of the band under the pointer
		const int shownBand = dragBand >= 0 ? dragBand : hoverNode;
		if (shownBand >= 0 && shownBand < static_cast<int>(preset.bands.size())) {
			const Band& band = preset.bands[shownBand];
			std::wstring reading = hzText(band.frequency) + L" Hz";
			if (filterTypes[band.type].gain)
				reading += L"   " + dbText(band.gain) + L" dB";
			if (filterTypes[band.type].quality)
				reading += std::wstring(L"   ") + (band.type == 8 || band.type == 9 || (band.type >= 10 && band.type <= 13) ? L"" : L"Q ") + qualityText(band);
			const float width = c.textWidth(reading, 12) + 20;
			const auto point = nodePoint(shownBand);
			float left = std::clamp(point.x - width / 2, p.left, p.right - width);
			float top = point.y - 44;
			if (top < p.top)
				top = point.y + 18;
			const auto box = rect(left, top, width, 24);
			c.fillRound(box, 6, color::raised, 0.95f);
			c.text(reading, box, 12, color::text, Align::Center);
		}

		if (!settings.on)
			c.text(T(L"Equalizador desligado", L"Equalizer off"), D2D1::RectF(p.left, p.top, p.right - 8, p.top + 22), 12.5f, color::muted, Align::Right);
		else if (preset.bands.empty())
			c.text(T(L"Dê um clique duplo no gráfico para criar uma banda", L"Double-click the graph to add a band"), D2D1::RectF(p.left, p.top, p.right, p.bottom),
				13, color::muted, Align::Center);
	}

	void App::paintSlots(Canvas& c)
	{
		const auto g = graphArea();
		const auto p = plotArea();
		const int count = static_cast<int>(preset.bands.size());
		const uint32_t ink = settings.on ? accent : color::faint;
		const float zero = yOf(0);

		// level grid
		const int step = range <= 18 ? 6 : (range == 24 ? 12 : 10);
		for (int db = -static_cast<int>(range); db <= static_cast<int>(range); db += step) {
			const float y = yOf(db);
			c.line(p.left, y, p.right, y, db == 0 ? 0x3A3F46 : color::line, 1, db == 0 ? 1.0f : 0.7f);
			c.text((db > 0 ? L"+" : L"") + std::to_wstring(db), rect(g.left + 4, y - 9, 34, 18), 11, color::faint, Align::Right);
		}
		if (count == 0) {
			c.text(T(L"Dê um clique duplo para criar uma banda", L"Double-click to add a band"), p, 13, color::muted, Align::Center);
			return;
		}

		// the selected and hovered columns
		for (int i = 0; i < count; ++i) {
			const auto slot = slotRect(i);
			if (i == selected || hoverNode == i || dragBand == i)
				c.fillRound(D2D1::RectF(slot.left + 2, slot.top - 8, slot.right - 2, slot.bottom + 8), 7, color::raised, i == selected ? 0.9f : 0.5f);
		}

		// what plays now, laid out under the columns: each column shows the sound at its band's frequency
		const bool sound = IsWindowVisible(hwnd) && std::any_of(shown.begin(), shown.end(), [](float v) { return v > 0.01f; });
		if (sound) {
			const auto fade = [](double t) { t = std::clamp(t, 0.0, 1.0); return static_cast<float>(t * t * (3 - 2 * t)); };
			const double first = Spectrum::centerOf(0), last = Spectrum::centerOf(Spectrum::bandCount - 1);
			// measured from 25 Hz to 18 kHz; beyond that the level fades smoothly to the ends of the scale
			const auto playing = [&](double f) -> float {
				if (f <= first)
					return f <= lowestShown ? 0.0f : shown.front() * fade(std::log(f / lowestShown) / std::log(first / lowestShown));
				if (f >= last)
					return f >= highestShown ? 0.0f : shown.back() * fade(std::log(highestShown / f) / std::log(highestShown / last));
				const double position = std::log(f / first) / std::log(last / first) * (Spectrum::bandCount - 1);
				const int below = std::min(static_cast<int>(position), Spectrum::bandCount - 2);
				const float t = static_cast<float>(position - below);
				return shown[static_cast<size_t>(below)] * (1 - t) + shown[static_cast<size_t>(below) + 1] * t;
			};
			// frequency under a point of the graph: log steps from one column to the next, carried on past the ends
			std::vector<float> centers;
			for (int i = 0; i < count; ++i) {
				const auto slot = slotRect(i);
				centers.push_back((slot.left + slot.right) / 2);
			}
			const float slotWidth = slotRect(0).right - slotRect(0).left;
			const auto logOf = [&](int i) { return std::log(std::clamp(preset.bands[static_cast<size_t>(i)].frequency, lowestShown, highestShown)); };
			const auto frequencyUnder = [&](float x) {
				if (count == 1)
					return std::exp(logOf(0) + (x - centers[0]) / slotWidth * std::log(2.0));
				int i = 0;
				if (x >= centers.back())
					i = count - 2;
				else
					while (i + 2 < count && x >= centers[static_cast<size_t>(i) + 1])
						++i;
				double perPixel = (logOf(i + 1) - logOf(i)) / (centers[static_cast<size_t>(i) + 1] - centers[static_cast<size_t>(i)]);
				if ((x < centers.front() || x > centers.back()) && perPixel <= 0)
					perPixel = std::log(2.0) / slotWidth;	// out past the ends, keep going along the scale
				return std::exp(logOf(i) + (x - centers[static_cast<size_t>(i)]) * perPixel);
			};
			const float height = (p.bottom - p.top) * 0.85f;
			std::vector<D2D1_POINT_2F> points;
			constexpr int steps = 240;
			for (int k = 0; k <= steps; ++k) {
				const float x = p.left + (p.right - p.left) * k / steps;
				points.push_back(D2D1::Point2F(x, p.bottom - playing(frequencyUnder(x)) * height));
			}
			c.area(points, p.bottom, accent, 0.07f);
			c.polyline(points, accent, 1.2f, 0.22f);
		}

		std::vector<D2D1_POINT_2F> knobs;
		for (int i = 0; i < count; ++i) {
			const Band& band = preset.bands[i];
			const auto slot = slotRect(i);
			const float x = (slot.left + slot.right) / 2;
			c.line(x, p.top, x, p.bottom, color::line, 2, 0.9f);
			const bool gain = filterTypes[band.type].gain;
			const float y = gain ? std::clamp(yOf(band.gain), p.top, p.bottom) : zero;
			if (gain && band.enabled && std::abs(y - zero) > 0.5f)
				c.fillRound(D2D1::RectF(x - 2, std::min(y, zero), x + 2, std::max(y, zero)), 2, ink, 0.85f);
			knobs.push_back(D2D1::Point2F(x, band.enabled ? y : zero));
			c.text(hzText(band.frequency), D2D1::RectF(slot.left - 4, p.bottom + 6, slot.right + 4, p.bottom + 24), 10.5f,
				i == selected ? color::text : color::faint, Align::Center);
		}

		// smooth line through the bands
		if (knobs.size() >= 2) {
			std::vector<D2D1_POINT_2F> line;
			for (size_t i = 0; i + 1 < knobs.size(); ++i) {
				// eased from one band to the next: smooth, and never beyond either band
				const auto a = knobs[i], b = knobs[i + 1];
				for (int k = 0; k < 12; ++k) {
					const float t = k / 12.0f, eased = t * t * (3 - 2 * t);
					line.push_back(D2D1::Point2F(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * eased));
				}
			}
			line.push_back(knobs.back());
			c.area(line, zero, ink, 0.08f);
			c.polyline(line, ink, 1.6f, 0.55f);
		}

		// the bands' handles: a numbered point for gain filters, the filter's picture for the others
		for (int i = 0; i < count; ++i) {
			const Band& band = preset.bands[i];
			const auto point = nodePoint(i);
			const bool hot = hoverNode == i || dragBand == i;
			if (!filterTypes[band.type].gain) {
				drawShape(c, rect(point.x - 13, point.y - 9, 26, 18), filterShape(band.type), shapeZero, band.enabled ? ink : color::faint, 1.0f);
				continue;
			}
			const float radius = (i == selected ? 9.5f : 8.5f) + (hot ? 1.0f : 0.0f);
			uint32_t fill = color::window, edge = ink, label = color::text;
			if (!band.enabled) {
				edge = color::faint;
				label = color::faint;
			} else if (i == selected) {
				fill = ink;
				label = 0x0B0C0E;
			}
			c.fillCircle(point.x, point.y, radius, fill);
			c.strokeCircle(point.x, point.y, radius, edge, 1.8f);
			c.text(std::to_wstring(i + 1), rect(point.x - 14, point.y - 10, 28, 20), 10, label, Align::Center, DWRITE_FONT_WEIGHT_SEMI_BOLD);
		}

		// reading of the band under the pointer
		const int shownBand = dragBand >= 0 ? dragBand : hoverNode;
		if (shownBand >= 0 && shownBand < count) {
			const Band& band = preset.bands[shownBand];
			std::wstring reading = hzText(band.frequency) + L" Hz";
			if (filterTypes[band.type].gain)
				reading += L"   " + dbText(band.gain) + L" dB";
			else
				reading += std::wstring(L"   ") + filterName(band.type);
			const float width = c.textWidth(reading, 12) + 20;
			const auto point = nodePoint(shownBand);
			const float left = std::clamp(point.x - width / 2, p.left, p.right - width);
			float top = point.y - 40;
			if (top < p.top)
				top = point.y + 16;
			const auto box = rect(left, top, width, 24);
			c.fillRound(box, 6, color::raised, 0.95f);
			c.text(reading, box, 12, color::text, Align::Center);
		}
		if (!settings.on)
			c.text(T(L"Equalizador desligado", L"Equalizer off"), D2D1::RectF(p.left, p.top - 14, p.right - 8, p.top + 6), 12.5f, color::muted, Align::Right);
	}

	void App::paintTable(Canvas& c)
	{
		const auto t = tableArea();
		c.fillRound(t, 10, color::surface);
		const wchar_t* labels[4] = {L"Hz", L"dB", L"Q", T(L"Filtro", L"Filter")};
		c.text(T(L"Banda", L"Band"), rect(t.left + 16, t.top + 4, labelColumn - 16, headerHeight), 12, color::faint);
		for (int row = 0; row < 4; ++row)
			c.text(labels[row], rect(t.left + 16, t.top + headerHeight + row * rowHeight, labelColumn - 16, rowHeight), 12.5f, color::muted);

		const auto clip = D2D1::RectF(t.left + labelColumn, t.top, t.right - 8, t.bottom);
		c.target()->PushAxisAlignedClip(clip, D2D1_ANTIALIAS_MODE_ALIASED);
		const int count = static_cast<int>(preset.bands.size());
		for (int i = 0; i < count; ++i) {
			const Band& band = preset.bands[i];
			const float x = t.left + labelColumn + i * column - tableScroll;
			if (x + column < clip.left || x > clip.right)
				continue;
			const auto columnBox = rect(x, t.top + 5, column - 4, headerHeight + 4 * rowHeight - 2);
			if (i == selected)
				c.fillRound(columnBox, 8, color::raised);
			const auto header = rect(x, t.top + 5, column - 4, headerHeight - 2);
			const bool hoverHeader = hoverBand == i && (hoverKind == Header || hoverKind == RemoveBand);
			const uint32_t dim = band.enabled ? color::text : color::faint;
			c.text(std::to_wstring(i + 1) + (band.enabled ? L"" : T(L"  (desl.)", L"  (off)")), rect(x + 8, header.top, column - 30, headerHeight - 2), 12,
				i == selected ? accent : (band.enabled ? color::muted : color::faint), Align::Left, DWRITE_FONT_WEIGHT_SEMI_BOLD);
			hits.push_back({header, Header, i, -1});
			if (hoverHeader) {
				const auto remove = rect(x + column - 26, header.top + 4, 20, 20);
				if (isHover(RemoveBand, i))
					c.fillRound(remove, 5, color::hover);
				c.line(remove.left + 6, remove.top + 6, remove.right - 6, remove.bottom - 6, color::muted, 1.3f);
				c.line(remove.right - 6, remove.top + 6, remove.left + 6, remove.bottom - 6, color::muted, 1.3f);
				hits.push_back({remove, RemoveBand, i, -1});
			}
			for (int row = 0; row < 4; ++row) {
				const auto cell = cellRect(i, row);
				const bool usable = applicable(band, row);
				const bool editing = edit && editBand == i && editRow == row;
				if (editing) {
					c.fillRound(cell, 6, color::window);
					c.strokeRound(cell, 6, accent, 1.2f, 0.9f);
					continue;
				}
				if (usable && isHover(Cell, i, row))
					c.fillRound(cell, 6, color::hover);
				std::wstring value;
				switch (row) {
				case 0:
					value = hzText(band.frequency);
					break;
				case 1:
					value = usable ? dbText(band.gain) : L"—";
					break;
				case 2:
					value = usable ? qualityText(band) : L"—";
					break;
				default:
					value = shortNames[band.type][portuguese ? 0 : 1];
					break;
				}
				if (row == 3) {
					// picture of the filter and its short name
					drawShape(c, D2D1::RectF(cell.left + 3, cell.top + 2, cell.left + 33, cell.bottom - 2), filterShape(band.type), shapeZero,
						band.enabled ? accent : color::faint, 1.0f, filterBadge(band.type));
					c.text(value, D2D1::RectF(cell.left + 37, cell.top, cell.right - 2, cell.bottom), 12, dim);
				} else {
					c.text(value, D2D1::RectF(cell.left + 4, cell.top, cell.right - 4, cell.bottom), 13, usable ? dim : color::faint, Align::Center);
				}
				if (usable)
					hits.push_back({cell, Cell, i, row});
			}
		}
		if (count < maxBands) {
			const float x = t.left + labelColumn + count * column - tableScroll;
			const auto add = rect(x, t.top + 5, addColumn - 6, headerHeight + 4 * rowHeight - 2);
			if (isHover(AddColumn))
				c.fillRound(add, 8, color::raised);
			const float cx = (add.left + add.right) / 2, cy = (add.top + add.bottom) / 2;
			const uint32_t ink = isHover(AddColumn) ? color::text : color::muted;
			c.line(cx - 6, cy, cx + 6, cy, ink, 1.6f);
			c.line(cx, cy - 6, cx, cy + 6, ink, 1.6f);
			hits.push_back({add, AddColumn, -1, -1});
		}
		c.target()->PopAxisAlignedClip();

		const float visible = clip.right - clip.left;
		const float content = contentWidth() - labelColumn;
		if (content > visible) {
			const float track = visible;
			const float thumb = std::max(40.0f, track * visible / content);
			const float offset = (track - thumb) * (tableScroll / (content - visible));
			c.fillRound(rect(clip.left + offset, t.bottom - 7, thumb, 4), 2, color::hover);
		}
	}

	// ---- menus -----------------------------------------------------------------

	void App::openPresetMenu(const D2D1_RECT_F& r)
	{
		std::vector<MenuItem> items;
		for (size_t i = 0; i < presetNames.size(); ++i) {
			MenuItem item;
			item.id = 100 + static_cast<int>(i);
			item.text = presetNames[i];
			item.checked = presetNames[i] == settings.preset;
			items.push_back(item);
		}
		if (!items.empty())
			items.push_back({});
		items.push_back({1, T(L"Começar do zero (plano)", L"Start from scratch (flat)")});
		items.push_back({2, T(L"Abrir pasta de presets", L"Open presets folder")});
		const float s = canvas.scale();
		const int chosen = showMenu(hwnd, below(hwnd, r, s), items, r.right - r.left, topOf(hwnd, r, s));
		if (chosen >= 100 && discardChanges()) {
			loadPreset(presetNames[static_cast<size_t>(chosen - 100)]);
			updateTray();
		} else if (chosen == 1 && discardChanges()) {
			endEdit(false);
			preset = flatPreset();
			savedPreset = preset;
			settings.preset.clear();
			selected = -2;
			select(0);
			tableScroll = 0;
			changed();
			updateRange();
			updateTray();
		} else if (chosen == 2) {
			openPresetFolder();
		}
	}

	void App::openMoreMenu(const D2D1_RECT_F& r)
	{
		const bool named = !settings.preset.empty();
		std::vector<MenuItem> items{
			{1, T(L"Salvar como…", L"Save as…")},
			{2, T(L"Renomear…", L"Rename…"), false, named},
			{3, T(L"Excluir", L"Delete"), false, named},
			{},
			{4, T(L"Importar…", L"Import…")},
			{5, T(L"Exportar…", L"Export…")},
			{},
			{6, T(L"Restaurar presets de fábrica", L"Restore factory presets")},
			{7, T(L"Abrir pasta de presets", L"Open presets folder")},
		};
		const float s = canvas.scale();
		switch (showMenu(hwnd, below(hwnd, r, s), items, 0, topOf(hwnd, r, s))) {
		case 1:
			savePreset(true);
			break;
		case 2:
			renamePreset();
			break;
		case 3:
			deletePreset();
			break;
		case 4:
			importPreset();
			break;
		case 5:
			exportPreset();
			break;
		case 6:
			if (confirm(hwnd, T(L"Presets de fábrica", L"Factory presets"),
					T(L"Recria os presets que vêm com o System Sound. Os de mesmo nome voltam ao original; os seus continuam.",
						L"Recreates the presets that come with System Sound. Those with the same name go back to the original; yours stay."),
					T(L"Restaurar", L"Restore")))
				restoreFactoryPresets(true);
			break;
		case 7:
			openPresetFolder();
			break;
		}
	}

	void App::openTargetMenu(const D2D1_RECT_F& r)
	{
		std::vector<MenuItem> items;
		items.push_back({1, T(L"Todos os dispositivos", L"All devices"), settings.target.empty()});
		items.push_back({});
		for (size_t i = 0; i < outputs.size(); ++i) {
			MenuItem item;
			item.id = 100 + static_cast<int>(i);
			item.text = outputs[i].name.empty() ? outputs[i].adapter : outputs[i].name;
			item.checked = _wcsicmp(outputs[i].guid.c_str(), settings.target.c_str()) == 0;
			if (outputs[i].isDefault)
				item.detail = T(L"padrão", L"default");
			else if (engineRead && !engineOn(outputs[i].guid))
				item.detail = T(L"inativo", L"inactive");
			items.push_back(item);
		}
		const float s = canvas.scale();
		const int chosen = showMenu(hwnd, below(hwnd, r, s), items, r.right - r.left, topOf(hwnd, r, s));
		if (chosen == 1)
			settings.target.clear();
		else if (chosen >= 100)
			settings.target = outputs[static_cast<size_t>(chosen - 100)].guid;
		else
			return;
		changed(false);
		refreshSettingsWindow();
	}

	void App::openFilterMenu(int band, const D2D1_RECT_F& r)
	{
		if (band < 0 || band >= static_cast<int>(preset.bands.size()))
			return;
		std::vector<MenuItem> items;
		for (int type = 0; type < filterTypeCount; ++type) {
			MenuItem item;
			item.id = 1 + type;
			item.text = filterName(type);
			item.checked = preset.bands[band].type == type;
			item.shape = filterShape(type);
			item.shapeZero = shapeZero;
			item.shapeBadge = filterBadge(type);
			items.push_back(item);
		}
		const float s = canvas.scale();
		const int chosen = showMenu(hwnd, below(hwnd, r, s), items, 220, topOf(hwnd, r, s));
		if (chosen <= 0)
			return;
		Band& b = preset.bands[band];
		const int type = chosen - 1;
		if (type != b.type) {
			b.type = type;
			b.quality = qualityFor(type, b.quality);
			changed();
			updateRange();
		}
	}

	void App::openBandMenu(int band, POINT at)
	{
		if (band < 0 || band >= static_cast<int>(preset.bands.size()))
			return;
		select(band);
		const Band& b = preset.bands[band];
		std::vector<MenuItem> items{
			{1, T(L"Ativada", L"Enabled"), b.enabled},
			{2, T(L"Zerar ganho", L"Reset gain"), false, filterTypes[b.type].gain && b.gain != 0},
			{3, T(L"Duplicar", L"Duplicate"), false, static_cast<int>(preset.bands.size()) < maxBands},
			{},
			{4, T(L"Remover banda", L"Remove band")},
		};
		switch (showMenu(hwnd, at, items)) {
		case 1:
			preset.bands[band].enabled = !preset.bands[band].enabled;
			changed();
			break;
		case 2:
			preset.bands[band].gain = 0;
			changed();
			updateRange();
			break;
		case 3: {
			const Band copy = preset.bands[band];
			preset.bands.push_back(copy);
			selected = -2;
			select(static_cast<int>(preset.bands.size()) - 1);
			changed();
			break;
		}
		case 4:
			removeBand(band);
			break;
		}
	}

	void App::openTrayMenu(POINT at)
	{
		const bool visible = IsWindowVisible(hwnd) && !IsIconic(hwnd);
		std::vector<MenuItem> items{
			{1, visible ? T(L"Ocultar janela", L"Hide window") : T(L"Mostrar janela", L"Show window")},
			{2, T(L"Equalizador ligado", L"Equalizer on"), settings.on},
		};
		if (!presetNames.empty()) {
			items.push_back({});
			for (size_t i = 0; i < presetNames.size() && i < 12; ++i)
				items.push_back({100 + static_cast<int>(i), presetNames[i], presetNames[i] == settings.preset});
		}
		items.push_back({});
		items.push_back({3, T(L"Configurações…", L"Settings…")});
		items.push_back({4, T(L"Sair", L"Exit")});
		SetForegroundWindow(hwnd);
		const int chosen = showMenu(hwnd, at, items, 200, at.y);
		if (chosen == 1)
			showWindow(!visible);
		else if (chosen == 2)
			setPower(!settings.on);
		else if (chosen == 3)
			showSettings(*this);
		else if (chosen == 4)
			DestroyWindow(hwnd);
		else if (chosen >= 100 && discardChanges()) {
			loadPreset(presetNames[static_cast<size_t>(chosen - 100)]);
			updateTray();
		}
	}

	// ---- window ----------------------------------------------------------------

	void App::setPower(bool on)
	{
		settings.on = on;
		changed(false);
		updateTray();
		refreshSettingsWindow();
	}

	void App::showWindow(bool show)
	{
		if (show) {
			ShowWindow(hwnd, IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
			SetForegroundWindow(hwnd);
			spectrum.start();
			SetTimer(hwnd, timerFrame, 33, nullptr);
		} else {
			endEdit(true);
			RECT r;
			if (!IsIconic(hwnd) && GetWindowRect(hwnd, &r)) {
				settings.windowX = r.left;
				settings.windowY = r.top;
			}
			ShowWindow(hwnd, SW_HIDE);
			spectrum.stop();
			KillTimer(hwnd, timerFrame);
			shown.fill(0);
			settings.save();
		}
	}

	void App::closeToTray()
	{
		showWindow(false);
		if (!settings.trayHintShown) {
			settings.trayHintShown = true;
			settings.save();
			notify(T(L"O System Sound continua ativo", L"System Sound keeps running"),
				T(L"O equalizador segue funcionando. Abra a janela pelo ícone na área de notificação.",
					L"The equalizer keeps working. Open the window from the icon in the notification area."));
		}
	}

	void App::placeWindow()
	{
		POINT corner{settings.windowX, settings.windowY};
		const bool saved = settings.windowX != INT_MIN && MonitorFromPoint(corner, MONITOR_DEFAULTTONULL) != nullptr;
		if (saved)
			SetWindowPos(hwnd, nullptr, corner.x, corner.y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
		const float s = static_cast<float>(GetDpiForWindow(hwnd)) / 96.0f;
		const int width = static_cast<int>(std::ceil(W * s)), height = static_cast<int>(std::ceil(H * s));
		MONITORINFO info{sizeof(info)};
		GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY), &info);
		const RECT work = info.rcWork;
		int x = (work.left + work.right - width) / 2, y = (work.top + work.bottom - height) / 2;
		if (saved) {
			x = std::clamp<int>(corner.x, work.left, std::max<int>(work.left, work.right - width));
			y = std::clamp<int>(corner.y, work.top, std::max<int>(work.top, work.bottom - height));
		}
		SetWindowPos(hwnd, nullptr, x, y, width, height, SWP_NOZORDER | SWP_NOACTIVATE);
	}

	void App::animateSpectrum()
	{
		if (IsIconic(hwnd) || !IsWindowVisible(hwnd))
			return;
		const auto levels = spectrum.levels();
		bool moved = false;
		for (size_t i = 0; i < shown.size(); ++i) {
			const float target = levels[i];
			const float next = target > shown[i] ? shown[i] + (target - shown[i]) * 0.6f : std::max(target, shown[i] * 0.88f - 0.004f);
			if (std::abs(next - shown[i]) > 0.001f)
				moved = true;
			shown[i] = std::max(0.0f, next);
		}
		if (moved) {
			const auto g = graphArea();
			const float s = canvas.scale();
			RECT area{static_cast<LONG>(g.left * s), static_cast<LONG>(g.top * s), static_cast<LONG>(g.right * s) + 1, static_cast<LONG>(g.bottom * s) + 1};
			InvalidateRect(hwnd, &area, FALSE);
		}
	}

	void App::wheel(float x, float y, double steps)
	{
		const Hit* hit = hitAt(x, y);
		if (hit && hit->kind == Preamp) {
			applyValue(-1, preampRow, preset.preamp + 0.5 * steps);
			return;
		}
		if (hit && hit->kind == Cell && !edit) {
			Band& band = preset.bands[hit->band];
			if (hit->row == 0)
				band.frequency = roundFrequency(std::clamp(band.frequency * std::pow(2.0, steps / 12), minFrequency, maxFrequency));
			else if (hit->row == 1)
				band.gain = std::clamp(std::round((band.gain + 0.5 * steps) * 10) / 10, -gainLimit, gainLimit);
			else if (hit->row == 2)
				stepQuality(band, steps);
			else
				return;
			select(hit->band);
			changed();
			updateRange();
			return;
		}
		if (inside(plotArea(), x, y)) {
			const int node = nodeAt(x, y);
			if (node >= 0) {
				select(node);
				Band& band = preset.bands[node];
				if (slotView() && filterTypes[band.type].gain)
					band.gain = std::clamp(std::round((band.gain + 0.5 * steps) * 10) / 10, -gainLimit, gainLimit);
				else
					stepQuality(band, steps);
				changed();
				updateRange();
			}
			return;
		}
		if (inside(tableArea(), x, y)) {
			endEdit(true);
			tableScroll -= static_cast<float>(steps) * column;
			clampScroll();
			redraw();
		}
	}

	void App::click(const Hit& hit)
	{
		switch (hit.kind) {
		case Close:
			closeToTray();
			break;
		case Minimize:
			ShowWindow(hwnd, SW_MINIMIZE);
			break;
		case Gear:
			showSettings(*this);
			break;
		case Power:
			setPower(!settings.on);
			break;
		case PresetBox:
			openPresetMenu(hit.r);
			break;
		case Save:
			savePreset(settings.preset.empty());
			break;
		case More:
			openMoreMenu(hit.r);
			break;
		case Preamp:
			beginEdit(-1, preampRow);
			break;
		case View:
			if ((hit.band == 1) != settings.curveView) {
				settings.curveView = hit.band == 1;
				settings.save();
				hoverNode = -1;
				redraw();
			}
			break;
		case Target:
			openTargetMenu(hit.r);
			break;
		case BannerAction:
			if (hit.band == 2)
				ShellExecuteW(hwnd, L"open", releasesPage, nullptr, nullptr, SW_SHOWNORMAL);
			else
				activateEngine(settings.target.empty() ? defaultGuid : settings.target, true);
			break;
		case Cell:
			select(hit.band);
			if (hit.row == 3)
				openFilterMenu(hit.band, hit.r);
			else
				beginEdit(hit.band, hit.row);
			break;
		case AddColumn:
			addBand(0, 0);
			break;
		case Header:
			select(hit.band);
			break;
		case RemoveBand:
			removeBand(hit.band);
			break;
		}
	}

	LRESULT CALLBACK App::windowProc(HWND window, UINT message, WPARAM wParam, LPARAM lParam)
	{
		if (message == WM_NCCREATE) {
			auto* app = static_cast<App*>(reinterpret_cast<CREATESTRUCTW*>(lParam)->lpCreateParams);
			app->hwnd = window;
			SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(app));
		}
		auto* app = reinterpret_cast<App*>(GetWindowLongPtrW(window, GWLP_USERDATA));
		return app ? app->handle(message, wParam, lParam) : DefWindowProcW(window, message, wParam, lParam);
	}

	LRESULT App::handle(UINT message, WPARAM wParam, LPARAM lParam)
	{
		LRESULT result = 0;
		if (frameMessage(hwnd, message, wParam, lParam, result, captionHeight, captionGap))
			return result;
		const float s = canvas.scale();
		switch (message) {
		case WM_CREATE:
			canvas.attach(hwnd);
			setupFrame(hwnd);
			return 0;
		case WM_PAINT: {
			PAINTSTRUCT ps;
			BeginPaint(hwnd, &ps);
			paint();
			EndPaint(hwnd, &ps);
			return 0;
		}
		case WM_ERASEBKGND:
			return 1;
		case WM_SIZE:
			canvas.resize();
			redraw();
			return 0;
		case WM_DPICHANGED: {
			endEdit(true);
			const RECT* suggested = reinterpret_cast<RECT*>(lParam);
			SetWindowPos(hwnd, nullptr, suggested->left, suggested->top, suggested->right - suggested->left, suggested->bottom - suggested->top,
				SWP_NOZORDER | SWP_NOACTIVATE);
			canvas.resize();
			redraw();
			return 0;
		}
		case WM_MOUSEMOVE: {
			const float x = GET_X_LPARAM(lParam) / s, y = GET_Y_LPARAM(lParam) / s;
			if (!mouseTracked) {
				TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, hwnd, 0};
				TrackMouseEvent(&track);
				mouseTracked = true;
			}
			if (dragBand >= 0 && dragBand < static_cast<int>(preset.bands.size())) {
				const auto p = plotArea();
				Band& band = preset.bands[dragBand];
				if (slotView()) {		// band view: only the height
					if (filterTypes[band.type].gain && band.enabled)
						band.gain = std::round(dbAt(std::clamp(y, p.top, p.bottom)) * 10) / 10;
					changed();
					return 0;
				}
				dragGainOnly = (wParam & MK_SHIFT) != 0;
				if (!dragGainOnly)
					band.frequency = roundFrequency(frequencyAt(std::clamp(x, p.left, p.right)));
				if (filterTypes[band.type].gain && band.enabled)
					band.gain = gainFor(dragBand, dbAt(std::clamp(y, p.top, p.bottom)));
				changed();
				return 0;
			}
			const Hit* hit = hitAt(x, y);
			const int kind = hit ? hit->kind : 0, band = hit ? hit->band : -1, row = hit ? hit->row : -1;
			const int node = !hit && inside(plotArea(), x, y) ? nodeAt(x, y) : -1;
			if (kind != hoverKind || band != hoverBand || row != hoverRow || node != hoverNode) {
				hoverKind = kind;
				hoverBand = band;
				hoverRow = row;
				hoverNode = node;
				redraw();
			}
			return 0;
		}
		case WM_MOUSELEAVE:
			mouseTracked = false;
			if (hoverKind || hoverNode >= 0) {
				hoverKind = 0;
				hoverBand = hoverRow = hoverNode = -1;
				redraw();
			}
			return 0;
		case WM_SETCURSOR:
			if (LOWORD(lParam) == HTCLIENT && (hoverNode >= 0 || dragBand >= 0)) {
				SetCursor(LoadCursorW(nullptr, slotView() ? IDC_SIZENS : IDC_SIZEALL));
				return TRUE;
			}
			break;
		case WM_LBUTTONDOWN: {
			const float x = GET_X_LPARAM(lParam) / s, y = GET_Y_LPARAM(lParam) / s;
			SetFocus(hwnd);
			if (const Hit* hit = hitAt(x, y)) {
				const Hit copy = *hit;
				if (edit && !(copy.kind == Cell && copy.band == editBand && copy.row == editRow))
					endEdit(true);
				click(copy);
				return 0;
			}
			endEdit(true);
			if (inside(plotArea(), x, y)) {
				const int node = nodeAt(x, y);
				if (node >= 0) {
					select(node);
					dragBand = node;
					SetCapture(hwnd);
				}
			}
			return 0;
		}
		case WM_LBUTTONUP:
			if (dragBand >= 0) {
				dragBand = -1;
				ReleaseCapture();
				updateRange();
			}
			return 0;
		case WM_CAPTURECHANGED:
			if (dragBand >= 0) {
				dragBand = -1;
				updateRange();
			}
			return 0;
		case WM_LBUTTONDBLCLK: {
			const float x = GET_X_LPARAM(lParam) / s, y = GET_Y_LPARAM(lParam) / s;
			if (hitAt(x, y)) {
				const Hit copy = *hitAt(x, y);
				if (copy.kind == Header) {
					preset.bands[copy.band].enabled = !preset.bands[copy.band].enabled;
					changed();
				}
				return 0;
			}
			if (!inside(plotArea(), x, y))
				return 0;
			const int node = nodeAt(x, y);
			if (node >= 0) {
				Band& band = preset.bands[node];
				if (filterTypes[band.type].gain)
					band.gain = 0;
				else
					band.enabled = !band.enabled;
				changed();
				updateRange();
			} else if (slotView()) {
				if (preset.bands.empty())
					addBand(0, 0);
			} else {
				const double frequency = frequencyAt(x);
				addBand(frequency, dbAt(y) - levelAt(frequency));	// the new point lands where the click was
				updateRange();
			}
			return 0;
		}
		case WM_RBUTTONUP: {
			const float x = GET_X_LPARAM(lParam) / s, y = GET_Y_LPARAM(lParam) / s;
			POINT at{GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam)};
			ClientToScreen(hwnd, &at);
			int band = -1;
			if (const Hit* hit = hitAt(x, y); hit && (hit->kind == Header || hit->kind == Cell))
				band = hit->band;
			else if (inside(plotArea(), x, y))
				band = nodeAt(x, y);
			if (band >= 0) {
				endEdit(true);
				openBandMenu(band, at);
			}
			return 0;
		}
		case WM_MOUSEWHEEL:
		case WM_MOUSEHWHEEL: {
			POINT point{GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam)};
			ScreenToClient(hwnd, &point);
			double steps = GET_WHEEL_DELTA_WPARAM(wParam) / 120.0;
			if (message == WM_MOUSEHWHEEL) {
				if (inside(tableArea(), point.x / s, point.y / s)) {
					tableScroll += static_cast<float>(steps) * column;
					clampScroll();
					redraw();
				}
				return 0;
			}
			if (GET_KEYSTATE_WPARAM(wParam) & MK_SHIFT && inside(tableArea(), point.x / s, point.y / s)) {
				tableScroll -= static_cast<float>(steps) * column;
				clampScroll();
				redraw();
				return 0;
			}
			wheel(point.x / s, point.y / s, steps);
			return 0;
		}
		case WM_KEYDOWN:
			if (wParam == VK_DELETE && selected >= 0)
				removeBand(selected);
			else if (wParam == VK_LEFT && selected > 0)
				select(selected - 1);
			else if (wParam == VK_RIGHT)
				select(selected + 1);
			else if (wParam == 'S' && GetKeyState(VK_CONTROL) < 0)
				savePreset(settings.preset.empty());
			else if (wParam == VK_INSERT || (wParam == 'N' && GetKeyState(VK_CONTROL) < 0))
				addBand(0, 0);
			return 0;
		case WM_COMMAND:
			if (edit && reinterpret_cast<HWND>(lParam) == edit && HIWORD(wParam) == EN_KILLFOCUS)
				endEdit(true);
			return 0;
		case WM_CTLCOLOREDIT:
			return textBoxColors(reinterpret_cast<HDC>(wParam));
		case WM_APP_EDIT:
			if (edit && reinterpret_cast<HWND>(lParam) == edit)
				endEdit(wParam != 0, wParam == 2 ? 1 : (wParam == 3 ? -1 : 0));
			return 0;
		case WM_TIMER:
			if (wParam == timerFrame) {
				animateSpectrum();
			} else {
				KillTimer(hwnd, wParam);
				if (wParam == timerEngine)
					writeEngine();
				else if (wParam == timerState)
					saveState();
				else if (wParam == timerDevices)
					onDevices();
			}
			return 0;
		case WM_APP_SHOW:
			showWindow(true);
			return 0;
		case WM_APP_TRAY: {
			const UINT event = LOWORD(lParam);
			if (event == NIN_SELECT || event == NIN_KEYSELECT || event == WM_LBUTTONUP) {
				const bool visible = IsWindowVisible(hwnd) && !IsIconic(hwnd) && GetForegroundWindow() == hwnd;
				if (visible)
					showWindow(false);
				else
					showWindow(true);
			} else if (event == WM_CONTEXTMENU) {
				openTrayMenu(POINT{GET_X_LPARAM(wParam), GET_Y_LPARAM(wParam)});
			}
			return 0;
		}
		case WM_APP_DEVICES:
			SetTimer(hwnd, timerDevices, 300, nullptr);
			return 0;
		case WM_APP_ENGINE: {
			auto* devices = reinterpret_cast<std::vector<EngineDevice>*>(lParam);
			engineDevices = std::move(*devices);
			delete devices;
			engineRead = true;
			enginePath = engineFolder();
			redraw();
			refreshSettingsWindow();
			return 0;
		}
		case WM_APP_UPDATE:
			if (wParam == 2) {
				auto* path = reinterpret_cast<std::wstring*>(lParam);
				const std::wstring setup = *path;
				delete path;
				downloading = false;
				refreshSettingsWindow();
				if (setup.empty()) {
					inform(hwnd, T(L"Atualização", L"Update"), T(L"Não foi possível baixar o instalador. Tente pela página de versões.",
						L"Could not download the installer. Try the releases page."));
				} else if (reinterpret_cast<INT_PTR>(ShellExecuteW(hwnd, L"open", setup.c_str(), nullptr, nullptr, SW_SHOWNORMAL)) > 32) {
					DestroyWindow(hwnd);
				}
			} else {
				auto* found = reinterpret_cast<Release*>(lParam);
				release = *found;
				delete found;
				checking = false;
				releaseChecked = true;
				if (release.ok) {
					settings.lastUpdateCheck = today();
					settings.save();
				}
				if (wParam == 0 && updateAvailable() && settings.trayNotifications)
					notify(T(L"Nova versão disponível", L"New version available"),
						T(L"O System Sound ", L"System Sound ") + release.version + T(L" está disponível. Instale em Configurações › Sobre.",
							L" is available. Install it in Settings › About."));
				redraw();
				refreshSettingsWindow();
			}
			return 0;
		case WM_CLOSE:
			closeToTray();
			return 0;
		case WM_QUERYENDSESSION:
			saveState();
			return TRUE;
		case WM_DESTROY:
			endEdit(true);
			KillTimer(hwnd, timerFrame);
			writeEngine();
			if (IsWindowVisible(hwnd)) {
				RECT r;
				if (!IsIconic(hwnd) && GetWindowRect(hwnd, &r)) {
					settings.windowX = r.left;
					settings.windowY = r.top;
				}
			}
			saveState();
			Shell_NotifyIconW(NIM_DELETE, &tray);
			watcher.stop();
			spectrum.stop();
			PostQuitMessage(0);
			return 0;
		default:
			if (message == taskbarCreated && taskbarCreated) {
				updateTray(true);
				return 0;
			}
		}
		return DefWindowProcW(hwnd, message, wParam, lParam);
	}

	int App::run(bool hidden)
	{
		instance = this;
		// Portuguese unless SystemSound.ini asks for English ([General] Language=en).
		wchar_t language[8] = L"";
		GetPrivateProfileStringW(L"General", L"Language", L"pt", language, 8, (exeFolder() + L"\\SystemSound.ini").c_str());
		portuguese = _wcsicmp(language, L"en") != 0;
		const std::wstring folder = exeFolder();
		const bool freshInstall = !fileExists(folder + L"\\SystemSound.ini") && !fileExists(folder + L"\\peace.ini");
		settings.load();
		accent = settings.accent;
		const std::wstring link = startupLink();
		if (!link.empty() && fileExists(link)) {
			// a shortcut to a copy that was moved or deleted, or to another copy in place of the installed one: point it here
			const std::wstring target = shortcutTarget(link);
			if (!samePath(target, exePath()) && (target.empty() || !fileExists(target) || installedCopy()))
				setStartup(true);
		} else if (freshInstall && installedCopy()) {
			setStartup(true);		// the installer promises it; the user can turn it off in the settings
		}
		enginePath = engineFolder();

		refreshPresetNames();
		if (presetNames.empty())
			restoreFactoryPresets(false);

		std::string data;
		Preset loaded;
		if (readFile(settings.statePath(), data) && readPeace(data, loaded))
			preset = loaded;
		else if (!settings.preset.empty() && readFile(settings.presetPath(settings.preset), data) && readPeace(data, loaded))
			preset = loaded;
		else
			preset = flatPreset();
		savedPreset = preset;
		if (!settings.preset.empty()) {
			Preset file;
			if (readFile(settings.presetPath(settings.preset), data) && (readPeace(data, file) || readEqualizerApo(data, file)))
				savedPreset = file;
			else
				settings.preset.clear();
		}
		selected = preset.bands.empty() ? -1 : 0;
		recomputeCurve();
		updateRange();

		const HINSTANCE module = GetModuleHandleW(nullptr);
		WNDCLASSEXW windowClass{sizeof(windowClass)};
		windowClass.style = CS_DBLCLKS;
		windowClass.lpfnWndProc = windowProc;
		windowClass.hInstance = module;
		windowClass.hIcon = LoadIconW(module, MAKEINTRESOURCEW(1));
		windowClass.hIconSm = static_cast<HICON>(LoadImageW(module, MAKEINTRESOURCEW(1), IMAGE_ICON, GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), 0));
		windowClass.hCursor = LoadCursorW(nullptr, IDC_ARROW);
		windowClass.lpszClassName = mainClass;
		RegisterClassExW(&windowClass);

		CreateWindowExW(0, mainClass, appName, WS_POPUP | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | WS_CLIPCHILDREN, CW_USEDEFAULT, CW_USEDEFAULT, 200, 200,
			nullptr, nullptr, module, this);
		if (!hwnd)
			return 1;
		placeWindow();

		taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
		ChangeWindowMessageFilterEx(hwnd, taskbarCreated, MSGFLT_ALLOW, nullptr);
		updateTray(true);
		watcher.start(hwnd);
		onDevices(true);
		writeEngine();
		if (settings.checkUpdates && settings.lastUpdateCheck != today())
			checkUpdates(false);

		if (!hidden)
			showWindow(true);

		MSG message;
		while (GetMessageW(&message, nullptr, 0, 0) > 0) {
			TranslateMessage(&message);
			DispatchMessageW(&message);
		}
		instance = nullptr;
		return 0;
	}
}
