// System Sound for macOS: the settings sheet (outputs, general options, about) and the
// custom color picker, drawn like the Windows settings window (App/SettingsWindow.cpp).
#pragma once

#include "Style.h"

@protocol SSSettingsDelegate <NSObject>
- (NSArray<NSDictionary<NSString*, id>*>*)settingsOutputs;     // uid, name, isDefault (NSNumber)
- (NSArray<NSString*>*)settingsPresetNames;
- (NSString*)settingsLinkFor:(NSString*)uid;                   // nil: no automatic preset
- (void)settingsLink:(NSString*)uid preset:(NSString*)name;     // nil removes the link
- (BOOL)settingsStartup;
- (void)settingsSetStartup:(BOOL)on;
- (BOOL)settingsUpdates;
- (void)settingsSetUpdates:(BOOL)on;
- (void)settingsAccent:(unsigned)color;
- (void)settingsCustomColor;
- (NSString*)settingsUpdateStatus:(BOOL*)highlight;            // empty: not asked yet
- (BOOL)settingsChecking;
- (BOOL)settingsCanDownload;
- (void)settingsCheckNow;
- (void)settingsDownload;
- (void)settingsOpen:(NSInteger)link;                          // 0 what's new, 1 project page, 2 presets folder
- (NSString*)settingsPresetsPath;
- (void)settingsClose;
@end

@interface SSSettingsView : NSView
@property(nonatomic, weak) id<SSSettingsDelegate> delegate;
@property(nonatomic) NSInteger page;      // 0 audio, 1 general, 2 about
@end

// Custom color: saturation and brightness square, hue bar, hex code and suggestions.
@interface SSColorPicker : NSView <NSTextFieldDelegate>
- (instancetype)initWithColor:(unsigned)color done:(void (^)(BOOL accepted, unsigned color))done;
@end

constexpr CGFloat settingsWidth = 720, settingsHeight = 540;
constexpr CGFloat pickerWidth = 420, pickerHeight = 506;
