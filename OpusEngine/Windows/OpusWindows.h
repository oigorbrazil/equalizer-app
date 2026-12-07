// System Sound engine: identities and small Windows helpers shared by the
// audio effect DLL and the device tool.
#pragma once

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>

#include <string>
#include <vector>

namespace opus
{
	// {13FBB8AE-91B1-4C11-9A92-2D95A332E2C1}
	const GUID preMixClsid = {0x13fbb8ae, 0x91b1, 0x4c11, {0x9a, 0x92, 0x2d, 0x95, 0xa3, 0x32, 0xe2, 0xc1}};
	// {B16FEFFD-E3DF-4154-8F25-1935A242D1C9}
	const GUID postMixClsid = {0xb16feffd, 0xe3df, 0x4154, {0x8f, 0x25, 0x19, 0x35, 0xa2, 0x42, 0xd1, 0xc9}};

	const wchar_t* const preMixClsidText = L"{13FBB8AE-91B1-4C11-9A92-2D95A332E2C1}";
	const wchar_t* const postMixClsidText = L"{B16FEFFD-E3DF-4154-8F25-1935A242D1C9}";

	// Effects of the original Equalizer APO: a device that uses them is left alone.
	const wchar_t* const foreignPreMixText = L"{EACD2258-FCAC-4FF4-B36D-419E924A6D79}";
	const wchar_t* const foreignPostMixText = L"{EC1CC9CE-FAED-4822-828A-82A81A6F018F}";

	const wchar_t* const engineKey = L"SOFTWARE\\EqualizerOpus";
	const wchar_t* const childKey = L"SOFTWARE\\EqualizerOpus\\Child APOs";
	const wchar_t* const renderKey = L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\MMDevices\\Audio\\Render";
	const wchar_t* const captureKey = L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\MMDevices\\Audio\\Capture";

	// FxProperties value names (property keys of the endpoint effects)
	const wchar_t* const fxLocal = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},1";   // pre-mix, before Windows 8.1
	const wchar_t* const fxGlobal = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},2";  // post-mix, before Windows 8.1
	const wchar_t* const fxStream = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},5";  // stream effect
	const wchar_t* const fxMode = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},6";    // mode effect
	const wchar_t* const fxEndpoint = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},7"; // endpoint effect
	const wchar_t* const fxNames[] = {fxLocal, fxGlobal, fxStream, fxMode, fxEndpoint};

	inline std::wstring toWide(const std::string& text)
	{
		if (text.empty())
			return std::wstring();
		int size = MultiByteToWideChar(CP_UTF8, 0, text.data(), (int)text.size(), nullptr, 0);
		std::wstring out(size, L'\0');
		MultiByteToWideChar(CP_UTF8, 0, text.data(), (int)text.size(), &out[0], size);
		return out;
	}

	inline std::string toUtf8(const std::wstring& text)
	{
		if (text.empty())
			return std::string();
		int size = WideCharToMultiByte(CP_UTF8, 0, text.data(), (int)text.size(), nullptr, 0, nullptr, nullptr);
		std::string out(size, '\0');
		WideCharToMultiByte(CP_UTF8, 0, text.data(), (int)text.size(), &out[0], size, nullptr, nullptr);
		return out;
	}

	// Reads a string value from HKEY_LOCAL_MACHINE (64-bit view). Empty when absent.
	inline std::wstring readString(const std::wstring& key, const wchar_t* name, bool* found = nullptr)
	{
		if (found)
			*found = false;
		DWORD size = 0;
		const DWORD flags = RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | RRF_SUBKEY_WOW6464KEY;
		if (RegGetValueW(HKEY_LOCAL_MACHINE, key.c_str(), name, flags, nullptr, nullptr, &size) != ERROR_SUCCESS || size == 0)
			return std::wstring();
		std::wstring value(size / sizeof(wchar_t), L'\0');
		if (RegGetValueW(HKEY_LOCAL_MACHINE, key.c_str(), name, flags, nullptr, &value[0], &size) != ERROR_SUCCESS)
			return std::wstring();
		value.resize(wcsnlen(value.c_str(), value.size()));
		if (found)
			*found = true;
		return value;
	}

	inline bool keyExists(const std::wstring& key)
	{
		HKEY handle = nullptr;
		if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, key.c_str(), 0, KEY_READ | KEY_WOW64_64KEY, &handle) != ERROR_SUCCESS)
			return false;
		RegCloseKey(handle);
		return true;
	}

	inline bool sameGuidText(const std::wstring& a, const wchar_t* b)
	{
		return _wcsicmp(a.c_str(), b) == 0;
	}
}
