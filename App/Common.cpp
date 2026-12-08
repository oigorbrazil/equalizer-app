#include "Common.h"

#include <shlobj.h>
#include <cstdio>
#include <cwctype>

#pragma comment(lib, "version.lib")

namespace ss
{
	bool portuguese = true;
	uint32_t accent = color::defaultAccent;

	std::wstring widen(const std::string& text)
	{
		if (text.empty())
			return {};
		const int size = MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
		std::wstring result(static_cast<size_t>(size), L'\0');
		MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), result.data(), size);
		return result;
	}

	std::string narrow(const std::wstring& text)
	{
		if (text.empty())
			return {};
		const int size = WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
		std::string result(static_cast<size_t>(size), '\0');
		WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), result.data(), size, nullptr, nullptr);
		return result;
	}

	std::wstring formatNumber(double value, int decimals)
	{
		wchar_t buffer[64];
		swprintf_s(buffer, L"%.*f", decimals, value);
		std::wstring text = buffer;
		if (text.find(L'.') != std::wstring::npos) {
			while (!text.empty() && text.back() == L'0')
				text.pop_back();
			if (!text.empty() && text.back() == L'.')
				text.pop_back();
		}
		if (text == L"-0")
			text = L"0";
		if (portuguese)
			std::replace(text.begin(), text.end(), L'.', L',');
		return text;
	}

	bool parseNumber(std::wstring text, double& value)
	{
		text.erase(std::remove_if(text.begin(), text.end(), [](wchar_t c) { return std::iswspace(c) != 0; }), text.end());
		std::replace(text.begin(), text.end(), L',', L'.');
		if (text.size() > 1 && (text.back() == L'k' || text.back() == L'K')) {	// "2k" = 2000
			text.pop_back();
			double thousands = 0;
			if (!parseNumber(text, thousands))
				return false;
			value = thousands * 1000;
			return true;
		}
		if (text.empty())
			return false;
		wchar_t* end = nullptr;
		const double parsed = wcstod(text.c_str(), &end);
		if (!end || *end != L'\0' || !std::isfinite(parsed))
			return false;
		value = parsed;
		return true;
	}

	std::string configNumber(double value)
	{
		char buffer[64];
		sprintf_s(buffer, "%.6f", value);
		std::string text = buffer;
		while (!text.empty() && text.back() == '0')
			text.pop_back();
		if (!text.empty() && text.back() == '.')
			text.pop_back();
		if (text == "-0")
			text = "0";
		return text;
	}

	std::wstring exeFolder()
	{
		wchar_t path[MAX_PATH * 2];
		const DWORD length = GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
		std::wstring result(path, length);
		return result.substr(0, result.find_last_of(L'\\'));
	}

	std::wstring documentsFolder()
	{
		PWSTR path = nullptr;
		std::wstring result;
		if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_Documents, 0, nullptr, &path)))
			result = path;
		CoTaskMemFree(path);
		return result;
	}

	std::wstring tempFolder()
	{
		wchar_t path[MAX_PATH + 1];
		const DWORD length = GetTempPathW(ARRAYSIZE(path), path);
		std::wstring result(path, length);
		if (!result.empty() && result.back() == L'\\')
			result.pop_back();
		return result;
	}

	bool readFile(const std::wstring& path, std::string& data)
	{
		HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
			OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
		if (file == INVALID_HANDLE_VALUE)
			return false;
		LARGE_INTEGER size{};
		bool ok = GetFileSizeEx(file, &size) && size.QuadPart < 64 * 1024 * 1024;
		if (ok) {
			data.resize(static_cast<size_t>(size.QuadPart));
			DWORD read = 0;
			ok = data.empty() || (ReadFile(file, data.data(), static_cast<DWORD>(data.size()), &read, nullptr) && read == data.size());
		}
		CloseHandle(file);
		return ok;
	}

	bool writeFileAtomic(const std::wstring& path, const std::string& data)
	{
		const std::wstring temporary = path + L".tmp";
		HANDLE file = CreateFileW(temporary.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
		if (file == INVALID_HANDLE_VALUE)
			return false;
		DWORD written = 0;
		const bool ok = data.empty() || (WriteFile(file, data.data(), static_cast<DWORD>(data.size()), &written, nullptr) && written == data.size());
		CloseHandle(file);
		if (!ok || !MoveFileExW(temporary.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
			DeleteFileW(temporary.c_str());
			return false;
		}
		return true;
	}

	bool fileExists(const std::wstring& path)
	{
		const DWORD attributes = GetFileAttributesW(path.c_str());
		return attributes != INVALID_FILE_ATTRIBUTES && !(attributes & FILE_ATTRIBUTE_DIRECTORY);
	}

	std::wstring programVersion()
	{
		wchar_t path[MAX_PATH * 2];
		GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
		DWORD handle = 0;
		const DWORD size = GetFileVersionInfoSizeW(path, &handle);
		if (!size)
			return L"0.0.0.0";
		std::vector<BYTE> data(size);
		VS_FIXEDFILEINFO* info = nullptr;
		UINT length = 0;
		if (!GetFileVersionInfoW(path, 0, size, data.data()) || !VerQueryValueW(data.data(), L"\\", reinterpret_cast<void**>(&info), &length) || !info)
			return L"0.0.0.0";
		wchar_t text[64];
		swprintf_s(text, L"%u.%u.%u.%u", HIWORD(info->dwFileVersionMS), LOWORD(info->dwFileVersionMS), HIWORD(info->dwFileVersionLS),
			LOWORD(info->dwFileVersionLS));
		return text;
	}

	int compareVersions(const std::wstring& a, const std::wstring& b)
	{
		const auto parts = [](const std::wstring& text) {
			std::vector<long> result;
			size_t start = text.find_first_of(L"0123456789");
			while (start != std::wstring::npos && start < text.size()) {
				result.push_back(wcstol(text.c_str() + start, nullptr, 10));
				const size_t dot = text.find(L'.', start);
				if (dot == std::wstring::npos)
					break;
				start = dot + 1;
			}
			result.resize(4, 0);
			return result;
		};
		const auto left = parts(a), right = parts(b);
		for (size_t i = 0; i < 4; ++i)
			if (left[i] != right[i])
				return left[i] > right[i] ? 1 : -1;
		return 0;
	}
}
