/*
	This file is part of Equalizer Opus, based on EqualizerAPO.
	Copyright (C) 2014 Jonas Thedering

	This program is free software; you can redistribute it and/or modify
	it under the terms of the GNU General Public License as published by
	the Free Software Foundation; either version 2 of the License, or
	(at your option) any later version.

	This program is distributed in the hope that it will be useful,
	but WITHOUT ANY WARRANTY; without even the implied warranty of
	MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
	GNU General Public License for more details.

	You should have received a copy of the GNU General Public License along
	with this program; if not, write to the Free Software Foundation, Inc.,
	51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
*/

// Command-line device selector for the Equalizer Opus engine (no Qt).
//   OpusDevice list
//   OpusDevice install   <device-guid | default>...
//   OpusDevice uninstall <device-guid | default | all>...
//   OpusDevice status
// Exit codes: 0 ok, 1 usage, 2 error, 3 conflict with Equalizer APO, 4 not elevated.

#include "stdafx.h"
#include <cstdio>
#include <string>
#include <vector>
#include <memory>
#include <algorithm>
#include <fcntl.h>
#include <io.h>
#include <shellapi.h>

#include "DeviceAPOInfo.h"
#include "helpers/RegistryHelper.h"
#include "helpers/ServiceHelper.h"

using namespace std;

static bool isElevated()
{
	HANDLE token = NULL;
	if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token))
		return false;
	TOKEN_ELEVATION elevation;
	DWORD size = 0;
	bool result = GetTokenInformation(token, TokenElevation, &elevation, sizeof(elevation), &size) && elevation.TokenIsElevated;
	CloseHandle(token);
	return result;
}

static vector<shared_ptr<DeviceAPOInfo>> loadDevices()
{
	vector<shared_ptr<DeviceAPOInfo>> result;
	for (bool input : {false, true})
	{
		for (shared_ptr<AbstractAPOInfo>& info : DeviceAPOInfo::loadAllInfos(input))
		{
			shared_ptr<DeviceAPOInfo> device = dynamic_pointer_cast<DeviceAPOInfo>(info);
			if (device != nullptr)
				result.push_back(device);
		}
	}
	return result;
}

static void printDevice(const DeviceAPOInfo& d)
{
	wprintf(L"%s\t%s\t%s\t%s\t%s\t%s\n",
		d.getDeviceGuid().c_str(),
		d.isInput() ? L"input" : L"output",
		d.isInstalled() ? L"opus" : L"-",
		d.hasUpstreamAPO() ? L"equalizerapo" : L"-",
		d.isDefaultDevice() ? L"default" : L"-",
		(d.getConnectionName() + L" (" + d.getDeviceName() + L")").c_str());
}

static void restartAudio()
{
	try
	{
		ServiceHelper::restartService(L"AudioSrv");
	}
	catch (ServiceException e)
	{
		fwprintf(stderr, L"aviso: nao foi possivel reiniciar o servico de audio: %s\n", e.getMessage().c_str());
	}
}

static vector<shared_ptr<DeviceAPOInfo>> select(const vector<shared_ptr<DeviceAPOInfo>>& devices, const vector<wstring>& targets, bool allowAll, wstring& missing)
{
	vector<shared_ptr<DeviceAPOInfo>> result;
	wstring defaultGuid = DeviceAPOInfo::getDefaultDevice(false);
	for (const wstring& target : targets)
	{
		bool found = false;
		for (const shared_ptr<DeviceAPOInfo>& d : devices)
		{
			bool match = (allowAll && target == L"all" && d->isInstalled())
				|| (target == L"default" && !d->isInput() && _wcsicmp(d->getDeviceGuid().c_str(), defaultGuid.c_str()) == 0)
				|| _wcsicmp(d->getDeviceGuid().c_str(), target.c_str()) == 0;
			if (match && find(result.begin(), result.end(), d) == result.end())
				result.push_back(d);
			found = found || match;
		}
		if (!found && !(allowAll && target == L"all"))
			missing = target;
	}
	return result;
}

int wmain(int argc, wchar_t* argv[])
{
	_setmode(_fileno(stdout), _O_U8TEXT);
	_setmode(_fileno(stderr), _O_U8TEXT);
	CoInitializeEx(NULL, COINIT_MULTITHREADED);

	wstring command = argc > 1 ? argv[1] : L"";
	if (command != L"list" && command != L"status" && command != L"install" && command != L"uninstall")
	{
		fwprintf(stderr, L"uso: OpusDevice list | status | install <guid|default> | uninstall <guid|default|all>\n");
		return 1;
	}

	try
	{
		vector<shared_ptr<DeviceAPOInfo>> devices = loadDevices();

		if (command == L"list")
		{
			for (const shared_ptr<DeviceAPOInfo>& d : devices)
				printDevice(*d);
			return 0;
		}

		if (command == L"status")
		{
			bool registered = DeviceAPOInfo::checkAPORegistration(false);
			bool audioDG = DeviceAPOInfo::checkProtectedAudioDG(false);
			int installedCount = 0, upstreamCount = 0;
			for (const shared_ptr<DeviceAPOInfo>& d : devices)
			{
				installedCount += d->isInstalled() ? 1 : 0;
				upstreamCount += d->hasUpstreamAPO() ? 1 : 0;
			}
			wprintf(L"registered=%d\naudiodg=%d\ninstalled=%d\nupstream=%d\n", registered, audioDG, installedCount, upstreamCount);
			return 0;
		}

		if (argc < 3)
		{
			fwprintf(stderr, L"informe o dispositivo (guid, default%s)\n", command == L"uninstall" ? L" ou all" : L"");
			return 1;
		}
		if (!isElevated())
		{
			fwprintf(stderr, L"execute como administrador\n");
			return 4;
		}

		wstring missing;
		vector<shared_ptr<DeviceAPOInfo>> targets = select(devices, vector<wstring>(argv + 2, argv + argc), command == L"uninstall", missing);
		if (!missing.empty())
		{
			fwprintf(stderr, L"dispositivo nao encontrado: %s\n", missing.c_str());
			return 2;
		}

		bool changed = false;
		if (command == L"install")
		{
			for (const shared_ptr<DeviceAPOInfo>& d : targets)
			{
				if (d->hasUpstreamAPO())
				{
					fwprintf(stderr, L"o Equalizer APO original esta instalado em %s; remova-o desse dispositivo antes\n", d->getDeviceName().c_str());
					return 3;
				}
			}

			DeviceAPOInfo::checkProtectedAudioDG(true);
			if (!DeviceAPOInfo::checkAPORegistration(false))
			{
				fwprintf(stderr, L"o motor nao esta registrado (regsvr32 EqualizerOpusAPO.dll)\n");
				return 2;
			}

			for (const shared_ptr<DeviceAPOInfo>& d : targets)
			{
				if (!d->isInstalled())
					d->install();
				else if (d->canBeUpgraded() || d->hasChanges() || d->isEnhancementsDisabled())
					d->reinstall();
				else
					continue;
				changed = true;
				wprintf(L"instalado: %s\n", d->getDeviceName().c_str());
			}
		}
		else
		{
			for (const shared_ptr<DeviceAPOInfo>& d : targets)
			{
				if (!d->isInstalled())
					continue;
				d->uninstall();
				changed = true;
				wprintf(L"removido: %s\n", d->getDeviceName().c_str());
			}
		}

		if (changed)
			restartAudio();
		return 0;
	}
	catch (RegistryException e)
	{
		fwprintf(stderr, L"erro de registro: %s\n", e.getMessage().c_str());
	}
	catch (DeviceException e)
	{
		fwprintf(stderr, L"erro de dispositivo: %s\n", e.getMessage().c_str());
	}
	return 2;
}
