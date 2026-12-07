#import <AppKit/AppKit.h>
#import <ServiceManagement/ServiceManagement.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include "SystemAudio.h"
#include <algorithm>
#include <cmath>
#include <exception>
#include <string>

// System Sound for macOS. The window follows the Windows interface: flat gray
// panel, preset row, preamp, frequency and gain boxes, vertical rails and the
// band editor. Profiles live in ~/Documents/System Sound.

namespace {
NSString* const savedPreset = @"LastPeacePreset";
NSString* const savedName = @"LastPresetName";
NSString* const savedRunning = @"EqualizerEnabled";
NSString* const startupInitialized = @"StartupInitialized";
NSString* const profilesSeeded = @"ProfilesSeeded";
NSString* const lastUpdateCheck = @"LastUpdateCheck";
NSString* const releasesApi = @"https://api.github.com/repos/oigorbrazil/system-sound/releases/latest";

const CGFloat windowWidth = 750;
const CGFloat windowHeight = 540;
const CGFloat panelX = 74;
const CGFloat panelY = 100;
const CGFloat panelWidth = 662;
const CGFloat panelHeight = 290;
const CGFloat railMargin = 14;

NSColor* gray(unsigned hex)
{
    return [NSColor colorWithSRGBRed:((hex >> 16) & 0xff) / 255.0 green:((hex >> 8) & 0xff) / 255.0
        blue:(hex & 0xff) / 255.0 alpha:1];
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

NSFont* uiFont(CGFloat size)
{
    return [NSFont systemFontOfSize:size];
}

NSString* number(double value)
{
    NSNumberFormatter* formatter = [NSNumberFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.minimumFractionDigits = 0;
    formatter.maximumFractionDigits = 2;
    formatter.usesGroupingSeparator = NO;
    return [formatter stringFromNumber:@(value)] ?: @"0";
}

bool parseNumber(NSString* text, double& value)
{
    NSString* clean = [[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]
        stringByReplacingOccurrencesOfString:@"," withString:@"."];
    NSScanner* scanner = [NSScanner scannerWithString:clean];
    scanner.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    double parsed = 0;
    if (![scanner scanDouble:&parsed] || !scanner.isAtEnd || !std::isfinite(parsed))
        return false;
    value = parsed;
    return true;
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

NSArray<NSString*>* filterNames()
{
    return @[@"Filtro de pico", @"Passa-baixa", @"Passa-alta", @"Passa-faixa", @"Prateleira grave",
        @"Prateleira aguda", @"Rejeita-faixa", @"Passa-tudo", @"Prateleira grave (Q)", @"Prateleira aguda (Q)"];
}

bool usesGain(int filter)
{
    return filter == 0 || filter == 4 || filter == 5 || filter == 8 || filter == 9;
}
}

// Window background; flipped so the layout reads top to bottom like the Windows version.
@interface SSContent : NSView
@end

@implementation SSContent
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect
{
    [gray(0x161616) setFill];
    NSRectFill(dirtyRect);
}
@end

// Flat panel behind the rails.
@interface SSPanel : NSView
@end

@implementation SSPanel
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    NSBezierPath* path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5) xRadius:8 yRadius:8];
    [gray(0x1D1D1D) setFill];
    [path fill];
    [gray(0x2C2C2C) setStroke];
    path.lineWidth = 1;
    [path stroke];
}
@end

// Rounded box that holds an input, like the Windows input boxes.
@interface SSBox : NSView
@end

@implementation SSBox
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    [gray(0x242424) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:6 yRadius:6] fill];
}
@end

// Flat button: gray fill, lighter on hover, highlighted when active.
@interface SSButton : NSButton
@property(nonatomic) BOOL active;
@end

@implementation SSButton {
    BOOL _hover;
    NSTrackingArea* _tracking;
}

- (instancetype)initWithFrame:(NSRect)frame
{
    if ((self = [super initWithFrame:frame])) {
        self.bordered = NO;
        [self setButtonType:NSButtonTypeMomentaryChange];
        self.font = uiFont(12);
    }
    return self;
}

- (void)updateTrackingAreas
{
    [super updateTrackingAreas];
    if (_tracking)
        [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:self.bounds
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}

- (void)mouseEntered:(NSEvent*)event { (void)event; _hover = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent*)event { (void)event; _hover = NO; self.needsDisplay = YES; }
- (void)setActive:(BOOL)active { _active = active; self.needsDisplay = YES; }

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    NSColor* fill = self.isHighlighted ? gray(0x444444) : (_active ? gray(0x4A4A4A) : (_hover ? gray(0x363636) : gray(0x2A2A2A)));
    [fill setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:4 yRadius:4] fill];
    NSDictionary* attributes = @{
        NSFontAttributeName: self.font ?: uiFont(12),
        NSForegroundColorAttributeName: self.enabled ? gray(0xE4E4E4) : gray(0x7E7E7E)
    };
    NSSize size = [self.title sizeWithAttributes:attributes];
    NSRect bounds = self.bounds;
    [self.title drawAtPoint:NSMakePoint(NSMidX(bounds) - size.width / 2, NSMidY(bounds) - size.height / 2)
        withAttributes:attributes];
}
@end

// Flat pop-up: same box as the inputs with a small chevron.
@interface SSPopupCell : NSPopUpButtonCell
@end

@implementation SSPopupCell
- (void)drawBezelWithFrame:(NSRect)frame inView:(NSView*)view
{
    [gray(0x242424) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:frame xRadius:6 yRadius:6] fill];
    const CGFloat x = NSMaxX(frame) - 14;
    const CGFloat y = NSMidY(frame);
    const CGFloat down = view.isFlipped ? 2 : -2;   // the chevron points down in either coordinate system
    NSBezierPath* chevron = [NSBezierPath bezierPath];
    [chevron moveToPoint:NSMakePoint(x - 4, y - down)];
    [chevron lineToPoint:NSMakePoint(x, y + down)];
    [chevron lineToPoint:NSMakePoint(x + 4, y - down)];
    chevron.lineWidth = 1.5;
    [gray(0xCFCFCF) setStroke];
    [chevron stroke];
}

- (NSRect)drawTitle:(NSAttributedString*)title withFrame:(NSRect)frame inView:(NSView*)view
{
    NSMutableAttributedString* colored = title.mutableCopy;
    [colored addAttribute:NSForegroundColorAttributeName value:gray(0xE4E4E4) range:NSMakeRange(0, colored.length)];
    return [super drawTitle:colored withFrame:NSOffsetRect(frame, 4, 0) inView:view];
}
@end

// Rail: the vertical (band gain) or horizontal (preamp) slider of the Windows skin.
@interface SSRail : NSControl
@property(nonatomic) double value;
@property(nonatomic) double minimum;
@property(nonatomic) double maximum;
@property(nonatomic) BOOL vertical;
@property(nonatomic) BOOL selected;
@property(nonatomic) BOOL usable;
@end

@implementation SSRail
- (instancetype)initWithFrame:(NSRect)frame
{
    if ((self = [super initWithFrame:frame])) {
        _minimum = -30;
        _maximum = 30;
        _vertical = YES;
        _usable = YES;
    }
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { (void)event; return YES; }
- (void)setValue:(double)value { _value = std::clamp(value, _minimum, _maximum); self.needsDisplay = YES; }
- (void)setSelected:(BOOL)selected { _selected = selected; self.needsDisplay = YES; }
- (void)setUsable:(BOOL)usable { _usable = usable; self.needsDisplay = YES; }
- (double)doubleValue { return _value; }

- (CGFloat)start { return railMargin; }
- (CGFloat)length { return (_vertical ? NSHeight(self.bounds) : NSWidth(self.bounds)) - 2 * railMargin; }

- (CGFloat)positionFor:(double)value
{
    const double fraction = (value - _minimum) / (_maximum - _minimum);
    return _vertical ? self.start + (1 - fraction) * self.length : self.start + fraction * self.length;
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    const NSRect bounds = self.bounds;
    const CGFloat zero = [self positionFor:std::clamp(0.0, _minimum, _maximum)];
    const CGFloat thumb = [self positionFor:_value];
    const CGFloat centre = _vertical ? NSMidX(bounds) : NSMidY(bounds);

    [gray(0x3A3A3A) setFill];
    if (_vertical)
        NSRectFill(NSMakeRect(centre - 1, self.start, 2, self.length));
    else
        NSRectFill(NSMakeRect(self.start, centre - 1, self.length, 2));

    [gray(0x4A4A4A) setFill];
    if (_vertical)
        NSRectFill(NSMakeRect(centre - 12, zero - 0.5, 24, 1));

    NSColor* accent = _usable ? (_selected ? gray(0xF2F2F2) : gray(0xBDBDBD)) : gray(0x6A6A6A);
    [accent setFill];
    if (_vertical) {
        const CGFloat top = std::min(zero, thumb);
        NSRectFill(NSMakeRect(centre - 1.5, top, 3, std::abs(zero - thumb)));
    }
    const CGFloat size = 12;
    NSRect dot = _vertical ? NSMakeRect(centre - size / 2, thumb - size / 2, size, size)
                           : NSMakeRect(thumb - size / 2, centre - size / 2, size, size);
    [[NSBezierPath bezierPathWithOvalInRect:dot] fill];
}

- (void)track:(NSEvent*)event
{
    if (!_usable)
        return;
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    const CGFloat position = _vertical ? point.y : point.x;
    double fraction = (position - self.start) / self.length;
    fraction = std::clamp(fraction, 0.0, 1.0);
    if (_vertical)
        fraction = 1 - fraction;
    self.value = std::round((_minimum + fraction * (_maximum - _minimum)) * 2) / 2;
    [self sendAction:self.action to:self.target];
}

- (void)mouseDown:(NSEvent*)event { [self track:event]; }
- (void)mouseDragged:(NSEvent*)event { [self track:event]; }

- (void)scrollWheel:(NSEvent*)event
{
    if (!_usable || event.scrollingDeltaY == 0)
        return;
    self.value = _value + (event.scrollingDeltaY > 0 ? 0.5 : -0.5);
    [self sendAction:self.action to:self.target];
}
@end

@interface OpusController : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate>
- (void)poll:(NSTimer*)timer;
@end

@implementation OpusController {
    NSWindow* _window;
    SSContent* _content;
    SSButton* _power;
    NSPopUpButton* _presets;
    NSTextField* _preampField;
    SSRail* _preampRail;
    NSMutableArray<NSView*>* _bandViews;
    NSMutableArray<NSTextField*>* _frequencyFields;
    NSMutableArray<NSTextField*>* _gainFields;
    NSMutableArray<SSRail*>* _rails;
    NSTextField* _bandLabel;
    NSTextField* _bandFrequency;
    NSTextField* _bandQuality;
    NSPopUpButton* _bandFilter;
    NSTextField* _output;
    NSTextField* _status;
    NSButton* _startup;
    NSString* _presetName;
    NSTimer* _timer;
    std::size_t _selectedBand;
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

- (void)toggleStartup:(NSButton*)sender
{
    NSError* error = nil;
    const BOOL ok = sender.state == NSControlStateValueOn
        ? [SMAppService.mainAppService registerAndReturnError:&error]
        : [SMAppService.mainAppService unregisterAndReturnError:&error];
    if (!ok && error)
        [self showStatus:[NSString stringWithFormat:@"Início automático: %@", error.localizedDescription] error:YES];
    if (SMAppService.mainAppService.status == SMAppServiceStatusRequiresApproval) {
        [self showStatus:@"Autorize o System Sound em Ajustes do Sistema > Geral > Itens de Início." error:NO];
        [SMAppService openSystemSettingsLoginItems];
    }
    sender.state = self.startsWithMac ? NSControlStateValueOn : NSControlStateValueOff;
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
    _selectedBand = 0;
    [self buildMenus];
    [self buildWindow];
    [self rebuildBands];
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

#pragma mark - Building blocks

- (NSTextField*)label:(NSString*)text frame:(NSRect)frame align:(NSTextAlignment)align
{
    NSTextField* field = [NSTextField labelWithString:text];
    field.font = uiFont(12);
    field.textColor = gray(0xE4E4E4);
    field.alignment = align;
    field.frame = frame;
    [_content addSubview:field];
    return field;
}

- (NSTextField*)input:(NSRect)frame action:(SEL)action tag:(NSInteger)tag
{
    SSBox* box = [[SSBox alloc] initWithFrame:frame];
    [_content addSubview:box];
    NSTextField* field = [[NSTextField alloc] initWithFrame:NSMakeRect(2, (NSHeight(frame) - 17) / 2, NSWidth(frame) - 4, 17)];
    field.bezeled = NO;
    field.bordered = NO;
    field.drawsBackground = NO;
    field.focusRingType = NSFocusRingTypeNone;
    field.alignment = NSTextAlignmentCenter;
    field.font = uiFont(12);
    field.textColor = gray(0xE4E4E4);
    field.tag = tag;
    field.target = self;
    field.action = action;
    field.delegate = self;
    field.cell.sendsActionOnEndEditing = YES;
    [box addSubview:field];
    return field;
}

- (SSButton*)button:(NSString*)title frame:(NSRect)frame action:(SEL)action
{
    SSButton* button = [[SSButton alloc] initWithFrame:frame];
    button.title = title;
    button.target = self;
    button.action = action;
    [_content addSubview:button];
    return button;
}

- (NSPopUpButton*)popup:(NSRect)frame action:(SEL)action
{
    NSPopUpButton* popup = [[NSPopUpButton alloc] initWithFrame:frame pullsDown:NO];
    SSPopupCell* cell = [[SSPopupCell alloc] initTextCell:@"" pullsDown:NO];
    cell.arrowPosition = NSPopUpNoArrow;
    cell.font = uiFont(12);
    cell.lineBreakMode = NSLineBreakByTruncatingTail;
    popup.cell = cell;
    popup.target = self;
    popup.action = action;
    [_content addSubview:popup];
    return popup;
}

- (void)buildWindow
{
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, windowWidth, windowHeight)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    _window.title = @"System Sound";
    _window.releasedWhenClosed = NO;
    _window.delegate = self;
    _window.backgroundColor = gray(0x161616);
    _content = [[SSContent alloc] initWithFrame:NSMakeRect(0, 0, windowWidth, windowHeight)];
    _window.contentView = _content;
    [_window center];

    // preset row
    [self label:@"Preset" frame:NSMakeRect(14, 11, 46, 17) align:NSTextAlignmentLeft];
    _presets = [self popup:NSMakeRect(64, 8, 190, 22) action:@selector(selectPreset:)];
    [self button:@"Salvar" frame:NSMakeRect(262, 8, 62, 22) action:@selector(savePreset:)];
    [self button:@"Gerenciar…" frame:NSMakeRect(332, 8, 90, 22) action:@selector(openProfiles:)];
    _power = [self button:@"Ativar EQ" frame:NSMakeRect(632, 8, 104, 22) action:@selector(toggleAudio:)];

    // preamp row
    [self label:@"Pré-Amplificador" frame:NSMakeRect(8, 43, 96, 17) align:NSTextAlignmentLeft];
    _preampField = [self input:NSMakeRect(106, 40, 46, 22) action:@selector(preampTyped:) tag:0];
    [self label:@"-30 dB" frame:NSMakeRect(160, 43, 44, 17) align:NSTextAlignmentRight];
    _preampRail = [[SSRail alloc] initWithFrame:NSMakeRect(206, 38, 470, 26)];
    _preampRail.vertical = NO;
    _preampRail.target = self;
    _preampRail.action = @selector(preampMoved:);
    [_content addSubview:_preampRail];
    [self label:@"30 dB" frame:NSMakeRect(684, 43, 52, 17) align:NSTextAlignmentLeft];

    // rails panel and axis
    [self label:@"Frequências" frame:NSMakeRect(8, 75, 70, 17) align:NSTextAlignmentLeft];
    SSPanel* panel = [[SSPanel alloc] initWithFrame:NSMakeRect(panelX, panelY, panelWidth, panelHeight)];
    [_content addSubview:panel];
    [self label:@"+30 dB" frame:NSMakeRect(8, panelY + railMargin - 8, 62, 17) align:NSTextAlignmentRight];
    [self label:@"0 dB" frame:NSMakeRect(8, panelY + panelHeight / 2 - 8, 62, 17) align:NSTextAlignmentRight];
    [self label:@"−30 dB" frame:NSMakeRect(8, panelY + panelHeight - railMargin - 8, 62, 17) align:NSTextAlignmentRight];
    [self label:@"Ganho (dB)" frame:NSMakeRect(8, 401, 66, 17) align:NSTextAlignmentLeft];

    // band editor
    _bandLabel = [self label:@"Banda 1" frame:NSMakeRect(14, 435, 60, 17) align:NSTextAlignmentLeft];
    [self label:@"Frequência (Hz)" frame:NSMakeRect(82, 435, 96, 17) align:NSTextAlignmentLeft];
    _bandFrequency = [self input:NSMakeRect(182, 432, 64, 22) action:@selector(bandFrequencyTyped:) tag:0];
    [self label:@"Q" frame:NSMakeRect(262, 435, 14, 17) align:NSTextAlignmentLeft];
    _bandQuality = [self input:NSMakeRect(282, 432, 64, 22) action:@selector(bandQualityTyped:) tag:0];
    [self label:@"Filtro" frame:NSMakeRect(364, 435, 40, 17) align:NSTextAlignmentLeft];
    _bandFilter = [self popup:NSMakeRect(406, 432, 170, 22) action:@selector(bandFilterChosen:)];
    [_bandFilter addItemsWithTitles:filterNames()];

    // output row
    [self label:@"Saída" frame:NSMakeRect(14, 473, 44, 17) align:NSTextAlignmentLeft];
    _output = [self input:NSMakeRect(64, 470, 190, 22) action:NULL tag:0];
    _output.editable = NO;
    _output.selectable = NO;
    _output.alignment = NSTextAlignmentLeft;
    _status = [self label:@"" frame:NSMakeRect(266, 473, 300, 17) align:NSTextAlignmentLeft];
    _status.textColor = gray(0x7E7E7E);
    _status.lineBreakMode = NSLineBreakByTruncatingTail;
    _startup = [NSButton checkboxWithTitle:@"Iniciar com o Mac" target:self action:@selector(toggleStartup:)];
    _startup.font = uiFont(12);
    _startup.frame = NSMakeRect(586, 471, 150, 20);
    _startup.state = self.startsWithMac ? NSControlStateValueOn : NSControlStateValueOff;
    [_content addSubview:_startup];

    // commands
    [self button:@"Restabelecer" frame:NSMakeRect(14, 506, 106, 24) action:@selector(resetPreset:)];
    [self button:@"Importar…" frame:NSMakeRect(126, 506, 106, 24) action:@selector(importPreset:)];
    [self button:@"Pasta de perfis" frame:NSMakeRect(238, 506, 120, 24) action:@selector(openProfiles:)];
}

- (void)rebuildBands
{
    for (NSView* view in _bandViews)
        [view removeFromSuperview];
    _bandViews = [NSMutableArray array];
    _frequencyFields = [NSMutableArray array];
    _gainFields = [NSMutableArray array];
    _rails = [NSMutableArray array];

    const std::size_t count = std::max<std::size_t>(_preset.bands.size(), 1);
    const CGFloat column = panelWidth / count;
    const CGFloat box = std::min<CGFloat>(46, column - 4);
    for (std::size_t i = 0; i < _preset.bands.size(); ++i) {
        const CGFloat x = panelX + column * i;
        NSTextField* frequency = [self input:NSMakeRect(x + (column - box) / 2, 72, box, 22)
            action:@selector(frequencyTyped:) tag:static_cast<NSInteger>(i)];
        NSTextField* gain = [self input:NSMakeRect(x + (column - box) / 2, 398, box, 22)
            action:@selector(gainTyped:) tag:static_cast<NSInteger>(i)];
        SSRail* rail = [[SSRail alloc] initWithFrame:NSMakeRect(x, panelY, column, panelHeight)];
        rail.tag = static_cast<NSInteger>(i);
        rail.target = self;
        rail.action = @selector(railMoved:);
        [_content addSubview:rail];
        [_frequencyFields addObject:frequency];
        [_gainFields addObject:gain];
        [_rails addObject:rail];
        [_bandViews addObject:frequency.superview];
        [_bandViews addObject:gain.superview];
        [_bandViews addObject:rail];
    }
    if (_selectedBand >= _preset.bands.size())
        _selectedBand = 0;
    [self updateValues];
}

- (void)updateValues
{
    _preampField.stringValue = number(_preset.preamp);
    _preampRail.value = _preset.preamp;
    for (std::size_t i = 0; i < _preset.bands.size(); ++i) {
        const opus::Band& band = _preset.bands[i];
        _frequencyFields[i].stringValue = number(band.frequency);
        _gainFields[i].stringValue = number(band.gain);
        _rails[i].value = band.gain;
        _rails[i].usable = band.enabled && usesGain(band.filter);
        _rails[i].selected = i == _selectedBand;
    }
    [self updateBandEditor];
}

- (void)updateBandEditor
{
    if (_selectedBand >= _preset.bands.size())
        return;
    const opus::Band& band = _preset.bands[_selectedBand];
    _bandLabel.stringValue = [NSString stringWithFormat:@"Banda %zu", _selectedBand + 1];
    _bandFrequency.stringValue = number(band.frequency);
    _bandQuality.stringValue = number(band.quality);
    if (band.filter >= 0 && band.filter < static_cast<int>(filterNames().count))
        [_bandFilter selectItemAtIndex:band.filter];
}

- (void)selectBand:(std::size_t)index
{
    if (index >= _preset.bands.size())
        return;
    _selectedBand = index;
    for (std::size_t i = 0; i < _rails.count; ++i)
        _rails[i].selected = i == index;
    [self updateBandEditor];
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

#pragma mark - Status and audio

- (void)showStatus:(NSString*)message error:(BOOL)error
{
    _status.stringValue = message;
    _status.toolTip = message;
    _status.textColor = error ? NSColor.systemRedColor : gray(0x7E7E7E);
}

- (void)updateAudioStatus
{
    const bool running = _audio.running();
    _power.title = running ? @"Desativar EQ" : @"Ativar EQ";
    _power.active = running;
    NSString* device = running ? [NSString stringWithUTF8String:_audio.outputName().c_str()] : @"";
    _output.stringValue = device.length ? device : @"Saída padrão do sistema";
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
}

#pragma mark - Editing

- (void)preampMoved:(SSRail*)sender
{
    _preset.preamp = sender.value;
    _preampField.stringValue = number(_preset.preamp);
    [self storePreset];
}

- (void)preampTyped:(NSTextField*)sender
{
    double value = _preset.preamp;
    if (parseNumber(sender.stringValue, value))
        _preset.preamp = std::clamp(std::round(value * 10) / 10, -30.0, 30.0);
    _preampField.stringValue = number(_preset.preamp);
    _preampRail.value = _preset.preamp;
    [self storePreset];
}

- (void)railMoved:(SSRail*)sender
{
    const auto index = static_cast<std::size_t>(sender.tag);
    if (index >= _preset.bands.size())
        return;
    [self selectBand:index];
    _preset.bands[index].gain = sender.value;
    _gainFields[index].stringValue = number(sender.value);
    [self storePreset];
}

- (void)gainTyped:(NSTextField*)sender
{
    const auto index = static_cast<std::size_t>(sender.tag);
    if (index >= _preset.bands.size())
        return;
    double value = _preset.bands[index].gain;
    if (parseNumber(sender.stringValue, value))
        _preset.bands[index].gain = std::clamp(std::round(value * 10) / 10, -30.0, 30.0);
    [self selectBand:index];
    sender.stringValue = number(_preset.bands[index].gain);
    _rails[index].value = _preset.bands[index].gain;
    [self storePreset];
}

- (void)setFrequency:(double)value forBand:(std::size_t)index
{
    _preset.bands[index].frequency = std::clamp(std::round(value), 1.0, 22050.0);
    _frequencyFields[index].stringValue = number(_preset.bands[index].frequency);
    if (index == _selectedBand)
        _bandFrequency.stringValue = number(_preset.bands[index].frequency);
    [self storePreset];
}

- (void)frequencyTyped:(NSTextField*)sender
{
    const auto index = static_cast<std::size_t>(sender.tag);
    if (index >= _preset.bands.size())
        return;
    double value = _preset.bands[index].frequency;
    parseNumber(sender.stringValue, value);
    [self selectBand:index];
    [self setFrequency:value forBand:index];
}

- (void)bandFrequencyTyped:(NSTextField*)sender
{
    if (_selectedBand >= _preset.bands.size())
        return;
    double value = _preset.bands[_selectedBand].frequency;
    parseNumber(sender.stringValue, value);
    [self setFrequency:value forBand:_selectedBand];
}

- (void)bandQualityTyped:(NSTextField*)sender
{
    if (_selectedBand >= _preset.bands.size())
        return;
    double value = _preset.bands[_selectedBand].quality;
    if (parseNumber(sender.stringValue, value) && value > 0)
        _preset.bands[_selectedBand].quality = std::min(std::round(value * 100) / 100, 100.0);
    sender.stringValue = number(_preset.bands[_selectedBand].quality);
    [self storePreset];
}

- (void)bandFilterChosen:(NSPopUpButton*)sender
{
    if (_selectedBand >= _preset.bands.size())
        return;
    _preset.bands[_selectedBand].filter = static_cast<int>(sender.indexOfSelectedItem);
    _rails[_selectedBand].usable = _preset.bands[_selectedBand].enabled && usesGain(_preset.bands[_selectedBand].filter);
    [self storePreset];
}

#pragma mark - Profiles UI

- (void)resetPreset:(id)sender
{
    (void)sender;
    _preset = opus::flatPreset();
    _presetName = @"Equalização plana";
    _selectedBand = 0;
    [self rebuildBands];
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
    _selectedBand = 0;
    [self rebuildBands];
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
