#include "Update.h"

#include <winhttp.h>

#include <regex>

#pragma comment(lib, "winhttp.lib")

namespace ss
{
	namespace
	{
		// GET over HTTPS, following redirects; false on any failure.
		bool get(const std::wstring& url, std::string& body, size_t limit)
		{
			URL_COMPONENTS parts{sizeof(parts)};
			wchar_t host[256] = {}, path[2048] = {};
			parts.lpszHostName = host;
			parts.dwHostNameLength = ARRAYSIZE(host);
			parts.lpszUrlPath = path;
			parts.dwUrlPathLength = ARRAYSIZE(path);
			if (!WinHttpCrackUrl(url.c_str(), 0, 0, &parts) || parts.nScheme != INTERNET_SCHEME_HTTPS)
				return false;
			HINTERNET session = WinHttpOpen(L"SystemSound", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
			if (!session)
				return false;
			WinHttpSetTimeouts(session, 10000, 10000, 15000, 30000);
			bool ok = false;
			HINTERNET connection = WinHttpConnect(session, host, parts.nPort, 0);
			HINTERNET request = connection ? WinHttpOpenRequest(connection, L"GET", path, nullptr, WINHTTP_NO_REFERER,
				WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE) : nullptr;
			const wchar_t* headers = L"Accept: application/vnd.github+json\r\n";
			if (request && WinHttpSendRequest(request, headers, static_cast<DWORD>(-1L), WINHTTP_NO_REQUEST_DATA, 0, 0, 0) &&
				WinHttpReceiveResponse(request, nullptr)) {
				DWORD status = 0, size = sizeof(status);
				WinHttpQueryHeaders(request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX, &status, &size,
					WINHTTP_NO_HEADER_INDEX);
				if (status == 200) {
					ok = true;
					DWORD available = 0;
					while (WinHttpQueryDataAvailable(request, &available) && available) {
						std::string chunk(available, '\0');
						DWORD read = 0;
						if (!WinHttpReadData(request, chunk.data(), available, &read)) {
							ok = false;
							break;
						}
						body.append(chunk.data(), read);
						if (body.size() > limit) {
							ok = false;
							break;
						}
					}
				}
			}
			if (request)
				WinHttpCloseHandle(request);
			if (connection)
				WinHttpCloseHandle(connection);
			WinHttpCloseHandle(session);
			return ok;
		}
	}

	Release latestRelease()
	{
		Release release;
		std::string json;
		if (!get(L"https://api.github.com/repos/oigorbrazil/system-sound/releases/latest", json, 4 * 1024 * 1024))
			return release;
		std::smatch match;
		if (std::regex_search(json, match, std::regex("\"tag_name\"\\s*:\\s*\"v?([0-9]+(?:\\.[0-9]+)*)\"")))
			release.version = widen(match[1].str());
		if (std::regex_search(json, match, std::regex("\"browser_download_url\"\\s*:\\s*\"(https://[^\"]*SystemSound-Setup[^\"]*\\.exe)\"")))
			release.setupUrl = widen(match[1].str());
		if (std::regex_search(json, match, std::regex("\"html_url\"\\s*:\\s*\"(https://[^\"]*/releases/tag/[^\"]*)\"")))
			release.page = widen(match[1].str());
		if (release.page.empty())
			release.page = releasesPage;
		release.ok = !release.version.empty();
		return release;
	}

	std::wstring downloadSetup(const std::wstring& url)
	{
		std::string data;
		if (!get(url, data, 256 * 1024 * 1024) || data.size() < 2 || data[0] != 'M' || data[1] != 'Z')
			return {};
		const std::wstring path = tempFolder() + L"\\SystemSound-Setup-update.exe";
		return writeFileAtomic(path, data) ? path : std::wstring();
	}
}
