#include "Settings.h"

namespace ss
{
	namespace
	{
		std::wstring iniPath() { return exeFolder() + L"\\SystemSound.ini"; }

		std::wstring readText(const std::wstring& file, const wchar_t* section, const wchar_t* key, const wchar_t* fallback = L"")
		{
			std::wstring buffer(2048, L'\0');
			const DWORD length = GetPrivateProfileStringW(section, key, fallback, buffer.data(), static_cast<DWORD>(buffer.size()), file.c_str());
			buffer.resize(length);
			return buffer;
		}

		bool readFlag(const std::wstring& file, const wchar_t* section, const wchar_t* key, bool fallback)
		{
			const std::wstring text = readText(file, section, key, fallback ? L"1" : L"0");
			return text != L"0" && !text.empty();
		}

		std::vector<std::wstring> keysOf(const std::wstring& file, const wchar_t* section)
		{
			std::vector<std::wstring> result;
			std::wstring buffer(32768, L'\0');
			const DWORD length = GetPrivateProfileStringW(section, nullptr, L"", buffer.data(), static_cast<DWORD>(buffer.size()), file.c_str());
			size_t start = 0;
			while (start < length) {
				const std::wstring key = buffer.c_str() + start;
				if (key.empty())
					break;
				result.push_back(key);
				start += key.size() + 1;
			}
			return result;
		}

		uint32_t parseColor(const std::wstring& text, uint32_t fallback)
		{
			if (text.size() != 6)
				return fallback;
			wchar_t* end = nullptr;
			const unsigned long value = wcstoul(text.c_str(), &end, 16);
			return end && *end == L'\0' ? static_cast<uint32_t>(value) : fallback;
		}

		std::wstring lower(std::wstring text)
		{
			for (auto& c : text)
				c = static_cast<wchar_t>(towlower(c));
			return text;
		}
	}

	void Settings::load()
	{
		const std::wstring file = iniPath();
		profilesFolder = documentsFolder() + L"\\System Sound";
		if (!fileExists(file)) {
			// First run of this interface: take over the old one's settings (peace.ini next to the program).
			const std::wstring old = exeFolder() + L"\\peace.ini";
			if (fileExists(old)) {
				accent = parseColor(readText(old, L"General", L"Accent Color"), accent);
				trayNotifications = readFlag(old, L"General", L"Show Tray Message", true);
				checkUpdates = readFlag(old, L"General", L"Check Newer Version", true);
				on = readFlag(old, L"General", L"OnOff", true);
				std::wstring folder = readText(old, L"General", L"Configurations Path");
				while (!folder.empty() && folder.back() == L'\\')
					folder.pop_back();
				if (!folder.empty() && lower(folder) != lower(exeFolder()))
					profilesFolder = folder;
				for (const auto& key : keysOf(old, L"Automation Active Device")) {
					// "preset|device name|{guid}"
					const std::wstring value = readText(old, L"Automation Active Device", key.c_str());
					const auto first = value.find(L'|'), last = value.rfind(L'|');
					if (first == std::wstring::npos || last == first)
						continue;
					links[lower(value.substr(last + 1))] = value.substr(0, first);
				}
			}
			CreateDirectoryW(profilesFolder.c_str(), nullptr);
			save();
			return;
		}
		accent = parseColor(readText(file, L"General", L"Accent"), accent);
		const std::wstring folder = readText(file, L"General", L"Presets Folder");
		if (!folder.empty())
			profilesFolder = folder;
		on = readFlag(file, L"General", L"On", true);
		trayNotifications = readFlag(file, L"General", L"Tray Notifications", true);
		checkUpdates = readFlag(file, L"General", L"Check Updates", true);
		lastUpdateCheck = readText(file, L"General", L"Last Update Check");
		preset = readText(file, L"General", L"Preset");
		target = lower(readText(file, L"General", L"Target"));
		trayHintShown = readFlag(file, L"General", L"Tray Hint Shown", false);
		curveView = readText(file, L"General", L"Graph") == L"curve";
		const std::wstring x = readText(file, L"Window", L"X"), y = readText(file, L"Window", L"Y");
		if (!x.empty() && !y.empty()) {
			windowX = _wtoi(x.c_str());
			windowY = _wtoi(y.c_str());
		}
		for (const auto& key : keysOf(file, L"Links"))
			links[lower(key)] = readText(file, L"Links", key.c_str());
		CreateDirectoryW(profilesFolder.c_str(), nullptr);
	}

	void Settings::save() const
	{
		const std::wstring file = iniPath();
		if (!fileExists(file)) {	// UTF-16 file, so names with accents survive
			HANDLE created = CreateFileW(file.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
			if (created != INVALID_HANDLE_VALUE) {
				const unsigned char bom[] = {0xFF, 0xFE};
				DWORD written = 0;
				WriteFile(created, bom, sizeof(bom), &written, nullptr);
				CloseHandle(created);
			}
		}
		wchar_t hex[16];
		swprintf_s(hex, L"%06X", accent & 0xFFFFFF);
		const auto put = [&](const wchar_t* section, const wchar_t* key, const std::wstring& value) {
			WritePrivateProfileStringW(section, key, value.c_str(), file.c_str());
		};
		put(L"General", L"Accent", hex);
		put(L"General", L"Presets Folder", profilesFolder);
		put(L"General", L"On", on ? L"1" : L"0");
		put(L"General", L"Tray Notifications", trayNotifications ? L"1" : L"0");
		put(L"General", L"Check Updates", checkUpdates ? L"1" : L"0");
		put(L"General", L"Last Update Check", lastUpdateCheck);
		put(L"General", L"Preset", preset);
		put(L"General", L"Target", target);
		put(L"General", L"Tray Hint Shown", trayHintShown ? L"1" : L"0");
		put(L"General", L"Graph", curveView ? L"curve" : L"bands");
		if (windowX != INT_MIN) {
			put(L"Window", L"X", std::to_wstring(windowX));
			put(L"Window", L"Y", std::to_wstring(windowY));
		}
		WritePrivateProfileStringW(L"Links", nullptr, nullptr, file.c_str());
		for (const auto& link : links)
			put(L"Links", link.first.c_str(), link.second);
	}

	std::wstring Settings::presetPath(const std::wstring& name) const
	{
		return profilesFolder + L"\\" + name + L".peace";
	}

	std::wstring Settings::statePath() const
	{
		return presetPath(stateName);
	}
}
