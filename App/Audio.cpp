#include "Audio.h"

#include <mmdeviceapi.h>
#include <propkeydef.h>
#include <audioclient.h>
#include <functiondiscoverykeys_devpkey.h>
#include <ksmedia.h>
#include <mmdeviceapi.h>
#include <shellapi.h>

#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "shell32.lib")

namespace ss
{
	namespace
	{
		template <class T> void release(T*& pointer)
		{
			if (pointer) {
				pointer->Release();
				pointer = nullptr;
			}
		}

		std::wstring property(IPropertyStore* store, const PROPERTYKEY& key)
		{
			PROPVARIANT value;
			PropVariantInit(&value);
			std::wstring result;
			if (SUCCEEDED(store->GetValue(key, &value)) && value.vt == VT_LPWSTR && value.pwszVal)
				result = value.pwszVal;
			PropVariantClear(&value);
			return result;
		}

		std::wstring lowerText(std::wstring text)
		{
			for (auto& c : text)
				c = static_cast<wchar_t>(towlower(c));
			return text;
		}

		std::wstring registryText(const wchar_t* key, const wchar_t* name)
		{
			wchar_t buffer[1024];
			DWORD size = sizeof(buffer);
			if (RegGetValueW(HKEY_LOCAL_MACHINE, key, name, RRF_RT_REG_SZ | RRF_SUBKEY_WOW6464KEY, nullptr, buffer, &size) != ERROR_SUCCESS)
				return {};
			return buffer;
		}

		class Client : public IMMNotificationClient
		{
		public:
			explicit Client(HWND target) : window(target) {}
			ULONG STDMETHODCALLTYPE AddRef() override { return InterlockedIncrement(&references); }
			ULONG STDMETHODCALLTYPE Release() override
			{
				const ULONG count = InterlockedDecrement(&references);
				if (!count)
					delete this;
				return count;
			}
			HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** out) override
			{
				if (id == __uuidof(IUnknown) || id == __uuidof(IMMNotificationClient)) {
					*out = static_cast<IMMNotificationClient*>(this);
					AddRef();
					return S_OK;
				}
				*out = nullptr;
				return E_NOINTERFACE;
			}
			HRESULT STDMETHODCALLTYPE OnDeviceStateChanged(LPCWSTR, DWORD) override { return notify(); }
			HRESULT STDMETHODCALLTYPE OnDeviceAdded(LPCWSTR) override { return notify(); }
			HRESULT STDMETHODCALLTYPE OnDeviceRemoved(LPCWSTR) override { return notify(); }
			HRESULT STDMETHODCALLTYPE OnDefaultDeviceChanged(EDataFlow flow, ERole role, LPCWSTR) override
			{
				return flow == eRender && role == eConsole ? notify() : S_OK;
			}
			HRESULT STDMETHODCALLTYPE OnPropertyValueChanged(LPCWSTR, const PROPERTYKEY) override { return S_OK; }

		private:
			HRESULT notify()
			{
				PostMessageW(window, WM_APP_DEVICES, 0, 0);
				return S_OK;
			}
			HWND window;
			LONG references = 1;
		};
	}

	std::wstring guidOfEndpoint(const std::wstring& id)
	{
		const auto dot = id.find_last_of(L'.');
		return dot == std::wstring::npos ? id : id.substr(dot + 1);
	}

	std::vector<Output> activeOutputs()
	{
		std::vector<Output> result;
		IMMDeviceEnumerator* enumerator = nullptr;
		IMMDeviceCollection* collection = nullptr;
		if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&enumerator))))
			return result;
		std::wstring defaultId;
		IMMDevice* fallback = nullptr;
		if (SUCCEEDED(enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &fallback))) {
			LPWSTR id = nullptr;
			if (SUCCEEDED(fallback->GetId(&id)))
				defaultId = id;
			CoTaskMemFree(id);
			release(fallback);
		}
		if (SUCCEEDED(enumerator->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, &collection))) {
			UINT count = 0;
			collection->GetCount(&count);
			for (UINT i = 0; i < count; ++i) {
				IMMDevice* device = nullptr;
				IPropertyStore* store = nullptr;
				LPWSTR id = nullptr;
				if (SUCCEEDED(collection->Item(i, &device)) && SUCCEEDED(device->GetId(&id)) &&
					SUCCEEDED(device->OpenPropertyStore(STGM_READ, &store))) {
					Output output;
					output.id = id;
					output.guid = lowerText(guidOfEndpoint(output.id));
					output.name = property(store, PKEY_Device_DeviceDesc);
					output.adapter = property(store, PKEY_DeviceInterface_FriendlyName);
					if (output.name.empty())
						output.name = property(store, PKEY_Device_FriendlyName);
					output.isDefault = output.id == defaultId;
					result.push_back(output);
				}
				CoTaskMemFree(id);
				release(store);
				release(device);
			}
		}
		release(collection);
		release(enumerator);
		return result;
	}

	bool OutputWatcher::start(HWND window)
	{
		IMMDeviceEnumerator* created = nullptr;
		if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&created))))
			return false;
		auto* notification = new Client(window);
		if (FAILED(created->RegisterEndpointNotificationCallback(notification))) {
			notification->Release();
			created->Release();
			return false;
		}
		enumerator = created;
		client = notification;
		return true;
	}

	void OutputWatcher::stop()
	{
		if (!enumerator)
			return;
		auto* created = static_cast<IMMDeviceEnumerator*>(enumerator);
		auto* notification = static_cast<Client*>(client);
		created->UnregisterEndpointNotificationCallback(notification);
		notification->Release();
		created->Release();
		enumerator = client = nullptr;
	}

	// the engine's key; engines installed before the rename still use the old one until reinstalled
	std::wstring engineValue(const wchar_t* name)
	{
		std::wstring value = registryText(L"SOFTWARE\\SystemSound", name);
		if (value.empty())
			value = registryText(L"SOFTWARE\\EqualizerOpus", name);
		return value;
	}

	std::wstring engineFolder()
	{
		std::wstring folder = engineValue(L"InstallPath");
		if (!folder.empty() && folder.back() == L'\\')
			folder.pop_back();
		return folder;
	}

	std::wstring engineConfigFolder()
	{
		std::wstring folder = engineValue(L"ConfigPath");
		if (folder.empty() && !engineFolder().empty())
			folder = engineFolder() + L"\\config";
		if (!folder.empty() && folder.back() == L'\\')
			folder.pop_back();
		return folder;
	}

	std::vector<EngineDevice> readEngineDevices()
	{
		std::vector<EngineDevice> result;
		const std::wstring folder = engineFolder();
		const std::wstring tool = folder + L"\\OpusDevice.exe";
		if (folder.empty() || !fileExists(tool))
			return result;
		SECURITY_ATTRIBUTES security{sizeof(security), nullptr, TRUE};
		HANDLE readEnd = nullptr, writeEnd = nullptr;
		if (!CreatePipe(&readEnd, &writeEnd, &security, 0))
			return result;
		SetHandleInformation(readEnd, HANDLE_FLAG_INHERIT, 0);
		STARTUPINFOW startup{sizeof(startup)};
		startup.dwFlags = STARTF_USESTDHANDLES;
		startup.hStdOutput = writeEnd;
		startup.hStdError = writeEnd;
		PROCESS_INFORMATION process{};
		std::wstring command = L"\"" + tool + L"\" list";
		const BOOL started = CreateProcessW(tool.c_str(), command.data(), nullptr, nullptr, TRUE, CREATE_NO_WINDOW, nullptr, folder.c_str(),
			&startup, &process);
		CloseHandle(writeEnd);
		std::string output;
		if (started) {
			char buffer[4096];
			DWORD read = 0;
			while (ReadFile(readEnd, buffer, sizeof(buffer), &read, nullptr) && read)
				output.append(buffer, read);
			WaitForSingleObject(process.hProcess, 5000);
			CloseHandle(process.hThread);
			CloseHandle(process.hProcess);
		}
		CloseHandle(readEnd);
		std::wstring text = widen(output);
		size_t start = 0;
		while (start < text.size()) {
			size_t end = text.find(L'\n', start);
			if (end == std::wstring::npos)
				end = text.size();
			std::wstring line = text.substr(start, end - start);
			start = end + 1;
			std::vector<std::wstring> fields;
			size_t from = 0;
			while (true) {
				const size_t tab = line.find(L'\t', from);
				fields.push_back(line.substr(from, tab == std::wstring::npos ? std::wstring::npos : tab - from));
				if (tab == std::wstring::npos)
					break;
				from = tab + 1;
			}
			if (fields.size() < 5 || fields[1] != L"output")
				continue;
			EngineDevice device;
			device.guid = lowerText(fields[0]);
			device.installed = fields[2] == L"opus";
			device.upstream = fields[3] == L"equalizerapo";
			result.push_back(device);
		}
		return result;
	}

	int setEngineOnDevice(HWND owner, const std::wstring& guid, bool on)
	{
		const std::wstring folder = engineFolder();
		const std::wstring tool = folder + L"\\OpusDevice.exe";
		if (folder.empty() || !fileExists(tool))
			return -1;
		const std::wstring parameters = std::wstring(on ? L"install " : L"uninstall ") + guid;
		SHELLEXECUTEINFOW info{sizeof(info)};
		info.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC;
		info.hwnd = owner;
		info.lpVerb = L"runas";
		info.lpFile = tool.c_str();
		info.lpParameters = parameters.c_str();
		info.lpDirectory = folder.c_str();
		info.nShow = SW_HIDE;
		if (!ShellExecuteExW(&info) || !info.hProcess)
			return -1;
		while (MsgWaitForMultipleObjects(1, &info.hProcess, FALSE, INFINITE, QS_ALLINPUT) == WAIT_OBJECT_0 + 1) {	// keep painting
			MSG message;
			while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
				if (message.message == WM_QUIT) {
					PostQuitMessage(static_cast<int>(message.wParam));
					break;
				}
				TranslateMessage(&message);
				DispatchMessageW(&message);
			}
		}
		DWORD code = 2;
		GetExitCodeProcess(info.hProcess, &code);
		CloseHandle(info.hProcess);
		return static_cast<int>(code);
	}

	double Spectrum::centerOf(int band)
	{
		return lowest * std::pow(highest / lowest, band / double(bandCount - 1));
	}

	void Spectrum::start()
	{
		if (worker.joinable())
			return;
		stopping = false;
		worker = std::thread([this] { work(); });
	}

	void Spectrum::stop()
	{
		if (!worker.joinable())
			return;
		stopping = true;
		worker.join();
		for (auto& value : values)
			value = 0;
	}

	std::array<float, Spectrum::bandCount> Spectrum::levels() const
	{
		std::array<float, bandCount> result{};
		for (int band = 0; band < bandCount; ++band)
			result[static_cast<size_t>(band)] = values[static_cast<size_t>(band)].load(std::memory_order_relaxed);
		return result;
	}

	void Spectrum::work()
	{
		CoInitializeEx(nullptr, COINIT_MULTITHREADED);
		IMMDeviceEnumerator* enumerator = nullptr;
		if (SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&enumerator)))) {
			while (!stopping)
				capture(enumerator);
			enumerator->Release();
		}
		CoUninitialize();
	}

	// Captures the default output until it changes, goes away or the spectrum stops.
	void Spectrum::capture(void* source)
	{
		auto* enumerator = static_cast<IMMDeviceEnumerator*>(source);
		IMMDevice* device = nullptr;
		IAudioClient* client = nullptr;
		IAudioCaptureClient* reader = nullptr;
		WAVEFORMATEX* format = nullptr;
		LPWSTR id = nullptr;
		if (FAILED(enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &device)) || FAILED(device->GetId(&id)) ||
			FAILED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, reinterpret_cast<void**>(&client))) ||
			FAILED(client->GetMixFormat(&format)) ||
			FAILED(client->Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_LOOPBACK, 2000000, 0, format, nullptr)) ||
			FAILED(client->GetService(IID_PPV_ARGS(&reader))) || FAILED(client->Start())) {
			for (int wait = 0; wait < 20 && !stopping; ++wait)
				Sleep(50);
		} else {
			bool isFloat = format->wFormatTag == WAVE_FORMAT_IEEE_FLOAT;
			if (format->wFormatTag == WAVE_FORMAT_EXTENSIBLE)
				isFloat = reinterpret_cast<WAVEFORMATEXTENSIBLE*>(format)->SubFormat == KSDATAFORMAT_SUBTYPE_IEEE_FLOAT;
			const int channels = format->nChannels, bits = format->wBitsPerSample;
			const double rate = format->nSamplesPerSec;
			struct Filter { double b0 = 0, b2 = 0, a1 = 0, a2 = 0, x1 = 0, x2 = 0, y1 = 0, y2 = 0; };
			std::array<Filter, bandCount> filters;
			std::array<double, bandCount> energy{};
			const double quality = 4.5;
			for (int band = 0; band < bandCount; ++band) {
				const double frequency = std::min(centerOf(band), rate * 0.45);
				const double w = 2 * 3.14159265358979 * frequency / rate, alpha = std::sin(w) / (2 * quality), a0 = 1 + alpha;
				auto& f = filters[static_cast<size_t>(band)];
				f.b0 = alpha / a0;
				f.b2 = -alpha / a0;
				f.a1 = -2 * std::cos(w) / a0;
				f.a2 = (1 - alpha) / a0;
			}
			const int window = static_cast<int>(rate / 50);	// 20 ms per reading
			int counted = 0;
			DWORD lastCheck = GetTickCount(), lastAudio = GetTickCount();
			while (!stopping) {
				UINT32 packet = 0;
				if (FAILED(reader->GetNextPacketSize(&packet)))
					break;
				if (!packet) {
					if (GetTickCount() - lastAudio > 100)
						for (auto& value : values)
							value = value * 0.85f;
					if (GetTickCount() - lastCheck > 1000) {		// follow a change of the default output
						lastCheck = GetTickCount();
						IMMDevice* current = nullptr;
						LPWSTR currentId = nullptr;
						const bool changed = SUCCEEDED(enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &current)) &&
							SUCCEEDED(current->GetId(&currentId)) && wcscmp(currentId, id) != 0;
						CoTaskMemFree(currentId);
						release(current);
						if (changed)
							break;
					}
					Sleep(10);
					continue;
				}
				BYTE* data = nullptr;
				UINT32 frames = 0;
				DWORD flags = 0;
				if (FAILED(reader->GetBuffer(&data, &frames, &flags, nullptr, nullptr)))
					break;
				lastAudio = GetTickCount();
				for (UINT32 frame = 0; frame < frames; ++frame) {
					double sample = 0;
					if (!(flags & AUDCLNT_BUFFERFLAGS_SILENT)) {
						for (int channel = 0; channel < channels; ++channel) {
							const BYTE* at = data + (static_cast<size_t>(frame) * channels + channel) * (bits / 8);
							if (isFloat && bits == 32)
								sample += *reinterpret_cast<const float*>(at);
							else if (bits == 16)
								sample += *reinterpret_cast<const short*>(at) / 32768.0;
							else if (bits == 32)
								sample += *reinterpret_cast<const int*>(at) / 2147483648.0;
							else if (bits == 24)
								sample += ((at[0] << 8 | at[1] << 16 | at[2] << 24) >> 8) / 8388608.0;
						}
						sample /= channels;
					}
					for (size_t band = 0; band < filters.size(); ++band) {
						auto& f = filters[band];
						const double y = f.b0 * sample + f.b2 * f.x2 - f.a1 * f.y1 - f.a2 * f.y2;
						f.x2 = f.x1;
						f.x1 = sample;
						f.y2 = f.y1;
						f.y1 = y;
						energy[band] += y * y;
					}
					if (++counted >= window) {
						for (size_t band = 0; band < filters.size(); ++band) {
							const double rms = std::sqrt(energy[band] / counted);
							const double db = rms > 1e-9 ? 20 * std::log10(rms * 2.8) : -120;
							const float value = static_cast<float>(std::clamp((db + 54) / 54, 0.0, 1.0));
							const float previous = values[band];
							values[band] = value > previous ? previous + (value - previous) * 0.55f : previous * 0.86f + value * 0.14f;
							energy[band] = 0;
						}
						counted = 0;
					}
				}
				reader->ReleaseBuffer(frames);
			}
			client->Stop();
		}
		CoTaskMemFree(id);
		if (format)
			CoTaskMemFree(format);
		release(reader);
		release(client);
		release(device);
	}
}
