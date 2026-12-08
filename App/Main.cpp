// System Sound for Windows: start of the program (one instance; "--hidden" starts in the notification area).
#include "App.h"

#include <objbase.h>

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR commandLine, int)
{
	std::wstring arguments = commandLine ? commandLine : L"";
	std::transform(arguments.begin(), arguments.end(), arguments.begin(), towlower);
	const bool hidden = arguments.find(L"hidden") != std::wstring::npos || arguments.find(L"hide") != std::wstring::npos;

	HANDLE mutex = CreateMutexW(nullptr, TRUE, L"Local\\SystemSoundForWindows");
	if (GetLastError() == ERROR_ALREADY_EXISTS) {
		if (HWND running = FindWindowW(ss::mainClass, nullptr)) {
			DWORD process = 0;
			GetWindowThreadProcessId(running, &process);
			AllowSetForegroundWindow(process);
			if (!hidden)
				PostMessageW(running, ss::WM_APP_SHOW, 0, 0);
		}
		if (mutex)
			CloseHandle(mutex);
		return 0;
	}

	CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
	int result = 0;
	{
		ss::App app;
		result = app.run(hidden);
	}
	CoUninitialize();
	if (mutex)
		CloseHandle(mutex);
	return result;
}
