#import <AppKit/AppKit.h>
#import <ServiceManagement/ServiceManagement.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include "SystemAudio.h"
#include <algorithm>
#include <cmath>
#include <exception>
#include <numbers>
#include <string>
#include <vector>

// System Sound for macOS. The window is the same drawn simple mode as on Windows
// (PeaceFrontend/Peace/OpusFx.au3): preset and output row, response curve,
// response visualizer and the band editor with the Peace fields of each band
// (frequency, gain, quality and filter type). Profiles live in ~/Documents/System Sound.

namespace {
NSString* const savedPreset = @"LastPeacePreset";
NSString* const savedName = @"LastPresetName";
NSString* const savedRunning = @"EqualizerEnabled";
NSString* const startupInitialized = @"StartupInitialized";
NSString* const profilesSeeded = @"ProfilesSeeded";
NSString* const lastUpdateCheck = @"LastUpdateCheck";
NSString* const releasesApi = @"https://api.github.com/repos/oigorbrazil/system-sound/releases/latest";

NSString* const savedAccent = @"AccentColor";
NSString* const savedDevicePresets = @"DevicePresets";     // output device UID -> profile file name
NSString* const savedAutoUpdates = @"AutomaticUpdates";
NSString* const projectPage = @"https://github.com/oigorbrazil/system-sound";
NSString* const releasesPage = @"https://github.com/oigorbrazil/system-sound/releases";

// Layout of the simple-mode window with the FxSound window measures; the same numbers as the Windows canvas (OpusFx.au3).
// Title bar of 56 pt and a divider, content of 511 pt, bottom margin of 21 pt.
const CGFloat windowWidth = 1040;
const CGFloat windowHeight = 602;
const CGFloat titleHeight = 56, corner = 21;
const unsigned defaultAccent = 0x3FB6FF;    // default accent; the user picks another in the menu
unsigned accentColor = defaultAccent;
const unsigned windowColor = 0x181818, outerColor = 0x131313, panelColor = 0x0F0F0F, boxColor = 0x242424;
const NSRect outerRect = {{20, 73}, {1000, 500}};
const NSRect presetRect = {{40, 89}, {470, 40}};
const NSRect deviceRect = {{530, 89}, {470, 40}};
const NSRect curveRect = {{40, 149}, {960, 120}};
const NSRect bandsRect = {{40, 285}, {960, 270}};
// band columns: a 52 pt scale on the left, a dashed slider of 150 pt (thumb radius 8) for +/- 30 dB,
// then the Peace fields of each band in four rows: frequency, gain, quality (Q) and filter type
const CGFloat scaleWidth = 52, columnMargin = 16, sliderTop = 297, sliderHeight = 150, thumbRadius = 8;
const CGFloat rowTop = 459, rowHeight = 23, boxHeight = 19;
const double gainLimit = 30;
// the Peace filter types this engine runs (the first ten of Peace)
const int filterCount = 10;
NSString* const filterCodes[filterCount] = {@"PK", @"LPQ", @"HPQ", @"BP", @"LS", @"HS", @"NO", @"AP", @"LSC", @"HSC"};
NSString* const filterNames[filterCount] = {
    @"Filtro de pico", @"Filtro passa-baixa", @"Filtro passa-alta", @"Filtro passa-banda",
    @"Filtro de prateleira baixa", @"Filtro de prateleira alta", @"Filtro de entalhe", @"Filtro de passagem total",
    @"Filtro de prateleira baixa (inclinação em dB)", @"Filtro de prateleira alta (inclinação em dB)"
};
// title bar buttons: menu after the name on the left; power, minimize and close on the right
const NSRect menuRect = {{160, 16}, {24, 24}};
const NSRect minimizeRect = {{949, 15}, {26, 26}};
const NSRect closeRect = {{995, 16}, {24, 24}};
const CGFloat powerX = 917, powerY = 28, powerRadius = 10;

NSColor* gray(unsigned hex, CGFloat alpha = 1)
{
    return [NSColor colorWithSRGBRed:((hex >> 16) & 0xff) / 255.0 green:((hex >> 8) & 0xff) / 255.0
        blue:(hex & 0xff) / 255.0 alpha:alpha];
}

// Compares dotted version numbers: 1.8 equals 1.8.0.0 and is older than 1.10.
NSInteger compareVersions(NSString* a, NSString* b)
{
    NSArray<NSString*>* left = [a componentsSeparatedByString:@"."];
    NSArray<NSString*>* right = [b componentsSeparatedByString:@"."];
    const NSUInteger count = std::max(left.count, right.count);
    for (NSUInteger i = 0; i < count; ++i) {
        const NSInteger x = i < left.count ? left[i].integerValue : 0;
        const NSInteger y = i < right.count ? right[i].integerValue : 0;
        if (x != y)
            return x < y ? -1 : 1;
    }
    return 0;
}

NSString* readPresetText(NSData* data)
{
    if (!data || data.length > 1024 * 1024)
        return nil;
    const auto* bytes = static_cast<const unsigned char*>(data.bytes);
    if (data.length >= 2 &&
        ((bytes[0] == 0xff && bytes[1] == 0xfe) || (bytes[0] == 0xfe && bytes[1] == 0xff)))
        return [[NSString alloc] initWithData:data encoding:NSUTF16StringEncoding];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?:
        [[NSString alloc] initWithData:data encoding:NSWindowsCP1252StringEncoding];
}

UTType* peaceFileType()
{
    return [UTType typeWithFilenameExtension:@"peace" conformingToType:UTTypeData] ?: UTTypeData;
}

// Decimal comma, no trailing zeros: 1.50 -> "1,5".
NSString* decimalText(double value, int digits)
{
    NSString* text = [NSString stringWithFormat:@"%.*f", digits, value];
    if (digits > 0) {
        while ([text hasSuffix:@"0"])
            text = [text substringToIndex:text.length - 1];
        if ([text hasSuffix:@"."])
            text = [text substringToIndex:text.length - 1];
    }
    return [text stringByReplacingOccurrencesOfString:@"." withString:@","];
}

NSString* gainText(double gain)
{
    if (std::abs(gain) < 0.05)
        return @"0";
    return [(gain > 0 ? @"+" : @"−") stringByAppendingString:decimalText(std::abs(gain), 1)];
}

// Compact frequency for the field row: 63, 250, 1k, 2,5k, 16k.
NSString* shortFrequency(double frequency)
{
    if (frequency < 1000)
        return decimalText(frequency, frequency < 100 ? 1 : 0);
    return [decimalText(frequency / 1000, frequency < 10000 ? 2 : 1) stringByAppendingString:@"k"];
}

NSString* frequencyText(double frequency)
{
    if (frequency < 1000)
        return [NSString stringWithFormat:@"%.0f Hz", frequency];
    return [decimalText(frequency / 1000, frequency < 10000 ? 2 : 1) stringByAppendingString:@" kHz"];
}

void drawText(NSString* text, NSRect rect, CGFloat size, NSFontWeight weight, unsigned color, NSTextAlignment align)
{
    NSMutableParagraphStyle* style = [NSMutableParagraphStyle new];
    style.alignment = align;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary* attributes = @{
        NSFontAttributeName: [NSFont systemFontOfSize:size weight:weight],
        NSForegroundColorAttributeName: gray(color),
        NSParagraphStyleAttributeName: style
    };
    const CGFloat height = [text sizeWithAttributes:attributes].height;
    [text drawInRect:NSMakeRect(NSMinX(rect), NSMidY(rect) - height / 2, NSWidth(rect), height) withAttributes:attributes];
}

void roundRect(NSRect rect, CGFloat radius, unsigned color)
{
    [gray(color) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius] fill];
}

void dashedLine(NSPoint from, NSPoint to, unsigned color)
{
    NSBezierPath* path = [NSBezierPath bezierPath];
    [path moveToPoint:from];
    [path lineToPoint:to];
    const CGFloat dash[] = {4, 3};
    [path setLineDash:dash count:2 phase:0];
    path.lineWidth = 1;
    [gray(color) setStroke];
    [path stroke];
}

// Translucent gradient between a line and a base, strongest at `top`.
void fillUnder(NSBezierPath* line, CGFloat base, CGFloat top, unsigned color)
{
    if (line.elementCount < 2)
        return;
    NSBezierPath* area = line.copy;
    const NSRect bounds = line.bounds;
    [area lineToPoint:NSMakePoint(NSMaxX(bounds), base)];
    [area lineToPoint:NSMakePoint(NSMinX(bounds), base)];
    [area closePath];
    NSGradient* gradient = [[NSGradient alloc] initWithStartingColor:gray(color, 0.4) endingColor:gray(color, 0)];
    NSGraphicsContext* context = NSGraphicsContext.currentContext;
    [context saveGraphicsState];
    [area addClip];
    [gradient drawFromPoint:NSMakePoint(0, top) toPoint:NSMakePoint(0, base + 1) options:0];
    [context restoreGraphicsState];
}

// Dashed slider track (5 on, 2 off) fading from the accent at the top to near white at the bottom.
void sliderTrack(CGFloat x, CGFloat top, CGFloat bottom, unsigned accent)
{
    NSColor* high = gray(accent, 0.4);
    NSColor* low = gray(0xF3F3F3, 0.4);
    for (CGFloat y = top; y < bottom; y += 7) {
        const CGFloat end = std::min(y + 5, bottom);
        [[high blendedColorWithFraction:(y - top) / std::max<CGFloat>(bottom - top, 1) ofColor:low] setFill];
        NSRectFillUsingOperation(NSMakeRect(x - 0.5, y, 1, end - y), NSCompositingOperationSourceOver);
    }
}

NSString* deviceString(AudioObjectID device, AudioObjectPropertySelector selector)
{
    const AudioObjectPropertyAddress address{selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    CFStringRef value = nullptr;
    UInt32 size = sizeof(value);
    if (AudioObjectGetPropertyData(device, &address, 0, nullptr, &size, &value) != noErr || !value)
        return nil;
    return (__bridge_transfer NSString*)value;
}

// UID of the default output device, or nil.
NSString* defaultOutputUID()
{
    const AudioObjectPropertyAddress address{kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    AudioObjectID device = kAudioObjectUnknown;
    UInt32 size = sizeof(device);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, nullptr, &size, &device) != noErr || device == kAudioObjectUnknown)
        return nil;
    return deviceString(device, kAudioDevicePropertyDeviceUID);
}

// Output devices as {uid, name}, without aggregate devices (the equalizer's own capture device is one).
NSArray<NSDictionary<NSString*, NSString*>*>* outputDevices()
{
    NSMutableArray* result = [NSMutableArray array];
    const AudioObjectPropertyAddress list{kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &list, 0, nullptr, &size) != noErr)
        return result;
    std::vector<AudioObjectID> devices(size / sizeof(AudioObjectID));
    if (devices.empty() || AudioObjectGetPropertyData(kAudioObjectSystemObject, &list, 0, nullptr, &size, devices.data()) != noErr)
        return result;
    for (const AudioObjectID device : devices) {
        const AudioObjectPropertyAddress streams{kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain};
        UInt32 streamSize = 0;
        if (AudioObjectGetPropertyDataSize(device, &streams, 0, nullptr, &streamSize) != noErr || streamSize == 0)
            continue;
        const AudioObjectPropertyAddress transport{kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
        UInt32 kind = 0, kindSize = sizeof(kind);
        if (AudioObjectGetPropertyData(device, &transport, 0, nullptr, &kindSize, &kind) == noErr && kind == kAudioDeviceTransportTypeAggregate)
            continue;
        NSString* uid = deviceString(device, kAudioDevicePropertyDeviceUID);
        NSString* name = deviceString(device, kAudioObjectPropertyName);
        if (uid.length)
            [result addObject:@{@"uid": uid, @"name": name.length ? name : uid}];
    }
    return result;
}
}

// Window background; flipped so the layout reads top to bottom like the Windows version.
@interface SSContent : NSView
@end

@implementation SSContent
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect
{
    [gray(windowColor) setFill];
    NSRectFill(dirtyRect);
}
@end

// Flat pop-up for the preset picker: rounded box, title centred vertically, small chevron.
@interface SSPopupCell : NSPopUpButtonCell
@end

@implementation SSPopupCell
- (void)drawBezelWithFrame:(NSRect)frame inView:(NSView*)view
{
    [gray(boxColor) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:frame xRadius:6 yRadius:6] fill];
    const CGFloat x = NSMaxX(frame) - 18;
    const CGFloat y = NSMidY(frame);
    const CGFloat down = view.isFlipped ? 2.5 : -2.5;   // the chevron points down in either coordinate system
    NSBezierPath* chevron = [NSBezierPath bezierPath];
    [chevron moveToPoint:NSMakePoint(x - 5, y - down)];
    [chevron lineToPoint:NSMakePoint(x, y + down)];
    [chevron lineToPoint:NSMakePoint(x + 5, y - down)];
    chevron.lineWidth = 1.5;
    [gray(0xCFCFCF) setStroke];
    [chevron stroke];
}

- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView*)view
{
    (void)view;
    drawText(self.titleOfSelectedItem ?: @"", NSMakeRect(NSMinX(frame) + 14, NSMinY(frame), NSWidth(frame) - 44, NSHeight(frame)),
        13, NSFontWeightRegular, 0xE4E4E4, NSTextAlignmentLeft);
}
@end

@class SSFxView;
@protocol SSFxDelegate
- (void)fxChanged:(BOOL)finished;    // a value was edited; finished at mouse up
- (void)fxPower;
- (void)fxMenu:(NSPoint)point;
@end

// The whole simple-mode window, drawn like the Windows canvas (OpusFx.au3):
// header, device box, response curve, band editor.
@interface SSFxView : NSView <NSTextFieldDelegate>
@property(nonatomic, weak) id<SSFxDelegate> delegate;
@property(nonatomic) opus::Preset* preset;
@property(nonatomic) BOOL running;
@property(nonatomic, copy) NSString* status;
@property(nonatomic) BOOL statusError;
@property(nonatomic, copy) NSString* output;
@end

@implementation SSFxView {
    int _drag;            // 0 none, 1 gain, 2 frequency
    std::size_t _index;
    CGFloat _startY;
    double _startValue;
    NSTextField* _editor;  // value typed in a field row
    int _editRow;          // 0 frequency, 1 gain, 2 quality
    std::size_t _editBand;
    BOOL _editCancel;
}

- (BOOL)isFlipped { return YES; }

- (BOOL)mouseDownCanMoveWindow { return NO; }     // only the drawn title bar moves the window
- (BOOL)acceptsFirstResponder { return YES; }      // taking the focus back ends a field being typed
- (BOOL)acceptsFirstMouse:(NSEvent*)event { (void)event; return YES; }

#pragma mark Values

- (std::size_t)count { return _preset ? _preset->bands.size() : 0; }

- (CGFloat)column { return (NSWidth(bandsRect) - scaleWidth - columnMargin) / std::max<std::size_t>(self.count, 1); }

- (CGFloat)bandX:(std::size_t)band { return NSMinX(bandsRect) + scaleWidth + self.column * (band + 0.5); }

- (CGFloat)zero { return sliderTop + sliderHeight / 2; }

- (CGFloat)span { return sliderHeight / 2 - thumbRadius; }

// Value box of a field row.
- (NSRect)box:(int)row band:(std::size_t)band
{
    const CGFloat width = std::min<CGFloat>(self.column - 4, 64);
    return NSMakeRect([self bandX:band] - width / 2, rowTop + row * rowHeight, width, boxHeight);
}

// The filter type uses the gain (peak and shelves) or the quality (all but the plain shelves), as in Peace.
- (BOOL)hasGain:(std::size_t)band
{
    const int filter = _preset->bands[band].filter;
    return filter == 0 || filter == 4 || filter == 5 || filter == 8 || filter == 9;
}

- (BOOL)hasQuality:(std::size_t)band
{
    const int filter = _preset->bands[band].filter;
    return filter != 4 && filter != 5;
}

- (BOOL)live:(std::size_t)band { return _preset->bands[band].enabled && [self hasGain:band]; }

// Visible range of the visualizer (the band sliders always show +/- 30 dB).
- (double)range
{
    double peak = 0;
    for (const auto& band : _preset->bands)
        peak = std::max(peak, std::abs(band.gain));
    return peak <= 12 ? 12 : (peak <= 24 ? 24 : 30);
}

- (BOOL)setGain:(std::size_t)band value:(double)value
{
    value = std::clamp(std::round(value * 10) / 10, -30.0, 30.0);
    if (_preset->bands[band].gain == value)
        return NO;
    _preset->bands[band].gain = value;
    return YES;
}

- (BOOL)setFrequency:(std::size_t)band value:(double)value exact:(BOOL)exact   // exact keeps a typed value (two decimals)
{
    value = std::clamp(value, 10.0, 20000.0);
    if (exact)
        value = std::round(value * 100) / 100;
    else
        value = value < 100 ? std::round(value) : (value < 1000 ? 5 * std::round(value / 5) : 10 * std::round(value / 10));
    if (_preset->bands[band].frequency == value)
        return NO;
    _preset->bands[band].frequency = value;
    return YES;
}

#pragma mark Mouse

- (BOOL)hit:(NSPoint)point     // a gain slider under the point
{
    if (point.y < sliderTop - 4 || point.y > sliderTop + sliderHeight + 2)
        return NO;
    for (std::size_t band = 0; band < self.count; ++band) {
        if (std::abs(point.x - [self bandX:band]) > self.column / 2)
            continue;
        if (![self hasGain:band])
            return NO;
        _drag = 1;
        _index = band;
        _startY = point.y;
        _startValue = _preset->bands[band].gain;
        return YES;
    }
    return NO;
}

- (BOOL)field:(NSPoint)point row:(int*)row band:(std::size_t*)band    // a value box of the field rows under the point
{
    if (point.y < rowTop || point.y >= rowTop + 4 * rowHeight)
        return NO;
    const int line = static_cast<int>((point.y - rowTop) / rowHeight);
    for (std::size_t index = 0; index < self.count; ++index) {
        if (std::abs(point.x - [self bandX:index]) > self.column / 2)
            continue;
        if ((line == 1 && ![self hasGain:index]) || (line == 2 && ![self hasQuality:index]))
            return NO;
        *row = line;
        *band = index;
        return YES;
    }
    return NO;
}

- (BOOL)dragTo:(NSPoint)point
{
    if (_drag != 1)
        return NO;
    const CGFloat zero = self.zero, span = self.span;
    return [self setGain:_index value:(zero - std::clamp(point.y, zero - span, zero + span)) * gainLimit / span];
}

#pragma mark Fields

- (void)beginEdit:(int)row band:(std::size_t)band
{
    [self finishEdit:NO];
    const opus::Band& value = _preset->bands[band];
    const NSRect box = [self box:row band:band];
    const CGFloat width = std::max<CGFloat>(NSWidth(box), 56);
    _editRow = row;
    _editBand = band;
    _editCancel = NO;
    _editor = [[NSTextField alloc] initWithFrame:NSMakeRect([self bandX:band] - width / 2, NSMinY(box) - 1, width, NSHeight(box) + 2)];
    _editor.stringValue = decimalText(row == 0 ? value.frequency : (row == 1 ? value.gain : value.quality), row == 2 ? 3 : 2);
    _editor.alignment = NSTextAlignmentCenter;
    _editor.font = [NSFont systemFontOfSize:11];
    _editor.bezeled = NO;
    _editor.drawsBackground = YES;
    _editor.backgroundColor = gray(0x2C2C2C);
    _editor.textColor = NSColor.whiteColor;
    _editor.focusRingType = NSFocusRingTypeNone;
    _editor.delegate = self;
    [self addSubview:_editor];
    [self.window makeFirstResponder:_editor];
}

- (BOOL)control:(NSControl*)control textView:(NSTextView*)textView doCommandBySelector:(SEL)command
{
    (void)control;
    (void)textView;
    if (command == @selector(cancelOperation:)) {       // Esc cancels
        _editCancel = YES;
        [self.window makeFirstResponder:self];
        return YES;
    }
    if (command == @selector(insertNewline:)) {         // Enter keeps the value
        [self.window makeFirstResponder:self];
        return YES;
    }
    return NO;
}

- (void)controlTextDidEndEditing:(NSNotification*)notification
{
    (void)notification;
    [self finishEdit:!_editCancel];
}

- (void)finishEdit:(BOOL)keep
{
    if (!_editor)
        return;
    NSTextField* editor = _editor;
    _editor = nil;
    NSString* text = [[editor.stringValue stringByReplacingOccurrencesOfString:@"," withString:@"."]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    [editor removeFromSuperview];
    self.needsDisplay = YES;
    if (!keep || !_preset || _editBand >= self.count)
        return;
    NSScanner* scanner = [NSScanner scannerWithString:text];
    double number = 0;
    if (![scanner scanDouble:&number] || !scanner.isAtEnd || !std::isfinite(number))
        return;
    BOOL changed = NO;
    switch (_editRow) {
    case 0:
        changed = number > 0 && [self setFrequency:_editBand value:number exact:YES];
        break;
    case 1:
        changed = [self setGain:_editBand value:number];
        break;
    default:
        if (number > 0) {
            const double quality = std::clamp(std::round(number * 1000) / 1000, 0.01, 1000.0);
            changed = quality != _preset->bands[_editBand].quality;
            _preset->bands[_editBand].quality = quality;
        }
        break;
    }
    if (changed)
        [_delegate fxChanged:YES];
}

- (void)chooseFilter:(std::size_t)band     // menu of the filter types under the filter box
{
    const opus::Band& value = _preset->bands[band];
    NSMenu* menu = [NSMenu new];
    for (int type = 0; type < filterCount; ++type) {
        NSMenuItem* item = [menu addItemWithTitle:[NSString stringWithFormat:@"%@   %@", filterCodes[type], filterNames[type]]
            action:@selector(filterPicked:) keyEquivalent:@""];
        item.target = self;
        item.tag = type;
        item.state = value.enabled && value.filter == type ? NSControlStateValueOn : NSControlStateValueOff;
    }
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem* off = [menu addItemWithTitle:@"Desativado" action:@selector(filterPicked:) keyEquivalent:@""];
    off.target = self;
    off.tag = -1;
    off.state = value.enabled ? NSControlStateValueOff : NSControlStateValueOn;
    _editBand = band;
    const NSRect box = [self box:3 band:band];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(box), NSMaxY(box) + 2) inView:self];
}

- (void)filterPicked:(NSMenuItem*)item
{
    if (!_preset || _editBand >= self.count)
        return;
    opus::Band& band = _preset->bands[_editBand];
    if (item.tag < 0) {
        band.enabled = false;
    } else {
        band.enabled = true;
        band.filter = static_cast<int>(item.tag);
    }
    [_delegate fxChanged:YES];
    self.needsDisplay = YES;
}

#pragma mark Mouse

- (void)mouseDown:(NSEvent*)event
{
    if (!_preset)
        return;
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (std::hypot(point.x - powerX, point.y - powerY) <= powerRadius + 6) {
        [_delegate fxPower];
        return;
    }
    if (NSPointInRect(point, menuRect)) {
        [_delegate fxMenu:NSMakePoint(NSMinX(menuRect), NSMaxY(menuRect) + 4)];
        return;
    }
    if (NSPointInRect(point, minimizeRect)) {
        [self.window performMiniaturize:nil];
        return;
    }
    if (NSPointInRect(point, closeRect)) {
        [self.window performClose:nil];
        return;
    }
    if (point.y < titleHeight) {                    // the title bar moves the window
        [self.window performWindowDragWithEvent:event];
        return;
    }
    if (_editor)                                    // a click elsewhere keeps the value being typed
        [self.window makeFirstResponder:self];
    _drag = 0;
    int row = 0;
    std::size_t band = 0;
    if ([self field:point row:&row band:&band]) {
        if (row == 3)
            [self chooseFilter:band];
        else
            [self beginEdit:row band:band];
        return;
    }
    if (![self hit:point])
        return;
    if ([self dragTo:point])
        [_delegate fxChanged:NO];
    self.needsDisplay = YES;
}

- (void)mouseDragged:(NSEvent*)event
{
    if (_drag && [self dragTo:[self convertPoint:event.locationInWindow fromView:nil]]) {
        [_delegate fxChanged:NO];
        self.needsDisplay = YES;
    }
}

- (void)mouseUp:(NSEvent*)event
{
    (void)event;
    if (!_drag)
        return;
    _drag = 0;
    [_delegate fxChanged:YES];
    self.needsDisplay = YES;
}

- (void)rightMouseDown:(NSEvent*)event          // resets the band gain under the mouse
{
    if (!_preset || ![self hit:[self convertPoint:event.locationInWindow fromView:nil]])
        return;
    const BOOL changed = _drag == 1 ? [self setGain:_index value:0] : NO;
    _drag = 0;
    if (changed) {
        [_delegate fxChanged:YES];
        self.needsDisplay = YES;
    }
}

- (void)scrollWheel:(NSEvent*)event
{
    if (!_preset || event.scrollingDeltaY == 0 || ![self hit:[self convertPoint:event.locationInWindow fromView:nil]])
        return;
    const double direction = event.scrollingDeltaY > 0 ? 1 : -1;
    BOOL changed = NO;
    if (_drag == 1)
        changed = [self setGain:_index value:_preset->bands[_index].gain + 0.5 * direction];
    _drag = 0;
    if (changed) {
        [_delegate fxChanged:YES];
        self.needsDisplay = YES;
    }
}

#pragma mark Drawing

- (void)drawRect:(NSRect)dirtyRect
{
    [gray(windowColor) setFill];
    NSRectFill(dirtyRect);
    if (!_preset)
        return;
    const unsigned accent = _running ? accentColor : 0x9A9A9A;

    // title bar: name and menu on the left; power, minimize and close on the right; a divider below
    drawText(@"System Sound", NSMakeRect(corner, 0, 140, titleHeight), 15, NSFontWeightSemibold, 0xFFFFFF, NSTextAlignmentLeft);
    [gray(0xD0D0D0) setStroke];
    for (int line = 0; line < 3; ++line) {
        NSBezierPath* path = [NSBezierPath bezierPath];
        [path moveToPoint:NSMakePoint(NSMinX(menuRect) + 3, NSMinY(menuRect) + 6 + 6 * line)];
        [path lineToPoint:NSMakePoint(NSMinX(menuRect) + 21, NSMinY(menuRect) + 6 + 6 * line)];
        path.lineWidth = 2;
        path.lineCapStyle = NSLineCapStyleRound;
        [path stroke];
    }
    NSBezierPath* minimize = [NSBezierPath bezierPath];
    [minimize moveToPoint:NSMakePoint(NSMinX(minimizeRect) + 6, NSMidY(minimizeRect))];
    [minimize lineToPoint:NSMakePoint(NSMaxX(minimizeRect) - 6, NSMidY(minimizeRect))];
    minimize.lineWidth = 2;
    minimize.lineCapStyle = NSLineCapStyleRound;
    [minimize stroke];
    NSBezierPath* close = [NSBezierPath bezierPath];
    [close moveToPoint:NSMakePoint(NSMinX(closeRect) + 6, NSMinY(closeRect) + 6)];
    [close lineToPoint:NSMakePoint(NSMaxX(closeRect) - 6, NSMaxY(closeRect) - 6)];
    [close moveToPoint:NSMakePoint(NSMaxX(closeRect) - 6, NSMinY(closeRect) + 6)];
    [close lineToPoint:NSMakePoint(NSMinX(closeRect) + 6, NSMaxY(closeRect) - 6)];
    close.lineWidth = 2;
    close.lineCapStyle = NSLineCapStyleRound;
    [gray(accentColor) setStroke];
    [close stroke];
    NSBezierPath* power = [NSBezierPath bezierPath];
    [power appendBezierPathWithArcWithCenter:NSMakePoint(powerX, powerY + 1) radius:powerRadius startAngle:-60 endAngle:240 clockwise:NO];
    [power moveToPoint:NSMakePoint(powerX, powerY - powerRadius - 1)];
    [power lineToPoint:NSMakePoint(powerX, powerY - 2)];
    power.lineWidth = 2.2;
    power.lineCapStyle = NSLineCapStyleRound;
    [gray(_running ? accentColor : 0xD0D0D0) setStroke];
    [power stroke];
    if (_status.length)
        drawText(_status, NSMakeRect(420, 0, 470, titleHeight), 12, NSFontWeightRegular, _statusError ? 0xFF6B6B : 0x8A8A8A, NSTextAlignmentRight);
    [gray(panelColor) setFill];
    NSRectFill(NSMakeRect(0, titleHeight, windowWidth, 1));

    roundRect(outerRect, 8, outerColor);
    roundRect(deviceRect, 6, boxColor);
    drawText(_output.length ? _output : @"Saída padrão do sistema", NSInsetRect(deviceRect, 14, 0), 13, NSFontWeightRegular, 0xE4E4E4, NSTextAlignmentLeft);

    // visualizer: 4 pt bars of the response, up for a boost and down for a cut; a dashed line when flat
    roundRect(curveRect, 8, panelColor);
    const double range = self.range;
    const CGFloat curveMid = NSMidY(curveRect), curveHalf = NSHeight(curveRect) / 2 - 12;
    const int bars = 96;
    const auto gains = opus::responseCurve(*_preset, 48000, bars);
    NSColor* strong = gray(accent);
    NSColor* light = [strong blendedColorWithFraction:0.45 ofColor:NSColor.whiteColor];
    NSGradient* up = [[NSGradient alloc] initWithStartingColor:strong endingColor:light];
    NSGradient* down = [[NSGradient alloc] initWithStartingColor:light endingColor:strong];
    const CGFloat barStep = (NSWidth(curveRect) - 40) / (bars - 1);
    for (int bar = 0; bar < bars; ++bar) {
        const CGFloat x = NSMinX(curveRect) + 20 + bar * barStep - 2;
        const CGFloat height = std::max<CGFloat>(1.5, std::clamp(std::abs(gains[bar]) / range, 0.0, 1.0) * curveHalf);
        const NSRect rect = gains[bar] >= 0 ? NSMakeRect(x, curveMid - height, 4, height) : NSMakeRect(x, curveMid, 4, height);
        [NSGraphicsContext.currentContext saveGraphicsState];
        NSRectClip(rect);
        if (gains[bar] >= 0)
            [up drawFromPoint:NSMakePoint(0, curveMid - curveHalf) toPoint:NSMakePoint(0, curveMid + 1) options:0];
        else
            [down drawFromPoint:NSMakePoint(0, curveMid - 1) toPoint:NSMakePoint(0, curveMid + curveHalf) options:0];
        [NSGraphicsContext.currentContext restoreGraphicsState];
    }

    // band editor: a gain scale, dashed slider tracks, a thin line through the thumbs with a fading fill, then the band fields
    roundRect(bandsRect, 8, panelColor);
    const std::size_t count = self.count;
    const CGFloat trackTop = sliderTop, trackBottom = sliderTop + sliderHeight, zero = self.zero, span = self.span;
    const NSRect scale = NSMakeRect(NSMinX(bandsRect) + 4, 0, scaleWidth - 12, 14);
    for (int step = -2; step <= 2; ++step)
        drawText(gainText(step * gainLimit / 2), NSOffsetRect(scale, 0, zero - step / 2.0 * span - 7), 10.5, NSFontWeightRegular,
            step ? 0x6A6A6A : 0x9A9A9A, NSTextAlignmentRight);
    [gray(0xFFFFFF, 0.08) setFill];
    NSRectFillUsingOperation(NSMakeRect(NSMinX(bandsRect) + scaleWidth - 4, zero, NSWidth(bandsRect) - scaleWidth - columnMargin + 4, 1),
        NSCompositingOperationSourceOver);
    NSBezierPath* nodes = [NSBezierPath bezierPath];
    for (std::size_t band = 0; band < count; ++band) {
        const CGFloat x = [self bandX:band];
        sliderTrack(x, trackTop, trackBottom, accent);
        const double gain = [self live:band] ? _preset->bands[band].gain : 0;
        const NSPoint node = NSMakePoint(x, zero - std::clamp(gain / gainLimit, -1.0, 1.0) * span);
        band ? [nodes lineToPoint:node] : [nodes moveToPoint:node];
    }
    if (count) {
        fillUnder(nodes, trackBottom - thumbRadius, trackTop, accent);
        if (count > 1) {
            [gray(accent) setStroke];
            nodes.lineWidth = 1;
            [nodes stroke];
        }
    }
    for (std::size_t band = 0; band < count; ++band) {
        const CGFloat x = [self bandX:band];
        const BOOL live = [self live:band];
        const CGFloat y = zero - std::clamp((live ? _preset->bands[band].gain : 0) / gainLimit, -1.0, 1.0) * span;
        if (_drag && _index == band) {
            [gray(accent, 0.1) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x - 16, trackTop - 8, 32, trackBottom - trackTop + 16) xRadius:16 yRadius:16] fill];
        }
        if (live) {
            [gray(accent, 0.18) setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - thumbRadius - 4, y - thumbRadius - 2, 2 * thumbRadius + 8, 2 * thumbRadius + 8)] fill];
        }
        [gray(live ? accent : 0x5A5A5A) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - thumbRadius, y - thumbRadius, 2 * thumbRadius, 2 * thumbRadius)] fill];
    }

    // band fields, as in Peace: frequency (Hz), gain (dB), quality (Q) and filter type; a click types or picks the value
    NSString* const rows[4] = {@"Hz", @"dB", @"Q", @"Filtro"};
    for (int row = 0; row < 4; ++row)
        drawText(rows[row], NSMakeRect(NSMinX(bandsRect) + 4, rowTop + row * rowHeight, scaleWidth - 12, boxHeight), 10.5,
            NSFontWeightRegular, 0x8A8A8A, NSTextAlignmentRight);
    for (std::size_t band = 0; band < count; ++band) {
        const opus::Band& value = _preset->bands[band];
        const BOOL gain = [self hasGain:band], quality = [self hasQuality:band];
        NSString* const texts[4] = {
            shortFrequency(value.frequency),
            gain ? gainText(value.gain) : @"—",
            quality ? decimalText(value.quality, 2) : @"—",
            value.enabled && value.filter >= 0 && value.filter < filterCount ? filterCodes[value.filter] : @"OFF"
        };
        for (int row = 0; row < 4; ++row) {
            const BOOL editable = row == 0 || row == 3 || (row == 1 && gain) || (row == 2 && quality);
            const NSRect box = [self box:row band:band];
            roundRect(box, 4, editable ? (row == 3 ? 0x1D2630 : 0x1E1E1E) : 0x141414);
            NSColor* filterColor = [gray(accent) blendedColorWithFraction:0.35 ofColor:NSColor.whiteColor];
            CGFloat red = 0, green = 0, blue = 0, alpha = 0;
            [[filterColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace] getRed:&red green:&green blue:&blue alpha:&alpha];
            const unsigned light = static_cast<unsigned>(red * 255) << 16 | static_cast<unsigned>(green * 255) << 8 | static_cast<unsigned>(blue * 255);
            const unsigned color = !value.enabled || !editable ? 0x5E5E5E : (row == 3 ? light : 0xD6D6D6);
            drawText(texts[row], NSInsetRect(box, -6, 0), 10.5, NSFontWeightRegular, color, NSTextAlignmentCenter);
        }
    }
}
@end

// Flat rounded button of the settings window; filled with the accent for the main action.
@interface SSButtonCell : NSButtonCell
@property(nonatomic) BOOL filled;
@end

@implementation SSButtonCell
- (void)drawBezelWithFrame:(NSRect)frame inView:(NSView*)view
{
    (void)view;
    roundRect(NSInsetRect(frame, 0.5, 0.5), 6, _filled ? accentColor : 0x2A2A2A);
    if (self.isHighlighted) {
        [gray(0xFFFFFF, 0.08) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(frame, 0.5, 0.5) xRadius:6 yRadius:6] fill];
    }
}

- (NSRect)drawTitle:(NSAttributedString*)title withFrame:(NSRect)frame inView:(NSView*)view
{
    (void)title;
    (void)view;
    drawText(self.title, frame, 12.5, NSFontWeightRegular, _filled ? 0x101010 : 0xE4E4E4, NSTextAlignmentCenter);
    return frame;
}
@end

// Settings window drawn like the main one: title bar with close, a tab list on the left
// (Áudio, Geral, Ajuda) and the page on the right; the page controls are real AppKit controls.
const CGFloat settingsWidth = 680, settingsHeight = 540, settingsPageX = 196;

@interface SSSettingsView : NSView
@property(nonatomic) NSInteger tab;
@property(nonatomic, copy) void (^tabChanged)(NSInteger tab);
@property(nonatomic, copy) NSArray<NSValue*>* boxes;      // section backgrounds of the page
@end

@implementation SSSettingsView
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { (void)event; return YES; }

- (NSRect)tabRect:(NSInteger)tab { return NSMakeRect(12, 68 + tab * 46, settingsPageX - 30, 38); }

- (void)mouseDown:(NSEvent*)event
{
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(point, NSMakeRect(settingsWidth - 46, 16, 24, 24))) {
        [self.window close];
        return;
    }
    if (point.y < titleHeight) {
        [self.window performWindowDragWithEvent:event];
        return;
    }
    for (NSInteger tab = 0; tab < 3; ++tab)
        if (NSPointInRect(point, [self tabRect:tab]) && tab != _tab && _tabChanged)
            _tabChanged(tab);
}

- (void)drawRect:(NSRect)dirtyRect
{
    [gray(windowColor) setFill];
    NSRectFill(dirtyRect);
    drawText(@"Configurações", NSMakeRect(corner, 0, 300, titleHeight), 15, NSFontWeightSemibold, 0xFFFFFF, NSTextAlignmentLeft);
    NSBezierPath* close = [NSBezierPath bezierPath];
    const NSRect closeBox = NSMakeRect(settingsWidth - 46, 16, 24, 24);
    [close moveToPoint:NSMakePoint(NSMinX(closeBox) + 6, NSMinY(closeBox) + 6)];
    [close lineToPoint:NSMakePoint(NSMaxX(closeBox) - 6, NSMaxY(closeBox) - 6)];
    [close moveToPoint:NSMakePoint(NSMaxX(closeBox) - 6, NSMinY(closeBox) + 6)];
    [close lineToPoint:NSMakePoint(NSMinX(closeBox) + 6, NSMaxY(closeBox) - 6)];
    close.lineWidth = 2;
    close.lineCapStyle = NSLineCapStyleRound;
    [gray(accentColor) setStroke];
    [close stroke];
    [gray(panelColor) setFill];
    NSRectFill(NSMakeRect(0, titleHeight, settingsWidth, 1));
    NSRectFill(NSMakeRect(settingsPageX - 10, titleHeight, 1, settingsHeight - titleHeight));

    NSString* const names[3] = {@"Áudio", @"Geral", @"Ajuda"};
    NSString* const symbols[3] = {@"speaker.wave.2", @"gearshape", @"questionmark.circle"};
    for (NSInteger tab = 0; tab < 3; ++tab) {
        const NSRect rect = [self tabRect:tab];
        const BOOL selected = tab == _tab;
        if (selected)
            roundRect(rect, 8, 0x232323);
        const NSRect icon = NSMakeRect(NSMinX(rect) + 6, NSMinY(rect) + 5, 28, 28);
        roundRect(icon, 6, selected ? 0x2C2C2C : 0x1F1F1F);
        NSImageSymbolConfiguration* configuration = [[NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightRegular]
            configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithHierarchicalColor:gray(selected ? 0xFFFFFF : 0x9A9A9A)]];
        NSImage* image = [[NSImage imageWithSystemSymbolName:symbols[tab] accessibilityDescription:names[tab]] imageWithSymbolConfiguration:configuration];
        if (image) {
            const NSSize size = image.size;
            [image drawInRect:NSMakeRect(NSMidX(icon) - size.width / 2, NSMidY(icon) - size.height / 2, size.width, size.height)
                     fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
        }
        drawText(names[tab], NSMakeRect(NSMaxX(icon) + 12, NSMinY(rect), 100, NSHeight(rect)), 12.5, NSFontWeightRegular,
            selected ? 0xFFFFFF : 0x9A9A9A, NSTextAlignmentLeft);
    }
    drawText(names[std::clamp<NSInteger>(_tab, 0, 2)], NSMakeRect(settingsPageX + 10, 68, 300, 30), 15, NSFontWeightSemibold, 0xFFFFFF, NSTextAlignmentLeft);
    for (NSValue* box in _boxes)
        roundRect(box.rectValue, 8, outerColor);
}
@end

@interface OpusController : NSObject <NSApplicationDelegate, NSWindowDelegate, SSFxDelegate>
- (void)poll:(NSTimer*)timer;
@end

@implementation OpusController {
    NSWindow* _window;
    SSContent* _content;
    SSFxView* _view;
    NSPopUpButton* _presets;
    NSString* _presetName;
    NSTimer* _timer;
    opus::Preset _preset;
    opus::SystemAudio _audio;
    NSWindow* _settings;
    SSSettingsView* _settingsView;
    NSString* _outputUID;      // default output followed for the per-device profiles
}

#pragma mark - Profiles

- (NSURL*)profilesFolder
{
    NSURL* documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    return [documents URLByAppendingPathComponent:@"System Sound" isDirectory:YES];
}

- (void)prepareProfiles
{
    NSFileManager* files = NSFileManager.defaultManager;
    NSURL* folder = self.profilesFolder;
    [files createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nullptr];
    auto* preferences = NSUserDefaults.standardUserDefaults;
    if ([preferences boolForKey:profilesSeeded])
        return;
    NSURL* bundle = NSBundle.mainBundle.resourceURL;
    NSArray<NSURL*>* bundled = [files contentsOfDirectoryAtURL:bundle includingPropertiesForKeys:nil options:0 error:nullptr];
    for (NSURL* url in bundled) {
        if (![url.pathExtension.lowercaseString isEqualToString:@"peace"])
            continue;
        NSURL* target = [folder URLByAppendingPathComponent:url.lastPathComponent];
        if (![target checkResourceIsReachableAndReturnError:nullptr])
            [files copyItemAtURL:url toURL:target error:nullptr];
    }
    [preferences setBool:YES forKey:profilesSeeded];
}

- (NSArray<NSURL*>*)profiles
{
    NSArray<NSURL*>* items = [NSFileManager.defaultManager contentsOfDirectoryAtURL:self.profilesFolder
        includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nullptr];
    NSMutableArray<NSURL*>* result = [NSMutableArray array];
    for (NSURL* url in items)
        if ([url.pathExtension.lowercaseString isEqualToString:@"peace"])
            [result addObject:url];
    [result sortUsingComparator:^NSComparisonResult(NSURL* a, NSURL* b) {
        return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
    }];
    return result;
}

#pragma mark - Start with the Mac

- (void)prepareStartup
{
    auto* preferences = NSUserDefaults.standardUserDefaults;
    if (![preferences boolForKey:startupInitialized]) {
        [SMAppService.mainAppService registerAndReturnError:nullptr];
        [preferences setBool:YES forKey:startupInitialized];
    }
}

- (BOOL)startsWithMac
{
    const SMAppServiceStatus status = SMAppService.mainAppService.status;
    return status == SMAppServiceStatusEnabled || status == SMAppServiceStatusRequiresApproval;
}

- (void)toggleStartup:(id)sender
{
    (void)sender;
    NSError* error = nil;
    const BOOL ok = !self.startsWithMac
        ? [SMAppService.mainAppService registerAndReturnError:&error]
        : [SMAppService.mainAppService unregisterAndReturnError:&error];
    if (!ok && error)
        [self showStatus:[NSString stringWithFormat:@"Início automático: %@", error.localizedDescription] error:YES];
    if (SMAppService.mainAppService.status == SMAppServiceStatusRequiresApproval) {
        [self showStatus:@"Autorize o System Sound em Ajustes do Sistema > Geral > Itens de Início." error:NO];
        [SMAppService openSystemSettingsLoginItems];
    }
}

#pragma mark - Updates

// Asks GitHub Releases for the newest version. At launch this runs at most once
// a day and stays quiet unless an update exists; from the menu it always answers.
- (void)checkForUpdates:(id)sender
{
    const BOOL manual = sender != nil;
    auto* preferences = NSUserDefaults.standardUserDefaults;
    if (!manual) {
        NSDate* last = [preferences objectForKey:lastUpdateCheck];
        if ([last isKindOfClass:NSDate.class] && -last.timeIntervalSinceNow < 24 * 60 * 60)
            return;
    }
    [preferences setObject:NSDate.date forKey:lastUpdateCheck];
    NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:releasesApi]];
    [request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"SystemSound" forHTTPHeaderField:@"User-Agent"];
    NSURLSessionDataTask* task = [NSURLSession.sharedSession dataTaskWithRequest:request
        completionHandler:^(NSData* data, NSURLResponse* response, NSError* error) {
            NSDictionary* release = nil;
            if (!error && data && [response isKindOfClass:NSHTTPURLResponse.class]
                && ((NSHTTPURLResponse*)response).statusCode == 200) {
                id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if ([json isKindOfClass:NSDictionary.class])
                    release = json;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [self handleRelease:release manual:manual];
            });
        }];
    [task resume];
}

- (void)handleRelease:(NSDictionary*)release manual:(BOOL)manual
{
    NSString* current = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"0";
    id tag = release[@"tag_name"];
    if (![tag isKindOfClass:NSString.class] || ![tag length]) {
        if (manual)
            [self showUpdateMessage:@"Não foi possível verificar atualizações."
                               info:@"Confira a conexão com a internet e tente de novo."];
        return;
    }
    NSString* latest = [tag hasPrefix:@"v"] ? [tag substringFromIndex:1] : tag;
    if (compareVersions(latest, current) <= 0) {
        if (manual)
            [self showUpdateMessage:@"O System Sound está atualizado."
                               info:[NSString stringWithFormat:@"Você já tem a versão mais recente (%@).", current]];
        return;
    }

    NSString* download = [release[@"html_url"] isKindOfClass:NSString.class] ? release[@"html_url"] : nil;
    id assets = release[@"assets"];
    if ([assets isKindOfClass:NSArray.class]) {
        for (id asset in assets) {
            if (![asset isKindOfClass:NSDictionary.class])
                continue;
            id name = asset[@"name"];
            id url = asset[@"browser_download_url"];
            if ([name isKindOfClass:NSString.class] && [url isKindOfClass:NSString.class]
                && [[name pathExtension].lowercaseString isEqualToString:@"dmg"]) {
                download = url;
                break;
            }
        }
    }

    id body = release[@"body"];
    NSString* notes = [body isKindOfClass:NSString.class] ? body : @"";
    NSAlert* alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"System Sound %@ disponível", latest];
    alert.informativeText = [NSString stringWithFormat:@"Você tem a versão %@.%@%@", current,
        notes.length ? @"\n\n" : @"", notes];
    [alert addButtonWithTitle:@"Baixar"];
    [alert addButtonWithTitle:@"Depois"];
    if ([alert runModal] == NSAlertFirstButtonReturn && download.length) {
        NSURL* url = [NSURL URLWithString:download];
        if (url)
            [NSWorkspace.sharedWorkspace openURL:url];
    }
}

- (void)showUpdateMessage:(NSString*)message info:(NSString*)info
{
    NSAlert* alert = [NSAlert new];
    alert.messageText = message;
    alert.informativeText = info;
    [alert runModal];
}

#pragma mark - Life cycle

- (void)applicationDidFinishLaunching:(NSNotification*)notification
{
    (void)notification;
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [self prepareProfiles];
    [self prepareStartup];
    _preset = opus::flatPreset();
    _presetName = @"Equalização plana";
    auto* preferences = NSUserDefaults.standardUserDefaults;
    NSString* last = [preferences stringForKey:savedPreset];
    if (last.length) {
        try {
            _preset = opus::readPeacePreset(last.UTF8String);
            _presetName = [preferences stringForKey:savedName] ?: _presetName;
        } catch (const std::exception&) {
            // A damaged local preference should leave a usable flat preset.
        }
    }
    [self buildMenus];
    [self buildWindow];
    [self refreshPresets];
    [self updateAudioStatus];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(poll:) userInfo:nil repeats:YES];
    [_window makeKeyAndOrderFront:nil];
    [NSApp activate];
    _outputUID = defaultOutputUID();
    if ([preferences boolForKey:savedRunning])
        [self startAudio];
    if (self.automaticUpdates)
        [self checkForUpdates:nil];
}

- (void)buildMenus
{
    NSMenu* menu = [NSMenu new];
    NSMenuItem* app = [[NSMenuItem alloc] initWithTitle:@"System Sound" action:nullptr keyEquivalent:@""];
    NSMenu* appMenu = [[NSMenu alloc] initWithTitle:@"System Sound"];
    [appMenu addItemWithTitle:@"Sobre o System Sound" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [appMenu addItemWithTitle:@"Verificar atualizações…" action:@selector(checkForUpdates:) keyEquivalent:@""].target = self;
    [appMenu addItem:NSMenuItem.separatorItem];
    [appMenu addItemWithTitle:@"Configurações…" action:@selector(showSettings:) keyEquivalent:@","].target = self;
    [appMenu addItem:NSMenuItem.separatorItem];
    [appMenu addItemWithTitle:@"Ocultar System Sound" action:@selector(hide:) keyEquivalent:@"h"];
    [appMenu addItemWithTitle:@"Encerrar System Sound" action:@selector(terminate:) keyEquivalent:@"q"];
    app.submenu = appMenu;
    [menu addItem:app];

    NSMenuItem* file = [[NSMenuItem alloc] initWithTitle:@"Arquivo" action:nullptr keyEquivalent:@""];
    NSMenu* fileMenu = [[NSMenu alloc] initWithTitle:@"Arquivo"];
    [fileMenu addItemWithTitle:@"Importar perfil…" action:@selector(importPreset:) keyEquivalent:@"o"].target = self;
    [fileMenu addItemWithTitle:@"Salvar perfil" action:@selector(savePreset:) keyEquivalent:@"s"].target = self;
    [fileMenu addItemWithTitle:@"Abrir pasta de perfis" action:@selector(openProfiles:) keyEquivalent:@""].target = self;
    file.submenu = fileMenu;
    [menu addItem:file];

    NSMenuItem* edit = [[NSMenuItem alloc] initWithTitle:@"Editar" action:nullptr keyEquivalent:@""];
    NSMenu* editMenu = [[NSMenu alloc] initWithTitle:@"Editar"];
    [editMenu addItemWithTitle:@"Recortar" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"Copiar" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"Colar" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"Selecionar tudo" action:@selector(selectAll:) keyEquivalent:@"a"];
    edit.submenu = editMenu;
    [menu addItem:edit];
    NSApp.mainMenu = menu;
}

#pragma mark - Window

- (void)buildWindow
{
    NSNumber* accent = [NSUserDefaults.standardUserDefaults objectForKey:savedAccent];
    accentColor = accent ? accent.unsignedIntValue & 0xFFFFFF : defaultAccent;
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, windowWidth, windowHeight)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    _window.title = @"System Sound";
    _window.titleVisibility = NSWindowTitleHidden;      // the view draws its own title bar
    _window.titlebarAppearsTransparent = YES;
    for (NSWindowButton button : {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton})
        [_window standardWindowButton:button].hidden = YES;
    _window.releasedWhenClosed = NO;
    _window.delegate = self;
    _window.backgroundColor = gray(windowColor);
    _content = [[SSContent alloc] initWithFrame:NSMakeRect(0, 0, windowWidth, windowHeight)];
    _window.contentView = _content;
    [_window center];

    _view = [[SSFxView alloc] initWithFrame:_content.bounds];
    _view.delegate = self;
    _view.preset = &_preset;
    [_content addSubview:_view];

    _presets = [[NSPopUpButton alloc] initWithFrame:presetRect pullsDown:NO];
    SSPopupCell* cell = [[SSPopupCell alloc] initTextCell:@"" pullsDown:NO];
    cell.arrowPosition = NSPopUpNoArrow;
    cell.font = [NSFont systemFontOfSize:13];
    cell.lineBreakMode = NSLineBreakByTruncatingTail;
    _presets.cell = cell;
    _presets.target = self;
    _presets.action = @selector(selectPreset:);
    [_content addSubview:_presets];
}

- (void)refreshPresets
{
    [_presets removeAllItems];
    [_presets addItemWithTitle:_presetName];
    _presets.lastItem.representedObject = nil;
    [_presets.menu addItem:NSMenuItem.separatorItem];
    [_presets addItemWithTitle:@"Equalização plana"];
    _presets.lastItem.tag = -1;
    for (NSURL* url in self.profiles) {
        [_presets addItemWithTitle:url.URLByDeletingPathExtension.lastPathComponent];
        _presets.lastItem.representedObject = url;
        _presets.lastItem.tag = 1;
    }
    [_presets selectItemAtIndex:0];
}

- (void)fxChanged:(BOOL)finished
{
    (void)finished;
    [self storePreset];
}

- (void)fxPower
{
    [self toggleAudio:nil];
}

- (void)fxMenu:(NSPoint)point
{
    NSMenu* menu = [NSMenu new];
    [menu addItemWithTitle:@"Salvar perfil…" action:@selector(savePreset:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"Importar perfil…" action:@selector(importPreset:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"Abrir pasta de perfis" action:@selector(openProfiles:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"Restabelecer (equalização plana)" action:@selector(resetPreset:) keyEquivalent:@""].target = self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Configurações…" action:@selector(showSettings:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"Sobre o System Sound" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [menu popUpMenuPositioningItem:nil atLocation:point inView:_view];
}

- (void)pickAccent:(id)sender
{
    (void)sender;
    NSColorPanel* panel = NSColorPanel.sharedColorPanel;
    panel.showsAlpha = NO;
    panel.color = gray(accentColor);
    panel.target = self;
    panel.action = @selector(accentChanged:);
    [panel orderFront:nil];
}

- (void)accentChanged:(NSColorPanel*)panel
{
    NSColor* color = [panel.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (!color)
        return;
    const auto channel = [](CGFloat value) { return static_cast<unsigned>(std::lround(std::clamp(value, 0.0, 1.0) * 255)); };
    [self setAccent:channel(color.redComponent) << 16 | channel(color.greenComponent) << 8 | channel(color.blueComponent)];
}

- (void)resetAccent:(id)sender
{
    (void)sender;
    [self setAccent:defaultAccent];
}

- (void)setAccent:(unsigned)color
{
    accentColor = color;
    [NSUserDefaults.standardUserDefaults setObject:@(color) forKey:savedAccent];
    _view.needsDisplay = YES;
    _settingsView.needsDisplay = YES;
    for (NSView* view in _settingsView.subviews) {      // repaint the buttons; a color well follows the new color
        if ([view isKindOfClass:NSColorWell.class])
            ((NSColorWell*)view).color = gray(color);
        view.needsDisplay = YES;
    }
}

#pragma mark - Settings

- (BOOL)automaticUpdates
{
    NSNumber* value = [NSUserDefaults.standardUserDefaults objectForKey:savedAutoUpdates];
    return value ? value.boolValue : YES;
}

- (void)showSettings:(id)sender
{
    (void)sender;
    if (!_settings) {
        _settings = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, settingsWidth, settingsHeight)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView
            backing:NSBackingStoreBuffered defer:NO];
        _settings.title = @"Configurações";
        _settings.titleVisibility = NSWindowTitleHidden;
        _settings.titlebarAppearsTransparent = YES;
        for (NSWindowButton button : {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton})
            [_settings standardWindowButton:button].hidden = YES;
        _settings.releasedWhenClosed = NO;
        _settings.backgroundColor = gray(windowColor);
        _settingsView = [[SSSettingsView alloc] initWithFrame:NSMakeRect(0, 0, settingsWidth, settingsHeight)];
        __weak OpusController* weakSelf = self;
        _settingsView.tabChanged = ^(NSInteger tab) {
            OpusController* strongSelf = weakSelf;
            if (!strongSelf)
                return;
            strongSelf->_settingsView.tab = tab;
            [strongSelf buildSettingsPage];
        };
        _settings.contentView = _settingsView;
    }
    [self buildSettingsPage];
    const NSRect main = _window.frame;
    [_settings setFrameOrigin:NSMakePoint(NSMidX(main) - settingsWidth / 2, NSMidY(main) - settingsHeight / 2)];
    [_settings makeKeyAndOrderFront:nil];
}

- (NSTextField*)settingsLabel:(NSString*)text frame:(NSRect)frame size:(CGFloat)size color:(unsigned)color
{
    NSTextField* label = [NSTextField labelWithString:text];
    label.frame = frame;
    label.font = [NSFont systemFontOfSize:size];
    label.textColor = gray(color);
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [_settingsView addSubview:label];
    return label;
}

- (NSButton*)settingsButton:(NSString*)title frame:(NSRect)frame action:(SEL)action filled:(BOOL)filled
{
    NSButton* button = [[NSButton alloc] initWithFrame:frame];
    SSButtonCell* cell = [[SSButtonCell alloc] initTextCell:title];
    cell.filled = filled;
    cell.bordered = YES;
    cell.bezelStyle = NSBezelStyleRegularSquare;
    button.cell = cell;
    button.title = title;
    button.target = self;
    button.action = action;
    [_settingsView addSubview:button];
    return button;
}

- (NSSwitch*)settingsSwitch:(BOOL)on frame:(NSRect)frame action:(SEL)action
{
    NSSwitch* toggle = [[NSSwitch alloc] initWithFrame:frame];
    toggle.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    toggle.target = self;
    toggle.action = action;
    [_settingsView addSubview:toggle];
    return toggle;
}

- (void)buildSettingsPage
{
    for (NSView* view in [_settingsView.subviews copy])
        [view removeFromSuperview];
    const CGFloat x = settingsPageX + 10, width = settingsWidth - x - 20;
    NSMutableArray<NSValue*>* boxes = [NSMutableArray array];
    switch (_settingsView.tab) {
    case 0: {
        NSArray<NSDictionary<NSString*, NSString*>*>* devices = outputDevices();
        NSDictionary* links = [NSUserDefaults.standardUserDefaults dictionaryForKey:savedDevicePresets] ?: @{};
        NSString* current = defaultOutputUID();
        const NSUInteger shown = std::min<NSUInteger>(devices.count, 7);
        const NSRect box = NSMakeRect(x, 108, width, 62 + 40 * std::max<NSUInteger>(shown, 1));
        [boxes addObject:[NSValue valueWithRect:box]];
        [self settingsLabel:@"Perfil por dispositivo de saída" frame:NSMakeRect(x + 14, 120, width - 28, 18) size:13 color:0xFFFFFF];
        [self settingsLabel:@"Quando a saída padrão do Mac muda, o perfil do dispositivo é aplicado."
            frame:NSMakeRect(x + 14, 140, width - 28, 16) size:11 color:0x8A8A8A];
        if (!shown)
            [self settingsLabel:@"Nenhum dispositivo de saída encontrado." frame:NSMakeRect(x + 14, 176, width - 28, 18) size:12 color:0xB1B1B1];
        NSArray<NSURL*>* profiles = self.profiles;
        for (NSUInteger index = 0; index < shown; ++index) {
            NSString* uid = devices[index][@"uid"];
            const CGFloat y = 168 + 40 * index;
            NSString* name = [current isEqualToString:uid] ? [devices[index][@"name"] stringByAppendingString:@" (atual)"] : devices[index][@"name"];
            [self settingsLabel:name frame:NSMakeRect(x + 14, y + 9, width - 240, 18) size:12.5 color:0xE4E4E4];
            NSPopUpButton* picker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x + width - 214, y, 200, 34) pullsDown:NO];
            SSPopupCell* cell = [[SSPopupCell alloc] initTextCell:@"" pullsDown:NO];
            cell.arrowPosition = NSPopUpNoArrow;
            cell.font = [NSFont systemFontOfSize:12.5];
            picker.cell = cell;
            [picker addItemWithTitle:@"Escolher perfil"];
            picker.lastItem.representedObject = uid;
            for (NSURL* url in profiles) {
                [picker addItemWithTitle:url.URLByDeletingPathExtension.lastPathComponent];
                picker.lastItem.representedObject = uid;
                if ([links[uid] isEqual:url.lastPathComponent])
                    [picker selectItem:picker.lastItem];
            }
            picker.target = self;
            picker.action = @selector(linkDevicePreset:);
            [_settingsView addSubview:picker];
        }
        [self settingsButton:@"Restaurar perfis de fábrica" frame:NSMakeRect(x, NSMaxY(box) + 16, 210, 32)
            action:@selector(restoreFactoryProfiles:) filled:YES];
        break;
    }
    case 1: {
        const NSRect toggles = NSMakeRect(x, 108, width, 100);
        [boxes addObject:[NSValue valueWithRect:toggles]];
        [self settingsLabel:@"Iniciar com o Mac" frame:NSMakeRect(x + 14, 128, width - 100, 18) size:12.5 color:0xE4E4E4];
        [self settingsSwitch:self.startsWithMac frame:NSMakeRect(NSMaxX(toggles) - 58, 124, 44, 24) action:@selector(switchStartup:)];
        [self settingsLabel:@"Procurar atualizações automaticamente" frame:NSMakeRect(x + 14, 170, width - 100, 18) size:12.5 color:0xE4E4E4];
        [self settingsSwitch:self.automaticUpdates frame:NSMakeRect(NSMaxX(toggles) - 58, 166, 44, 24) action:@selector(switchUpdates:)];
        const NSRect accent = NSMakeRect(x, 224, width, 96);
        [boxes addObject:[NSValue valueWithRect:accent]];
        [self settingsLabel:@"Cor de destaque" frame:NSMakeRect(x + 14, 236, width - 28, 18) size:13 color:0xFFFFFF];
        NSColorWell* well = [[NSColorWell alloc] initWithFrame:NSMakeRect(x + 14, 266, 40, 32)];
        well.colorWellStyle = NSColorWellStyleMinimal;
        well.color = gray(accentColor);
        well.target = self;
        well.action = @selector(accentWellChanged:);
        [_settingsView addSubview:well];
        [self settingsButton:@"Cor padrão" frame:NSMakeRect(x + 66, 266, 120, 32) action:@selector(resetAccent:) filled:NO];
        break;
    }
    default: {
        const NSRect version = NSMakeRect(x, 108, width, 64);
        [boxes addObject:[NSValue valueWithRect:version]];
        [self settingsLabel:@"Versão" frame:NSMakeRect(x + 14, 118, width - 28, 16) size:11 color:0x8A8A8A];
        NSString* number = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"";
        [self settingsLabel:[@"System Sound " stringByAppendingString:number] frame:NSMakeRect(x + 14, 138, width - 28, 22) size:15 color:0xFFFFFF].font =
            [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
        const CGFloat buttonWidth = 260;
        [self settingsButton:@"Verificar atualizações agora" frame:NSMakeRect(x, 188, buttonWidth, 32) action:@selector(checkForUpdates:) filled:YES];
        [self settingsButton:@"Novidades das versões" frame:NSMakeRect(x, 228, buttonWidth, 32) action:@selector(openReleases:) filled:NO];
        [self settingsButton:@"Abrir pasta de perfis" frame:NSMakeRect(x, 268, buttonWidth, 32) action:@selector(openProfiles:) filled:NO];
        [self settingsButton:@"Página do projeto" frame:NSMakeRect(x, 308, buttonWidth, 32) action:@selector(openProjectPage:) filled:NO];
        break;
    }
    }
    _settingsView.boxes = boxes;
    _settingsView.needsDisplay = YES;
}

- (void)linkDevicePreset:(NSPopUpButton*)sender
{
    NSString* uid = sender.selectedItem.representedObject;
    if (![uid isKindOfClass:NSString.class])
        return;
    auto* preferences = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary* links = [([preferences dictionaryForKey:savedDevicePresets] ?: @{}) mutableCopy];
    NSString* file = sender.indexOfSelectedItem > 0 ? [sender.titleOfSelectedItem stringByAppendingPathExtension:@"peace"] : nil;
    if (file)
        links[uid] = file;
    else
        [links removeObjectForKey:uid];
    [preferences setObject:links forKey:savedDevicePresets];
    if (file && [uid isEqualToString:defaultOutputUID()])
        [self applyDevicePreset:uid];
}

// Loads the profile linked to an output device, if any.
- (void)applyDevicePreset:(NSString*)uid
{
    if (!uid.length)
        return;
    NSString* file = [NSUserDefaults.standardUserDefaults dictionaryForKey:savedDevicePresets][uid];
    if (![file isKindOfClass:NSString.class] || !file.length)
        return;
    NSURL* url = [self.profilesFolder URLByAppendingPathComponent:file];
    if ([url checkResourceIsReachableAndReturnError:nullptr] && ![file isEqualToString:[_presetName stringByAppendingPathExtension:@"peace"]])
        [self loadPreset:url];
}

- (void)restoreFactoryProfiles:(id)sender
{
    (void)sender;
    NSAlert* alert = [NSAlert new];
    alert.messageText = @"Restaurar os perfis de fábrica?";
    alert.informativeText = @"Os perfis que vêm com o System Sound voltam ao original. Os perfis que você criou não mudam.";
    [alert addButtonWithTitle:@"Restaurar"];
    [alert addButtonWithTitle:@"Cancelar"];
    [alert beginSheetModalForWindow:_settings completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn)
            return;
        NSFileManager* files = NSFileManager.defaultManager;
        [files createDirectoryAtURL:self.profilesFolder withIntermediateDirectories:YES attributes:nil error:nullptr];
        for (NSURL* url in [files contentsOfDirectoryAtURL:NSBundle.mainBundle.resourceURL includingPropertiesForKeys:nil options:0 error:nullptr]) {
            if (![url.pathExtension.lowercaseString isEqualToString:@"peace"])
                continue;
            NSURL* target = [self.profilesFolder URLByAppendingPathComponent:url.lastPathComponent];
            [files removeItemAtURL:target error:nullptr];
            [files copyItemAtURL:url toURL:target error:nullptr];
        }
        [self refreshPresets];
        [self buildSettingsPage];
        [self showStatus:@"Perfis de fábrica restaurados." error:NO];
    }];
}

- (void)switchStartup:(NSSwitch*)sender
{
    if ((sender.state == NSControlStateValueOn) != self.startsWithMac)
        [self toggleStartup:sender];
    sender.state = self.startsWithMac ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)switchUpdates:(NSSwitch*)sender
{
    [NSUserDefaults.standardUserDefaults setBool:sender.state == NSControlStateValueOn forKey:savedAutoUpdates];
}

- (void)accentWellChanged:(NSColorWell*)sender
{
    NSColor* color = [sender.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (!color)
        return;
    const auto channel = [](CGFloat value) { return static_cast<unsigned>(std::lround(std::clamp(value, 0.0, 1.0) * 255)); };
    accentColor = channel(color.redComponent) << 16 | channel(color.greenComponent) << 8 | channel(color.blueComponent);
    [NSUserDefaults.standardUserDefaults setObject:@(accentColor) forKey:savedAccent];
    _view.needsDisplay = YES;
    _settingsView.needsDisplay = YES;
    for (NSView* view in _settingsView.subviews)
        view.needsDisplay = YES;
}

- (void)openReleases:(id)sender
{
    (void)sender;
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:releasesPage]];
}

- (void)openProjectPage:(id)sender
{
    (void)sender;
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:projectPage]];
}

#pragma mark - Status and audio

- (void)showStatus:(NSString*)message error:(BOOL)error
{
    _view.status = message;
    _view.statusError = error;
    _view.needsDisplay = YES;
}

- (void)updateAudioStatus
{
    const bool running = _audio.running();
    _view.running = running;
    NSString* device = running ? [NSString stringWithUTF8String:_audio.outputName().c_str()] : @"";
    _view.output = device.length ? device : @"Saída padrão do sistema";
    if (running)
        [self showStatus:_audio.receivedAudio() ? @"Ativo" : @"Ativo • aguardando áudio" error:NO];
    else
        [self showStatus:@"Equalizador desligado" error:NO];
}

- (void)startAudio
{
    try {
        _audio.start(_preset);
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:savedRunning];
        [self updateAudioStatus];
    } catch (const std::exception& error) {
        [self updateAudioStatus];
        [self showStatus:[NSString stringWithUTF8String:error.what()] error:YES];
    }
}

- (void)toggleAudio:(id)sender
{
    (void)sender;
    if (_audio.running()) {
        _audio.stop();
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:savedRunning];
        [self updateAudioStatus];
    } else {
        [self startAudio];
    }
}

- (void)poll:(NSTimer*)timer
{
    (void)timer;
    NSString* output = defaultOutputUID();
    if (output.length && ![output isEqualToString:_outputUID]) {   // the default output changed: apply its profile
        _outputUID = output;
        [self applyDevicePreset:output];
        if (_settings.visible && _settingsView.tab == 0)
            [self buildSettingsPage];
    }
    if (!_audio.running())
        return;
    if (_audio.formatChanged()) {
        _audio.stop();
        [self updateAudioStatus];
        [self showStatus:@"O formato de áudio mudou. Tente reativar o equalizador." error:YES];
    } else if (_audio.routeChanged()) {
        [self startAudio];
    } else {
        [self updateAudioStatus];
    }
}

- (void)storePreset
{
    auto* preferences = NSUserDefaults.standardUserDefaults;
    [preferences setObject:[NSString stringWithUTF8String:opus::writePeacePreset(_preset).c_str()] forKey:savedPreset];
    [preferences setObject:_presetName forKey:savedName];
    if (_audio.running())
        _audio.configure(_preset);
    _view.needsDisplay = YES;
}

#pragma mark - Profiles UI

- (void)resetPreset:(id)sender
{
    (void)sender;
    _preset = opus::flatPreset();
    _presetName = @"Equalização plana";
    [self refreshPresets];
    [self storePreset];
}

- (void)selectPreset:(NSPopUpButton*)sender
{
    NSMenuItem* item = sender.selectedItem;
    if (item.tag == -1)
        [self resetPreset:sender];
    else if ([item.representedObject isKindOfClass:NSURL.class])
        [self loadPreset:item.representedObject];
}

- (BOOL)loadPreset:(NSURL*)url
{
    NSNumber* size = nil;
    if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:nullptr] || size.unsignedLongLongValue > 1024 * 1024) {
        [self showPresetError:@"Selecione um arquivo .peace de até 1 MB."];
        return NO;
    }
    NSString* text = readPresetText([NSData dataWithContentsOfURL:url]);
    if (!text.UTF8String) {
        [self showPresetError:@"O perfil não pôde ser lido."];
        return NO;
    }
    try {
        _preset = opus::readPeacePreset(text.UTF8String);
    } catch (const std::exception& error) {
        [self showPresetError:[NSString stringWithUTF8String:error.what()]];
        return NO;
    }
    _presetName = url.URLByDeletingPathExtension.lastPathComponent;
    [self refreshPresets];
    [self storePreset];
    return YES;
}

- (void)showPresetError:(NSString*)message
{
    [_presets selectItemAtIndex:0];
    NSAlert* alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = @"Não foi possível abrir o perfil";
    alert.informativeText = message;
    [alert addButtonWithTitle:@"OK"];
    [alert beginSheetModalForWindow:_window completionHandler:nil];
}

- (void)importPreset:(id)sender
{
    (void)sender;
    NSOpenPanel* panel = [NSOpenPanel openPanel];
    panel.allowedContentTypes = @[peaceFileType()];
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    [panel beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response != NSModalResponseOK)
            return;
        // keep a copy in the profiles folder so it shows up in the list
        NSURL* target = [self.profilesFolder URLByAppendingPathComponent:panel.URL.lastPathComponent];
        if (![target checkResourceIsReachableAndReturnError:nullptr])
            [NSFileManager.defaultManager copyItemAtURL:panel.URL toURL:target error:nullptr];
        [self loadPreset:[target checkResourceIsReachableAndReturnError:nullptr] ? target : panel.URL];
    }];
}

- (void)writePresetNamed:(NSString*)name
{
    NSString* clean = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:\\"]]
        componentsJoinedByString:@"-"];
    clean = [clean stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!clean.length)
        return;
    NSURL* url = [self.profilesFolder URLByAppendingPathComponent:[clean stringByAppendingPathExtension:@"peace"]];
    const auto serialized = opus::writePeacePreset(_preset);
    NSData* data = [NSData dataWithBytes:serialized.data() length:serialized.size()];
    if (![data writeToURL:url options:NSDataWritingAtomic error:nullptr]) {
        [self showStatus:@"Não foi possível salvar o perfil em Documentos/System Sound." error:YES];
        return;
    }
    _presetName = clean;
    [self refreshPresets];
    [self storePreset];
    [self showStatus:[NSString stringWithFormat:@"Perfil salvo: %@", clean] error:NO];
}

- (void)savePreset:(id)sender
{
    (void)sender;
    NSAlert* alert = [NSAlert new];
    alert.messageText = @"Salvar perfil";
    alert.informativeText = @"O perfil fica em Documentos/System Sound.";
    NSTextField* name = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 240, 24)];
    name.stringValue = [_presetName isEqualToString:@"Equalização plana"] ? @"" : _presetName;
    name.placeholderString = @"Nome do perfil";
    alert.accessoryView = name;
    [alert addButtonWithTitle:@"Salvar"];
    [alert addButtonWithTitle:@"Cancelar"];
    alert.window.initialFirstResponder = name;
    [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response == NSAlertFirstButtonReturn)
            [self writePresetNamed:name.stringValue];
    }];
}

- (void)openProfiles:(id)sender
{
    (void)sender;
    [NSFileManager.defaultManager createDirectoryAtURL:self.profilesFolder withIntermediateDirectories:YES attributes:nil error:nullptr];
    [NSWorkspace.sharedWorkspace openURL:self.profilesFolder];
}

#pragma mark - Application

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender
{
    (void)sender;
    return YES;
}

- (void)applicationWillTerminate:(NSNotification*)notification
{
    (void)notification;
    [_timer invalidate];
    _audio.stop();
}
@end

int main()
{
    @autoreleasepool {
        auto* application = NSApplication.sharedApplication;
        [application setActivationPolicy:NSApplicationActivationPolicyRegular];
        __attribute__((objc_precise_lifetime)) OpusController* controller = [OpusController new];
        application.delegate = controller;
        [application run];
    }
    return 0;
}
