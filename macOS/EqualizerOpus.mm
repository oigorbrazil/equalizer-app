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

NSString* const savedAccent = @"AccentColor";

// Layout of the simple-mode window with the FxSound window measures; the same numbers as the Windows canvas (OpusFx.au3).
// Title bar of 56 pt and a divider, content of 511 pt, bottom margin of 21 pt.
const CGFloat windowWidth = 1040;
const CGFloat windowHeight = 589;
const CGFloat titleHeight = 56, corner = 21;
const unsigned defaultAccent = 0x3FB6FF;    // default accent; the user picks another in the menu
unsigned accentColor = defaultAccent;
const unsigned windowColor = 0x181818, outerColor = 0x131313, panelColor = 0x0F0F0F, boxColor = 0x242424;
const NSRect outerRect = {{20, 73}, {1000, 487}};
const NSRect presetRect = {{40, 89}, {470, 40}};
const NSRect deviceRect = {{530, 89}, {470, 40}};
const NSRect curveRect = {{40, 149}, {960, 120}};
const NSRect bandsRect = {{40, 285}, {960, 257}};
// band columns: 16 pt margins, a dashed slider of 180 pt (216 pt without knobs), thumb radius 8, then the label and a 36 pt knob
const CGFloat columnMargin = 16, sliderTop = 293, thumbRadius = 8;
const std::size_t knobLimit = 10;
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

// 270 degree arc knob with a pointer (angles in the flipped view turn clockwise).
void drawKnob(NSPoint centre, double ratio, unsigned accent)
{
    const CGFloat radius = 13.5, start = 120, sweep = 300 * std::clamp(ratio, 0.0, 1.0);
    NSBezierPath* track = [NSBezierPath bezierPath];
    [track appendBezierPathWithArcWithCenter:centre radius:radius startAngle:start endAngle:start + 300 clockwise:NO];
    track.lineWidth = 5;
    track.lineCapStyle = NSLineCapStyleRound;
    [gray(accent, 0.2) setStroke];
    [track stroke];
    [gray(accent) set];
    if (sweep >= 1) {
        NSBezierPath* value = [NSBezierPath bezierPath];
        [value appendBezierPathWithArcWithCenter:centre radius:radius startAngle:start endAngle:start + sweep clockwise:NO];
        value.lineWidth = 5;
        value.lineCapStyle = NSLineCapStyleRound;
        [value stroke];
    }
    const CGFloat angle = (start + sweep) * std::numbers::pi / 180;
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(centre.x + std::cos(angle) * radius - 5, centre.y + std::sin(angle) * radius - 5, 10, 10)] fill];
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
@interface SSFxView : NSView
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
    double _range;
}

- (BOOL)isFlipped { return YES; }

- (BOOL)mouseDownCanMoveWindow { return NO; }     // only the drawn title bar moves the window
- (BOOL)acceptsFirstMouse:(NSEvent*)event { (void)event; return YES; }

#pragma mark Values

- (std::size_t)count { return _preset ? _preset->bands.size() : 0; }

- (CGFloat)column { return (NSWidth(bandsRect) - 2 * columnMargin) / std::max<std::size_t>(self.count, 1); }

- (CGFloat)bandX:(std::size_t)band { return NSMinX(bandsRect) + columnMargin + self.column * (band + 0.5); }

// Frequency knobs fit up to ten bands; past that the label is dragged instead.
- (BOOL)knobs { return self.count <= knobLimit; }

- (CGFloat)sliderHeight { return self.knobs ? 180 : 216; }

- (CGFloat)zero { return sliderTop + self.sliderHeight / 2; }

- (CGFloat)span { return self.sliderHeight / 2 - thumbRadius; }

- (CGFloat)labelY { return sliderTop + self.sliderHeight + 6; }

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
    const CGFloat half = self.column / 2, labelY = self.labelY;
    if (point.x >= bandsRect.origin.x && point.x <= NSMaxX(bandsRect)) {
        for (std::size_t band = 0; band < count; ++band) {
            if (std::abs(point.x - [self bandX:band]) > half)
                continue;
            if (point.y >= labelY - 2 && point.y <= labelY + (self.knobs ? 53 : 22))
                _drag = 2;
            else if (point.y >= sliderTop - 4 && point.y <= sliderTop + self.sliderHeight + 2)
                _drag = 1;
            else
                return NO;
            _index = band;
            _startY = point.y;
            _startValue = _drag == 1 ? _preset->bands[band].gain : _preset->bands[band].frequency;
            _range = self.range;
            return YES;
        }
    }
    return NO;
}

- (BOOL)dragTo:(NSPoint)point
{
    switch (_drag) {
    case 1: {
        const CGFloat zero = self.zero, span = self.span;
        return [self setGain:_index value:(zero - std::clamp(point.y, zero - span, zero + span)) * _range / span];
    }
    case 2: {
        const double position = std::log(_startValue / 20) / std::log(1000.0) + (_startY - point.y) / 300;
        return [self setFrequency:_index value:20 * std::pow(1000.0, std::clamp(position, 0.0, 1.0))];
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
    else if (_drag == 2)
        changed = [self setFrequency:_index value:_preset->bands[_index].frequency * std::pow(2.0, direction / 12)];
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

    // band editor: dashed slider tracks, a thin line through the thumbs with a fading fill, labels and knobs
    roundRect(bandsRect, 8, panelColor);
    const std::size_t count = self.count;
    const CGFloat column = self.column, trackTop = sliderTop, trackBottom = sliderTop + self.sliderHeight;
    const CGFloat zero = self.zero, span = self.span, labelY = self.labelY;
    const BOOL knobs = self.knobs;
    NSBezierPath* nodes = [NSBezierPath bezierPath];
    for (std::size_t band = 0; band < count; ++band) {
        const CGFloat x = [self bandX:band];
        sliderTrack(x, trackTop, trackBottom, accent);
        const NSPoint node = NSMakePoint(x, zero - std::clamp(_preset->bands[band].gain / range, -1.0, 1.0) * span);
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
        const opus::Band& value = _preset->bands[band];
        const CGFloat x = [self bandX:band];
        const CGFloat y = zero - std::clamp(value.gain / range, -1.0, 1.0) * span;
        if (_drag && _index == band) {
            [gray(accent, 0.1) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x - 16, trackTop - 8, 32, trackBottom - trackTop + 16) xRadius:16 yRadius:16] fill];
        }
        [gray(accent, 0.18) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - thumbRadius - 4, y - thumbRadius - 2, 2 * thumbRadius + 8, 2 * thumbRadius + 8)] fill];
        [gray(accent) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - thumbRadius, y - thumbRadius, 2 * thumbRadius, 2 * thumbRadius)] fill];
        drawText(gainText(value.gain), NSMakeRect(x - column / 2, y - 3 * thumbRadius - 6, column, 13), 10.5, NSFontWeightRegular, 0xB1B1B1, NSTextAlignmentCenter);
        NSString* label = frequencyText(value.frequency);
        if (!knobs)
            label = [label stringByReplacingOccurrencesOfString:@" " withString:@"\n"];
        drawText(label, NSMakeRect(x - column / 2, labelY, column, knobs ? 13 : 26), 10.5, NSFontWeightRegular, 0xB1B1B1, NSTextAlignmentCenter);
        if (knobs)
            drawKnob(NSMakePoint(x, labelY + 13 + 4 + 18), std::log(std::clamp(value.frequency, 20.0, 20000.0) / 20) / std::log(1000.0), accent);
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
    NSMenuItem* startup = [menu addItemWithTitle:@"Iniciar com o Mac" action:@selector(toggleStartup:) keyEquivalent:@""];
    startup.target = self;
    startup.state = self.startsWithMac ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItemWithTitle:@"Cor de destaque…" action:@selector(pickAccent:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"Cor de destaque padrão" action:@selector(resetAccent:) keyEquivalent:@""].target = self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Verificar atualizações…" action:@selector(checkForUpdates:) keyEquivalent:@""].target = self;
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
