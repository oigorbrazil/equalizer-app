#import <AppKit/AppKit.h>
#import <ServiceManagement/ServiceManagement.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include "SystemAudio.h"
#include <algorithm>
#include <cmath>
#include <exception>
#include <numbers>
#include <string>

// System Sound for macOS. The window is the same drawn simple mode as on Windows
// (PeaceFrontend/Peace/OpusFx.au3): preset and output row, response curve,
// preamp/bass/treble/balance panel and the band editor with frequency knobs.
// Profiles live in ~/Documents/System Sound.

namespace {
NSString* const savedPreset = @"LastPeacePreset";
NSString* const savedName = @"LastPresetName";
NSString* const savedRunning = @"EqualizerEnabled";
NSString* const startupInitialized = @"StartupInitialized";
NSString* const profilesSeeded = @"ProfilesSeeded";
NSString* const lastUpdateCheck = @"LastUpdateCheck";
NSString* const releasesApi = @"https://api.github.com/repos/oigorbrazil/system-sound/releases/latest";

// Layout of the simple-mode window; the same numbers as the Windows canvas (OpusFx.au3).
const CGFloat windowWidth = 1040;
const CGFloat windowHeight = 560;
const unsigned accentColor = 0x3FB6FF;      // System Sound accent; also $OpusFxAccent on Windows
const unsigned windowColor = 0x181818, outerColor = 0x131313, panelColor = 0x0F0F0F, boxColor = 0x242424;
const NSRect presetRect = {{40, 72}, {469, 40}};
const NSRect deviceRect = {{529, 72}, {471, 40}};
const NSRect curveRect = {{40, 132}, {960, 120}};
const NSRect effectsRect = {{40, 268}, {169, 256}};
const NSRect bandsRect = {{226, 268}, {774, 256}};
const NSRect menuRect = {{146, 12}, {30, 28}};
const CGFloat bandLeft = 277, bandRight = 943, zeroY = 375, span = 74;
const CGFloat labelY = 468, knobY = 502, knobRadius = 12;
const CGFloat trackLeft = 55, trackRight = 194, rowY = 290, rowStep = 56;
const CGFloat powerX = 1000, powerY = 26, powerRadius = 11;
// effect rows: preamp, bass, treble, balance
const double effectMinimum[4] = {-20, -20, -20, -0.5};
const double effectMaximum[4] = {20, 20, 20, 0.5};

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
NSString* decimal(double value, int digits)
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
    return [(gain > 0 ? @"+" : @"−") stringByAppendingString:decimal(std::abs(gain), 1)];
}

NSString* frequencyText(double frequency)
{
    if (frequency < 1000)
        return [NSString stringWithFormat:@"%.0f Hz", frequency];
    return [decimal(frequency / 1000, frequency < 10000 ? 2 : 1) stringByAppendingString:@" kHz"];
}

NSString* effectText(int row, double value)
{
    if (row == 3) {
        if (std::abs(value) < 0.005)
            return @"Centro";
        return [NSString stringWithFormat:@"%@ %.0f%%", value < 0 ? @"E" : @"D", std::abs(value) * 200];
    }
    return [gainText(value) stringByAppendingString:@" dB"];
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

// Bipolar effect slider: rail, fill from the centre, round thumb.
void drawSlider(CGFloat y, double ratio, unsigned accent, unsigned dim)
{
    const CGFloat centre = (trackLeft + trackRight) / 2;
    const CGFloat thumb = trackLeft + std::clamp(ratio, 0.0, 1.0) * (trackRight - trackLeft);
    NSBezierPath* rail = [NSBezierPath bezierPath];
    [rail moveToPoint:NSMakePoint(trackLeft, y)];
    [rail lineToPoint:NSMakePoint(trackRight, y)];
    rail.lineWidth = 3;
    rail.lineCapStyle = NSLineCapStyleRound;
    [gray(dim) setStroke];
    [rail stroke];
    if (std::abs(thumb - centre) >= 1) {
        NSBezierPath* fill = [NSBezierPath bezierPath];
        [fill moveToPoint:NSMakePoint(centre, y)];
        [fill lineToPoint:NSMakePoint(thumb, y)];
        fill.lineWidth = 3;
        [gray(accent) setStroke];
        [fill stroke];
    }
    [gray(0x5A5A5A) setFill];
    NSRectFill(NSMakeRect(centre - 0.5, y - 5, 1, 10));
    NSBezierPath* ring = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(thumb - 6, y - 6, 12, 12)];
    [NSColor.blackColor setFill];
    [ring fill];
    ring.lineWidth = 2.5;
    [gray(accent) setStroke];
    [ring stroke];
}

// 270 degree arc knob with a pointer (angles in the flipped view turn clockwise).
void drawKnob(NSPoint centre, CGFloat radius, double ratio, unsigned accent, unsigned dim)
{
    radius = std::max<CGFloat>(radius, 5);
    NSBezierPath* track = [NSBezierPath bezierPath];
    [track appendBezierPathWithArcWithCenter:centre radius:radius startAngle:135 endAngle:405 clockwise:NO];
    track.lineWidth = 3;
    track.lineCapStyle = NSLineCapStyleRound;
    [gray(dim) setStroke];
    [track stroke];
    const CGFloat sweep = 270 * std::clamp(ratio, 0.0, 1.0);
    [gray(accent) setStroke];
    if (sweep >= 1) {
        NSBezierPath* value = [NSBezierPath bezierPath];
        [value appendBezierPathWithArcWithCenter:centre radius:radius startAngle:135 endAngle:135 + sweep clockwise:NO];
        value.lineWidth = 3;
        value.lineCapStyle = NSLineCapStyleRound;
        [value stroke];
    }
    const CGFloat angle = (135 + sweep) * std::numbers::pi / 180;
    NSBezierPath* pointer = [NSBezierPath bezierPath];
    [pointer moveToPoint:NSMakePoint(centre.x + std::cos(angle) * (radius - 7), centre.y + std::sin(angle) * (radius - 7))];
    [pointer lineToPoint:NSMakePoint(centre.x + std::cos(angle) * (radius - 2), centre.y + std::sin(angle) * (radius - 2))];
    pointer.lineWidth = 3;
    pointer.lineCapStyle = NSLineCapStyleRound;
    [pointer stroke];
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
// header, device box, response curve, effects panel and band editor.
@interface SSFxView : NSView
@property(nonatomic, weak) id<SSFxDelegate> delegate;
@property(nonatomic) opus::Preset* preset;
@property(nonatomic) BOOL running;
@property(nonatomic, copy) NSString* status;
@property(nonatomic) BOOL statusError;
@property(nonatomic, copy) NSString* output;
@end

@implementation SSFxView {
    int _drag;            // 0 none, 1 gain, 2 frequency, 3 effect row
    std::size_t _index;
    CGFloat _startY;
    double _startValue;
    double _range;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { (void)event; return YES; }

#pragma mark Values

- (std::size_t)count { return _preset ? _preset->bands.size() : 0; }

- (CGFloat)bandX:(std::size_t)band
{
    const std::size_t count = self.count;
    if (count < 2)
        return (bandLeft + bandRight) / 2;
    return std::round(bandLeft + band * (bandRight - bandLeft) / (count - 1));
}

- (double)range
{
    double peak = 0;
    for (const auto& band : _preset->bands)
        peak = std::max(peak, std::abs(band.gain));
    return peak <= 12 ? 12 : (peak <= 24 ? 24 : 30);
}

- (double)effect:(int)row
{
    switch (row) {
    case 0: return _preset->preamp;
    case 1: return _preset->bass;
    case 2: return _preset->treble;
    default: return _preset->balance;
    }
}

- (BOOL)setEffect:(int)row value:(double)value
{
    value = std::clamp(value, effectMinimum[row], effectMaximum[row]);
    value = row == 3 ? std::round(value * 100) / 100 : (row == 0 ? std::round(value * 10) / 10 : std::round(value * 2) / 2);
    double* target = row == 0 ? &_preset->preamp : (row == 1 ? &_preset->bass : (row == 2 ? &_preset->treble : &_preset->balance));
    if (*target == value)
        return NO;
    *target = value;
    return YES;
}

- (BOOL)setGain:(std::size_t)band value:(double)value
{
    value = std::clamp(std::round(value * 10) / 10, -30.0, 30.0);
    if (_preset->bands[band].gain == value)
        return NO;
    _preset->bands[band].gain = value;
    return YES;
}

- (BOOL)setFrequency:(std::size_t)band value:(double)value
{
    value = std::clamp(value, 10.0, 20000.0);
    value = value < 100 ? std::round(value) : (value < 1000 ? 5 * std::round(value / 5) : 10 * std::round(value / 10));
    if (_preset->bands[band].frequency == value)
        return NO;
    _preset->bands[band].frequency = value;
    return YES;
}

#pragma mark Mouse

- (BOOL)hit:(NSPoint)point
{
    const std::size_t count = self.count;
    const CGFloat half = count > 1 ? (bandRight - bandLeft) / (count - 1) / 2 : 30;
    if (point.x >= bandsRect.origin.x && point.x <= NSMaxX(bandsRect)) {
        for (std::size_t band = 0; band < count; ++band) {
            if (std::abs(point.x - [self bandX:band]) > std::max<CGFloat>(half, 8))
                continue;
            if (std::abs(point.y - knobY) <= knobRadius + 6)
                _drag = 2;
            else if (point.y >= zeroY - span - 16 && point.y <= zeroY + span + 12)
                _drag = 1;
            else
                return NO;
            _index = band;
            _startY = point.y;
            _startValue = _drag == 1 ? _preset->bands[band].gain : _preset->bands[band].frequency;
            _range = self.range;
            return YES;
        }
    } else if (point.x >= trackLeft - 10 && point.x <= trackRight + 10) {
        for (int row = 0; row < 4; ++row) {
            if (std::abs(point.y - (rowY + rowStep * row + 22)) > 12)
                continue;
            _drag = 3;
            _index = static_cast<std::size_t>(row);
            return YES;
        }
    }
    return NO;
}

- (BOOL)dragTo:(NSPoint)point
{
    switch (_drag) {
    case 1:
        return [self setGain:_index value:(zeroY - std::clamp(point.y, zeroY - span, zeroY + span)) * _range / span];
    case 2: {
        const double position = std::log(_startValue / 20) / std::log(1000.0) + (_startY - point.y) / 300;
        return [self setFrequency:_index value:20 * std::pow(1000.0, std::clamp(position, 0.0, 1.0))];
    }
    case 3: {
        const int row = static_cast<int>(_index);
        const double ratio = std::clamp((point.x - trackLeft) / (trackRight - trackLeft), 0.0, 1.0);
        return [self setEffect:row value:effectMinimum[row] + ratio * (effectMaximum[row] - effectMinimum[row])];
    }
    default:
        return NO;
    }
}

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
    _drag = 0;
    if (![self hit:point])
        return;
    if (_drag != 2 && [self dragTo:point])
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

- (void)rightMouseDown:(NSEvent*)event          // resets the band gain or the effect under the mouse
{
    if (!_preset || ![self hit:[self convertPoint:event.locationInWindow fromView:nil]])
        return;
    const BOOL changed = _drag == 1 ? [self setGain:_index value:0] : (_drag == 3 ? [self setEffect:static_cast<int>(_index) value:0] : NO);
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
    else if (_drag == 2)
        changed = [self setFrequency:_index value:_preset->bands[_index].frequency * std::pow(2.0, direction / 12)];
    else if (_drag == 3) {
        const int row = static_cast<int>(_index);
        changed = [self setEffect:row value:[self effect:row] + (row == 3 ? 0.01 : 0.5) * direction];
    }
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
    const unsigned dim = _running ? 0x2B3A44 : 0x333333;

    // header: name, menu, status and power
    drawText(@"System Sound", NSMakeRect(20, 10, 130, 32), 15, NSFontWeightSemibold, 0xFFFFFF, NSTextAlignmentLeft);
    [gray(0xD0D0D0) setStroke];
    for (int line = 0; line < 3; ++line) {
        NSBezierPath* path = [NSBezierPath bezierPath];
        [path moveToPoint:NSMakePoint(NSMinX(menuRect) + 6, NSMinY(menuRect) + 8 + 6 * line)];
        [path lineToPoint:NSMakePoint(NSMinX(menuRect) + 24, NSMinY(menuRect) + 8 + 6 * line)];
        path.lineWidth = 2;
        [path stroke];
    }
    NSBezierPath* power = [NSBezierPath bezierPath];
    [power appendBezierPathWithArcWithCenter:NSMakePoint(powerX, powerY + 1) radius:powerRadius startAngle:-60 endAngle:240 clockwise:NO];
    [power moveToPoint:NSMakePoint(powerX, powerY - powerRadius - 1)];
    [power lineToPoint:NSMakePoint(powerX, powerY - 2)];
    power.lineWidth = 2.2;
    power.lineCapStyle = NSLineCapStyleRound;
    [gray(_running ? accentColor : 0x8A8A8A) setStroke];
    [power stroke];
    if (_status.length)
        drawText(_status, NSMakeRect(560, 10, 420, 32), 12, NSFontWeightRegular, _statusError ? 0xFF6B6B : 0x8A8A8A, NSTextAlignmentRight);

    roundRect(NSMakeRect(20, 52, 1000, 492), 8, outerColor);
    roundRect(deviceRect, 6, boxColor);
    drawText(_output.length ? _output : @"Saída padrão do sistema", NSInsetRect(deviceRect, 14, 0), 13, NSFontWeightRegular, 0xE4E4E4, NSTextAlignmentLeft);

    // response curve
    roundRect(curveRect, 6, panelColor);
    const double range = self.range;
    const CGFloat curveMid = NSMidY(curveRect), curveHalf = NSHeight(curveRect) / 2 - 14;
    dashedLine(NSMakePoint(NSMinX(curveRect) + 20, curveMid), NSMakePoint(NSMaxX(curveRect) - 20, curveMid), 0x3A3A3A);
    const int points = 160;
    const auto gains = opus::responseCurve(*_preset, 48000, points);
    NSBezierPath* curve = [NSBezierPath bezierPath];
    for (int p = 0; p < points; ++p) {
        const NSPoint point = NSMakePoint(NSMinX(curveRect) + 20 + p * (NSWidth(curveRect) - 40) / (points - 1),
            curveMid - std::clamp(gains[p] / range, -1.0, 1.0) * curveHalf);
        p ? [curve lineToPoint:point] : [curve moveToPoint:point];
    }
    fillUnder(curve, curveMid, curveMid - curveHalf, accent);
    [gray(accent) setStroke];
    curve.lineWidth = 2;
    [curve stroke];
    NSString* top = [NSString stringWithFormat:@"+%g dB", range];
    NSString* bottom = [NSString stringWithFormat:@"−%g dB", range];
    drawText(top, NSMakeRect(NSMaxX(curveRect) - 90, NSMinY(curveRect) + 4, 82, 16), 10, NSFontWeightRegular, 0x6A6A6A, NSTextAlignmentRight);
    drawText(bottom, NSMakeRect(NSMaxX(curveRect) - 90, NSMaxY(curveRect) - 20, 82, 16), 10, NSFontWeightRegular, 0x6A6A6A, NSTextAlignmentRight);

    // effects panel
    roundRect(effectsRect, 6, panelColor);
    NSArray<NSString*>* names = @[@"Pré-amplificador", @"Graves", @"Agudos", @"Balanço"];
    for (int row = 0; row < 4; ++row) {
        const CGFloat y = rowY + rowStep * row;
        const double value = [self effect:row];
        drawText(names[row], NSMakeRect(trackLeft - 2, y, 96, 16), 10.5, NSFontWeightRegular, 0xD8D8D8, NSTextAlignmentLeft);
        drawText(effectText(row, value), NSMakeRect(trackLeft + 60, y, trackRight - trackLeft - 58, 16), 10.5, NSFontWeightSemibold,
            value == 0 ? 0x8A8A8A : 0xFFFFFF, NSTextAlignmentRight);
        drawSlider(y + 22, (value - effectMinimum[row]) / (effectMaximum[row] - effectMinimum[row]), accent, dim);
    }

    // band editor
    roundRect(bandsRect, 6, panelColor);
    const std::size_t count = self.count;
    const CGFloat step = count > 1 ? (bandRight - bandLeft) / (count - 1) : 60;
    const bool small = count > 16;
    NSBezierPath* nodes = [NSBezierPath bezierPath];
    for (std::size_t band = 0; band < count; ++band) {
        const CGFloat x = [self bandX:band];
        dashedLine(NSMakePoint(x, zeroY - span), NSMakePoint(x, zeroY + span), 0x2E2E2E);
        const NSPoint node = NSMakePoint(x, zeroY - std::clamp(_preset->bands[band].gain / range, -1.0, 1.0) * span);
        band ? [nodes lineToPoint:node] : [nodes moveToPoint:node];
    }
    dashedLine(NSMakePoint(NSMinX(bandsRect) + 20, zeroY), NSMakePoint(NSMaxX(bandsRect) - 20, zeroY), 0x262626);
    if (count) {
        fillUnder(nodes, zeroY + span, zeroY - span, accent);
        if (count > 1) {
            [gray(accent) setStroke];
            nodes.lineWidth = 2;
            [nodes stroke];
        }
    }
    const CGFloat nodeRadius = small ? 5 : 7;
    const CGFloat knob = std::min<CGFloat>(knobRadius, std::floor(step / 2) - 3);
    for (std::size_t band = 0; band < count; ++band) {
        const opus::Band& value = _preset->bands[band];
        const CGFloat x = [self bandX:band];
        const CGFloat y = zeroY - std::clamp(value.gain / range, -1.0, 1.0) * span;
        const bool active = _drag && _index == band && _drag != 3;
        NSBezierPath* ring = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - nodeRadius, y - nodeRadius, 2 * nodeRadius, 2 * nodeRadius)];
        [NSColor.blackColor setFill];
        [ring fill];
        ring.lineWidth = 2.5;
        [gray(accent) setStroke];
        [ring stroke];
        if (active) {
            [gray(accent) setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - 3, y - 3, 6, 6)] fill];
        }
        if (!small || active)
            drawText(gainText(value.gain), NSMakeRect(x - 30, y - nodeRadius - 20, 60, 16), 10.5, NSFontWeightRegular,
                value.gain == 0 ? 0x9A9A9A : 0xFFFFFF, NSTextAlignmentCenter);
        NSString* label = frequencyText(value.frequency);
        if (small)
            label = [[label stringByReplacingOccurrencesOfString:@" kHz" withString:@"k"] stringByReplacingOccurrencesOfString:@" Hz" withString:@""];
        drawText(label, NSMakeRect(x - step / 2 - 6, labelY, step + 12, 16), 10.5, NSFontWeightRegular, 0xA8A8A8, NSTextAlignmentCenter);
        drawKnob(NSMakePoint(x, knobY), knob, std::log(std::clamp(value.frequency, 20.0, 20000.0) / 20) / std::log(1000.0), accent, dim);
    }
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
    if ([preferences boolForKey:savedRunning])
        [self startAudio];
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
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, windowWidth, windowHeight)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    _window.title = @"System Sound";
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
    NSMenuItem* startup = [menu addItemWithTitle:@"Iniciar com o Mac" action:@selector(toggleStartup:) keyEquivalent:@""];
    startup.target = self;
    startup.state = self.startsWithMac ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItemWithTitle:@"Verificar atualizações…" action:@selector(checkForUpdates:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"Sobre o System Sound" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [menu popUpMenuPositioningItem:nil atLocation:point inView:_view];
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
