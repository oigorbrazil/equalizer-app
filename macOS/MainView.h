// System Sound for macOS: the main window's content, drawn like the Windows interface:
// preset row, graph (one column per band, or the frequency curve) and the band table.
#pragma once

#include "Style.h"

@protocol SSMainDelegate <NSObject>
- (void)mainChanged:(BOOL)finished;     // band or preamp values were edited; finished at mouse up or Enter
- (void)mainSave;
- (void)mainPresetMenu:(NSRect)box;      // the menus open below the box (view coordinates)
- (void)mainMoreMenu:(NSRect)box;
- (void)mainOutputMenu:(NSRect)box;
- (void)mainBannerAction;
- (void)mainBannerClose;
@end

@interface SSMainView : NSView <NSTextFieldDelegate>
@property(nonatomic, weak) id<SSMainDelegate> delegate;
@property(nonatomic) opus::Preset* preset;
@property(nonatomic) BOOL running;              // the equalizer processes the sound
@property(nonatomic) BOOL modified;             // differs from the saved preset
@property(nonatomic, copy) NSString* presetName;    // empty: no saved preset
@property(nonatomic, copy) NSString* outputName;
@property(nonatomic, copy) NSString* bannerText;    // empty: no banner
@property(nonatomic, copy) NSString* bannerButton;  // empty: no action button
@property(nonatomic) BOOL bannerError;
- (void)presetReplaced;      // a whole other preset: first band selected, table back to the start
- (void)refresh;             // values changed elsewhere
- (BOOL)pushSpectrum:(const std::array<float, opus::SpectrumMeter::bandCount>&)levels;     // whether it moved
- (NSRect)graphArea;
- (void)endEditing;
@end

// Button drawn in the title bar (a toolbar item): the power pill or the settings gear.
@interface SSTitleButton : NSView
@property(nonatomic) NSInteger kind;        // 0 power, 1 settings
@property(nonatomic) BOOL on;
@property(nonatomic) BOOL badge;            // a dot on the gear: an update is available
@property(nonatomic, copy) void (^action)(void);
@end
