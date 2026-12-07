// System Sound engine: the audio effect Windows loads into the audio engine
// (audiodg.exe) for each enabled output. It reads the filters the interface
// writes (config.txt / opus.txt), follows changes to them while playing and
// applies them in real time.
#include "OpusWindows.h"

#include <unknwn.h>
#include <propsys.h>
#include <audioenginebaseapo.h>
#include <baseaudioprocessingobject.h>
#include <audiomediatype.h>

#include <atomic>
#include <cstdarg>
#include <cstring>
#include <memory>
#include <new>
#include <string>
#include <vector>

#include "../OpusConfig.h"
#include "../OpusProcessor.h"

using namespace opus;

namespace
{
	HMODULE moduleHandle = nullptr;
	std::atomic<long> objectCount{0};
	std::atomic<long> serverLocks{0};

	const APO_FLAG effectFlags = (APO_FLAG)(APO_FLAG_FRAMESPERSECOND_MUST_MATCH | APO_FLAG_BITSPERSAMPLE_MUST_MATCH | APO_FLAG_INPLACE);
	// the registration template ends in an empty array, which the compiler points out
#pragma warning(suppress : 4815)
	const CRegAPOProperties<1> postMixProperties(postMixClsid, L"System Sound", L"System Sound", 2, 0, __uuidof(IAudioProcessingObject), effectFlags);
#pragma warning(suppress : 4815)
	const CRegAPOProperties<1> preMixProperties(preMixClsid, L"System Sound", L"System Sound", 2, 0, __uuidof(IAudioProcessingObject), effectFlags);

	// endpoint properties
	const PROPERTYKEY endpointGuidKey = {{0x1da5d803, 0xd492, 0x4edd, {0x8c, 0x23, 0xe0, 0xc0, 0xff, 0xee, 0x7f, 0x0e}}, 4};
	const PROPERTYKEY connectionNameKey = {{0xa45c254e, 0xdf1c, 0x4efd, {0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0}}, 2};
	const PROPERTYKEY deviceNameKey = {{0xb3f8fa53, 0x0004, 0x438e, {0x90, 0x03, 0x51, 0xa4, 0x6e, 0x13, 0x9b, 0xfc}}, 6};

	std::wstring readProperty(IPropertyStore* store, const PROPERTYKEY& key)
	{
		std::wstring value;
		if (!store)
			return value;
		PROPVARIANT variant;
		PropVariantInit(&variant);
		if (SUCCEEDED(store->GetValue(key, &variant)) && variant.vt == VT_LPWSTR && variant.pwszVal)
			value = variant.pwszVal;
		PropVariantClear(&variant);
		return value;
	}

	bool readWholeFile(const std::string& path, std::string& text)
	{
		HANDLE file = CreateFileW(toWide(path).c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
		if (file == INVALID_HANDLE_VALUE)
			return false;
		LARGE_INTEGER size;
		bool ok = GetFileSizeEx(file, &size) && size.QuadPart < 16 * 1024 * 1024;
		if (ok)
		{
			text.assign(static_cast<size_t>(size.QuadPart), '\0');
			DWORD read = 0;
			ok = text.empty() || (ReadFile(file, &text[0], (DWORD)text.size(), &read, nullptr) && read == text.size());
		}
		CloseHandle(file);
		return ok;
	}

	// Diagnostic log, written only when HKLM\SOFTWARE\EqualizerOpus\EnableTrace is "true".
	// It goes to the temporary folder of the audio service account
	// (C:\Windows\ServiceProfiles\LocalService\AppData\Local\Temp\SystemSound-engine.log).
	// Never called from the audio thread.
	bool traceEnabled()
	{
		return readString(engineKey, L"EnableTrace") == L"true";
	}

	void trace(const wchar_t* format, ...)
	{
		wchar_t message[1024];
		va_list arguments;
		va_start(arguments, format);
		_vsnwprintf_s(message, _TRUNCATE, format, arguments);
		va_end(arguments);

		SYSTEMTIME now;
		GetLocalTime(&now);
		wchar_t line[1200];
		swprintf_s(line, L"%04u-%02u-%02u %02u:%02u:%02u.%03u [%lu] %s\r\n", now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute, now.wSecond,
			now.wMilliseconds, GetCurrentProcessId(), message);
		const std::string text = toUtf8(line);

		wchar_t folder[MAX_PATH];
		if (GetTempPathW(MAX_PATH, folder) == 0)
			return;
		const std::wstring path = std::wstring(folder) + L"SystemSound-engine.log";
		HANDLE file = CreateFileW(path.c_str(), FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
		if (file == INVALID_HANDLE_VALUE)
			return;
		DWORD written = 0;
		WriteFile(file, text.data(), (DWORD)text.size(), &written, nullptr);
		CloseHandle(file);
	}

	std::wstring describe(const std::vector<ChannelPlan>& plan, const std::vector<std::string>& names)
	{
		std::wstring text;
		for (size_t i = 0; i < plan.size(); i++)
		{
			wchar_t part[96];
			swprintf_s(part, L"%s%S: %.2f dB + %zu filtro(s)", i ? L", " : L"", i < names.size() ? names[i].c_str() : "?", plan[i].preampDb, plan[i].filters.size());
			text += part;
			for (size_t f = 0; f < plan[i].filters.size() && f < 3; f++)
			{
				swprintf_s(part, L" [%.0f Hz %.1f dB largura %.2f]", plan[i].filters[f].frequency, plan[i].filters[f].gain, plan[i].filters[f].width);
				text += part;
			}
		}
		return text.empty() ? L"(sem canais)" : text;
	}

	// The non-delegating IUnknown of an object that can be aggregated by the audio engine.
	struct INonDelegatingUnknown
	{
		virtual HRESULT __stdcall NonDelegatingQueryInterface(const IID& iid, void** ppv) = 0;
		virtual ULONG __stdcall NonDelegatingAddRef() = 0;
		virtual ULONG __stdcall NonDelegatingRelease() = 0;
	};

	class Effect : public CBaseAudioProcessingObject, public IAudioSystemEffects, public INonDelegatingUnknown
	{
	public:
		Effect(IUnknown* outer, const CLSID& clsid)
			: CBaseAudioProcessingObject(clsid == preMixClsid ? preMixProperties : postMixProperties)
		{
			outerUnknown = outer ? outer : reinterpret_cast<IUnknown*>(static_cast<INonDelegatingUnknown*>(this));
			objectCount++;
			for (auto& slot : retired)
				slot.store(nullptr);
		}

		virtual ~Effect()
		{
			stopLoader();
			releaseProcessors();
			releaseChild();
			objectCount--;
		}

		// IUnknown (delegates to the outer object when aggregated)
		HRESULT __stdcall QueryInterface(const IID& iid, void** ppv) override { return outerUnknown->QueryInterface(iid, ppv); }
		ULONG __stdcall AddRef() override { return outerUnknown->AddRef(); }
		ULONG __stdcall Release() override { return outerUnknown->Release(); }

		HRESULT __stdcall NonDelegatingQueryInterface(const IID& iid, void** ppv) override
		{
			if (!ppv)
				return E_POINTER;
			if (iid == __uuidof(IUnknown))
				*ppv = static_cast<INonDelegatingUnknown*>(this);
			else if (iid == __uuidof(IAudioProcessingObject))
				*ppv = static_cast<IAudioProcessingObject*>(this);
			else if (iid == __uuidof(IAudioProcessingObjectRT))
				*ppv = static_cast<IAudioProcessingObjectRT*>(this);
			else if (iid == __uuidof(IAudioProcessingObjectConfiguration))
				*ppv = static_cast<IAudioProcessingObjectConfiguration*>(this);
			else if (iid == __uuidof(IAudioSystemEffects))
				*ppv = static_cast<IAudioSystemEffects*>(this);
			else
			{
				*ppv = nullptr;
				return E_NOINTERFACE;
			}
			reinterpret_cast<IUnknown*>(*ppv)->AddRef();
			return S_OK;
		}

		ULONG __stdcall NonDelegatingAddRef() override { return (ULONG)++references; }

		ULONG __stdcall NonDelegatingRelease() override
		{
			const long left = --references;
			if (left == 0)
				delete this;
			return (ULONG)left;
		}

		HRESULT __stdcall GetLatency(HNSTIME* time) override
		{
			if (!time)
				return E_POINTER;
			if (!m_bIsLocked)
				return APOERR_ALREADY_UNLOCKED;
			*time = 0;
			if (child)
				child->GetLatency(time);
			return S_OK;
		}

		HRESULT __stdcall Initialize(UINT32 size, BYTE* data) override
		{
			if (!data && size != 0)
				return E_INVALIDARG;
			if (data && size == 0)
				return E_POINTER;
			if (size != sizeof(APOInitSystemEffects))
				return E_INVALIDARG;

			releaseChild();
			tracing = traceEnabled();
			APOInitSystemEffects* init = reinterpret_cast<APOInitSystemEffects*>(data);
			const bool preMix = init->APOInit.clsid == preMixClsid;

			IPropertyStore* store = init->pAPOEndpointProperties;
			deviceGuid = readProperty(store, endpointGuidKey);
			if (deviceGuid.empty())
				return E_FAIL;

			capture = !keyExists(std::wstring(renderKey) + L"\\" + deviceGuid);
			const std::wstring endpoint = std::wstring(capture ? captureKey : renderKey) + L"\\" + deviceGuid;
			std::wstring connection = readProperty(store, connectionNameKey);
			std::wstring device = readProperty(store, deviceNameKey);
			if (connection.empty())
				connection = readString(endpoint + L"\\Properties", L"{a45c254e-df1c-4efd-8020-67d146a850e0},2");
			if (device.empty())
				device = readString(endpoint + L"\\Properties", L"{b3f8fa53-0004-438e-9003-51a46e139bfc},6");
			deviceString = toUtf8(connection + L" " + device + L" " + deviceGuid);

			// Output devices apply the filters after the mix; capture devices before it.
			bool postMixInstalled = false;
			for (const wchar_t* name : {fxGlobal, fxMode, fxEndpoint})
				postMixInstalled = postMixInstalled || sameGuidText(readString(endpoint + L"\\FxProperties", name), postMixClsidText);
			runsHere = capture || !preMix || !postMixInstalled;

			const std::wstring settings = std::wstring(childKey) + L"\\" + deviceGuid;
			allowSilentChange = readString(settings, L"AllowSilentBufferModification") == L"true";
			const std::wstring childText = readString(settings, preMix ? L"PreMixChild" : L"PostMixChild");
			GUID childClsid;
			if (!childText.empty() && childText[0] == L'{' && SUCCEEDED(CLSIDFromString(childText.c_str(), &childClsid)) && childClsid != GUID_NULL
				&& childClsid != preMixClsid && childClsid != postMixClsid)
			{
				// Keep the effects of the sound card driver working, in front of ours.
				if (SUCCEEDED(CoCreateInstance(childClsid, nullptr, CLSCTX_INPROC_SERVER, __uuidof(IAudioProcessingObject), (void**)&child))
					&& SUCCEEDED(child->QueryInterface(__uuidof(IAudioProcessingObjectRT), (void**)&childRT))
					&& SUCCEEDED(child->QueryInterface(__uuidof(IAudioProcessingObjectConfiguration), (void**)&childConfig))
					&& SUCCEEDED(child->Initialize(size, data)))
				{
				}
				else
					releaseChild();
			}
			if (tracing)
				trace(L"Initialize %s: %S | %s, aplica aqui=%d, APO do fabricante=%s", preMix ? L"pre-mix" : L"post-mix", deviceString.c_str(),
					capture ? L"entrada" : L"saida", runsHere ? 1 : 0, child ? childText.c_str() : L"nenhum");
			return S_OK;
		}

		HRESULT __stdcall IsInputFormatSupported(IAudioMediaType* outputFormat, IAudioMediaType* requestedInput, IAudioMediaType** supportedInput) override
		{
			if (!requestedInput)
				return E_POINTER;
			HRESULT hr = E_FAIL;
			if (child)
			{
				hr = child->IsInputFormatSupported(outputFormat, requestedInput, supportedInput);
				if (FAILED(hr))
					releaseChild();
			}
			if (!child)
			{
				hr = CBaseAudioProcessingObject::IsInputFormatSupported(outputFormat, requestedInput, supportedInput);
				UNCOMPRESSEDAUDIOFORMAT in, out;
				if (hr == S_OK && outputFormat && SUCCEEDED(requestedInput->GetUncompressedAudioFormat(&in)) && SUCCEEDED(outputFormat->GetUncompressedAudioFormat(&out))
					&& in.dwSamplesPerFrame > 2 && in.dwSamplesPerFrame > out.dwSamplesPerFrame)
				{
					// no downmixing here: ask for the output layout instead
					if (SUCCEEDED(CreateAudioMediaTypeFromUncompressedAudioFormat(&out, supportedInput)))
						hr = S_FALSE;
				}
			}
			return hr;
		}

		HRESULT __stdcall LockForProcess(UINT32 inputCount, APO_CONNECTION_DESCRIPTOR** inputs, UINT32 outputCount, APO_CONNECTION_DESCRIPTOR** outputs) override
		{
			UNCOMPRESSEDAUDIOFORMAT in, out;
			HRESULT hr = inputs[0]->pFormat->GetUncompressedAudioFormat(&in);
			if (FAILED(hr))
				return hr;
			hr = outputs[0]->pFormat->GetUncompressedAudioFormat(&out);
			if (FAILED(hr))
				return hr;

			if (childConfig)
				childConfig->LockForProcess(inputCount, inputs, outputCount, outputs);

			hr = CBaseAudioProcessingObject::LockForProcess(inputCount, inputs, outputCount, outputs);
			if (FAILED(hr))
				return hr;

			inputChannels = in.dwSamplesPerFrame;
			outputChannels = out.dwSamplesPerFrame;
			sampleRate = out.fFramesPerSecond;
			maxFrames = inputs[0]->u32MaxFrameCount ? inputs[0]->u32MaxFrameCount : outputs[0]->u32MaxFrameCount;
			unsigned mask = capture ? in.dwChannelMask : out.dwChannelMask;
			if (mask == 0 && in.dwSamplesPerFrame == out.dwSamplesPerFrame)
				mask = capture ? out.dwChannelMask : in.dwChannelMask;
			channelNames = channelNamesForMask(mask, outputChannels);

			fadeLength = (unsigned)(sampleRate / 100.0); // 10 ms between old and new filters
			fadeBuffer.assign((size_t)maxFrames * outputChannels, 0.0f);

			releaseProcessors();
			configPath = readString(engineKey, L"ConfigPath");
			if (tracing)
				trace(L"LockForProcess: %u -> %u canais, %.0f Hz, ate %u quadros, mascara 0x%X", inputChannels, outputChannels, sampleRate, maxFrames, mask);
			if (runsHere && !configPath.empty())
			{
				lastSignature.clear();
				current = build(lastSignature);
				startLoader();
			}
			return hr;
		}

		HRESULT __stdcall UnlockForProcess() override
		{
			stopLoader();
			releaseProcessors();
			if (childConfig)
			{
				HRESULT hr = childConfig->UnlockForProcess();
				if (FAILED(hr))
					return hr;
			}
			return CBaseAudioProcessingObject::UnlockForProcess();
		}

		void __stdcall APOProcess(UINT32 inputCount, APO_CONNECTION_PROPERTY** inputs, UINT32 outputCount, APO_CONNECTION_PROPERTY** outputs) override
		{
			APO_CONNECTION_PROPERTY* input = inputs[0];
			APO_CONNECTION_PROPERTY* output = outputs[0];
			if (input->u32BufferFlags != BUFFER_VALID && input->u32BufferFlags != BUFFER_SILENT)
				return;

			const bool silent = input->u32BufferFlags == BUFFER_SILENT;
			const UINT32 frames = input->u32ValidFrameCount;
			float* in = reinterpret_cast<float*>(input->pBuffer);
			float* out = reinterpret_cast<float*>(output->pBuffer);
			if (silent)
				std::memset(in, 0, (size_t)frames * inputChannels * sizeof(float));

			if (childRT)
				childRT->APOProcess(inputCount, inputs, outputCount, outputs);
			else if (in != out || inputChannels != outputChannels)
				copyChannels(in, out, frames);

			takeNewFilters();
			if (current)
				filter(out, frames);

			output->u32ValidFrameCount = frames;
			if (!silent)
				output->u32BufferFlags = BUFFER_VALID;
			else if (allowSilentChange)
			{
				bool quiet = true;
				const size_t samples = (size_t)frames * outputChannels;
				for (size_t i = 0; i < samples && quiet; i++)
					quiet = out[i] < 1e-10f && out[i] > -1e-10f;
				output->u32BufferFlags = quiet ? BUFFER_SILENT : BUFFER_VALID;
			}
			else
			{
				// some drivers depend on silent buffers staying silent
				std::memset(out, 0, (size_t)frames * outputChannels * sizeof(float));
				output->u32BufferFlags = BUFFER_SILENT;
			}
		}

	private:
		std::atomic<long> references{1};
		IUnknown* outerUnknown = nullptr;

		IAudioProcessingObject* child = nullptr;
		IAudioProcessingObjectRT* childRT = nullptr;
		IAudioProcessingObjectConfiguration* childConfig = nullptr;

		std::wstring deviceGuid;
		std::string deviceString;
		std::wstring configPath;
		bool capture = false;
		bool runsHere = true;
		bool allowSilentChange = false;
		bool tracing = false;

		unsigned inputChannels = 2, outputChannels = 2, maxFrames = 0;
		double sampleRate = 48000.0;
		std::vector<std::string> channelNames;

		// audio thread only
		Processor* current = nullptr;
		Processor* fading = nullptr;
		unsigned fadePosition = 0, fadeLength = 480;
		std::vector<float> fadeBuffer;

		// handed from the loader thread to the audio thread and back
		std::atomic<Processor*> incoming{nullptr};
		std::atomic<Processor*> retired[32];

		HANDLE loader = nullptr;
		HANDLE stopSignal = nullptr;
		std::string lastSignature; // loader thread

		void releaseChild()
		{
			if (childConfig) { childConfig->Release(); childConfig = nullptr; }
			if (childRT) { childRT->Release(); childRT = nullptr; }
			if (child) { child->Release(); child = nullptr; }
		}

		void sweepRetired()
		{
			for (auto& slot : retired)
				delete slot.exchange(nullptr);
		}

		void releaseProcessors()
		{
			delete current;
			current = nullptr;
			delete fading;
			fading = nullptr;
			delete incoming.exchange(nullptr);
			sweepRetired();
		}

		Processor* build(std::string& signature)
		{
			const std::string folder = toUtf8(configPath);
			std::string seen;
			ConfigSource source;
			source.deviceString = deviceString;
			source.channelNames = channelNames;
			source.readFile = [&seen](const std::string& path, std::string& text) {
				if (!readWholeFile(path, text))
					return false;
				seen += path;
				seen += '\n';
				seen += text;
				seen += '\n';
				return true;
			};
			std::vector<ChannelPlan> plan = loadConfig(source, folder + "\\config.txt");
			if (seen == signature && !signature.empty())
				return nullptr;
			if (tracing)
				trace(L"filtros carregados: %s", describe(plan, channelNames).c_str());
			signature = seen;
			std::unique_ptr<Processor> processor(new Processor());
			processor->configure(plan, sampleRate);
			return processor.release();
		}

		static DWORD WINAPI loaderMain(void* self)
		{
			static_cast<Effect*>(self)->watch();
			return 0;
		}

		void watch()
		{
			HANDLE change = FindFirstChangeNotificationW(configPath.c_str(), TRUE,
				FILE_NOTIFY_CHANGE_FILE_NAME | FILE_NOTIFY_CHANGE_LAST_WRITE | FILE_NOTIFY_CHANGE_SIZE);
			for (;;)
			{
				HANDLE waits[2] = {stopSignal, change};
				const DWORD count = change != INVALID_HANDLE_VALUE ? 2 : 1;
				const DWORD result = WaitForMultipleObjects(count, waits, FALSE, change != INVALID_HANDLE_VALUE ? 500 : 1000);
				sweepRetired();
				if (result == WAIT_OBJECT_0)
					break;
				if (result == WAIT_OBJECT_0 + 1)
				{
					FindNextChangeNotification(change);
					// let the writer finish, then fold the burst of notifications into one reload
					while (WaitForSingleObject(change, 40) == WAIT_OBJECT_0)
						FindNextChangeNotification(change);
				}
				else if (change != INVALID_HANDLE_VALUE)
					continue;

				if (Processor* fresh = build(lastSignature))
					delete incoming.exchange(fresh);
			}
			if (change != INVALID_HANDLE_VALUE)
				FindCloseChangeNotification(change);
		}

		void startLoader()
		{
			stopSignal = CreateEventW(nullptr, TRUE, FALSE, nullptr);
			if (stopSignal)
				loader = CreateThread(nullptr, 0, loaderMain, this, 0, nullptr);
		}

		void stopLoader()
		{
			if (loader)
			{
				SetEvent(stopSignal);
				WaitForSingleObject(loader, INFINITE);
				CloseHandle(loader);
				loader = nullptr;
			}
			if (stopSignal)
			{
				CloseHandle(stopSignal);
				stopSignal = nullptr;
			}
		}

		void retire(Processor* processor)
		{
			for (auto& slot : retired)
			{
				Processor* empty = nullptr;
				if (slot.compare_exchange_strong(empty, processor))
					return;
			}
			// every slot is busy: keeping it is safer than freeing on the audio thread
		}

		void takeNewFilters()
		{
			Processor* fresh = incoming.exchange(nullptr);
			if (!fresh)
				return;
			if (fading)
				retire(fading);
			fading = current;
			current = fresh;
			fadePosition = 0;
		}

		void copyChannels(const float* in, float* out, UINT32 frames)
		{
			const unsigned shared = inputChannels < outputChannels ? inputChannels : outputChannels;
			for (UINT32 f = 0; f < frames; f++)
			{
				for (unsigned c = 0; c < shared; c++)
					out[f * outputChannels + c] = in[f * inputChannels + c];
				for (unsigned c = shared; c < outputChannels; c++)
					out[f * outputChannels + c] = 0.0f;
			}
		}

		void filter(float* out, UINT32 frames)
		{
			if (fading && frames <= maxFrames && fadeLength > 0)
			{
				fading->process(out, fadeBuffer.data(), frames, outputChannels);
				current->process(out, frames, outputChannels);
				for (UINT32 f = 0; f < frames; f++)
				{
					float mix = (float)(fadePosition + f) / (float)fadeLength;
					if (mix > 1.0f)
						mix = 1.0f;
					for (unsigned c = 0; c < outputChannels; c++)
					{
						const size_t i = (size_t)f * outputChannels + c;
						out[i] = fadeBuffer[i] + (out[i] - fadeBuffer[i]) * mix;
					}
				}
				fadePosition += frames;
				if (fadePosition >= fadeLength)
				{
					retire(fading);
					fading = nullptr;
				}
			}
			else
			{
				if (fading)
				{
					retire(fading);
					fading = nullptr;
				}
				current->process(out, frames, outputChannels);
			}
		}
	};

	class Factory : public IClassFactory
	{
	public:
		explicit Factory(const CLSID& clsid) : clsid(clsid) {}

		HRESULT __stdcall QueryInterface(const IID& iid, void** ppv) override
		{
			if (!ppv)
				return E_POINTER;
			if (iid == __uuidof(IUnknown) || iid == __uuidof(IClassFactory))
			{
				*ppv = static_cast<IClassFactory*>(this);
				AddRef();
				return S_OK;
			}
			*ppv = nullptr;
			return E_NOINTERFACE;
		}

		ULONG __stdcall AddRef() override { return (ULONG)++references; }

		ULONG __stdcall Release() override
		{
			const long left = --references;
			if (left == 0)
				delete this;
			return (ULONG)left;
		}

		HRESULT __stdcall CreateInstance(IUnknown* outer, const IID& iid, void** ppv) override
		{
			if (!ppv)
				return E_POINTER;
			*ppv = nullptr;
			if (outer && iid != __uuidof(IUnknown))
				return CLASS_E_NOAGGREGATION;
			Effect* effect = new (std::nothrow) Effect(outer, clsid);
			if (!effect)
				return E_OUTOFMEMORY;
			const HRESULT hr = effect->NonDelegatingQueryInterface(iid, ppv);
			effect->NonDelegatingRelease();
			return hr;
		}

		HRESULT __stdcall LockServer(BOOL lock) override
		{
			if (lock)
				serverLocks++;
			else
				serverLocks--;
			return S_OK;
		}

	private:
		std::atomic<long> references{1};
		CLSID clsid;
	};

	bool writeClassKey(const wchar_t* clsidText, const wchar_t* name, const wchar_t* path)
	{
		const std::wstring key = std::wstring(L"SOFTWARE\\Classes\\CLSID\\") + clsidText;
		HKEY handle = nullptr;
		if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, key.c_str(), 0, nullptr, 0, KEY_WRITE | KEY_WOW64_64KEY, nullptr, &handle, nullptr) != ERROR_SUCCESS)
			return false;
		bool ok = RegSetValueExW(handle, nullptr, 0, REG_SZ, (const BYTE*)name, (DWORD)((wcslen(name) + 1) * sizeof(wchar_t))) == ERROR_SUCCESS;
		RegCloseKey(handle);
		if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, (key + L"\\InprocServer32").c_str(), 0, nullptr, 0, KEY_WRITE | KEY_WOW64_64KEY, nullptr, &handle, nullptr) != ERROR_SUCCESS)
			return false;
		const wchar_t* model = L"Both";
		ok = ok && RegSetValueExW(handle, nullptr, 0, REG_SZ, (const BYTE*)path, (DWORD)((wcslen(path) + 1) * sizeof(wchar_t))) == ERROR_SUCCESS;
		ok = ok && RegSetValueExW(handle, L"ThreadingModel", 0, REG_SZ, (const BYTE*)model, (DWORD)((wcslen(model) + 1) * sizeof(wchar_t))) == ERROR_SUCCESS;
		RegCloseKey(handle);
		return ok;
	}

	void deleteClassKey(const wchar_t* clsidText)
	{
		const std::wstring key = std::wstring(L"SOFTWARE\\Classes\\CLSID\\") + clsidText;
		RegDeleteKeyExW(HKEY_LOCAL_MACHINE, (key + L"\\InprocServer32").c_str(), KEY_WOW64_64KEY, 0);
		RegDeleteKeyExW(HKEY_LOCAL_MACHINE, key.c_str(), KEY_WOW64_64KEY, 0);
	}
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, void*)
{
	if (reason == DLL_PROCESS_ATTACH)
	{
		moduleHandle = instance;
		DisableThreadLibraryCalls(instance);
	}
	return TRUE;
}

STDAPI DllCanUnloadNow()
{
	return objectCount == 0 && serverLocks == 0 ? S_OK : S_FALSE;
}

STDAPI DllGetClassObject(REFCLSID clsid, REFIID iid, void** ppv)
{
	if (clsid != preMixClsid && clsid != postMixClsid)
		return CLASS_E_CLASSNOTAVAILABLE;
	Factory* factory = new (std::nothrow) Factory(clsid);
	if (!factory)
		return E_OUTOFMEMORY;
	const HRESULT hr = factory->QueryInterface(iid, ppv);
	factory->Release();
	return hr;
}

STDAPI DllRegisterServer()
{
	wchar_t path[MAX_PATH];
	if (GetModuleFileNameW(moduleHandle, path, MAX_PATH) == 0)
		return E_FAIL;

	HRESULT hr = RegisterAPO(postMixProperties);
	if (SUCCEEDED(hr))
		hr = RegisterAPO(preMixProperties);
	if (SUCCEEDED(hr) && !(writeClassKey(postMixClsidText, L"System Sound Post-Mix", path) && writeClassKey(preMixClsidText, L"System Sound Pre-Mix", path)))
		hr = E_FAIL;
	if (FAILED(hr))
	{
		deleteClassKey(postMixClsidText);
		deleteClassKey(preMixClsidText);
		UnregisterAPO(postMixClsid);
		UnregisterAPO(preMixClsid);
	}
	return hr;
}

STDAPI DllUnregisterServer()
{
	deleteClassKey(postMixClsidText);
	deleteClassKey(preMixClsidText);
	const HRESULT hr = UnregisterAPO(postMixClsid);
	UnregisterAPO(preMixClsid);
	return hr;
}
