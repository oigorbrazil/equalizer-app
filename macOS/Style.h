// System Sound for macOS: palette, drawing helpers and texts shared by the windows.
// Same look and measures as the Windows interface (App/Widgets.cpp). Views using
// these helpers are flipped: y grows downwards.
#pragma once

#import <AppKit/AppKit.h>

#include "EqualizerCore.h"
#include <vector>

namespace ui {
namespace color {
constexpr unsigned window = 0x0E0F11;
constexpr unsigned surface = 0x16181B;
constexpr unsigned raised = 0x1E2125;
constexpr unsigned hover = 0x272B30;
constexpr unsigned line = 0x2A2D32;
constexpr unsigned text = 0xECEEF1;
constexpr unsigned muted = 0x8C9198;
constexpr unsigned faint = 0x5A5F66;
constexpr unsigned warning = 0xF2B84B;
constexpr unsigned danger = 0xFF6B6B;
constexpr unsigned defaultAccent = 0x2FD6A8;
}

extern unsigned accent;     // accent color chosen by the user (0xRRGGBB)

NSColor* rgb(unsigned hex, CGFloat alpha = 1);
unsigned blend(unsigned from, unsigned to, double amount);

enum class Align { Left, Center, Right };
// One line of text, centred vertically in the rectangle and cut with an ellipsis.
void text(NSString* string, NSRect r, CGFloat size, unsigned color, Align align = Align::Left,
    NSFontWeight weight = NSFontWeightRegular, CGFloat alpha = 1);
CGFloat textWidth(NSString* string, CGFloat size, NSFontWeight weight = NSFontWeightRegular);
// Wrapped text from the top of the rectangle, and the height it needs at a width.
void paragraph(NSString* string, NSRect r, CGFloat size, unsigned color);
CGFloat paragraphHeight(NSString* string, CGFloat width, CGFloat size);

void fillRect(NSRect r, unsigned color, CGFloat alpha = 1);
void fillRound(NSRect r, CGFloat radius, unsigned color, CGFloat alpha = 1);
void strokeRound(NSRect r, CGFloat radius, unsigned color, CGFloat width = 1, CGFloat alpha = 1);
void fillCircle(CGFloat x, CGFloat y, CGFloat radius, unsigned color, CGFloat alpha = 1);
void strokeCircle(CGFloat x, CGFloat y, CGFloat radius, unsigned color, CGFloat width = 1, CGFloat alpha = 1);
void line(CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2, unsigned color, CGFloat width = 1, CGFloat alpha = 1);
void polyline(const std::vector<NSPoint>& points, unsigned color, CGFloat width, CGFloat alpha = 1);
// The area between a line and a horizontal baseline.
void area(const std::vector<NSPoint>& points, CGFloat baseline, unsigned color, CGFloat alpha);

enum class ButtonKind { Primary, Secondary, Quiet, Danger };
void drawButton(NSRect r, NSString* title, ButtonKind kind, bool hover, bool enabled = true);
void drawToggle(CGFloat x, CGFloat y, bool on, bool hover);     // 40 x 22
void drawDropdown(NSRect r, NSString* title, bool hover, bool placeholder = false);
void drawChevron(CGFloat x, CGFloat y, unsigned color, CGFloat size = 4.5);
void drawCloseGlyph(NSRect r, bool hover);
void drawLogo(CGFloat x, CGFloat y, CGFloat size, unsigned color);
void drawGear(CGFloat x, CGFloat y, unsigned color);
void drawPower(CGFloat x, CGFloat y, CGFloat radius, unsigned color);
void drawDots(NSRect r, unsigned color);
// Picture of a filter type: its response over the audible range on a dark tile.
void drawShape(NSRect r, int filter, unsigned color, CGFloat alpha = 1);
NSImage* shapeImage(int filter, unsigned color);     // the same picture for a menu item

// Numbers: shortest text with a decimal comma; reading accepts a comma or a point.
NSString* number(double value, int decimals);
bool parseNumber(NSString* string, double& value);
NSString* hzText(double frequency);
NSString* dbText(double gain);
NSString* qualityText(const opus::Band& band);

// The Peace filter types the engine runs, in the order of the .peace files.
constexpr int filterCount = 10;
NSString* filterName(int type);
NSString* filterShortName(int type);
bool filterHasGain(int type);
bool filterHasQuality(int type);
double qualityFor(int type, double current);    // a sensible width when the type changes
void stepQuality(opus::Band& band, double steps);

constexpr double gainLimit = 30;
constexpr double minFrequency = 10, maxFrequency = 20000;
double roundFrequency(double frequency);

// Hex code of a color (#RRGGBB) and back.
NSString* hexText(unsigned color);
bool parseHex(NSString* string, unsigned& color);
}
