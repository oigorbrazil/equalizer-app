#include "Style.h"

#include <algorithm>
#include <array>
#include <cmath>

namespace ui {
unsigned accent = color::defaultAccent;

NSColor* rgb(unsigned hex, CGFloat alpha)
{
    return [NSColor colorWithSRGBRed:((hex >> 16) & 0xff) / 255.0 green:((hex >> 8) & 0xff) / 255.0
        blue:(hex & 0xff) / 255.0 alpha:alpha];
}

unsigned blend(unsigned from, unsigned to, double amount)
{
    unsigned result = 0;
    for (int shift = 0; shift <= 16; shift += 8) {
        const double a = (from >> shift) & 0xff, b = (to >> shift) & 0xff;
        result |= static_cast<unsigned>(std::lround(a + (b - a) * amount)) << shift;
    }
    return result;
}

namespace {
NSDictionary* attributes(CGFloat size, NSFontWeight weight, unsigned color, CGFloat alpha, NSTextAlignment alignment, bool wrap)
{
    NSMutableParagraphStyle* style = [NSMutableParagraphStyle new];
    style.alignment = alignment;
    style.lineBreakMode = wrap ? NSLineBreakByWordWrapping : NSLineBreakByTruncatingTail;
    return @{
        NSFontAttributeName: [NSFont systemFontOfSize:size weight:weight],
        NSForegroundColorAttributeName: rgb(color, alpha),
        NSParagraphStyleAttributeName: style
    };
}

NSTextAlignment alignmentOf(Align align)
{
    return align == Align::Center ? NSTextAlignmentCenter : (align == Align::Right ? NSTextAlignmentRight : NSTextAlignmentLeft);
}

NSBezierPath* rounded(NSRect r, CGFloat radius)
{
    radius = std::min({radius, NSWidth(r) / 2, NSHeight(r) / 2});
    return [NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius];
}
}

void text(NSString* string, NSRect r, CGFloat size, unsigned color, Align align, NSFontWeight weight, CGFloat alpha)
{
    if (!string.length || NSWidth(r) <= 0)
        return;
    NSDictionary* style = attributes(size, weight, color, alpha, alignmentOf(align), false);
    NSFont* font = style[NSFontAttributeName];
    const CGFloat height = std::ceil(font.ascender - font.descender + font.leading);
    [string drawWithRect:NSMakeRect(NSMinX(r), NSMidY(r) - height / 2, NSWidth(r), height)
                 options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine attributes:style];
}

CGFloat textWidth(NSString* string, CGFloat size, NSFontWeight weight)
{
    if (!string.length)
        return 0;
    return std::ceil([string sizeWithAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:size weight:weight]}].width);
}

void paragraph(NSString* string, NSRect r, CGFloat size, unsigned color)
{
    if (string.length)
        [string drawWithRect:r options:NSStringDrawingUsesLineFragmentOrigin attributes:attributes(size, NSFontWeightRegular, color, 1, NSTextAlignmentLeft, true)];
}

CGFloat paragraphHeight(NSString* string, CGFloat width, CGFloat size)
{
    if (!string.length)
        return 0;
    const NSRect bounds = [string boundingRectWithSize:NSMakeSize(width, 10000) options:NSStringDrawingUsesLineFragmentOrigin
        attributes:attributes(size, NSFontWeightRegular, color::text, 1, NSTextAlignmentLeft, true)];
    return std::ceil(NSHeight(bounds));
}

void fillRect(NSRect r, unsigned color, CGFloat alpha)
{
    [rgb(color, alpha) setFill];
    NSRectFillUsingOperation(r, NSCompositingOperationSourceOver);
}

void fillRound(NSRect r, CGFloat radius, unsigned color, CGFloat alpha)
{
    [rgb(color, alpha) setFill];
    [rounded(r, radius) fill];
}

void strokeRound(NSRect r, CGFloat radius, unsigned color, CGFloat width, CGFloat alpha)
{
    NSBezierPath* path = rounded(NSInsetRect(r, width / 2, width / 2), radius);
    path.lineWidth = width;
    [rgb(color, alpha) setStroke];
    [path stroke];
}

void fillCircle(CGFloat x, CGFloat y, CGFloat radius, unsigned color, CGFloat alpha)
{
    [rgb(color, alpha) setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - radius, y - radius, 2 * radius, 2 * radius)] fill];
}

void strokeCircle(CGFloat x, CGFloat y, CGFloat radius, unsigned color, CGFloat width, CGFloat alpha)
{
    NSBezierPath* path = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - radius, y - radius, 2 * radius, 2 * radius)];
    path.lineWidth = width;
    [rgb(color, alpha) setStroke];
    [path stroke];
}

void line(CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2, unsigned color, CGFloat width, CGFloat alpha)
{
    NSBezierPath* path = [NSBezierPath bezierPath];
    [path moveToPoint:NSMakePoint(x1, y1)];
    [path lineToPoint:NSMakePoint(x2, y2)];
    path.lineWidth = width;
    path.lineCapStyle = NSLineCapStyleRound;
    [rgb(color, alpha) setStroke];
    [path stroke];
}

void polyline(const std::vector<NSPoint>& points, unsigned color, CGFloat width, CGFloat alpha)
{
    if (points.size() < 2)
        return;
    NSBezierPath* path = [NSBezierPath bezierPath];
    [path moveToPoint:points.front()];
    for (std::size_t i = 1; i < points.size(); ++i)
        [path lineToPoint:points[i]];
    path.lineWidth = width;
    path.lineJoinStyle = NSLineJoinStyleRound;
    path.lineCapStyle = NSLineCapStyleRound;
    [rgb(color, alpha) setStroke];
    [path stroke];
}

void area(const std::vector<NSPoint>& points, CGFloat baseline, unsigned color, CGFloat alpha)
{
    if (points.size() < 2)
        return;
    NSBezierPath* path = [NSBezierPath bezierPath];
    [path moveToPoint:NSMakePoint(points.front().x, baseline)];
    for (const NSPoint& point : points)
        [path lineToPoint:point];
    [path lineToPoint:NSMakePoint(points.back().x, baseline)];
    [path closePath];
    [rgb(color, alpha) setFill];
    [path fill];
}

void drawButton(NSRect r, NSString* title, ButtonKind kind, bool hover, bool enabled)
{
    unsigned fill = color::raised, ink = color::text;
    switch (kind) {
    case ButtonKind::Primary:
        fill = hover ? blend(accent, 0xFFFFFF, 0.12) : accent;
        ink = 0x0B0C0E;
        break;
    case ButtonKind::Secondary:
        fill = hover ? color::hover : color::raised;
        break;
    case ButtonKind::Quiet:
        fill = hover ? color::raised : color::surface;
        break;
    case ButtonKind::Danger:
        fill = hover ? 0x6B2A2A : 0x4A2124;
        ink = 0xFFD9D9;
        break;
    }
    if (!enabled) {
        fill = color::surface;
        ink = color::faint;
    }
    fillRound(r, 7, fill);
    text(title, r, 13, ink, Align::Center, kind == ButtonKind::Primary ? NSFontWeightSemibold : NSFontWeightRegular);
}

void drawToggle(CGFloat x, CGFloat y, bool on, bool hover)
{
    fillRound(NSMakeRect(x, y, 40, 22), 11, on ? accent : (hover ? 0x3A3E45 : 0x30343A));
    fillCircle(on ? x + 29 : x + 11, y + 11, 8, on ? 0x0B0C0E : color::text);
}

void drawChevron(CGFloat x, CGFloat y, unsigned color, CGFloat size)
{
    polyline({NSMakePoint(x - size, y - size / 2), NSMakePoint(x, y + size / 2), NSMakePoint(x + size, y - size / 2)}, color, 1.6);
}

void drawDropdown(NSRect r, NSString* title, bool hover, bool placeholder)
{
    fillRound(r, 7, hover ? color::hover : color::raised);
    text(title, NSMakeRect(NSMinX(r) + 12, NSMinY(r), NSWidth(r) - 42, NSHeight(r)), 13, placeholder ? color::muted : color::text);
    drawChevron(NSMaxX(r) - 16, NSMidY(r), color::muted);
}

void drawCloseGlyph(NSRect r, bool hover)
{
    if (hover)
        fillRound(r, 6, color::raised);
    const CGFloat x = NSMidX(r), y = NSMidY(r), s = 5;
    const unsigned ink = hover ? color::text : color::muted;
    line(x - s, y - s, x + s, y + s, ink, 1.4);
    line(x + s, y - s, x - s, y + s, ink, 1.4);
}

void drawLogo(CGFloat x, CGFloat y, CGFloat size, unsigned color)
{
    // three rounded bars of an equalizer, the middle one tallest
    const CGFloat bar = size * 0.2, gap = size * 0.2;
    const CGFloat heights[3] = {0.55, 1.0, 0.75};
    for (int i = 0; i < 3; ++i) {
        const CGFloat h = size * heights[i];
        fillRound(NSMakeRect(x + i * (bar + gap), y + size - h, bar, h), bar / 2, color);
    }
}

void drawGear(CGFloat x, CGFloat y, unsigned color)
{
    strokeCircle(x, y, 4.2, color, 1.6);
    for (int tooth = 0; tooth < 8; ++tooth) {
        const CGFloat angle = tooth * M_PI / 4;
        line(x + std::cos(angle) * 6.2, y + std::sin(angle) * 6.2, x + std::cos(angle) * 8.6, y + std::sin(angle) * 8.6, color, 2.0);
    }
}

void drawPower(CGFloat x, CGFloat y, CGFloat radius, unsigned color)
{
    // open ring with a bar at the top
    std::vector<NSPoint> points;
    for (int step = 0; step <= 40; ++step) {
        const CGFloat angle = (60.0 + step * 240.0 / 40) * M_PI / 180;
        points.push_back(NSMakePoint(x + std::sin(angle) * radius, y - std::cos(angle) * radius));
    }
    polyline(points, color, 1.7);
    line(x, y - radius - 1.5, x, y - radius * 0.2, color, 1.7);
}

void drawDots(NSRect r, unsigned color)
{
    for (int i = -1; i <= 1; ++i)
        fillCircle(NSMidX(r) + i * 5.5, NSMidY(r), 1.7, color);
}

namespace {
constexpr float shapeZero = 0.4f;

// Response of one band of each type, 40 points from 20 Hz to 20 kHz, as 0 (top, +12 dB) to 1 (bottom, -18 dB).
const std::vector<float>& filterShape(int type)
{
    static std::array<std::vector<float>, filterCount> shapes;
    type = std::clamp(type, 0, filterCount - 1);
    auto& shape = shapes[static_cast<std::size_t>(type)];
    if (!shape.empty())
        return shape;
    constexpr int points = 40;
    if (type == 7) {
        // all-pass: the level stays flat, the phase turns; drawn as the phase going down
        for (int i = 0; i < points; ++i)
            shape.push_back(static_cast<float>(0.2 + 0.4 * (1 + std::tanh(6.0 * (i / double(points - 1) - 0.5)))));
        return shape;
    }
    const double qualities[filterCount] = {1.2, 0.71, 0.71, 2.0, 0.71, 0.71, 1.4, 0.71, 12, 12};
    opus::Preset preset;
    preset.bands.push_back({1000, 10, qualities[type], type, true});
    std::vector<double> frequencies;
    for (int i = 0; i < points; ++i)
        frequencies.push_back(20 * std::pow(1000.0, i / double(points - 1)));
    for (const double db : opus::responseAt(preset, 48000, frequencies))
        shape.push_back(static_cast<float>((12 - std::clamp(db, -18.0, 12.0)) / 30));
    return shape;
}

NSString* filterBadge(int type)
{
    if (type == 7)
        return @"φ";
    if (type == 8 || type == 9)
        return @"dB";
    return @"";
}
}

void drawShape(NSRect r, int filter, unsigned color, CGFloat alpha)
{
    const auto& shape = filterShape(filter);
    if (shape.size() < 2)
        return;
    fillRound(r, 4, color::window, alpha);     // dark tile: the curve stands out on any background
    const NSRect in = NSInsetRect(r, 3, 3);
    const CGFloat baseline = NSMinY(in) + shapeZero * NSHeight(in);
    line(NSMinX(in), baseline, NSMaxX(in), baseline, color::faint, 1, 0.7 * alpha);
    std::vector<NSPoint> points;
    for (std::size_t i = 0; i < shape.size(); ++i)
        points.push_back(NSMakePoint(NSMinX(in) + NSWidth(in) * i / (shape.size() - 1), NSMinY(in) + shape[i] * NSHeight(in)));
    area(points, baseline, color, 0.22 * alpha);
    polyline(points, color, 1.6, alpha);
    NSString* badge = filterBadge(filter);
    if (badge.length) {
        // in the free top corner: on the left when the right end of the curve is raised
        const CGFloat size = std::max<CGFloat>(7.5, NSHeight(r) * 0.36);
        const bool left = shape.back() < shapeZero - 0.05f;
        text(badge, NSMakeRect(NSMinX(r) + 3, NSMinY(r) + 1, NSWidth(r) - 6, size + 3), size, color::muted,
            left ? Align::Left : Align::Right, NSFontWeightSemibold, alpha);
    }
}

NSImage* shapeImage(int filter, unsigned color)
{
    return [NSImage imageWithSize:NSMakeSize(40, 22) flipped:YES drawingHandler:^BOOL(NSRect r) {
        drawShape(r, filter, color);
        return YES;
    }];
}

NSString* number(double value, int decimals)
{
    const double unit = std::pow(10.0, -decimals);
    if (std::abs(value) < unit / 2)
        value = 0;
    NSString* text = [NSString stringWithFormat:@"%.*f", decimals, value];
    if (decimals > 0) {
        while ([text hasSuffix:@"0"])
            text = [text substringToIndex:text.length - 1];
        if ([text hasSuffix:@"."])
            text = [text substringToIndex:text.length - 1];
    }
    return [text stringByReplacingOccurrencesOfString:@"." withString:@","];
}

bool parseNumber(NSString* string, double& value)
{
    NSString* clean = [[string stringByReplacingOccurrencesOfString:@"," withString:@"."]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    clean = [clean stringByReplacingOccurrencesOfString:@"−" withString:@"-"];
    NSScanner* scanner = [NSScanner scannerWithString:clean];
    double parsed = 0;
    if (![scanner scanDouble:&parsed] || !scanner.isAtEnd || !std::isfinite(parsed))
        return false;
    value = parsed;
    return true;
}

NSString* hzText(double frequency)
{
    if (frequency >= 1000)
        return [number(frequency / 1000, frequency >= 10000 ? 1 : 2) stringByAppendingString:@"k"];
    return number(frequency, frequency < 100 ? 1 : 0);
}

NSString* dbText(double gain)
{
    return [(gain > 0.0001 ? @"+" : @"") stringByAppendingString:number(gain, 1)];
}

NSString* qualityText(const opus::Band& band)
{
    if (band.filter == 8 || band.filter == 9)
        return [number(band.quality, 0) stringByAppendingString:@" dB"];
    return number(band.quality, 2);
}

NSString* filterName(int type)
{
    NSString* const names[filterCount] = {
        @"Pico", @"Passa-baixa", @"Passa-alta", @"Passa-banda", @"Prateleira de graves", @"Prateleira de agudos",
        @"Rejeita-faixa", @"Passa-tudo", @"Prateleira de graves (dB por oitava)", @"Prateleira de agudos (dB por oitava)"
    };
    return type >= 0 && type < filterCount ? names[type] : @"";
}

NSString* filterShortName(int type)
{
    NSString* const names[filterCount] = {@"Pico", @"P-baixa", @"P-alta", @"P-banda", @"Grave", @"Agudo", @"Rejeita", @"P-tudo", @"Grave", @"Agudo"};
    return type >= 0 && type < filterCount ? names[type] : @"";
}

bool filterHasGain(int type)
{
    return type == 0 || type == 4 || type == 5 || type == 8 || type == 9;
}

bool filterHasQuality(int type)
{
    return type != 4 && type != 5;
}

double qualityFor(int type, double current)
{
    if (type == 8 || type == 9)
        return current >= 1 && current <= 48 ? std::round(current) : 12;
    if (current <= 0 || current > 30 || (current >= 2 && current == std::floor(current) && current > 10))
        return 1.41;
    return current;
}

void stepQuality(opus::Band& band, double steps)
{
    if (band.filter == 8 || band.filter == 9)
        band.quality = std::clamp(std::round(band.quality + steps), 1.0, 48.0);
    else if (filterHasQuality(band.filter))
        band.quality = std::clamp(std::round(band.quality * std::pow(1.12, steps) * 100) / 100, 0.1, 30.0);
}

double roundFrequency(double frequency)
{
    if (frequency < 100)
        return std::round(frequency * 10) / 10;
    if (frequency < 1000)
        return std::round(frequency);
    return std::round(frequency / 10) * 10;
}

NSString* hexText(unsigned color)
{
    return [NSString stringWithFormat:@"#%06X", color & 0xFFFFFF];
}

bool parseHex(NSString* string, unsigned& color)
{
    NSString* clean = [[string stringByReplacingOccurrencesOfString:@"#" withString:@""]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (clean.length == 3) {
        unichar c[3] = {[clean characterAtIndex:0], [clean characterAtIndex:1], [clean characterAtIndex:2]};
        clean = [NSString stringWithFormat:@"%C%C%C%C%C%C", c[0], c[0], c[1], c[1], c[2], c[2]];
    }
    if (clean.length != 6)
        return false;
    NSCharacterSet* digits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"];
    if ([clean rangeOfCharacterFromSet:digits.invertedSet].location != NSNotFound)
        return false;
    unsigned value = 0;
    [[NSScanner scannerWithString:clean] scanHexInt:&value];
    color = value & 0xFFFFFF;
    return true;
}
}
