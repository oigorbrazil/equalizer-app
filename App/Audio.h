// System Sound for Windows: audio outputs, the engine on each of them, and the spectrum of what plays.
#pragma once

#include "Common.h"

#include <array>
#include <atomic>
#include <thread>

namespace ss
{
	struct Output
	{
		std::wstring id;          // endpoint id
		std::wstring guid;        // "{...}" part of the id: what the engine and the links use
		std::wstring name;        // "Fones de ouvido"
		std::wstring adapter;     // "Realtek(R) Audio"
		bool isDefault = false;
	};

	std::vector<Output> activeOutputs();
	std::wstring guidOfEndpoint(const std::wstring& id);

	// Tells a window (WM_APP_DEVICES) when outputs appear, disappear or the default output changes.
	class OutputWatcher
	{
	public:
		bool start(HWND window);
		void stop();
		~OutputWatcher() { stop(); }

	private:
		void* client = nullptr;
		void* enumerator = nullptr;
	};

	// Engine (HKLM\SOFTWARE\EqualizerOpus).
	std::wstring engineFolder();          // "" when the engine is not installed
	std::wstring engineConfigFolder();
	struct EngineDevice
	{
		std::wstring guid;
		bool installed = false;           // the System Sound effect is on this output
		bool upstream = false;            // the original Equalizer APO uses it
	};
	// Runs "OpusDevice list" (a few hundred ms); empty when the engine is missing.
	std::vector<EngineDevice> readEngineDevices();
	// Turns the effect on or off for one output, asking for administrator rights.
	// Returns the tool's exit code (0 ok, 3 original APO present, -1 cancelled or failed to start).
	int setEngineOnDevice(HWND owner, const std::wstring& guid, bool on);

	// Levels of what plays on the default output, captured in loopback.
	class Spectrum
	{
	public:
		static constexpr int bandCount = 48;
		static constexpr double lowest = 25.0, highest = 18000.0;
		void start();
		void stop();
		~Spectrum() { stop(); }
		// 0..1 per band (about -54 dB to 0 dB), log spaced from `lowest` to `highest`.
		std::array<float, bandCount> levels() const;
		static double centerOf(int band);

	private:
		void work();
		void capture(void* enumerator);
		std::thread worker;
		std::atomic<bool> stopping{false};
		std::array<std::atomic<float>, bandCount> values{};
	};
}
