// System Sound for macOS: the main window's content. Same layout and behaviour as the
// Windows window (App/App.cpp): preset row, graph of the bands or of the curve, band table.
#import "MainView.h"

#include <algorithm>
#include <cmath>

using namespace ui;

namespace {
constexpr CGFloat W = 1040, H = 660, captionHeight = 52;
constexpr CGFloat labelColumn = 64, column = 90, addColumn = 46, headerHeight = 30, rowHeight = 34;
constexpr CGFloat tableHeight = headerHeight + 4 * rowHeight + 16;
constexpr double lowestShown = 10, highestShown = 22000, sampleRate = 48000;
constexpr int preampRow = 9;
constexpr int maxBands = static_cast<int>(opus::maxBands);
constexpr int spectrumBands = static_cast<int>(opus::SpectrumMeter::bandCount);

const NSRect presetBox{{20, 64}, {260, 36}};
const NSRect saveButton{{288, 64}, {86, 36}};
const NSRect moreButton{{382, 64}, {36, 36}};
const NSRect preampBox{{426, 64}, {156, 36}};
const NSRect viewBox{{592, 64}, {122, 36}};
const NSRect targetBox{{W - 320, 64}, {300, 36}};

enum Kind { None, PresetBox, Save, More, Preamp, View, Target, BannerAction, BannerClose, Cell, AddColumn, Header, RemoveBand };
enum Section { ToolbarHits, BannerHits, TableHits, Sections };

struct Hit {
    NSRect r;
    int kind;
    int band;
    int row;
};

NSRect box(CGFloat left, CGFloat top, CGFloat right, CGFloat bottom)
{
    return NSMakeRect(left, top, right - left, bottom - top);
}
CGFloat L(NSRect r) { return NSMinX(r); }
CGFloat T(NSRect r) { return NSMinY(r); }
CGFloat R(NSRect r) { return NSMaxX(r); }
CGFloat B(NSRect r) { return NSMaxY(r); }

bool inside(NSRect r, NSPoint p)
{
    return p.x >= NSMinX(r) && p.x < NSMaxX(r) && p.y >= NSMinY(r) && p.y < NSMaxY(r);
}

double centerOf(int band)
{
    return 31.25 * std::pow(2.0, band);
}

float smooth(double t)
{
    t = std::clamp(t, 0.0, 1.0);
    return static_cast<float>(t * t * (3 - 2 * t));
}

std::vector<double> response(const opus::Preset& preset, const std::vector<double>& frequencies)
{
    return opus::responseAt(preset, sampleRate, frequencies);
}

std::vector<double> bandResponse(const opus::Band& band, const std::vector<double>& frequencies)
{
    opus::Preset alone;
    alone.bands.push_back(band);
    return opus::responseAt(alone, sampleRate, frequencies);
}
}

@implementation SSMainView {
    std::vector<Hit> hits[Sections];
    int hoverKind, hoverBand, hoverRow, hoverNode;
    int selected, dragBand, menuBand;
    double range;
    CGFloat tableScroll;
    BOOL curveView;
    std::vector<double> curveFrequencies, curve, nodeLevels, selectedCurve;
    std::array<float, opus::SpectrumMeter::bandCount> shown;
    NSTextField* field;
    int editBand, editRow;
    double wheelRest;
    NSTrackingArea* tracking;
}

- (instancetype)initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        hoverKind = None;
        hoverBand = hoverRow = hoverNode = -1;
        selected = dragBand = menuBand = -1;
        editBand = editRow = -1;
        range = 12;
        shown.fill(0);
        curveView = [NSUserDefaults.standardUserDefaults boolForKey:@"CurveView"];
        _presetName = @"";
        _outputName = @"";
        _bannerText = @"";
        _bannerButton = @"";
        for (int i = 0; i < 260; ++i)
            curveFrequencies.push_back(lowestShown * std::pow(highestShown / lowestShown, i / 259.0));
    }
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

// ---- properties ---------------------------------------------------------------------

- (void)setRunning:(BOOL)running
{
    if (running == _running)
        return;
    _running = running;
    [self setNeedsDisplay:YES];
}

- (void)setModified:(BOOL)modified
{
    if (modified == _modified)
        return;
    _modified = modified;
    [self setNeedsDisplayInRect:NSMakeRect(0, 52, W, 60)];
}

- (void)setPresetName:(NSString*)name
{
    if ([name ?: @"" isEqualToString:_presetName])
        return;
    _presetName = [name ?: @"" copy];
    [self setNeedsDisplayInRect:NSMakeRect(0, 52, W, 60)];
}

- (void)setOutputName:(NSString*)name
{
    if ([name ?: @"" isEqualToString:_outputName])
        return;
    _outputName = [name ?: @"" copy];
    [self setNeedsDisplayInRect:NSMakeRect(0, 52, W, 60)];
}

- (void)setBannerText:(NSString*)text
{
    text = text ?: @"";
    if ([text isEqualToString:_bannerText])
        return;
    if ((text.length > 0) != (_bannerText.length > 0) && field && editRow != preampRow)
        [self endEdit:YES move:0];     // the graph moves under the open cell
    _bannerText = [text copy];
    [self setNeedsDisplay:YES];
}

- (void)setBannerButton:(NSString*)title
{
    if ([title ?: @"" isEqualToString:_bannerButton])
        return;
    _bannerButton = [title ?: @"" copy];
    [self setNeedsDisplay:YES];
}

- (void)setBannerError:(BOOL)error
{
    if (error == _bannerError)
        return;
    _bannerError = error;
    [self setNeedsDisplay:YES];
}

- (int)count
{
    return _preset ? static_cast<int>(_preset->bands.size()) : 0;
}

- (void)presetReplaced
{
    [self endEdit:NO move:0];
    selected = self.count > 0 ? 0 : -1;
    dragBand = hoverNode = -1;
    tableScroll = 0;
    [self recomputeCurve];
    [self updateRange];
    [self setNeedsDisplay:YES];
}

- (void)refresh
{
    if (selected >= self.count)
        selected = self.count - 1;
    if (selected < 0 && self.count > 0)
        selected = 0;
    [self clampScroll];
    [self recomputeCurve];
    [self updateRange];
    [self setNeedsDisplay:YES];
}

- (BOOL)pushSpectrum:(const std::array<float, opus::SpectrumMeter::bandCount>&)levels
{
    bool moved = false;
    for (std::size_t i = 0; i < shown.size(); ++i) {
        const float target = levels[i];
        const float next = target > shown[i] ? shown[i] + (target - shown[i]) * 0.6f : std::max(target, shown[i] * 0.88f - 0.004f);
        if (std::abs(next - shown[i]) > 0.001f)
            moved = true;
        shown[i] = std::max(0.0f, next);
    }
    if (moved)
        [self setNeedsDisplayInRect:self.graphArea];
    return moved;
}

// ---- layout -------------------------------------------------------------------------

- (NSRect)tableArea
{
    return NSMakeRect(20, H - 20 - tableHeight, W - 40, tableHeight);
}

- (NSRect)graphArea
{
    const CGFloat top = 112 + (_bannerText.length ? 52 : 0);
    return box(20, top, W - 20, T(self.tableArea) - 14);
}

- (NSRect)plotArea
{
    const NSRect g = self.graphArea;
    return box(L(g) + 44, T(g) + 16, R(g) - 16, B(g) - 28);
}

- (CGFloat)xOf:(double)frequency
{
    const NSRect p = self.plotArea;
    return L(p) + std::log(frequency / lowestShown) / std::log(highestShown / lowestShown) * NSWidth(p);
}

- (double)frequencyAt:(CGFloat)x
{
    const NSRect p = self.plotArea;
    return lowestShown * std::pow(highestShown / lowestShown, (x - L(p)) / NSWidth(p));
}

- (CGFloat)yOf:(double)db
{
    const NSRect p = self.plotArea;
    return T(p) + (range - db) / (2 * range) * NSHeight(p);
}

- (double)dbAt:(CGFloat)y
{
    const NSRect p = self.plotArea;
    return range - (y - T(p)) / NSHeight(p) * 2 * range;
}

- (NSRect)slotRect:(int)band
{
    const NSRect p = self.plotArea;
    const int count = std::max(1, self.count);
    const CGFloat width = std::min<CGFloat>(88, NSWidth(p) / count);
    const CGFloat left = L(p) + (NSWidth(p) - width * count) / 2 + band * width;
    return box(left, T(p), left + width, B(p));
}

- (NSPoint)nodePoint:(int)band
{
    const NSRect p = self.plotArea;
    const opus::Band& b = _preset->bands[static_cast<std::size_t>(band)];
    if (!curveView) {
        // band view: the point is the height of the band's own gain, in its column
        const NSRect slot = [self slotRect:band];
        const CGFloat y = filterHasGain(b.filter) ? std::clamp([self yOf:b.gain], T(p), B(p)) : [self yOf:0];
        return NSMakePoint(NSMidX(slot), y);
    }
    // curve view: every point sits on the curve, at its band's frequency
    const double level = band < static_cast<int>(nodeLevels.size()) ? nodeLevels[static_cast<std::size_t>(band)] : 0.0;
    return NSMakePoint(std::clamp([self xOf:b.frequency], L(p), R(p)), std::clamp([self yOf:level], T(p), B(p)));
}

- (double)levelAt:(double)frequency without:(int)without
{
    opus::Preset others = *_preset;
    if (without >= 0 && without < static_cast<int>(others.bands.size()))
        others.bands.erase(others.bands.begin() + without);
    return response(others, {frequency})[0];
}

- (double)gainFor:(int)band level:(double)level
{
    // what this band must add at its frequency, divided by how much of its gain shows there
    // (all of it for a peak, about half for a shelf)
    opus::Band probe = _preset->bands[static_cast<std::size_t>(band)];
    probe.gain = 10;
    probe.enabled = true;
    const double share = bandResponse(probe, {probe.frequency})[0] / 10;
    const double needed = level - [self levelAt:probe.frequency without:band];
    const double gain = std::abs(share) > 0.1 ? needed / share : needed;
    return std::round(std::clamp(gain, -gainLimit, gainLimit) * 10) / 10;
}

- (int)nodeAt:(NSPoint)point
{
    if (!_preset)
        return -1;
    if (!curveView) {
        const NSRect p = self.plotArea;
        if (point.y < T(p) - 12 || point.y > B(p) + 12)
            return -1;
        for (int i = 0; i < self.count; ++i) {
            const NSRect slot = [self slotRect:i];
            if (point.x >= L(slot) && point.x < R(slot))
                return i;
        }
        return -1;
    }
    int best = -1;
    CGFloat bestDistance = 13 * 13;
    for (int i = self.count - 1; i >= 0; --i) {
        const NSPoint node = [self nodePoint:i];
        const CGFloat distance = (node.x - point.x) * (node.x - point.x) + (node.y - point.y) * (node.y - point.y);
        if (distance < bestDistance) {
            bestDistance = distance;
            best = i;
        }
    }
    return best;
}

- (CGFloat)contentWidth
{
    const int count = self.count;
    return labelColumn + count * column + (count < maxBands ? addColumn : 0);
}

- (void)clampScroll
{
    const CGFloat visible = NSWidth(self.tableArea) - 8;
    tableScroll = std::clamp<CGFloat>(tableScroll, 0, std::max<CGFloat>(0, self.contentWidth - visible));
}

- (void)showColumn:(int)band
{
    if (band < 0)
        return;
    const CGFloat visible = NSWidth(self.tableArea) - 8 - labelColumn;
    const CGFloat left = band * column, right = left + column;
    if (left < tableScroll)
        tableScroll = left;
    else if (right > tableScroll + visible)
        tableScroll = right - visible + (band == self.count - 1 ? addColumn : 0);
    [self clampScroll];
}

- (NSRect)cellRect:(int)band row:(int)row
{
    const NSRect t = self.tableArea;
    const CGFloat x = L(t) + labelColumn + band * column - tableScroll;
    const CGFloat y = T(t) + headerHeight + row * rowHeight;
    return NSMakeRect(x + 3, y + 3, column - 10, rowHeight - 6);
}

- (BOOL)applicable:(const opus::Band&)band row:(int)row
{
    if (row == 1)
        return filterHasGain(band.filter);
    if (row == 2)
        return filterHasQuality(band.filter);
    return YES;
}

// ---- values -------------------------------------------------------------------------

- (void)recomputeCurve
{
    if (!_preset)
        return;
    curve = response(*_preset, curveFrequencies);     // the equalizer alone; the preamp is shown apart
    std::vector<double> frequencies;
    for (const auto& band : _preset->bands)
        frequencies.push_back(band.frequency);
    nodeLevels = frequencies.empty() ? std::vector<double>{} : response(*_preset, frequencies);
    if (selected >= 0 && selected < self.count && _preset->bands[static_cast<std::size_t>(selected)].enabled)
        selectedCurve = bandResponse(_preset->bands[static_cast<std::size_t>(selected)], curveFrequencies);
    else
        selectedCurve.clear();
}

- (void)updateRange
{
    if (!_preset)
        return;
    double highest = 0;
    for (const auto& band : _preset->bands)
        if (band.enabled && filterHasGain(band.filter))
            highest = std::max(highest, std::abs(band.gain));
    for (double value : curve)
        highest = std::max(highest, std::abs(value));
    range = 30;
    for (double r : {12.0, 18.0, 24.0, 30.0})
        if (highest + 1 <= r) {
            range = r;
            break;
        }
    [self setNeedsDisplay:YES];
}

- (void)changed:(BOOL)finished
{
    [self recomputeCurve];
    if (finished)
        [self updateRange];
    [self setNeedsDisplay:YES];
    [self.delegate mainChanged:finished];
}

- (void)select:(int)band
{
    if (band < 0 || band >= self.count)
        band = self.count == 0 ? -1 : std::clamp(band, 0, self.count - 1);
    if (band != selected) {
        selected = band;
        [self recomputeCurve];
        [self showColumn:band];
        [self setNeedsDisplay:YES];
    }
}

- (void)addBand:(double)frequency gain:(double)gain
{
    if (!_preset || self.count >= maxBands)
        return;
    if (frequency <= 0) {
        // the middle of the widest free stretch of the spectrum
        std::vector<double> points{20.0, 20000.0};
        for (const auto& band : _preset->bands)
            points.push_back(std::clamp(band.frequency, 20.0, 20000.0));
        std::sort(points.begin(), points.end());
        double widest = 0;
        frequency = 1000;
        for (std::size_t i = 1; i < points.size(); ++i) {
            const double gap = std::log(points[i] / points[i - 1]);
            if (gap > widest) {
                widest = gap;
                frequency = std::sqrt(points[i] * points[i - 1]);
            }
        }
    }
    opus::Band band;
    band.frequency = roundFrequency(std::clamp(frequency, minFrequency, maxFrequency));
    band.gain = std::round(std::clamp(gain, -gainLimit, gainLimit) * 10) / 10;
    _preset->bands.push_back(band);
    selected = -2;
    [self select:self.count - 1];
    [self changed:YES];
}

- (void)removeBand:(int)band
{
    if (!_preset || band < 0 || band >= self.count)
        return;
    [self endEdit:NO move:0];
    _preset->bands.erase(_preset->bands.begin() + band);
    selected = -2;
    [self select:std::min(band, self.count - 1)];
    [self clampScroll];
    [self changed:YES];
}

- (void)applyValue:(double)value band:(int)band row:(int)row
{
    if (row == preampRow) {
        _preset->preamp = std::round(std::clamp(value, -gainLimit, gainLimit) * 10) / 10;
    } else {
        if (band < 0 || band >= self.count)
            return;
        opus::Band& b = _preset->bands[static_cast<std::size_t>(band)];
        if (row == 0)
            b.frequency = std::clamp(value, minFrequency, maxFrequency);
        else if (row == 1)
            b.gain = std::round(std::clamp(value, -gainLimit, gainLimit) * 100) / 100;
        else if (row == 2)
            b.quality = (b.filter == 8 || b.filter == 9) ? std::clamp(std::round(value), 1.0, 48.0) : std::clamp(value, 0.05, 30.0);
    }
    [self changed:YES];
}

// ---- editing ------------------------------------------------------------------------

- (void)beginEdit:(int)band row:(int)row
{
    [self endEdit:YES move:0];
    if (!_preset)
        return;
    NSRect r;
    NSString* value;
    NSTextAlignment alignment = NSTextAlignmentCenter;
    if (row == preampRow) {
        r = box(L(preampBox) + 70, T(preampBox) + 4, R(preampBox) - 34, B(preampBox) - 4);
        value = number(_preset->preamp, 1);
        alignment = NSTextAlignmentRight;
    } else {
        if (band < 0 || band >= self.count || row < 0 || row > 2 || ![self applicable:_preset->bands[static_cast<std::size_t>(band)] row:row])
            return;
        [self select:band];
        [self showColumn:band];
        r = [self cellRect:band row:row];
        const opus::Band& b = _preset->bands[static_cast<std::size_t>(band)];
        value = number(row == 0 ? b.frequency : row == 1 ? b.gain : b.quality, row == 0 ? 1 : 2);
    }
    field = [[NSTextField alloc] initWithFrame:NSMakeRect(NSMinX(r) + 6, NSMidY(r) - 9, NSWidth(r) - 12, 18)];
    field.bezeled = NO;
    field.bordered = NO;
    field.drawsBackground = NO;
    field.focusRingType = NSFocusRingTypeNone;
    field.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
    field.textColor = rgb(color::text);
    field.alignment = alignment;
    field.stringValue = value;
    field.delegate = self;
    field.cell.scrollable = YES;
    editBand = band;
    editRow = row;
    [self addSubview:field];
    [self.window makeFirstResponder:field];
    if (NSText* editor = field.currentEditor) {
        [editor selectAll:nil];
        if ([editor isKindOfClass:NSTextView.class])
            ((NSTextView*)editor).insertionPointColor = rgb(accent);
    }
    [self setNeedsDisplay:YES];
}

- (void)endEdit:(BOOL)commit move:(int)move
{
    if (!field)
        return;
    NSTextField* closing = field;
    field = nil;
    const int band = editBand, row = editRow;
    editBand = editRow = -1;
    [self.window makeFirstResponder:self];
    NSString* text = closing.stringValue;
    [closing removeFromSuperview];
    double value;
    if (commit && parseNumber(text, value))
        [self applyValue:value band:band row:row];
    if (move && row != preampRow && self.count > 0) {
        const int count = self.count;
        int b = band, r = row;
        for (int tries = 0; tries < count * 3; ++tries) {
            b += move;
            if (b >= count) {
                b = 0;
                r = (r + 1) % 3;
            } else if (b < 0) {
                b = count - 1;
                r = (r + 2) % 3;
            }
            if ([self applicable:_preset->bands[static_cast<std::size_t>(b)] row:r]) {
                [self beginEdit:b row:r];
                return;
            }
        }
    }
    [self setNeedsDisplay:YES];
}

- (void)endEditing
{
    [self endEdit:YES move:0];
}

- (BOOL)control:(NSControl*)control textView:(NSTextView*)textView doCommandBySelector:(SEL)command
{
    if (control != field)
        return NO;
    if (command == @selector(insertNewline:))
        [self endEdit:YES move:0];
    else if (command == @selector(cancelOperation:))
        [self endEdit:NO move:0];
    else if (command == @selector(insertTab:))
        [self endEdit:YES move:1];
    else if (command == @selector(insertBacktab:))
        [self endEdit:YES move:-1];
    else
        return NO;
    return YES;
}

- (void)controlTextDidEndEditing:(NSNotification*)note
{
    if (note.object == field)
        [self endEdit:YES move:0];
}

// ---- drawing ------------------------------------------------------------------------

- (void)drawRect:(NSRect)dirty
{
    fillRect(self.bounds, color::window);
    drawLogo(86, 17, 18, accent);
    text(@"System Sound", NSMakeRect(114, 0, 300, captionHeight), 14.5, color::text, Align::Left, NSFontWeightSemibold);
    if (!_preset)
        return;
    if ([self needsToDrawRect:NSMakeRect(0, 60, W, 46)])
        [self drawToolbar];
    if ([self needsToDrawRect:NSMakeRect(0, 108, W, 50)])
        [self drawBanner];
    if ([self needsToDrawRect:self.graphArea]) {
        fillRound(self.graphArea, 10, color::surface);
        if (curveView)
            [self drawCurve];
        else
            [self drawSlots];
    }
    if ([self needsToDrawRect:self.tableArea])
        [self drawTable];
}

- (BOOL)isHover:(int)kind band:(int)band row:(int)row
{
    return hoverKind == kind && hoverBand == band && hoverRow == row;
}

- (BOOL)isHover:(int)kind
{
    return hoverKind == kind;
}

- (void)drawToolbar
{
    auto& list = hits[ToolbarHits];
    list.clear();
    const opus::Preset& preset = *_preset;
    const bool unnamed = _presetName.length == 0;
    drawDropdown(presetBox, unnamed ? @"Sem preset salvo" : _presetName, [self isHover:PresetBox], unnamed);
    if (_modified)
        fillCircle(R(presetBox) - 34, NSMidY(presetBox), 3.5, color::warning);
    list.push_back({presetBox, PresetBox, -1, -1});

    const bool canSave = unnamed || _modified;
    drawButton(saveButton, @"Salvar", _modified ? ButtonKind::Primary : ButtonKind::Secondary, [self isHover:Save] && canSave, canSave);
    if (canSave)
        list.push_back({saveButton, Save, -1, -1});

    fillRound(moreButton, 7, [self isHover:More] ? color::hover : color::raised);
    drawDots(moreButton, color::text);
    list.push_back({moreButton, More, -1, -1});

    const bool editingPreamp = field && editRow == preampRow;
    fillRound(preampBox, 7, editingPreamp ? color::raised : ([self isHover:Preamp] ? color::hover : color::raised));
    if (editingPreamp)
        strokeRound(preampBox, 7, accent, 1.2, 0.8);
    text(@"Pré-amp.", NSMakeRect(L(preampBox) + 12, T(preampBox), 70, 36), 12.5, color::muted);
    if (!editingPreamp)
        text(dbText(preset.preamp), box(L(preampBox) + 70, T(preampBox), R(preampBox) - 34, B(preampBox)), 13,
            preset.preamp > 0 ? color::warning : color::text, Align::Right, NSFontWeightSemibold);
    text(@"dB", box(R(preampBox) - 30, T(preampBox), R(preampBox) - 10, B(preampBox)), 12.5, color::muted, Align::Right);
    list.push_back({preampBox, Preamp, -1, -1});

    // band view or curve view
    fillRound(viewBox, 7, color::raised);
    NSString* views[2] = {@"Faixas", @"Curva"};
    for (int i = 0; i < 2; ++i) {
        const NSRect half = NSMakeRect(L(viewBox) + 3 + i * 58, T(viewBox) + 3, 58, 30);
        const bool current = (i == 1) == static_cast<bool>(curveView);
        if (current)
            fillRound(half, 5, color::hover);
        else if ([self isHover:View band:i row:-1])
            fillRound(half, 5, color::hover, 0.5);
        text(views[i], half, 12.5, current ? color::text : color::muted, Align::Center, current ? NSFontWeightSemibold : NSFontWeightRegular);
        list.push_back({half, View, i, -1});
    }

    drawDropdown(targetBox, [@"Saída: " stringByAppendingString:_outputName.length ? _outputName : @"—"], [self isHover:Target]);
    list.push_back({targetBox, Target, -1, -1});
}

- (void)drawBanner
{
    auto& list = hits[BannerHits];
    list.clear();
    if (!_bannerText.length)
        return;
    const NSRect r = NSMakeRect(20, 112, W - 40, 42);
    const unsigned tone = _bannerError ? color::warning : accent;
    fillRound(r, 9, blend(color::window, tone, 0.13));
    fillCircle(L(r) + 18, T(r) + 21, 4, tone);
    const bool action = _bannerButton.length > 0;
    const bool closable = !_bannerError;
    CGFloat right = R(r) - 16;
    if (closable) {
        const NSRect close = NSMakeRect(R(r) - 38, T(r) + 7, 28, 28);
        drawCloseGlyph(close, [self isHover:BannerClose]);
        list.push_back({close, BannerClose, -1, -1});
        right = L(close) - 6;
    }
    if (action) {
        const CGFloat width = std::max<CGFloat>(110, textWidth(_bannerButton, 13, NSFontWeightSemibold) + 28);
        const NSRect button = NSMakeRect(right - width + (closable ? 0 : 8), T(r) + 6, width, 30);
        drawButton(button, _bannerButton, ButtonKind::Primary, [self isHover:BannerAction]);
        list.push_back({button, BannerAction, -1, -1});
        right = L(button) - 12;
    }
    text(_bannerText, box(L(r) + 32, T(r), right, B(r)), 13, color::text);
}

- (void)drawLevelGrid
{
    const NSRect g = self.graphArea, p = self.plotArea;
    const int step = range <= 18 ? 6 : (range == 24 ? 12 : 10);
    for (int db = -static_cast<int>(range); db <= static_cast<int>(range); db += step) {
        const CGFloat y = [self yOf:db];
        line(L(p), y, R(p), y, db == 0 ? 0x3A3F46 : color::line, 1, db == 0 ? 1.0 : 0.7);
        text([NSString stringWithFormat:@"%@%d", db > 0 ? @"+" : @"", db], NSMakeRect(L(g) + 4, y - 9, 34, 18), 11, color::faint, Align::Right);
    }
}

- (BOOL)soundShown
{
    if (!self.window.isVisible || !(self.window.occlusionState & NSWindowOcclusionStateVisible))
        return NO;
    return std::any_of(shown.begin(), shown.end(), [](float v) { return v > 0.01f; });
}

// Reading of the band under the pointer, above (or below) its point.
- (void)drawReading:(int)band
{
    if (band < 0 || band >= self.count)
        return;
    const NSRect p = self.plotArea;
    const opus::Band& b = _preset->bands[static_cast<std::size_t>(band)];
    NSString* reading = [hzText(b.frequency) stringByAppendingString:@" Hz"];
    if (filterHasGain(b.filter))
        reading = [reading stringByAppendingFormat:@"   %@ dB", dbText(b.gain)];
    if (curveView && filterHasQuality(b.filter))
        reading = [reading stringByAppendingFormat:@"   %@%@", (b.filter == 8 || b.filter == 9) ? @"" : @"Q ", qualityText(b)];
    else if (!curveView && !filterHasGain(b.filter))
        reading = [reading stringByAppendingFormat:@"   %@", filterName(b.filter)];
    const CGFloat width = textWidth(reading, 12) + 20;
    const NSPoint point = [self nodePoint:band];
    const CGFloat left = std::clamp(point.x - width / 2, L(p), R(p) - width);
    CGFloat top = point.y - (curveView ? 44 : 40);
    if (top < T(p))
        top = point.y + (curveView ? 18 : 16);
    const NSRect tip = NSMakeRect(left, top, width, 24);
    fillRound(tip, 6, color::raised, 0.95);
    text(reading, tip, 12, color::text, Align::Center);
}

- (void)drawNode:(int)band ink:(unsigned)ink
{
    const opus::Band& b = _preset->bands[static_cast<std::size_t>(band)];
    const NSPoint point = [self nodePoint:band];
    const bool hot = hoverNode == band || dragBand == band;
    const CGFloat radius = (band == selected ? 9.5 : 8.5) + (hot ? 1.0 : 0.0);
    unsigned fill = color::window, edge = ink, label = color::text;
    if (!b.enabled) {
        edge = color::faint;
        label = color::faint;
    } else if (band == selected) {
        fill = ink;
        label = 0x0B0C0E;
    }
    fillCircle(point.x, point.y, radius, fill);
    strokeCircle(point.x, point.y, radius, edge, 1.8);
    text([NSString stringWithFormat:@"%d", band + 1], NSMakeRect(point.x - 14, point.y - 10, 28, 20), 10, label, Align::Center, NSFontWeightSemibold);
}

- (void)drawCurve
{
    const NSRect p = self.plotArea;

    // frequency grid
    for (double decade = 10; decade <= 10000; decade *= 10) {
        for (int digit = 1; digit <= 9; ++digit) {
            const double f = decade * digit;
            if (f < lowestShown || f > highestShown)
                continue;
            const bool major = digit == 1 || digit == 2 || digit == 5;
            const CGFloat x = [self xOf:f];
            line(x, T(p), x, B(p), color::line, 1, major ? 0.9 : 0.4);
            if (major)
                text(f >= 1000 ? [number(f / 1000, 0) stringByAppendingString:@"k"] : number(f, 0), NSMakeRect(x - 24, B(p) + 6, 48, 18), 11,
                    color::faint, Align::Center);
        }
    }
    [self drawLevelGrid];

    // what plays now: measured from 31 Hz to 16 kHz; beyond that the level fades smoothly to the edges
    if ([self soundShown]) {
        const CGFloat height = NSHeight(p) * 0.85;
        std::vector<NSPoint> points;
        constexpr int fadeSteps = 8;
        const double first = centerOf(0), last = centerOf(spectrumBands - 1);
        for (int i = 0; i < fadeSteps; ++i) {
            const double t = i / double(fadeSteps);
            points.push_back(NSMakePoint([self xOf:lowestShown * std::pow(first / lowestShown, t)], B(p) - shown.front() * smooth(t) * height));
        }
        for (int i = 0; i < spectrumBands; ++i)
            points.push_back(NSMakePoint([self xOf:centerOf(i)], B(p) - shown[static_cast<std::size_t>(i)] * height));
        for (int i = 1; i <= fadeSteps; ++i) {
            const double t = i / double(fadeSteps);
            points.push_back(NSMakePoint([self xOf:last * std::pow(highestShown / last, t)], B(p) - shown.back() * smooth(1 - t) * height));
        }
        area(points, B(p), accent, 0.07);
        polyline(points, accent, 1.2, 0.22);
    }

    // response
    const unsigned ink = _running ? accent : color::faint;
    const CGFloat zero = [self yOf:0];
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(p);
    if (!selectedCurve.empty() && _running) {
        std::vector<NSPoint> points;
        for (std::size_t i = 0; i < curveFrequencies.size() && i < selectedCurve.size(); ++i)
            points.push_back(NSMakePoint([self xOf:curveFrequencies[i]], [self yOf:selectedCurve[i]]));
        area(points, zero, 0xFFFFFF, 0.05);
        polyline(points, 0xFFFFFF, 1.2, 0.35);
    }
    std::vector<NSPoint> points;
    for (std::size_t i = 0; i < curveFrequencies.size() && i < curve.size(); ++i)
        points.push_back(NSMakePoint([self xOf:curveFrequencies[i]], [self yOf:curve[i]]));
    area(points, zero, ink, 0.12);
    polyline(points, ink, 2.2);
    [NSGraphicsContext restoreGraphicsState];

    for (int i = 0; i < self.count; ++i)
        [self drawNode:i ink:ink];
    [self drawReading:dragBand >= 0 ? dragBand : hoverNode];

    if (!_running)
        text(@"Equalizador desligado", box(L(p), T(p), R(p) - 8, T(p) + 22), 12.5, color::muted, Align::Right);
    else if (self.count == 0)
        text(@"Dê um clique duplo no gráfico para criar uma banda", p, 13, color::muted, Align::Center);
}

- (void)drawSlots
{
    const NSRect p = self.plotArea;
    const int count = self.count;
    const unsigned ink = _running ? accent : color::faint;
    const CGFloat zero = [self yOf:0];
    [self drawLevelGrid];
    if (count == 0) {
        text(@"Dê um clique duplo para criar uma banda", p, 13, color::muted, Align::Center);
        return;
    }

    // the selected and hovered columns
    for (int i = 0; i < count; ++i) {
        const NSRect slot = [self slotRect:i];
        if (i == selected || hoverNode == i || dragBand == i)
            fillRound(box(L(slot) + 2, T(slot) - 8, R(slot) - 2, B(slot) + 8), 7, color::raised, i == selected ? 0.9 : 0.5);
    }

    // what plays now, laid out under the columns: each column shows the sound at its band's frequency
    if ([self soundShown]) {
        const double first = centerOf(0), last = centerOf(spectrumBands - 1);
        const auto playing = [&](double f) -> float {
            if (f <= first)
                return f <= lowestShown ? 0.0f : shown.front() * smooth(std::log(f / lowestShown) / std::log(first / lowestShown));
            if (f >= last)
                return f >= highestShown ? 0.0f : shown.back() * smooth(std::log(highestShown / f) / std::log(highestShown / last));
            const double position = std::log(f / first) / std::log(last / first) * (spectrumBands - 1);
            const int below = std::min(static_cast<int>(position), spectrumBands - 2);
            const float t = static_cast<float>(position - below);
            return shown[static_cast<std::size_t>(below)] * (1 - t) + shown[static_cast<std::size_t>(below) + 1] * t;
        };
        // frequency under a point of the graph: log steps from one column to the next, carried on past the ends
        std::vector<CGFloat> centers;
        for (int i = 0; i < count; ++i)
            centers.push_back(NSMidX([self slotRect:i]));
        const CGFloat slotWidth = NSWidth([self slotRect:0]);
        const auto logOf = [&](int i) { return std::log(std::clamp(_preset->bands[static_cast<std::size_t>(i)].frequency, lowestShown, highestShown)); };
        const auto frequencyUnder = [&](CGFloat x) {
            if (count == 1)
                return std::exp(logOf(0) + (x - centers[0]) / slotWidth * std::log(2.0));
            int i = 0;
            if (x >= centers.back())
                i = count - 2;
            else
                while (i + 2 < count && x >= centers[static_cast<std::size_t>(i) + 1])
                    ++i;
            double perPixel = (logOf(i + 1) - logOf(i)) / (centers[static_cast<std::size_t>(i) + 1] - centers[static_cast<std::size_t>(i)]);
            if ((x < centers.front() || x > centers.back()) && perPixel <= 0)
                perPixel = std::log(2.0) / slotWidth;
            return std::exp(logOf(i) + (x - centers[static_cast<std::size_t>(i)]) * perPixel);
        };
        const CGFloat height = NSHeight(p) * 0.85;
        std::vector<NSPoint> points;
        constexpr int steps = 240;
        for (int k = 0; k <= steps; ++k) {
            const CGFloat x = L(p) + NSWidth(p) * k / steps;
            points.push_back(NSMakePoint(x, B(p) - playing(frequencyUnder(x)) * height));
        }
        area(points, B(p), accent, 0.07);
        polyline(points, accent, 1.2, 0.22);
    }

    std::vector<NSPoint> knobs;
    for (int i = 0; i < count; ++i) {
        const opus::Band& band = _preset->bands[static_cast<std::size_t>(i)];
        const NSRect slot = [self slotRect:i];
        const CGFloat x = NSMidX(slot);
        line(x, T(p), x, B(p), color::line, 2, 0.9);
        const bool gain = filterHasGain(band.filter);
        const CGFloat y = gain ? std::clamp([self yOf:band.gain], T(p), B(p)) : zero;
        if (gain && band.enabled && std::abs(y - zero) > 0.5)
            fillRound(box(x - 2, std::min(y, zero), x + 2, std::max(y, zero)), 2, ink, 0.85);
        knobs.push_back(NSMakePoint(x, band.enabled ? y : zero));
        text(hzText(band.frequency), box(L(slot) - 4, B(p) + 6, R(slot) + 4, B(p) + 24), 10.5, i == selected ? color::text : color::faint, Align::Center);
    }

    // smooth line through the bands: eased from one to the next, never beyond either
    if (knobs.size() >= 2) {
        std::vector<NSPoint> path;
        for (std::size_t i = 0; i + 1 < knobs.size(); ++i) {
            const NSPoint a = knobs[i], b = knobs[i + 1];
            for (int k = 0; k < 12; ++k) {
                const CGFloat t = k / 12.0, eased = t * t * (3 - 2 * t);
                path.push_back(NSMakePoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * eased));
            }
        }
        path.push_back(knobs.back());
        area(path, zero, ink, 0.08);
        polyline(path, ink, 1.6, 0.55);
    }

    // the handles: a numbered point for gain filters, the filter's picture for the others
    for (int i = 0; i < count; ++i) {
        const opus::Band& band = _preset->bands[static_cast<std::size_t>(i)];
        if (filterHasGain(band.filter)) {
            [self drawNode:i ink:ink];
        } else {
            const NSPoint point = [self nodePoint:i];
            drawShape(NSMakeRect(point.x - 13, point.y - 9, 26, 18), band.filter, band.enabled ? ink : color::faint);
        }
    }
    [self drawReading:dragBand >= 0 ? dragBand : hoverNode];
    if (!_running)
        text(@"Equalizador desligado", box(L(p), T(p) - 14, R(p) - 8, T(p) + 6), 12.5, color::muted, Align::Right);
}

- (void)drawTable
{
    auto& list = hits[TableHits];
    list.clear();
    const NSRect t = self.tableArea;
    fillRound(t, 10, color::surface);
    NSString* labels[4] = {@"Hz", @"dB", @"Q", @"Filtro"};
    text(@"Banda", NSMakeRect(L(t) + 16, T(t) + 4, labelColumn - 16, headerHeight), 12, color::faint);
    for (int row = 0; row < 4; ++row)
        text(labels[row], NSMakeRect(L(t) + 16, T(t) + headerHeight + row * rowHeight, labelColumn - 16, rowHeight), 12.5, color::muted);

    const NSRect clip = box(L(t) + labelColumn, T(t), R(t) - 8, B(t));
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(clip);
    const int count = self.count;
    for (int i = 0; i < count; ++i) {
        const opus::Band& band = _preset->bands[static_cast<std::size_t>(i)];
        const CGFloat x = L(t) + labelColumn + i * column - tableScroll;
        if (x + column < L(clip) || x > R(clip))
            continue;
        if (i == selected)
            fillRound(NSMakeRect(x, T(t) + 5, column - 4, headerHeight + 4 * rowHeight - 2), 8, color::raised);
        const NSRect header = NSMakeRect(x, T(t) + 5, column - 4, headerHeight - 2);
        const bool hoverHeader = hoverBand == i && (hoverKind == Header || hoverKind == RemoveBand);
        const unsigned dim = band.enabled ? color::text : color::faint;
        text([NSString stringWithFormat:@"%d%@", i + 1, band.enabled ? @"" : @"  (desl.)"], NSMakeRect(x + 8, T(header), column - 30, headerHeight - 2), 12,
            i == selected ? accent : (band.enabled ? color::muted : color::faint), Align::Left, NSFontWeightSemibold);
        list.push_back({header, Header, i, -1});
        if (hoverHeader) {
            const NSRect remove = NSMakeRect(x + column - 26, T(header) + 4, 20, 20);
            if ([self isHover:RemoveBand band:i row:-1])
                fillRound(remove, 5, color::hover);
            line(L(remove) + 6, T(remove) + 6, R(remove) - 6, B(remove) - 6, color::muted, 1.3);
            line(R(remove) - 6, T(remove) + 6, L(remove) + 6, B(remove) - 6, color::muted, 1.3);
            list.push_back({remove, RemoveBand, i, -1});
        }
        for (int row = 0; row < 4; ++row) {
            const NSRect cell = [self cellRect:i row:row];
            const bool usable = [self applicable:band row:row];
            if (field && editBand == i && editRow == row) {
                fillRound(cell, 6, color::window);
                strokeRound(cell, 6, accent, 1.2, 0.9);
                continue;
            }
            if (usable && [self isHover:Cell band:i row:row])
                fillRound(cell, 6, color::hover);
            if (row == 3) {
                // picture of the filter and its short name
                drawShape(box(L(cell) + 3, T(cell) + 2, L(cell) + 33, B(cell) - 2), band.filter, band.enabled ? accent : color::faint);
                text(filterShortName(band.filter), box(L(cell) + 37, T(cell), R(cell) - 2, B(cell)), 12, dim);
            } else {
                NSString* value = row == 0 ? hzText(band.frequency) : !usable ? @"—" : row == 1 ? dbText(band.gain) : qualityText(band);
                text(value, box(L(cell) + 4, T(cell), R(cell) - 4, B(cell)), 13, usable ? dim : color::faint, Align::Center);
            }
            if (usable)
                list.push_back({cell, Cell, i, row});
        }
    }
    if (count < maxBands) {
        const CGFloat x = L(t) + labelColumn + count * column - tableScroll;
        const NSRect add = NSMakeRect(x, T(t) + 5, addColumn - 6, headerHeight + 4 * rowHeight - 2);
        const bool hover = [self isHover:AddColumn];
        if (hover)
            fillRound(add, 8, color::raised);
        const unsigned ink = hover ? color::text : color::muted;
        line(NSMidX(add) - 6, NSMidY(add), NSMidX(add) + 6, NSMidY(add), ink, 1.6);
        line(NSMidX(add), NSMidY(add) - 6, NSMidX(add), NSMidY(add) + 6, ink, 1.6);
        list.push_back({add, AddColumn, -1, -1});
    }
    [NSGraphicsContext restoreGraphicsState];

    // keep only what is inside the visible part of the table
    std::erase_if(list, [&](const Hit& hit) { return !NSIntersectsRect(hit.r, clip); });
    for (auto& hit : list)
        hit.r = NSIntersectionRect(hit.r, clip);

    const CGFloat visible = NSWidth(clip);
    const CGFloat content = self.contentWidth - labelColumn;
    if (content > visible) {
        const CGFloat thumb = std::max<CGFloat>(40, visible * visible / content);
        const CGFloat offset = (visible - thumb) * (tableScroll / (content - visible));
        fillRound(NSMakeRect(L(clip) + offset, B(t) - 7, thumb, 4), 2, color::hover);
    }
}

// ---- menus --------------------------------------------------------------------------

- (void)openFilterMenu:(int)band at:(NSRect)r
{
    if (band < 0 || band >= self.count)
        return;
    menuBand = band;
    NSMenu* menu = [[NSMenu alloc] init];
    menu.autoenablesItems = NO;
    for (int type = 0; type < filterCount; ++type) {
        NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:filterName(type) action:@selector(chooseFilter:) keyEquivalent:@""];
        item.target = self;
        item.tag = type;
        item.image = shapeImage(type, accent);
        item.state = _preset->bands[static_cast<std::size_t>(band)].filter == type ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:item];
    }
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(L(r), B(r) + 4) inView:self];
}

- (void)chooseFilter:(NSMenuItem*)item
{
    if (menuBand < 0 || menuBand >= self.count)
        return;
    opus::Band& b = _preset->bands[static_cast<std::size_t>(menuBand)];
    const int type = static_cast<int>(item.tag);
    if (type != b.filter) {
        b.filter = type;
        b.quality = qualityFor(type, b.quality);
        [self changed:YES];
    }
}

- (void)openBandMenu:(int)band event:(NSEvent*)event
{
    if (band < 0 || band >= self.count)
        return;
    [self select:band];
    menuBand = band;
    const opus::Band& b = _preset->bands[static_cast<std::size_t>(band)];
    NSMenu* menu = [[NSMenu alloc] init];
    menu.autoenablesItems = NO;
    const auto add = [&](NSString* title, int tag, bool enabled, bool checked) {
        NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title action:@selector(bandAction:) keyEquivalent:@""];
        item.target = self;
        item.tag = tag;
        item.enabled = enabled;
        item.state = checked ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:item];
    };
    add(@"Ativada", 1, true, b.enabled);
    add(@"Zerar ganho", 2, filterHasGain(b.filter) && b.gain != 0, false);
    add(@"Duplicar", 3, self.count < maxBands, false);
    [menu addItem:NSMenuItem.separatorItem];
    add(@"Remover banda", 4, true, false);
    [NSMenu popUpContextMenu:menu withEvent:event forView:self];
}

- (void)bandAction:(NSMenuItem*)item
{
    const int band = menuBand;
    if (band < 0 || band >= self.count)
        return;
    switch (item.tag) {
    case 1:
        _preset->bands[static_cast<std::size_t>(band)].enabled = !_preset->bands[static_cast<std::size_t>(band)].enabled;
        [self changed:YES];
        break;
    case 2:
        _preset->bands[static_cast<std::size_t>(band)].gain = 0;
        [self changed:YES];
        break;
    case 3: {
        const opus::Band copy = _preset->bands[static_cast<std::size_t>(band)];
        _preset->bands.push_back(copy);
        selected = -2;
        [self select:self.count - 1];
        [self changed:YES];
        break;
    }
    case 4:
        [self removeBand:band];
        break;
    }
}

// ---- mouse and keys -----------------------------------------------------------------

- (void)updateTrackingAreas
{
    if (tracking)
        [self removeTrackingArea:tracking];
    tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                            options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow |
                                                    NSTrackingInVisibleRect | NSTrackingCursorUpdate
                                              owner:self
                                           userInfo:nil];
    [self addTrackingArea:tracking];
    [super updateTrackingAreas];
}

- (NSPoint)pointOf:(NSEvent*)event
{
    return [self convertPoint:event.locationInWindow fromView:nil];
}

- (const Hit*)hitAt:(NSPoint)point
{
    for (int section = Sections - 1; section >= 0; --section)
        for (auto it = hits[section].rbegin(); it != hits[section].rend(); ++it)
            if (inside(it->r, point))
                return &*it;
    return nullptr;
}

- (void)updateCursor
{
    if (hoverNode >= 0 || dragBand >= 0)
        [(curveView ? (dragBand >= 0 ? NSCursor.closedHandCursor : NSCursor.openHandCursor) : NSCursor.resizeUpDownCursor) set];
    else
        [NSCursor.arrowCursor set];
}

- (void)cursorUpdate:(NSEvent*)event
{
    [self updateCursor];
}

- (void)hoverAt:(NSPoint)point
{
    const Hit* hit = [self hitAt:point];
    const int kind = hit ? hit->kind : None, band = hit ? hit->band : -1, row = hit ? hit->row : -1;
    const int node = !hit && _preset && inside(self.plotArea, point) ? [self nodeAt:point] : -1;
    if (kind != hoverKind || band != hoverBand || row != hoverRow || node != hoverNode) {
        hoverKind = kind;
        hoverBand = band;
        hoverRow = row;
        hoverNode = node;
        [self setNeedsDisplay:YES];
    }
    [self updateCursor];
}

- (void)mouseMoved:(NSEvent*)event
{
    [self hoverAt:[self pointOf:event]];
}

- (void)mouseExited:(NSEvent*)event
{
    if (hoverKind != None || hoverNode >= 0) {
        hoverKind = None;
        hoverBand = hoverRow = hoverNode = -1;
        [self setNeedsDisplay:YES];
    }
    if (dragBand < 0)
        [NSCursor.arrowCursor set];
}

- (void)click:(Hit)hit
{
    switch (hit.kind) {
    case PresetBox:
        [self.delegate mainPresetMenu:hit.r];
        break;
    case Save:
        [self.delegate mainSave];
        break;
    case More:
        [self.delegate mainMoreMenu:hit.r];
        break;
    case Preamp:
        [self beginEdit:-1 row:preampRow];
        break;
    case View:
        if ((hit.band == 1) != static_cast<bool>(curveView)) {
            curveView = hit.band == 1;
            [NSUserDefaults.standardUserDefaults setBool:curveView forKey:@"CurveView"];
            hoverNode = -1;
            [self setNeedsDisplay:YES];
        }
        break;
    case Target:
        [self.delegate mainOutputMenu:hit.r];
        break;
    case BannerAction:
        [self.delegate mainBannerAction];
        break;
    case BannerClose:
        [self.delegate mainBannerClose];
        break;
    case Cell:
        [self select:hit.band];
        if (hit.row == 3)
            [self openFilterMenu:hit.band at:hit.r];
        else
            [self beginEdit:hit.band row:hit.row];
        break;
    case AddColumn:
        [self addBand:0 gain:0];
        break;
    case Header:
        [self select:hit.band];
        break;
    case RemoveBand:
        [self removeBand:hit.band];
        break;
    }
}

- (void)mouseDown:(NSEvent*)event
{
    const NSPoint point = [self pointOf:event];
    if (!_preset)
        return;
    if (event.clickCount == 2) {
        if (const Hit* hit = [self hitAt:point]) {
            if (hit->kind == Header) {
                opus::Band& band = _preset->bands[static_cast<std::size_t>(hit->band)];
                band.enabled = !band.enabled;
                [self changed:YES];
            }
            return;
        }
        if (!inside(self.plotArea, point))
            return;
        const int node = [self nodeAt:point];
        if (node >= 0) {
            dragBand = -1;
            opus::Band& band = _preset->bands[static_cast<std::size_t>(node)];
            if (filterHasGain(band.filter))
                band.gain = 0;
            else
                band.enabled = !band.enabled;
            [self changed:YES];
        } else if (!curveView) {
            if (self.count == 0)
                [self addBand:0 gain:0];
        } else {
            const double frequency = [self frequencyAt:point.x];
            [self addBand:frequency gain:[self dbAt:point.y] - [self levelAt:frequency without:-1]];     // the new point lands where the click was
        }
        return;
    }
    if (const Hit* found = [self hitAt:point]) {
        const Hit hit = *found;
        if (field && !(hit.kind == Cell && hit.band == editBand && hit.row == editRow))
            [self endEdit:YES move:0];
        [self click:hit];
        return;
    }
    [self endEdit:YES move:0];
    [self.window makeFirstResponder:self];
    if (inside(self.plotArea, point)) {
        const int node = [self nodeAt:point];
        if (node >= 0) {
            [self select:node];
            dragBand = node;
            [self updateCursor];
            [self setNeedsDisplay:YES];
        }
    }
}

- (void)mouseDragged:(NSEvent*)event
{
    if (dragBand < 0 || dragBand >= self.count)
        return;
    const NSPoint point = [self pointOf:event];
    const NSRect p = self.plotArea;
    opus::Band& band = _preset->bands[static_cast<std::size_t>(dragBand)];
    if (!curveView) {     // band view: only the height
        if (filterHasGain(band.filter) && band.enabled)
            band.gain = std::round([self dbAt:std::clamp(point.y, T(p), B(p))] * 10) / 10;
        [self changed:NO];
        return;
    }
    if (!(event.modifierFlags & NSEventModifierFlagShift))
        band.frequency = roundFrequency([self frequencyAt:std::clamp(point.x, L(p), R(p))]);
    if (filterHasGain(band.filter) && band.enabled)
        band.gain = [self gainFor:dragBand level:[self dbAt:std::clamp(point.y, T(p), B(p))]];
    [self changed:NO];
}

- (void)mouseUp:(NSEvent*)event
{
    if (dragBand >= 0) {
        dragBand = -1;
        [self changed:YES];
        [self hoverAt:[self pointOf:event]];
    }
}

- (void)rightMouseDown:(NSEvent*)event
{
    const NSPoint point = [self pointOf:event];
    if (!_preset)
        return;
    int band = -1;
    if (const Hit* hit = [self hitAt:point]; hit && (hit->kind == Header || hit->kind == Cell))
        band = hit->band;
    else if (inside(self.plotArea, point))
        band = [self nodeAt:point];
    if (band >= 0) {
        [self endEdit:YES move:0];
        [self openBandMenu:band event:event];
    }
}

- (void)scrollTable:(CGFloat)pixels
{
    [self endEdit:YES move:0];
    tableScroll += pixels;
    [self clampScroll];
    [self setNeedsDisplayInRect:self.tableArea];
}

- (void)scrollWheel:(NSEvent*)event
{
    if (!_preset)
        return;
    const NSPoint point = [self pointOf:event];
    const bool precise = event.hasPreciseScrollingDeltas;
    const CGFloat dx = event.scrollingDeltaX, dy = event.scrollingDeltaY;
    const bool overTable = inside(self.tableArea, point);
    const Hit* hit = [self hitAt:point];
    const bool valueUnder = hit && (hit->kind == Preamp || (hit->kind == Cell && hit->row < 3 && !field));
    // sideways, or anywhere on the table but a value: move the table
    if (overTable && (std::abs(dx) > std::abs(dy) || !valueUnder)) {
        const CGFloat amount = std::abs(dx) > std::abs(dy) ? dx : dy;
        [self scrollTable:-(precise ? amount : amount * column)];
        return;
    }
    if (std::abs(dy) <= std::abs(dx))
        return;
    // values move one step per notch, or per few points of a trackpad swipe
    wheelRest += precise ? dy / 12 : dy;
    const double steps = std::trunc(wheelRest);
    if (steps == 0)
        return;
    wheelRest -= steps;
    if (hit && hit->kind == Preamp) {
        [self applyValue:_preset->preamp + 0.5 * steps band:-1 row:preampRow];
        return;
    }
    if (valueUnder) {
        opus::Band& band = _preset->bands[static_cast<std::size_t>(hit->band)];
        if (hit->row == 0)
            band.frequency = roundFrequency(std::clamp(band.frequency * std::pow(2.0, steps / 12), minFrequency, maxFrequency));
        else if (hit->row == 1)
            band.gain = std::clamp(std::round((band.gain + 0.5 * steps) * 10) / 10, -gainLimit, gainLimit);
        else
            stepQuality(band, steps);
        [self select:hit->band];
        [self changed:YES];
        return;
    }
    if (inside(self.plotArea, point)) {
        const int node = [self nodeAt:point];
        if (node >= 0) {
            [self select:node];
            opus::Band& band = _preset->bands[static_cast<std::size_t>(node)];
            if (!curveView && filterHasGain(band.filter))
                band.gain = std::clamp(std::round((band.gain + 0.5 * steps) * 10) / 10, -gainLimit, gainLimit);
            else
                stepQuality(band, steps);
            [self changed:YES];
        }
    }
}

- (void)keyDown:(NSEvent*)event
{
    const unsigned short key = event.keyCode;
    const NSEventModifierFlags flags = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    if ((key == 51 || key == 117) && selected >= 0)
        [self removeBand:selected];
    else if (key == 123 && selected > 0)
        [self select:selected - 1];
    else if (key == 124)
        [self select:selected + 1];
    else if ((flags & NSEventModifierFlagCommand) && [event.charactersIgnoringModifiers isEqualToString:@"n"])
        [self addBand:0 gain:0];
    else
        [super keyDown:event];
}

@end

// ---- title bar buttons ------------------------------------------------------------------

@implementation SSTitleButton {
    BOOL hover;
    BOOL pressed;
    NSTrackingArea* tracking;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }

- (NSSize)intrinsicContentSize
{
    return _kind == 0 ? NSMakeSize(112, 28) : NSMakeSize(36, 32);
}

- (void)setKind:(NSInteger)kind
{
    _kind = kind;
    [self invalidateIntrinsicContentSize];
    [self setNeedsDisplay:YES];
}

- (void)setOn:(BOOL)on
{
    _on = on;
    [self setNeedsDisplay:YES];
}

- (void)setBadge:(BOOL)badge
{
    _badge = badge;
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirty
{
    const NSRect r = self.bounds;
    if (_kind == 0) {
        fillRound(r, NSHeight(r) / 2, _on ? blend(color::window, accent, hover ? 0.30 : 0.20) : (hover ? color::hover : color::raised));
        drawPower(L(r) + 18, NSMidY(r) + 0.5, 6, _on ? accent : color::muted);
        text(_on ? @"Ligado" : @"Desligado", NSMakeRect(L(r) + 32, T(r), NSWidth(r) - 34, NSHeight(r)), 13, _on ? color::text : color::muted, Align::Left,
            NSFontWeightSemibold);
        return;
    }
    if (hover)
        fillRound(r, 6, color::raised);
    drawGear(NSMidX(r), NSMidY(r), hover ? color::text : color::muted);
    if (_badge)
        fillCircle(R(r) - 7, T(r) + 7, 3.5, accent);
}

- (void)updateTrackingAreas
{
    if (tracking)
        [self removeTrackingArea:tracking];
    tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                            options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                              owner:self
                                           userInfo:nil];
    [self addTrackingArea:tracking];
    [super updateTrackingAreas];
}

- (void)mouseEntered:(NSEvent*)event
{
    hover = YES;
    [self setNeedsDisplay:YES];
}

- (void)mouseExited:(NSEvent*)event
{
    hover = NO;
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent*)event
{
    pressed = YES;
}

- (void)mouseUp:(NSEvent*)event
{
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (pressed && NSPointInRect(point, self.bounds) && _action)
        _action();
    pressed = NO;
}

- (NSString*)accessibilityLabel
{
    return _kind == 0 ? (_on ? @"Equalizador ligado" : @"Equalizador desligado") : @"Configurações";
}

- (NSAccessibilityRole)accessibilityRole
{
    return NSAccessibilityButtonRole;
}

- (BOOL)accessibilityPerformPress
{
    if (_action)
        _action();
    return YES;
}

@end
