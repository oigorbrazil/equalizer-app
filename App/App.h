// System Sound for Windows: the program (main window, notification icon and the state they share).
#pragma once

#include "Audio.h"
#include "Canvas.h"
#include "Preset.h"
#include "Settings.h"
#include "Update.h"

#include <shellapi.h>

namespace ss
{
	class App
	{
	public:
		int run(bool hidden);

		// shared with the settings window
		Settings settings;
		Preset preset;                         // what plays now
		Preset savedPreset;                    // the preset file as saved (to show unsaved changes)
		std::vector<std::wstring> presetNames;
		std::vector<Output> outputs;
		std::vector<EngineDevice> engineDevices;
		bool engineRead = false;
		std::wstring enginePath;               // "" when the engine is not installed
		Release release;                       // last update check
		bool releaseChecked = false, checking = false, downloading = false;
		HWND hwnd = nullptr;

		void refreshPresetNames();
		void loadPreset(const std::wstring& name, bool notify = false);
		void changed(bool curve = true);       // the settings changed: redraw and write them soon
		void applyAccent(uint32_t rgb);
		void readEngineAsync();
		bool engineOn(const std::wstring& guid) const;
		bool engineUpstream(const std::wstring& guid) const;
		void activateEngine(const std::wstring& guid, bool on);
		const Output* defaultOutput() const;
		std::wstring outputName(const std::wstring& guid) const;
		void notify(const std::wstring& title, const std::wstring& text);
		void restoreFactoryPresets(bool overwrite);
		bool startupEnabled() const;
		void setStartup(bool on);
		void checkUpdates(bool manual);
		bool updateAvailable() const;
		void installUpdate();
		void openPresetFolder();
		bool modified() const;
		bool discardChanges();                 // asks before unsaved changes are lost
		void redraw() { if (hwnd) InvalidateRect(hwnd, nullptr, FALSE); }

	private:
		static LRESULT CALLBACK windowProc(HWND window, UINT message, WPARAM wParam, LPARAM lParam);
		LRESULT handle(UINT message, WPARAM wParam, LPARAM lParam);

		// drawing
		void paint();
		void paintTitle(Canvas& c);
		void paintToolbar(Canvas& c);
		void paintBanner(Canvas& c);
		void paintGraph(Canvas& c);
		void paintTable(Canvas& c);

		// layout (DIPs)
		struct Hit
		{
			D2D1_RECT_F r;
			int kind;
			int band;
			int row;
		};
		std::vector<Hit> hits;
		const Hit* hitAt(float x, float y) const;
		bool isHover(int kind, int band = -1, int row = -1) const;
		D2D1_RECT_F graphArea() const;
		D2D1_RECT_F plotArea() const;
		D2D1_RECT_F tableArea() const;
		D2D1_RECT_F cellRect(int band, int row) const;
		float xOf(double frequency) const;
		double frequencyAt(float x) const;
		float yOf(double db) const;
		double dbAt(float y) const;
		D2D1_POINT_2F nodePoint(int band) const;
		bool slotView() const { return !settings.curveView; }
		D2D1_RECT_F slotRect(int band) const;	// column of a band in the band view
		void paintSlots(Canvas& c);
		int nodeAt(float x, float y) const;
		std::wstring bannerText(int& action) const;
		float contentWidth() const;
		void clampScroll();
		void showColumn(int band);

		// actions
		void click(const Hit& hit);
		void openPresetMenu(const D2D1_RECT_F& r);
		void openMoreMenu(const D2D1_RECT_F& r);
		void openTargetMenu(const D2D1_RECT_F& r);
		void openFilterMenu(int band, const D2D1_RECT_F& r);
		void openBandMenu(int band, POINT at);
		void openTrayMenu(POINT at);
		void savePreset(bool askName);
		void renamePreset();
		void deletePreset();
		void importPreset();
		void exportPreset();
		void addBand(double frequency, double gain);
		void removeBand(int band);
		void select(int band);
		void setPower(bool on);
		void showWindow(bool show);
		void closeToTray();
		void placeWindow();
		void beginEdit(int band, int row);
		void endEdit(bool commit, int move = 0);
		void applyValue(int band, int row, double value);
		void wheel(float x, float y, double steps);
		void stepQuality(Band& band, double steps);
		void onDevices(bool first = false);
		void writeEngine();
		void saveState();
		void updateRange();
		void updateTray(bool add = false);
		void recomputeCurve();
		void animateSpectrum();

		Canvas canvas;
		Spectrum spectrum;
		OutputWatcher watcher;
		NOTIFYICONDATAW tray{};
		UINT taskbarCreated = 0;
		std::wstring defaultGuid;
		bool engineWriteFailed = false;
		bool bannerVisible = false;

		int selected = 0;
		int hoverKind = 0, hoverBand = -1, hoverRow = -1, hoverNode = -1;
		int dragBand = -1;
		bool dragGainOnly = false;
		float range = 12;                      // dB shown above and below 0
		float tableScroll = 0;
		std::vector<double> curveFrequencies, curve, selectedCurve;
		std::vector<double> nodeLevels;        // level of the curve at each band's frequency (where its point sits)
		double levelAt(double frequency, int without = -1) const;	// the curve at a frequency, optionally without one band
		double gainFor(int band, double level) const;				// gain that puts the band's point at this level
		std::array<float, Spectrum::bandCount> shown{};
		HWND edit = nullptr;
		int editBand = -1, editRow = -1;       // editBand -1 with editRow 9: the preamp
		bool mouseTracked = false;
	};

	void showSettings(App& app, int page = 0);
	void refreshSettingsWindow();
}
