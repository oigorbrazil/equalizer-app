// System Sound engine: turns the audio effect on or off for audio devices.
//   OpusDevice list
//   OpusDevice status
//   OpusDevice install   <device-guid | default>...
//   OpusDevice uninstall <device-guid | default | all>...
// "list" prints one line per device, separated by tabs:
//   guid, output|input, opus|-, equalizerapo|-, default|-, "connection (device)"
// Exit codes: 0 ok, 1 usage, 2 error, 3 the original Equalizer APO uses the
// device, 4 not running as administrator.
#include "OpusWindows.h"

#include <aclapi.h>
#include <fcntl.h>
#include <io.h>
#include <mmdeviceapi.h>
#include <sddl.h>

#include <algorithm>
#include <cstdio>
#include <string>
#include <vector>

using namespace opus;

namespace
{
	const wchar_t* const noKey = L"!KEY";
	const wchar_t* const noValue = L"!VALUE";
	const wchar_t* const audioKey = L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Audio";
	const wchar_t* const connectionValue = L"{a45c254e-df1c-4efd-8020-67d146a850e0},2";
	const wchar_t* const deviceValue = L"{b3f8fa53-0004-438e-9003-51a46e139bfc},6";
	const wchar_t* const combinedDeviceValue = L"{b3f8fa53-0004-438e-9003-51a46e139bfc},41";
	const wchar_t* const titleValue = L"{b725f130-47ef-101a-a5f1-02608c9eebac},10";
	const wchar_t* const disableEnhancementsValue = L"{1da5d803-d492-4edd-8c23-e0c0ffee7f0e},5";
	const wchar_t* const streamModesValue = L"{d3993a3f-99c2-4402-b5ec-a92a0367664b},5";
	const wchar_t* const modeModesValue = L"{d3993a3f-99c2-4402-b5ec-a92a0367664b},6";
	const wchar_t* const endpointModesValue = L"{d3993a3f-99c2-4402-b5ec-a92a0367664b},7";
	const wchar_t* const defaultMode = L"{C18E2F7E-933D-4965-B7D1-1EEF228D2AF3}";
	const wchar_t* const multiFxNames[] = {
		L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},13",
		L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},14",
		L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},15"};
	const PROPERTYKEY endpointGuidKey = {{0x1da5d803, 0xd492, 0x4edd, {0x8c, 0x23, 0xe0, 0xc0, 0xff, 0xee, 0x7f, 0x0e}}, 4};

	enum Slot { Local = 0, Global = 1, Stream = 2, Mode = 3, Endpoint = 4, SlotCount = 5 };
	enum class Layout { LocalGlobal, StreamMode, StreamEndpoint };

	struct Failure
	{
		std::wstring message;
	};

	std::wstring errorText(LONG code)
	{
		wchar_t* buffer = nullptr;
		FormatMessageW(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS, nullptr, (DWORD)code, 0, (LPWSTR)&buffer, 0, nullptr);
		std::wstring text = buffer ? buffer : L"erro " + std::to_wstring(code);
		if (buffer)
			LocalFree(buffer);
		while (!text.empty() && (text.back() == L'\n' || text.back() == L'\r'))
			text.pop_back();
		return text;
	}

	void check(LONG code, const std::wstring& what)
	{
		if (code != ERROR_SUCCESS)
			throw Failure{what + L": " + errorText(code)};
	}

	// ---- registry ---------------------------------------------------------

	class Key
	{
	public:
		Key() = default;
		Key(const Key&) = delete;
		Key& operator=(const Key&) = delete;
		~Key() { close(); }

		LONG open(const std::wstring& path, REGSAM access)
		{
			close();
			return RegOpenKeyExW(HKEY_LOCAL_MACHINE, path.c_str(), 0, access | KEY_WOW64_64KEY, &handle);
		}

		LONG create(const std::wstring& path)
		{
			close();
			return RegCreateKeyExW(HKEY_LOCAL_MACHINE, path.c_str(), 0, nullptr, 0, KEY_READ | KEY_WRITE | KEY_WOW64_64KEY, nullptr, &handle, nullptr);
		}

		void close()
		{
			if (handle)
				RegCloseKey(handle);
			handle = nullptr;
		}

		bool has(const wchar_t* name) const
		{
			return RegQueryValueExW(handle, name, nullptr, nullptr, nullptr, nullptr) == ERROR_SUCCESS;
		}

		std::wstring text(const wchar_t* name, bool* found = nullptr) const
		{
			if (found)
				*found = false;
			DWORD type = 0, size = 0;
			if (RegQueryValueExW(handle, name, nullptr, &type, nullptr, &size) != ERROR_SUCCESS || (type != REG_SZ && type != REG_EXPAND_SZ))
				return std::wstring();
			std::wstring value(size / sizeof(wchar_t) + 1, L'\0');
			if (RegQueryValueExW(handle, name, nullptr, nullptr, (BYTE*)&value[0], &size) != ERROR_SUCCESS)
				return std::wstring();
			value.resize(wcsnlen(value.c_str(), value.size()));
			if (found)
				*found = true;
			return value;
		}

		DWORD number(const wchar_t* name, DWORD fallback = 0) const
		{
			DWORD value = 0, size = sizeof(value), type = 0;
			if (RegQueryValueExW(handle, name, nullptr, &type, (BYTE*)&value, &size) != ERROR_SUCCESS || type != REG_DWORD)
				return fallback;
			return value;
		}

		void setText(const wchar_t* name, const std::wstring& value)
		{
			check(RegSetValueExW(handle, name, 0, REG_SZ, (const BYTE*)value.c_str(), (DWORD)((value.size() + 1) * sizeof(wchar_t))), std::wstring(L"gravar ") + name);
		}

		void setMultiText(const wchar_t* name, const std::wstring& value)
		{
			std::wstring data = value;
			data.push_back(L'\0');
			data.push_back(L'\0');
			check(RegSetValueExW(handle, name, 0, REG_MULTI_SZ, (const BYTE*)data.c_str(), (DWORD)(data.size() * sizeof(wchar_t))), std::wstring(L"gravar ") + name);
		}

		void setNumber(const wchar_t* name, DWORD value)
		{
			check(RegSetValueExW(handle, name, 0, REG_DWORD, (const BYTE*)&value, sizeof(value)), std::wstring(L"gravar ") + name);
		}

		void remove(const wchar_t* name)
		{
			if (has(name))
				check(RegDeleteValueW(handle, name), std::wstring(L"apagar ") + name);
		}

		bool empty() const
		{
			DWORD keys = 0, values = 0;
			if (RegQueryInfoKeyW(handle, nullptr, nullptr, nullptr, &keys, nullptr, nullptr, &values, nullptr, nullptr, nullptr, nullptr) != ERROR_SUCCESS)
				return false;
			return keys == 0 && values == 0;
		}

		std::vector<std::wstring> subKeys() const
		{
			std::vector<std::wstring> names;
			wchar_t name[256];
			for (DWORD i = 0;; i++)
			{
				DWORD length = 256;
				if (RegEnumKeyExW(handle, i, name, &length, nullptr, nullptr, nullptr, nullptr) != ERROR_SUCCESS)
					break;
				names.emplace_back(name, length);
			}
			return names;
		}

		HKEY handle = nullptr;
	};

	bool enablePrivilege(const wchar_t* name)
	{
		HANDLE token = nullptr;
		if (!OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &token))
			return false;
		TOKEN_PRIVILEGES privileges = {};
		privileges.PrivilegeCount = 1;
		privileges.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
		bool ok = LookupPrivilegeValueW(nullptr, name, &privileges.Privileges[0].Luid)
			&& AdjustTokenPrivileges(token, FALSE, &privileges, 0, nullptr, nullptr) && GetLastError() == ERROR_SUCCESS;
		CloseHandle(token);
		return ok;
	}

	// Endpoint keys belong to the system; administrators get the right to edit them.
	void allowAdministrators(const std::wstring& path)
	{
		enablePrivilege(SE_TAKE_OWNERSHIP_NAME);
		enablePrivilege(SE_RESTORE_NAME);
		PSID administrators = nullptr;
		SID_IDENTIFIER_AUTHORITY authority = SECURITY_NT_AUTHORITY;
		if (!AllocateAndInitializeSid(&authority, 2, SECURITY_BUILTIN_DOMAIN_RID, DOMAIN_ALIAS_RID_ADMINS, 0, 0, 0, 0, 0, 0, &administrators))
			throw Failure{L"não foi possível obter o grupo Administradores"};
		std::wstring object = L"MACHINE\\" + path;
		DWORD result = SetNamedSecurityInfoW(&object[0], SE_REGISTRY_WOW64_64KEY, OWNER_SECURITY_INFORMATION, administrators, nullptr, nullptr, nullptr);
		PACL current = nullptr, updated = nullptr;
		PSECURITY_DESCRIPTOR descriptor = nullptr;
		if (result == ERROR_SUCCESS)
			result = GetNamedSecurityInfoW(object.c_str(), SE_REGISTRY_WOW64_64KEY, DACL_SECURITY_INFORMATION, nullptr, nullptr, &current, nullptr, &descriptor);
		if (result == ERROR_SUCCESS)
		{
			EXPLICIT_ACCESSW access = {};
			access.grfAccessPermissions = KEY_ALL_ACCESS;
			access.grfAccessMode = GRANT_ACCESS;
			access.grfInheritance = CONTAINER_INHERIT_ACE;
			access.Trustee.TrusteeForm = TRUSTEE_IS_SID;
			access.Trustee.TrusteeType = TRUSTEE_IS_GROUP;
			access.Trustee.ptstrName = (LPWSTR)administrators;
			result = SetEntriesInAclW(1, &access, current, &updated);
		}
		if (result == ERROR_SUCCESS)
			result = SetNamedSecurityInfoW(&object[0], SE_REGISTRY_WOW64_64KEY, DACL_SECURITY_INFORMATION, nullptr, nullptr, updated, nullptr);
		if (updated)
			LocalFree(updated);
		if (descriptor)
			LocalFree(descriptor);
		FreeSid(administrators);
		check((LONG)result, L"liberar a chave " + path);
	}

	// ---- devices ----------------------------------------------------------

	struct Device
	{
		std::wstring guid;
		bool input = false;
		std::wstring connection;
		std::wstring name;
		bool isDefault = false;
		bool installed = false;
		bool foreign = false;      // the original Equalizer APO is on it
		bool enhancementsOff = false;

		std::wstring endpointPath() const { return std::wstring(input ? captureKey : renderKey) + L"\\" + guid; }
		std::wstring effectsPath() const { return endpointPath() + L"\\FxProperties"; }
		std::wstring settingsPath() const { return std::wstring(childKey) + L"\\" + guid; }
		std::wstring label() const { return connection + L" (" + name + L")"; }
	};

	std::wstring defaultDeviceGuid(bool input)
	{
		std::wstring result;
		IMMDeviceEnumerator* enumerator = nullptr;
		if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, __uuidof(IMMDeviceEnumerator), (void**)&enumerator)))
			return result;
		IMMDevice* endpoint = nullptr;
		if (SUCCEEDED(enumerator->GetDefaultAudioEndpoint(input ? eCapture : eRender, eConsole, &endpoint)))
		{
			IPropertyStore* store = nullptr;
			if (SUCCEEDED(endpoint->OpenPropertyStore(STGM_READ, &store)))
			{
				PROPVARIANT value;
				PropVariantInit(&value);
				if (SUCCEEDED(store->GetValue(endpointGuidKey, &value)) && value.vt == VT_LPWSTR && value.pwszVal)
					result = value.pwszVal;
				PropVariantClear(&value);
				store->Release();
			}
			endpoint->Release();
		}
		enumerator->Release();
		return result;
	}

	std::vector<Device> loadDevices()
	{
		std::vector<Device> devices;
		for (bool input : {false, true})
		{
			const std::wstring defaultGuid = defaultDeviceGuid(input);
			Key list;
			if (list.open(input ? captureKey : renderKey, KEY_READ) != ERROR_SUCCESS)
				continue;
			for (const std::wstring& guid : list.subKeys())
			{
				Device device;
				device.guid = guid;
				device.input = input;
				Key endpoint;
				if (endpoint.open(device.endpointPath(), KEY_READ) != ERROR_SUCCESS)
					continue;
				if (endpoint.number(L"DeviceState") & DEVICE_STATE_NOTPRESENT)
					continue;
				Key properties;
				if (properties.open(device.endpointPath() + L"\\Properties", KEY_READ) == ERROR_SUCCESS)
				{
					device.connection = properties.text(connectionValue);
					device.name = properties.text(deviceValue);
				}
				device.isDefault = _wcsicmp(guid.c_str(), defaultGuid.c_str()) == 0;
				Key effects;
				if (effects.open(device.effectsPath(), KEY_READ) == ERROR_SUCCESS)
				{
					for (const wchar_t* slot : fxNames)
					{
						const std::wstring value = effects.text(slot);
						device.installed = device.installed || sameGuidText(value, preMixClsidText) || sameGuidText(value, postMixClsidText);
						device.foreign = device.foreign || sameGuidText(value, foreignPreMixText) || sameGuidText(value, foreignPostMixText);
					}
					device.enhancementsOff = effects.number(disableEnhancementsValue) != 0;
				}
				devices.push_back(device);
			}
		}
		return devices;
	}

	bool isOurs(const std::wstring& value)
	{
		return sameGuidText(value, preMixClsidText) || sameGuidText(value, postMixClsidText);
	}

	std::wstring childFor(const std::wstring original[SlotCount], Slot first, Slot second, Slot fallback)
	{
		std::wstring guid = original[first];
		if (original[first] == noValue && original[second] == noValue)
			guid = original[fallback];
		if (guid == noKey || guid == noValue)
			guid.clear();
		return guid;
	}

	void install(const Device& device)
	{
		Key settings;
		check(settings.create(device.settingsPath()), L"criar " + device.settingsPath());

		Key effects;
		LONG opened = effects.open(device.effectsPath(), KEY_READ | KEY_WRITE);
		if (opened == ERROR_ACCESS_DENIED)
		{
			allowAdministrators(device.endpointPath());
			if (Key probe; probe.open(device.effectsPath(), KEY_READ) == ERROR_SUCCESS)
				allowAdministrators(device.effectsPath());
			opened = effects.open(device.effectsPath(), KEY_READ | KEY_WRITE);
		}

		std::wstring original[SlotCount];
		Layout layout = Layout::LocalGlobal;
		if (opened == ERROR_FILE_NOT_FOUND)
		{
			LONG created = effects.create(device.effectsPath());
			if (created == ERROR_ACCESS_DENIED)
			{
				allowAdministrators(device.endpointPath());
				created = effects.create(device.effectsPath());
			}
			check(created, L"criar " + device.effectsPath());
			effects.setText(titleValue, L"System Sound");
			for (int i = 0; i < SlotCount; i++)
				original[i] = noKey;
		}
		else
		{
			check(opened, L"abrir " + device.effectsPath());
			for (int i = 0; i < SlotCount; i++)
			{
				bool found = false;
				std::wstring value = effects.text(fxNames[i], &found);
				original[i] = found && !isOurs(value) ? value : noValue;
			}
			const bool onlyOld = (effects.has(fxLocal) || effects.has(fxGlobal)) && !effects.has(fxStream) && !effects.has(fxMode) && !effects.has(fxEndpoint)
				&& !effects.has(multiFxNames[0]) && !effects.has(multiFxNames[1]) && !effects.has(multiFxNames[2]);
			Key properties;
			const bool combined = properties.open(device.endpointPath() + L"\\Properties", KEY_READ) == ERROR_SUCCESS && properties.has(combinedDeviceValue);
			// drivers that only offer the old slots keep them; combined Bluetooth devices
			// cannot use the endpoint slot
			layout = onlyOld ? Layout::LocalGlobal : combined ? Layout::StreamMode : Layout::StreamEndpoint;
		}

		for (int i = 0; i < SlotCount; i++)
			settings.setText(fxNames[i], original[i]);

		std::wstring preChild, postChild;
		switch (layout)
		{
		case Layout::LocalGlobal:
			preChild = childFor(original, Local, Global, Stream);
			postChild = childFor(original, Global, Local, Mode);
			break;
		case Layout::StreamMode:
			preChild = childFor(original, Stream, Mode, Local);
			postChild = childFor(original, Mode, Stream, Global);
			break;
		case Layout::StreamEndpoint:
			preChild = childFor(original, Stream, Endpoint, Local);
			postChild = childFor(original, Endpoint, Stream, Global);
			break;
		}
		if (device.input)
			postChild.clear();
		settings.setText(L"PreMixChild", preChild);
		settings.setText(L"PostMixChild", postChild);
		settings.setText(L"AllowSilentBufferModification", L"false");
		settings.remove(L"DisableAutomaticAdjustment");
		settings.setText(L"Version", L"2");

		const bool output = !device.input;
		if (layout == Layout::LocalGlobal)
		{
			effects.setText(fxLocal, preMixClsidText);
			if (output)
				effects.setText(fxGlobal, postMixClsidText);
			effects.remove(fxStream);
			effects.remove(fxMode);
			effects.remove(fxEndpoint);
		}
		else
		{
			effects.remove(fxLocal);
			effects.remove(fxGlobal);
			effects.setText(fxStream, preMixClsidText);
			if (!effects.has(streamModesValue))
				effects.setMultiText(streamModesValue, defaultMode);
			if (output)
			{
				const wchar_t* slot = layout == Layout::StreamMode ? fxMode : fxEndpoint;
				const wchar_t* modes = layout == Layout::StreamMode ? modeModesValue : endpointModesValue;
				effects.setText(slot, postMixClsidText);
				if (!effects.has(modes))
					effects.setMultiText(modes, defaultMode);
			}
		}
		effects.remove(disableEnhancementsValue);
	}

	void uninstall(const Device& device)
	{
		Key settings;
		const bool remembered = settings.open(device.settingsPath(), KEY_READ) == ERROR_SUCCESS;
		std::wstring original[SlotCount];
		for (int i = 0; i < SlotCount; i++)
			original[i] = remembered ? settings.text(fxNames[i]) : std::wstring(noValue);
		settings.close();

		if (original[Local] == noKey)
		{
			LONG result = RegDeleteTreeW(HKEY_LOCAL_MACHINE, device.effectsPath().c_str());
			if (result == ERROR_ACCESS_DENIED)
			{
				allowAdministrators(device.effectsPath());
				result = RegDeleteTreeW(HKEY_LOCAL_MACHINE, device.effectsPath().c_str());
			}
			if (result != ERROR_FILE_NOT_FOUND)
				check(result, L"apagar " + device.effectsPath());
		}
		else
		{
			Key effects;
			LONG opened = effects.open(device.effectsPath(), KEY_READ | KEY_WRITE);
			if (opened == ERROR_ACCESS_DENIED)
			{
				allowAdministrators(device.effectsPath());
				opened = effects.open(device.effectsPath(), KEY_READ | KEY_WRITE);
			}
			check(opened, L"abrir " + device.effectsPath());
			for (int i = 0; i < SlotCount; i++)
			{
				if (original[i] == noValue || original[i].empty())
				{
					// a slot we cannot restore must at least stop pointing at us
					if (isOurs(effects.text(fxNames[i])))
						effects.remove(fxNames[i]);
				}
				else
					effects.setText(fxNames[i], original[i]);
			}
		}

		RegDeleteTreeW(HKEY_LOCAL_MACHINE, device.settingsPath().c_str());
		Key children;
		if (children.open(childKey, KEY_READ | KEY_WRITE) == ERROR_SUCCESS)
		{
			children.remove(device.guid.c_str());
			const bool nothingLeft = children.empty();
			children.close();
			if (nothingLeft)
				RegDeleteKeyExW(HKEY_LOCAL_MACHINE, childKey, KEY_WOW64_64KEY, 0);
		}
	}

	bool registered()
	{
		for (const wchar_t* clsid : {preMixClsidText, postMixClsidText})
		{
			if (!keyExists(std::wstring(L"SOFTWARE\\Classes\\AudioEngine\\AudioProcessingObjects\\") + clsid)
				|| !keyExists(std::wstring(L"SOFTWARE\\Classes\\CLSID\\") + clsid))
				return false;
		}
		return true;
	}

	bool unprotectedAudioEngine()
	{
		Key audio;
		return audio.open(audioKey, KEY_READ) == ERROR_SUCCESS && audio.number(L"DisableProtectedAudioDG") == 1;
	}

	void allowUnsignedEffects()
	{
		// lets the audio engine load effects that are not signed by Microsoft
		Key audio;
		check(audio.create(audioKey), L"abrir " + std::wstring(audioKey));
		audio.setNumber(L"DisableProtectedAudioDG", 1);
	}

	bool waitForState(SC_HANDLE service, DWORD state)
	{
		for (int i = 0; i < 300; i++)
		{
			SERVICE_STATUS_PROCESS status;
			DWORD needed = 0;
			if (!QueryServiceStatusEx(service, SC_STATUS_PROCESS_INFO, (BYTE*)&status, sizeof(status), &needed))
				return false;
			if (status.dwCurrentState == state)
				return true;
			Sleep(100);
		}
		return false;
	}

	void restartAudio()
	{
		SC_HANDLE manager = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
		SC_HANDLE service = manager ? OpenServiceW(manager, L"AudioSrv", SERVICE_STOP | SERVICE_START | SERVICE_QUERY_STATUS) : nullptr;
		bool ok = false;
		if (service)
		{
			SERVICE_STATUS status;
			ControlService(service, SERVICE_CONTROL_STOP, &status);
			waitForState(service, SERVICE_STOPPED);
			ok = StartServiceW(service, 0, nullptr) || GetLastError() == ERROR_SERVICE_ALREADY_RUNNING;
			ok = ok && waitForState(service, SERVICE_RUNNING);
			CloseServiceHandle(service);
		}
		if (manager)
			CloseServiceHandle(manager);
		if (!ok)
			fwprintf(stderr, L"aviso: não foi possível reiniciar o serviço de áudio; reinicie o computador\n");
	}

	bool elevated()
	{
		HANDLE token = nullptr;
		if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token))
			return false;
		TOKEN_ELEVATION elevation = {};
		DWORD size = 0;
		const bool result = GetTokenInformation(token, TokenElevation, &elevation, sizeof(elevation), &size) && elevation.TokenIsElevated;
		CloseHandle(token);
		return result;
	}

	std::vector<const Device*> select(const std::vector<Device>& devices, const std::vector<std::wstring>& targets, bool allowAll, std::wstring& missing)
	{
		std::vector<const Device*> chosen;
		for (const std::wstring& target : targets)
		{
			bool found = false;
			for (const Device& device : devices)
			{
				const bool match = (allowAll && target == L"all" && device.installed)
					|| (target == L"default" && !device.input && device.isDefault)
					|| _wcsicmp(device.guid.c_str(), target.c_str()) == 0;
				if (match && std::find(chosen.begin(), chosen.end(), &device) == chosen.end())
					chosen.push_back(&device);
				found = found || match;
			}
			if (!found && !(allowAll && target == L"all"))
				missing = target;
		}
		return chosen;
	}
}

int wmain(int argc, wchar_t* argv[])
{
	_setmode(_fileno(stdout), _O_U8TEXT);
	_setmode(_fileno(stderr), _O_U8TEXT);
	CoInitializeEx(nullptr, COINIT_MULTITHREADED);

	const std::wstring command = argc > 1 ? argv[1] : L"";
	if (command != L"list" && command != L"status" && command != L"install" && command != L"uninstall")
	{
		fwprintf(stderr, L"uso: OpusDevice list | status | install <guid|default> | uninstall <guid|default|all>\n");
		return 1;
	}

	try
	{
		const std::vector<Device> devices = loadDevices();

		if (command == L"list")
		{
			for (const Device& d : devices)
				wprintf(L"%s\t%s\t%s\t%s\t%s\t%s\n", d.guid.c_str(), d.input ? L"input" : L"output", d.installed ? L"opus" : L"-",
					d.foreign ? L"equalizerapo" : L"-", d.isDefault ? L"default" : L"-", d.label().c_str());
			return 0;
		}

		if (command == L"status")
		{
			int installed = 0, foreign = 0;
			for (const Device& d : devices)
			{
				installed += d.installed ? 1 : 0;
				foreign += d.foreign ? 1 : 0;
			}
			wprintf(L"registered=%d\naudiodg=%d\ninstalled=%d\nupstream=%d\n", registered() ? 1 : 0, unprotectedAudioEngine() ? 1 : 0, installed, foreign);
			return 0;
		}

		if (argc < 3)
		{
			fwprintf(stderr, L"informe o dispositivo (guid, default%s)\n", command == L"uninstall" ? L" ou all" : L"");
			return 1;
		}
		if (!elevated())
		{
			fwprintf(stderr, L"execute como administrador\n");
			return 4;
		}

		std::wstring missing;
		const std::vector<const Device*> targets = select(devices, std::vector<std::wstring>(argv + 2, argv + argc), command == L"uninstall", missing);
		if (!missing.empty())
		{
			fwprintf(stderr, L"dispositivo não encontrado: %s\n", missing.c_str());
			return 2;
		}

		bool changed = false;
		if (command == L"install")
		{
			for (const Device* d : targets)
			{
				if (d->foreign)
				{
					fwprintf(stderr, L"o Equalizer APO original está instalado em %s; remova-o desse dispositivo antes\n", d->label().c_str());
					return 3;
				}
			}
			if (!registered())
			{
				fwprintf(stderr, L"o motor não está registrado (regsvr32 EqualizerOpusAPO.dll)\n");
				return 2;
			}
			if (!unprotectedAudioEngine())
			{
				allowUnsignedEffects();
				changed = true;
			}
			for (const Device* d : targets)
			{
				if (d->installed && !d->enhancementsOff)
					continue;
				if (d->installed)
				{
					Key effects;
					if (effects.open(d->effectsPath(), KEY_READ | KEY_WRITE) != ERROR_SUCCESS)
						allowAdministrators(d->effectsPath());
					check(effects.open(d->effectsPath(), KEY_READ | KEY_WRITE), L"abrir " + d->effectsPath());
					effects.remove(disableEnhancementsValue);
				}
				else
					install(*d);
				changed = true;
				wprintf(L"instalado: %s\n", d->label().c_str());
			}
		}
		else
		{
			for (const Device* d : targets)
			{
				if (!d->installed)
					continue;
				uninstall(*d);
				changed = true;
				wprintf(L"removido: %s\n", d->label().c_str());
			}
		}

		if (changed)
			restartAudio();
		return 0;
	}
	catch (const Failure& failure)
	{
		fwprintf(stderr, L"erro: %s\n", failure.message.c_str());
	}
	return 2;
}
