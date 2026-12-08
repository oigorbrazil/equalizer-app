// System Sound for macOS: the settings sheet and the custom color picker. Same layout as
// the Windows settings window and color dialog (App/SettingsWindow.cpp, App/Dialog.cpp).
#import "SettingsView.h"

#include <algorithm>
#include <cmath>
#include <iterator>

using namespace ui;

namespace {
constexpr CGFloat W = settingsWidth, H = settingsHeight, captionHeight = 52;
enum Kind { None, Close, Tab, LinkBox, Startup, Updates, Swatch, CustomColor, CheckNow, Download, News, Project, Folder };
const unsigned swatches[] = {0x2FD6A8, 0x4C9EFF, 0x8F7BFF, 0xFF6B8B, 0xFFA94D, 0xE8E8E8};

struct Hit {
    NSRect r;
    int kind;
    int index;
};

bool inside(NSRect r, NSPoint p)
{
    return p.x >= NSMinX(r) && p.x < NSMaxX(r) && p.y >= NSMinY(r) && p.y < NSMaxY(r);
}
}

@implementation SSSettingsView {
    std::vector<Hit> hits;
    int hoverKind, hoverIndex;
    CGFloat scroll, contentHeight;
    NSTrackingArea* tracking;
    NSArray<NSDictionary<NSString*, id>*>* outputs;
    NSString* menuOutput;
}

- (instancetype)initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        hoverKind = None;
        hoverIndex = -1;
    }
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (void)setPage:(NSInteger)page
{
    _page = page;
    scroll = 0;
    [self setNeedsDisplay:YES];
}

- (BOOL)hover:(int)kind index:(int)index
{
    return hoverKind == kind && hoverIndex == index;
}

- (void)toggleRow:(CGFloat)y title:(NSString*)title detail:(NSString*)detail on:(BOOL)on kind:(int)kind
{
    text(title, NSMakeRect(32, y, W - 160, 24), 13.5, color::text, Align::Left, NSFontWeightSemibold);
    text(detail, NSMakeRect(32, y + 22, W - 160, 22), 12.5, color::muted);
    drawToggle(W - 32 - 40, y + 11, on, [self hover:kind index:-1]);
    hits.push_back({NSMakeRect(W - 32 - 48, y + 4, 56, 36), kind, -1});
}

- (void)drawAudio:(CGFloat)top
{
    outputs = [self.delegate settingsOutputs] ?: @[];
    text(@"Saídas de áudio", NSMakeRect(32, top, 300, 22), 12.5, color::muted, Align::Left, NSFontWeightSemibold);
    text(@"Preset automático", NSMakeRect(W - 32 - 230, top, 230, 22), 12.5, color::muted, Align::Left, NSFontWeightSemibold);
    CGFloat y = top + 30 - scroll;
    const CGFloat listTop = top + 26, listBottom = H - 64;
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(NSMakeRect(0, listTop, W, listBottom - listTop));
    if (!outputs.count)
        text(@"Nenhuma saída de áudio encontrada.", NSMakeRect(32, y, W - 64, 40), 13, color::muted);
    for (NSUInteger i = 0; i < outputs.count; ++i) {
        NSDictionary* output = outputs[i];
        NSString* name = output[@"name"];
        const NSRect row = NSMakeRect(20, y, W - 40, 60);
        fillRound(row, 9, color::surface);
        const CGFloat nameWidth = std::min<CGFloat>(textWidth(name, 13.5, NSFontWeightSemibold), 360);
        text(name, NSMakeRect(36, y, 360, 60), 13.5, color::text, Align::Left, NSFontWeightSemibold);
        if ([output[@"isDefault"] boolValue]) {
            const NSRect tag = NSMakeRect(36 + nameWidth + 8, y + 21, 52, 18);
            fillRound(tag, 9, blend(color::surface, accent, 0.22));
            text(@"padrão", tag, 11, accent, Align::Center, NSFontWeightSemibold);
        }
        NSString* linked = [self.delegate settingsLinkFor:output[@"uid"]];
        const NSRect box = NSMakeRect(W - 32 - 230, y + 13, 220, 34);
        drawDropdown(box, linked.length ? linked : @"Nenhum", [self hover:LinkBox index:static_cast<int>(i)], !linked.length);
        if (NSMinY(box) >= listTop && NSMaxY(box) <= listBottom)
            hits.push_back({box, LinkBox, static_cast<int>(i)});
        y += 68;
    }
    [NSGraphicsContext restoreGraphicsState];
    contentHeight = outputs.count * 68.0;
    paragraph(@"O System Sound equaliza a saída padrão do Mac. Quando uma saída vira a padrão, o preset automático dela é aplicado.",
        NSMakeRect(32, H - 56, W - 64, 44), 12, color::muted);
}

- (void)drawGeneral:(CGFloat)top
{
    CGFloat y = top;
    [self toggleRow:y title:@"Iniciar com o Mac" detail:@"Abre escondido na barra de menus ao entrar na sua conta." on:[self.delegate settingsStartup] kind:Startup];
    y += 64;
    [self toggleRow:y title:@"Procurar atualizações" detail:@"Consulta o GitHub uma vez por dia." on:[self.delegate settingsUpdates] kind:Updates];
    y += 64;
    line(32, y, W - 32, y, color::line);
    y += 18;
    text(@"Cor de destaque", NSMakeRect(32, y, 300, 24), 13.5, color::text, Align::Left, NSFontWeightSemibold);
    y += 34;
    CGFloat x = 32;
    bool known = false;
    for (int i = 0; i < static_cast<int>(std::size(swatches)); ++i) {
        const bool current = swatches[i] == accent;
        known = known || current;
        if (current)
            strokeCircle(x + 16, y + 16, 16, color::text, 2);
        else if ([self hover:Swatch index:i])
            strokeCircle(x + 16, y + 16, 16, color::muted, 1.5);
        fillCircle(x + 16, y + 16, 12, swatches[i]);
        hits.push_back({NSMakeRect(x, y, 32, 32), Swatch, i});
        x += 44;
    }
    if (!known) {
        strokeCircle(x + 16, y + 16, 16, color::text, 2);
        fillCircle(x + 16, y + 16, 12, accent);
        x += 44;
    }
    const NSRect custom = NSMakeRect(x + 8, y, 130, 32);
    drawButton(custom, @"Personalizar…", ButtonKind::Secondary, [self hover:CustomColor index:-1]);
    hits.push_back({custom, CustomColor, -1});
}

- (void)drawAbout:(CGFloat)top
{
    CGFloat y = top + 8;
    drawLogo(34, y + 4, 34, accent);
    NSString* version = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"";
    text(@"System Sound", NSMakeRect(84, y, 400, 26), 19, color::text, Align::Left, NSFontWeightSemibold);
    text([@"Versão " stringByAppendingString:version], NSMakeRect(84, y + 26, 400, 20), 12.5, color::muted);
    y += 76;

    BOOL highlight = NO;
    NSString* status = [self.delegate settingsUpdateStatus:&highlight] ?: @"";
    text(status, NSMakeRect(32, y, W - 64, 22), 13, highlight ? accent : color::muted);
    y += 32;
    const bool busy = [self.delegate settingsChecking];
    const NSRect check = NSMakeRect(32, y, 190, 36);
    drawButton(check, @"Procurar atualizações", ButtonKind::Secondary, [self hover:CheckNow index:-1] && !busy, !busy);
    if (!busy)
        hits.push_back({check, CheckNow, -1});
    if ([self.delegate settingsCanDownload]) {
        const NSRect download = NSMakeRect(232, y, 170, 36);
        drawButton(download, @"Baixar a nova versão", ButtonKind::Primary, [self hover:Download index:-1]);
        hits.push_back({download, Download, -1});
    }
    y += 60;
    line(32, y, W - 32, y, color::line);
    y += 20;
    const NSRect links[3] = {NSMakeRect(32, y, 150, 36), NSMakeRect(192, y, 170, 36), NSMakeRect(372, y, 200, 36)};
    NSString* labels[3] = {@"Novidades", @"Página do projeto", @"Abrir pasta de presets"};
    const int kinds[3] = {News, Project, Folder};
    for (int i = 0; i < 3; ++i) {
        drawButton(links[i], labels[i], ButtonKind::Quiet, [self hover:kinds[i] index:-1]);
        hits.push_back({links[i], kinds[i], -1});
    }
    y += 58;
    text([@"Presets: " stringByAppendingString:[self.delegate settingsPresetsPath] ?: @""], NSMakeRect(32, y, W - 64, 20), 12, color::faint);
}

- (void)drawRect:(NSRect)dirty
{
    hits.clear();
    fillRect(self.bounds, color::window);
    text(@"Configurações", NSMakeRect(24, 0, 300, captionHeight), 15, color::text, Align::Left, NSFontWeightSemibold);
    const NSRect close = NSMakeRect(W - 46, 10, 36, 32);
    drawCloseGlyph(close, [self hover:Close index:-1]);
    hits.push_back({close, Close, -1});

    NSString* tabs[3] = {@"Áudio", @"Geral", @"Sobre"};
    CGFloat x = 24;
    for (int i = 0; i < 3; ++i) {
        const CGFloat width = textWidth(tabs[i], 13.5, NSFontWeightSemibold) + 24;
        const NSRect tab = NSMakeRect(x, 56, width, 34);
        if ([self hover:Tab index:i] && i != _page)
            fillRound(tab, 7, color::surface);
        text(tabs[i], tab, 13.5, i == _page ? color::text : color::muted, Align::Center, NSFontWeightSemibold);
        if (i == _page)
            fillRound(NSMakeRect(x + 12, 88, width - 24, 3), 1.5, accent);
        hits.push_back({tab, Tab, i});
        x += width + 4;
    }
    line(0, 92, W, 92, color::line);

    const CGFloat top = 112;
    if (_page == 0)
        [self drawAudio:top];
    else if (_page == 1)
        [self drawGeneral:top];
    else
        [self drawAbout:top];
}

// ---- mouse ----------------------------------------------------------------------------

- (void)updateTrackingAreas
{
    if (tracking)
        [self removeTrackingArea:tracking];
    tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                            options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                              owner:self
                                           userInfo:nil];
    [self addTrackingArea:tracking];
    [super updateTrackingAreas];
}

- (const Hit*)hitAt:(NSPoint)point
{
    for (auto it = hits.rbegin(); it != hits.rend(); ++it)
        if (inside(it->r, point))
            return &*it;
    return nullptr;
}

- (void)mouseMoved:(NSEvent*)event
{
    const Hit* hit = [self hitAt:[self convertPoint:event.locationInWindow fromView:nil]];
    const int kind = hit ? hit->kind : None, index = hit ? hit->index : -1;
    if (kind != hoverKind || index != hoverIndex) {
        hoverKind = kind;
        hoverIndex = index;
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseExited:(NSEvent*)event
{
    hoverKind = None;
    hoverIndex = -1;
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent*)event
{
    const Hit* found = [self hitAt:[self convertPoint:event.locationInWindow fromView:nil]];
    if (!found)
        return;
    const Hit hit = *found;
    switch (hit.kind) {
    case Close:
        [self.delegate settingsClose];
        return;
    case Tab:
        self.page = hit.index;
        break;
    case LinkBox:
        [self openLinkMenu:hit.index at:hit.r];
        break;
    case Startup:
        [self.delegate settingsSetStartup:![self.delegate settingsStartup]];
        break;
    case Updates:
        [self.delegate settingsSetUpdates:![self.delegate settingsUpdates]];
        break;
    case Swatch:
        [self.delegate settingsAccent:swatches[hit.index]];
        break;
    case CustomColor:
        [self.delegate settingsCustomColor];
        break;
    case CheckNow:
        [self.delegate settingsCheckNow];
        break;
    case Download:
        [self.delegate settingsDownload];
        break;
    case News:
        [self.delegate settingsOpen:0];
        break;
    case Project:
        [self.delegate settingsOpen:1];
        break;
    case Folder:
        [self.delegate settingsOpen:2];
        break;
    }
    [self setNeedsDisplay:YES];
}

- (void)scrollWheel:(NSEvent*)event
{
    if (_page != 0)
        return;
    const CGFloat visible = H - 64 - 138;
    const CGFloat delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 30;
    scroll = std::clamp<CGFloat>(scroll - delta, 0, std::max<CGFloat>(0, contentHeight - visible));
    [self setNeedsDisplay:YES];
}

- (void)cancelOperation:(id)sender
{
    [self.delegate settingsClose];
}

- (void)openLinkMenu:(int)index at:(NSRect)r
{
    if (index < 0 || index >= static_cast<int>(outputs.count))
        return;
    menuOutput = outputs[static_cast<NSUInteger>(index)][@"uid"];
    NSString* current = [self.delegate settingsLinkFor:menuOutput];
    NSMenu* menu = [[NSMenu alloc] init];
    menu.autoenablesItems = NO;
    NSMenuItem* none = [[NSMenuItem alloc] initWithTitle:@"Nenhum" action:@selector(pickLink:) keyEquivalent:@""];
    none.target = self;
    none.state = current.length ? NSControlStateValueOff : NSControlStateValueOn;
    [menu addItem:none];
    NSArray<NSString*>* names = [self.delegate settingsPresetNames];
    if (names.count)
        [menu addItem:NSMenuItem.separatorItem];
    for (NSString* name in names) {
        NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:name action:@selector(pickLink:) keyEquivalent:@""];
        item.target = self;
        item.representedObject = name;
        item.state = [name isEqualToString:current] ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:item];
    }
    menu.minimumWidth = NSWidth(r);
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(r), NSMaxY(r) + 4) inView:self];
}

- (void)pickLink:(NSMenuItem*)item
{
    if (menuOutput)
        [self.delegate settingsLink:menuOutput preset:item.representedObject];
    [self setNeedsDisplay:YES];
}

@end

// ---- color picker -----------------------------------------------------------------------

namespace {
struct Hsv {
    double h = 0, s = 0, v = 0;
};

unsigned rgbOf(Hsv c)
{
    const double h = std::fmod(c.h, 360.0) / 60.0, chroma = c.v * c.s, x = chroma * (1 - std::abs(std::fmod(h, 2.0) - 1));
    double r = 0, g = 0, b = 0;
    switch (static_cast<int>(h)) {
    case 0: r = chroma; g = x; break;
    case 1: r = x; g = chroma; break;
    case 2: g = chroma; b = x; break;
    case 3: g = x; b = chroma; break;
    case 4: r = x; b = chroma; break;
    default: r = chroma; b = x; break;
    }
    const double m = c.v - chroma;
    const auto channel = [&](double value) { return static_cast<unsigned>(std::lround(std::clamp(value + m, 0.0, 1.0) * 255)); };
    return channel(r) << 16 | channel(g) << 8 | channel(b);
}

// keeps the hue it had when the color has none (greys)
Hsv hsvOf(unsigned color, double hue)
{
    const double r = ((color >> 16) & 0xFF) / 255.0, g = ((color >> 8) & 0xFF) / 255.0, b = (color & 0xFF) / 255.0;
    const double high = std::max({r, g, b}), low = std::min({r, g, b}), chroma = high - low;
    Hsv result;
    result.v = high;
    result.s = high > 0 ? chroma / high : 0;
    if (chroma <= 0)
        result.h = hue;
    else if (high == r)
        result.h = 60 * std::fmod((g - b) / chroma + 6, 6.0);
    else if (high == g)
        result.h = 60 * ((b - r) / chroma + 2);
    else
        result.h = 60 * ((r - g) / chroma + 4);
    return result;
}

const unsigned suggestions[] = {0xE8E8E8, 0xB8C0CC, 0xF5C542, 0xFFA94D, 0xFF7A59, 0xFF6B8B, 0xE879F9,
    0x8F7BFF, 0x4C9EFF, 0x4CC9F0, 0x2EC4B6, 0x2FD6A8, 0x8BD346, 0xC9E265};

const NSRect square{{24, 64}, {372, 196}};
const NSRect hueBar{{24, 276}, {372, 14}};
const NSRect preview{{24, 312}, {96, 40}};
const NSRect hexBox{{136, 312}, {132, 40}};
const NSRect closeButton{{pickerWidth - 46, 12}, {32, 30}};
const NSRect applyButton{{pickerWidth - 24 - 120, pickerHeight - 58}, {120, 36}};
const NSRect cancelButton{{pickerWidth - 24 - 120 - 10 - 110, pickerHeight - 58}, {110, 36}};

NSRect suggestionRect(int i)
{
    return NSMakeRect(24 + i * 26.7, 404, 24, 24);
}

void fillGradient(NSRect r, CGFloat radius, NSArray<NSColor*>* colors, NSPoint from, NSPoint to)
{
    NSGradient* gradient = [[NSGradient alloc] initWithColors:colors];
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius] addClip];
    [gradient drawFromPoint:from toPoint:to options:NSGradientDrawsBeforeStartingLocation | NSGradientDrawsAfterEndingLocation];
    [NSGraphicsContext restoreGraphicsState];
}
}

@implementation SSColorPicker {
    unsigned original, chosen;
    Hsv hsv;
    int drag;      // 1 square, 2 hue bar
    int hover;     // 1 apply, 2 cancel, 3 close, 10+ suggestion
    BOOL typing;
    NSTextField* field;
    NSTrackingArea* tracking;
    void (^finish)(BOOL, unsigned);
}

- (instancetype)initWithColor:(unsigned)color done:(void (^)(BOOL, unsigned))done
{
    self = [super initWithFrame:NSMakeRect(0, 0, pickerWidth, pickerHeight)];
    if (self) {
        original = chosen = color & 0xFFFFFF;
        hsv = hsvOf(chosen, 0);
        finish = done;
        field = [[NSTextField alloc] initWithFrame:NSMakeRect(NSMinX(hexBox) + 12, NSMidY(hexBox) - 10, NSWidth(hexBox) - 24, 20)];
        field.bezeled = NO;
        field.bordered = NO;
        field.drawsBackground = NO;
        field.focusRingType = NSFocusRingTypeNone;
        field.font = [NSFont monospacedSystemFontOfSize:14 weight:NSFontWeightRegular];
        field.textColor = rgb(color::text);
        field.delegate = self;
        field.stringValue = hexText(chosen);
        [self addSubview:field];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (void)drawRect:(NSRect)dirty
{
    fillRect(self.bounds, color::window);
    text(@"Cor personalizada", NSMakeRect(24, 12, pickerWidth - 90, 34), 15, color::text, Align::Left, NSFontWeightSemibold);
    drawCloseGlyph(closeButton, hover == 3);

    // saturation (across) and brightness (down) of the hue on the bar
    fillRound(square, 8, rgbOf({hsv.h, 1, 1}));
    fillGradient(square, 8, @[rgb(0xFFFFFF), rgb(0xFFFFFF, 0)], NSMakePoint(NSMinX(square), 0), NSMakePoint(NSMaxX(square), 0));
    fillGradient(square, 8, @[rgb(0, 0), rgb(0)], NSMakePoint(0, NSMinY(square)), NSMakePoint(0, NSMaxY(square)));
    strokeRound(square, 8, color::line, 1);
    const CGFloat px = NSMinX(square) + hsv.s * NSWidth(square), py = NSMinY(square) + (1 - hsv.v) * NSHeight(square);
    strokeCircle(px, py, 8, 0x000000, 3, 0.35);
    strokeCircle(px, py, 8, 0xFFFFFF, 2);
    fillCircle(px, py, 6, chosen);

    // hue
    NSMutableArray<NSColor*>* hues = [NSMutableArray array];
    for (int i = 0; i <= 6; ++i)
        [hues addObject:rgb(rgbOf({i * 60.0, 1, 1}))];
    fillGradient(hueBar, 7, hues, NSMakePoint(NSMinX(hueBar), 0), NSMakePoint(NSMaxX(hueBar), 0));
    const CGFloat hx = NSMinX(hueBar) + hsv.h / 360 * NSWidth(hueBar), hy = NSMidY(hueBar);
    fillCircle(hx, hy, 10, 0x000000, 0.35);
    fillCircle(hx, hy, 9, 0xFFFFFF);
    fillCircle(hx, hy, 6.5, rgbOf({hsv.h, 1, 1}));

    // before and after, and the hexadecimal code
    const CGFloat middle = NSMidX(preview);
    fillRound(preview, 8, original);
    fillRound(NSMakeRect(middle, NSMinY(preview), NSMaxX(preview) - middle, NSHeight(preview)), 8, chosen);
    fillRect(NSMakeRect(middle, NSMinY(preview), 8, NSHeight(preview)), chosen);
    strokeRound(preview, 8, color::line, 1);
    text(@"atual", NSMakeRect(NSMinX(preview), NSMaxY(preview) + 4, middle - NSMinX(preview), 16), 10.5, color::faint, Align::Center);
    text(@"nova", NSMakeRect(middle, NSMaxY(preview) + 4, NSMaxX(preview) - middle, 16), 10.5, color::faint, Align::Center);
    fillRound(hexBox, 7, color::raised);
    strokeRound(hexBox, 7, typing ? chosen : color::line, typing ? 1.4 : 1, typing ? 0.9 : 1);
    text(@"Código hexadecimal", NSMakeRect(NSMaxX(hexBox) + 14, NSMinY(hexBox), 140, NSHeight(hexBox)), 12, color::faint);

    // suggestions
    text(@"Sugestões", NSMakeRect(24, 380, 200, 18), 12, color::muted);
    for (int i = 0; i < static_cast<int>(std::size(suggestions)); ++i) {
        const NSRect r = suggestionRect(i);
        if (suggestions[i] == chosen)
            strokeCircle(NSMidX(r), NSMidY(r), 12, color::text, 2);
        else if (hover == 10 + i)
            strokeCircle(NSMidX(r), NSMidY(r), 12, color::muted, 1.5);
        fillCircle(NSMidX(r), NSMidY(r), 9, suggestions[i]);
    }

    drawButton(applyButton, @"Aplicar", ButtonKind::Primary, hover == 1);
    drawButton(cancelButton, @"Cancelar", ButtonKind::Secondary, hover == 2);
}

- (void)showHex
{
    if (!typing)
        field.stringValue = hexText(chosen);
}

- (void)setChosen:(unsigned)color
{
    chosen = color;
    hsv = hsvOf(color, hsv.h);
    [self showHex];
    [self setNeedsDisplay:YES];
}

- (void)pickAt:(NSPoint)point
{
    if (drag == 1) {
        hsv.s = std::clamp((point.x - NSMinX(square)) / NSWidth(square), 0.0, 1.0);
        hsv.v = 1 - std::clamp((point.y - NSMinY(square)) / NSHeight(square), 0.0, 1.0);
    } else if (drag == 2) {
        hsv.h = std::clamp((point.x - NSMinX(hueBar)) / NSWidth(hueBar), 0.0, 1.0) * 360;
    }
    chosen = rgbOf(hsv);
    [self showHex];
    [self setNeedsDisplay:YES];
}

- (void)end:(BOOL)accepted
{
    auto done = finish;
    finish = nil;
    if (done)
        done(accepted, chosen);
}

- (int)hoverAt:(NSPoint)point
{
    if (inside(applyButton, point))
        return 1;
    if (inside(cancelButton, point))
        return 2;
    if (inside(closeButton, point))
        return 3;
    for (int i = 0; i < static_cast<int>(std::size(suggestions)); ++i)
        if (inside(NSInsetRect(suggestionRect(i), -1, -1), point))
            return 10 + i;
    return 0;
}

- (void)updateTrackingAreas
{
    if (tracking)
        [self removeTrackingArea:tracking];
    tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                            options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                              owner:self
                                           userInfo:nil];
    [self addTrackingArea:tracking];
    [super updateTrackingAreas];
}

- (void)mouseMoved:(NSEvent*)event
{
    const int over = [self hoverAt:[self convertPoint:event.locationInWindow fromView:nil]];
    if (over != hover) {
        hover = over;
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseExited:(NSEvent*)event
{
    hover = 0;
    [self setNeedsDisplay:YES];
}

- (void)leaveField
{
    if (typing) {
        typing = NO;
        [self.window makeFirstResponder:self];
        [self showHex];
    }
}

- (void)mouseDown:(NSEvent*)event
{
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (inside(NSInsetRect(square, -6, -6), point)) {
        [self leaveField];
        drag = 1;
        [self pickAt:point];
        return;
    }
    if (inside(NSInsetRect(hueBar, -4, -8), point)) {
        [self leaveField];
        drag = 2;
        [self pickAt:point];
        return;
    }
    if (inside(hexBox, point)) {
        [self.window makeFirstResponder:field];
        return;
    }
    const int over = [self hoverAt:point];
    [self leaveField];
    if (over == 1)
        [self end:YES];
    else if (over == 2 || over == 3)
        [self end:NO];
    else if (over >= 10)
        [self setChosen:suggestions[over - 10]];
}

- (void)mouseDragged:(NSEvent*)event
{
    if (drag)
        [self pickAt:[self convertPoint:event.locationInWindow fromView:nil]];
}

- (void)mouseUp:(NSEvent*)event
{
    drag = 0;
}

- (void)keyDown:(NSEvent*)event
{
    if (event.keyCode == 36 || event.keyCode == 76)
        [self end:YES];
    else
        [super keyDown:event];
}

- (void)cancelOperation:(id)sender
{
    [self end:NO];
}

- (void)controlTextDidBeginEditing:(NSNotification*)note
{
    typing = YES;
    [self setNeedsDisplay:YES];
}

- (void)controlTextDidChange:(NSNotification*)note
{
    typing = YES;
    unsigned color;
    if (parseHex(field.stringValue, color)) {
        chosen = color;
        hsv = hsvOf(color, hsv.h);
    }
    [self setNeedsDisplay:YES];
}

- (void)controlTextDidEndEditing:(NSNotification*)note
{
    typing = NO;
    [self showHex];
    [self setNeedsDisplay:YES];
}

- (BOOL)control:(NSControl*)control textView:(NSTextView*)textView doCommandBySelector:(SEL)command
{
    if (command == @selector(insertNewline:)) {
        unsigned color;
        if (parseHex(field.stringValue, color))
            chosen = color;
        [self end:YES];
        return YES;
    }
    if (command == @selector(cancelOperation:)) {
        [self end:NO];
        return YES;
    }
    if (command == @selector(insertTab:) || command == @selector(insertBacktab:)) {
        [self leaveField];
        return YES;
    }
    return NO;
}

@end
