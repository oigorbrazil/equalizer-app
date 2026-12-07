// OpusSpectrum.dll: levels of what is playing on the default output, for the System Sound visualizer.
// A background thread captures the default render endpoint in WASAPI loopback mode, mixes it to mono
// and runs ten band-pass filters (31 Hz to 16 kHz, one octave apart). OpusSpectrumRead returns each
// band as 0..1 (-42 dB to 0 dB), with a fast rise and a slow fall. Built for x86 (the AutoIt program).

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <ksmedia.h>
#include <atomic>
#include <cmath>
#include <cstring>

namespace {
constexpr int bandCount = 10;
constexpr double centers[bandCount] = {31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000};

std::atomic<float> levels[bandCount];
std::atomic<bool> running{false};
std::atomic<bool> stopping{false};
HANDLE worker = nullptr;

struct BandPass {      // RBJ band-pass, 0 dB peak gain
    double b0 = 0, b2 = 0, a1 = 0, a2 = 0, x1 = 0, x2 = 0, y1 = 0, y2 = 0;
    void set(double frequency, double rate)
    {
        const double w = 2 * 3.14159265358979 * frequency / rate, alpha = std::sin(w) / (2 * 1.4), a0 = 1 + alpha;
        b0 = alpha / a0;
        b2 = -alpha / a0;
        a1 = -2 * std::cos(w) / a0;
        a2 = (1 - alpha) / a0;
        x1 = x2 = y1 = y2 = 0;
    }
    double run(double x)
    {
        const double y = b0 * x + b2 * x2 - a1 * y1 - a2 * y2;
        x2 = x1;
        x1 = x;
        y2 = y1;
        y1 = y;
        return y;
    }
};

template <class T> void release(T*& pointer)
{
    if (pointer) {
        pointer->Release();
        pointer = nullptr;
    }
}

// Captures one device until it goes away, the default output changes or the caller stops.
void capture(IMMDeviceEnumerator* enumerator)
{
    IMMDevice* device = nullptr;
    IAudioClient* client = nullptr;
    IAudioCaptureClient* reader = nullptr;
    WAVEFORMATEX* format = nullptr;
    LPWSTR id = nullptr;
    if (FAILED(enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &device)) || FAILED(device->GetId(&id)) ||
        FAILED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, reinterpret_cast<void**>(&client))) ||
        FAILED(client->GetMixFormat(&format)) ||
        FAILED(client->Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_LOOPBACK, 2000000, 0, format, nullptr)) ||
        FAILED(client->GetService(__uuidof(IAudioCaptureClient), reinterpret_cast<void**>(&reader))) ||
        FAILED(client->Start())) {
        Sleep(1000);
    } else {
        bool isFloat = format->wFormatTag == WAVE_FORMAT_IEEE_FLOAT;
        if (format->wFormatTag == WAVE_FORMAT_EXTENSIBLE)
            isFloat = reinterpret_cast<WAVEFORMATEXTENSIBLE*>(format)->SubFormat == KSDATAFORMAT_SUBTYPE_IEEE_FLOAT;
        const int channels = format->nChannels, bits = format->wBitsPerSample;
        const double rate = format->nSamplesPerSec;
        BandPass filters[bandCount];
        double energy[bandCount] = {};
        for (int band = 0; band < bandCount; ++band)
            filters[band].set(centers[band] < rate * 0.45 ? centers[band] : rate * 0.45, rate);
        const int window = static_cast<int>(rate / 40);     // 25 ms per reading
        int counted = 0;
        DWORD lastCheck = GetTickCount(), lastAudio = GetTickCount();
        while (!stopping) {
            UINT32 packet = 0;
            if (FAILED(reader->GetNextPacketSize(&packet)))
                break;
            if (!packet) {
                if (GetTickCount() - lastAudio > 100)          // nothing plays: let the bars fall
                    for (int band = 0; band < bandCount; ++band)
                        levels[band] = levels[band] * 0.85f;
                if (GetTickCount() - lastCheck > 1000) {       // follow a change of the default output
                    lastCheck = GetTickCount();
                    IMMDevice* current = nullptr;
                    LPWSTR currentId = nullptr;
                    bool changed = SUCCEEDED(enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &current)) &&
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
                        const BYTE* at = data + (frame * channels + channel) * (bits / 8);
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
                for (int band = 0; band < bandCount; ++band) {
                    const double y = filters[band].run(sample);
                    energy[band] += y * y;
                }
                if (++counted >= window) {
                    for (int band = 0; band < bandCount; ++band) {
                        const double rms = std::sqrt(energy[band] / counted);
                        const double db = rms > 1e-9 ? 20 * std::log10(rms * 2.8) : -120;    // a full-scale sine of the band reads 0 dB
                        const float value = static_cast<float>(db <= -42 ? 0 : (db >= 0 ? 1 : (db + 42) / 42));
                        const float previous = levels[band];
                        levels[band] = value > previous ? previous + (value - previous) * 0.6f : previous * 0.82f + value * 0.18f;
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

DWORD WINAPI work(void*)
{
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    IMMDeviceEnumerator* enumerator = nullptr;
    if (SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, __uuidof(IMMDeviceEnumerator),
            reinterpret_cast<void**>(&enumerator)))) {
        while (!stopping)
            capture(enumerator);
        enumerator->Release();
    }
    for (auto& level : levels)
        level = 0;
    CoUninitialize();
    return 0;
}
}

extern "C" __declspec(dllexport) int __cdecl OpusSpectrumStart()
{
    if (running)
        return 1;
    stopping = false;
    worker = CreateThread(nullptr, 0, work, nullptr, 0, nullptr);
    running = worker != nullptr;
    return running ? 1 : 0;
}

// Copies up to ten levels (0..1) to bands; returns how many were written.
extern "C" __declspec(dllexport) int __cdecl OpusSpectrumRead(float* bands, int count)
{
    if (!bands || count <= 0)
        return 0;
    const int written = count < bandCount ? count : bandCount;
    for (int band = 0; band < written; ++band)
        bands[band] = levels[band];
    return written;
}

extern "C" __declspec(dllexport) void __cdecl OpusSpectrumStop()
{
    if (!running)
        return;
    stopping = true;
    WaitForSingleObject(worker, 3000);
    CloseHandle(worker);
    worker = nullptr;
    running = false;
}
