#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include "SystemAudio.h"
#include <cmath>
#include <exception>
#include <utility>

namespace {
NSString* const savedPreset = @"LastPeacePreset";
NSString* const savedName = @"LastPresetName";

NSTextField* label(NSString* value, NSFont* font)
{
    NSTextField* field = [NSTextField labelWithString:value];
    field.font = font;
    return field;
}

NSStackView* horizontal(NSArray<NSView*>* views)
{
    auto* stack = [NSStackView stackViewWithViews:views];
    stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    stack.alignment = NSLayoutAttributeCenterY;
    stack.spacing = 10;
    return stack;
}

NSView* flexibleSpace()
{
    auto* spacer = [NSView new];
    [spacer setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return spacer;
}

NSString* db(double value)
{
    return [NSString localizedStringWithFormat:@"%+.1f dB", value];
}

NSString* frequencyLabel(double value)
{
    return value >= 1000 ? [NSString localizedStringWithFormat:@"%g kHz", value / 1000]
                         : [NSString localizedStringWithFormat:@"%g Hz", value];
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
}

@interface OpusGlassPanel : NSView
@end

@implementation OpusGlassPanel
- (void)drawRect:(NSRect)dirtyRect
{
    [super drawRect:dirtyRect];
    NSBezierPath* outline = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5)
        xRadius:16 yRadius:16];
    NSColor* slate = [NSColor colorWithSRGBRed:0.15 green:0.22 blue:0.30 alpha:1];
    NSColor* navy = [NSColor colorWithSRGBRed:0.08 green:0.13 blue:0.20 alpha:1];
    NSGradient* glass = [[NSGradient alloc] initWithStartingColor:navy endingColor:slate];
    [glass drawInBezierPath:outline angle:90];

    [[NSColor colorWithSRGBRed:0.49 green:0.62 blue:0.74 alpha:0.58] setStroke];
    outline.lineWidth = 1;
    [outline stroke];
}
@end

@interface OpusController : NSObject <NSApplicationDelegate, NSWindowDelegate>
- (void)poll:(NSTimer*)timer;
@end

@implementation OpusController {
    NSWindow* _window;
    NSButton* _power;
    NSSlider* _preamp;
    NSTextField* _preampValue;
    NSPopUpButton* _presets;
    NSScrollView* _bands;
    NSTextField* _status;
    NSArray<NSTextField*>* _gainLabels;
    NSArray<NSURL*>* _factoryPresets;
    NSString* _presetName;
    NSTimer* _timer;
    opus::Preset _preset;
    opus::SystemAudio _audio;
}

- (void)applicationDidFinishLaunching:(NSNotification*)notification
{
    (void)notification;
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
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
    NSURL* bundle = NSBundle.mainBundle.resourceURL;
    NSMutableArray<NSURL*>* profiles = [NSMutableArray array];
    for (NSString* name in @[@"Bass Boost", @"Classic", @"Dance", @"Rock", @"Vocal"]) {
        NSURL* url = [bundle URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"peace"]];
        if ([url checkResourceIsReachableAndReturnError:nullptr])
            [profiles addObject:url];
    }
    _factoryPresets = profiles.copy;
    [self buildMenus];
    [self buildWindow];
    [self updateControls];
    [self updateAudioStatus];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(poll:)
        userInfo:nil repeats:YES];
    [_window makeKeyAndOrderFront:nil];
    [NSApp activate];
}

- (void)buildMenus
{
    NSMenu* menu = [NSMenu new];
    NSMenuItem* app = [[NSMenuItem alloc] initWithTitle:@"Equalizer Opus" action:nullptr keyEquivalent:@""];
    NSMenu* appMenu = [[NSMenu alloc] initWithTitle:@"Equalizer Opus"];
    [appMenu addItemWithTitle:@"Sobre o Equalizer Opus" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [appMenu addItem:NSMenuItem.separatorItem];
    [appMenu addItemWithTitle:@"Encerrar Equalizer Opus" action:@selector(terminate:) keyEquivalent:@"q"];
    app.submenu = appMenu;
    [menu addItem:app];

    NSMenuItem* file = [[NSMenuItem alloc] initWithTitle:@"Arquivo" action:nullptr keyEquivalent:@""];
    NSMenu* fileMenu = [[NSMenu alloc] initWithTitle:@"Arquivo"];
    [fileMenu addItemWithTitle:@"Importar preset…" action:@selector(importPreset:) keyEquivalent:@"o"].target = self;
    [fileMenu addItemWithTitle:@"Salvar preset…" action:@selector(exportPreset:) keyEquivalent:@"s"].target = self;
    file.submenu = fileMenu;
    [menu addItem:file];
    NSApp.mainMenu = menu;
}

- (void)buildWindow
{
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 866, 440)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    _window.title = @"Equalizer Opus";
    _window.backgroundColor = [NSColor colorWithSRGBRed:0.063 green:0.094 blue:0.141 alpha:1];
    _window.contentMinSize = NSMakeSize(590, 410);
    _window.releasedWhenClosed = NO;
    _window.delegate = self;
    [_window center];

    NSFont* controlFont = [NSFont systemFontOfSize:13];
    _presets = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [_presets.widthAnchor constraintLessThanOrEqualToConstant:274].active = YES;
    _presets.cell.lineBreakMode = NSLineBreakByTruncatingTail;
    [_presets setAccessibilityLabel:@"Preset"];
    _presets.target = self;
    _presets.action = @selector(selectPreset:);
    _power = [NSButton buttonWithTitle:@"Ativar equalizador" target:self action:@selector(toggleAudio:)];
    _power.bezelStyle = NSBezelStyleRounded;
    NSButton* save = [NSButton buttonWithTitle:@"Salvar…" target:self action:@selector(exportPreset:)];
    NSStackView* top = horizontal(@[label(@"Preset", controlFont), _presets, save, flexibleSpace(), _power]);

    _preamp = [NSSlider sliderWithValue:0 minValue:-30 maxValue:30 target:self action:@selector(preampChanged:)];
    _preamp.continuous = YES;
    [_preamp setAccessibilityLabel:@"Ganho do pré-amplificador"];
    [_preamp.widthAnchor constraintGreaterThanOrEqualToConstant:180].active = YES;
    _preampValue = label(db(0), [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium]);
    _preampValue.alignment = NSTextAlignmentRight;
    [_preampValue.widthAnchor constraintEqualToConstant:70].active = YES;
    NSStackView* preampRow = horizontal(@[label(@"Pré-amplificador", controlFont), _preamp, _preampValue]);

    _bands = [NSScrollView new];
    _bands.hasHorizontalScroller = YES;
    _bands.autohidesScrollers = YES;
    _bands.drawsBackground = NO;
    _bands.translatesAutoresizingMaskIntoConstraints = NO;
    [_bands.heightAnchor constraintGreaterThanOrEqualToConstant:214].active = YES;
    OpusGlassPanel* bandsPanel = [OpusGlassPanel new];
    [bandsPanel addSubview:_bands];
    [NSLayoutConstraint activateConstraints:@[
        [_bands.leadingAnchor constraintEqualToAnchor:bandsPanel.leadingAnchor constant:12],
        [_bands.trailingAnchor constraintEqualToAnchor:bandsPanel.trailingAnchor constant:-12],
        [_bands.topAnchor constraintEqualToAnchor:bandsPanel.topAnchor constant:10],
        [_bands.bottomAnchor constraintEqualToAnchor:bandsPanel.bottomAnchor constant:-10]
    ]];

    NSButton* import = [NSButton buttonWithTitle:@"Importar…" target:self action:@selector(importPreset:)];
    NSButton* reset = [NSButton buttonWithTitle:@"Equalização plana" target:self action:@selector(resetPreset:)];
    NSStackView* commands = horizontal(@[import, flexibleSpace(), reset]);
    _status = label(@"", [NSFont systemFontOfSize:12]);
    _status.textColor = NSColor.secondaryLabelColor;
    _status.lineBreakMode = NSLineBreakByTruncatingTail;
    [_status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
        forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSStackView* root = [NSStackView stackViewWithViews:@[top, preampRow, bandsPanel, commands, _status]];
    root.orientation = NSUserInterfaceLayoutOrientationVertical;
    root.alignment = NSLayoutAttributeLeading;
    root.spacing = 14;
    root.translatesAutoresizingMaskIntoConstraints = NO;

    NSView* content = _window.contentView;
    [content addSubview:root];
    [NSLayoutConstraint activateConstraints:@[
        [root.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:24],
        [root.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-24],
        [root.topAnchor constraintEqualToAnchor:content.topAnchor constant:22],
        [root.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-20]
    ]];
    for (NSView* row in root.arrangedSubviews)
        [row.widthAnchor constraintEqualToAnchor:root.widthAnchor].active = YES;
}

- (void)updateControls
{
    _preamp.doubleValue = _preset.preamp;
    _preampValue.stringValue = db(_preset.preamp);
    [_presets removeAllItems];
    [_presets addItemWithTitle:[@"Atual: " stringByAppendingString:_presetName]];
    _presets.lastItem.tag = -2;
    [_presets.menu addItem:NSMenuItem.separatorItem];
    [_presets addItemWithTitle:@"Equalização plana"];
    _presets.lastItem.tag = -1;
    for (NSInteger index = 0; index < static_cast<NSInteger>(_factoryPresets.count); ++index) {
        [_presets addItemWithTitle:_factoryPresets[index].URLByDeletingPathExtension.lastPathComponent];
        _presets.lastItem.tag = index;
    }
    [_presets selectItemAtIndex:0];

    const CGFloat columnWidth = 62;
    const CGFloat canvasHeight = 200;
    auto* container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, columnWidth * _preset.bands.size(), canvasHeight)];
    NSMutableArray<NSTextField*>* gainLabels = [NSMutableArray array];
    for (std::size_t i = 0; i < _preset.bands.size(); ++i) {
        const opus::Band& band = _preset.bands[i];
        const CGFloat x = columnWidth * i;
        auto* frequency = label(frequencyLabel(band.frequency), [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold]);
        frequency.frame = NSMakeRect(x, 172, columnWidth, 18);
        frequency.alignment = NSTextAlignmentCenter;
        frequency.toolTip = [NSString localizedStringWithFormat:@"Q %g", band.quality];
        [container addSubview:frequency];

        NSSlider* slider = [[NSSlider alloc] initWithFrame:NSMakeRect(x + (columnWidth - 24) / 2, 34, 24, 130)];
        slider.minValue = -30;
        slider.maxValue = 30;
        slider.doubleValue = band.gain;
        slider.continuous = YES;
        slider.tag = static_cast<NSInteger>(i);
        slider.target = self;
        slider.action = @selector(bandChanged:);
        slider.enabled = band.enabled && (band.filter == 0 || band.filter == 4 || band.filter == 5 ||
            band.filter == 8 || band.filter == 9);
        [slider setAccessibilityLabel:[NSString stringWithFormat:@"Ganho em %@", frequency.stringValue]];
        [container addSubview:slider];

        auto* gain = label(db(band.gain), [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular]);
        gain.frame = NSMakeRect(x, 7, columnWidth, 18);
        gain.alignment = NSTextAlignmentCenter;
        gain.textColor = NSColor.secondaryLabelColor;
        [gainLabels addObject:gain];
        [container addSubview:gain];
    }
    _gainLabels = gainLabels.copy;
    _bands.documentView = container;
    [_bands.contentView scrollToPoint:NSZeroPoint];
    [_bands reflectScrolledClipView:_bands.contentView];
}

- (void)showStatus:(NSString*)message error:(BOOL)error
{
    _status.stringValue = message;
    _status.toolTip = message;
    _status.textColor = error ? NSColor.systemRedColor : NSColor.secondaryLabelColor;
}

- (void)updateAudioStatus
{
    _power.title = _audio.running() ? @"Desativar equalizador" : @"Ativar equalizador";
    _power.keyEquivalent = _audio.running() ? @"" : @"\r";
    if (_audio.running()) {
        NSString* device = [NSString stringWithUTF8String:_audio.outputName().c_str()];
        NSString* state = _audio.receivedAudio() ? @"Ativo" : @"Ativo • aguardando áudio";
        [self showStatus:device.length ? [NSString stringWithFormat:@"%@ • %@", state, device] : state error:NO];
    } else {
        [self showStatus:@"Equalizador desligado" error:NO];
    }
}

- (void)startAudio
{
    try {
        _audio.start(_preset);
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

- (void)preampChanged:(NSSlider*)sender
{
    _preset.preamp = std::round(sender.doubleValue * 10) / 10;
    _preampValue.stringValue = db(_preset.preamp);
    [self storePreset];
}

- (void)bandChanged:(NSSlider*)sender
{
    const auto index = static_cast<std::size_t>(sender.tag);
    if (index >= _preset.bands.size())
        return;
    _preset.bands[index].gain = std::round(sender.doubleValue * 10) / 10;
    _gainLabels[index].stringValue = db(_preset.bands[index].gain);
    [self storePreset];
}

- (void)resetPreset:(id)sender
{
    (void)sender;
    _preset = opus::flatPreset();
    _presetName = @"Equalização plana";
    [self updateControls];
    [self storePreset];
}

- (void)selectPreset:(NSPopUpButton*)sender
{
    const auto selected = sender.selectedItem.tag;
    if (selected == -1) {
        [self resetPreset:sender];
    } else if (selected >= 0 && selected < static_cast<NSInteger>(_factoryPresets.count)) {
        [self loadPreset:_factoryPresets[selected]];
    }
}

- (void)loadPreset:(NSURL*)url
{
    NSNumber* size = nil;
    if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:nullptr] || size.unsignedLongLongValue > 1024 * 1024) {
        [self showPresetError:@"Selecione um arquivo .peace de até 1 MB."];
        return;
    }
    NSString* text = readPresetText([NSData dataWithContentsOfURL:url]);
    if (!text.UTF8String) {
        [self showPresetError:@"O preset não pôde ser lido."];
        return;
    }
    try {
        _preset = opus::readPeacePreset(text.UTF8String);
    } catch (const std::exception& error) {
        [self showPresetError:[NSString stringWithUTF8String:error.what()]];
        return;
    }
    _presetName = url.URLByDeletingPathExtension.lastPathComponent;
    [self updateControls];
    [self storePreset];
}

- (void)showPresetError:(NSString*)message
{
    [_presets selectItemAtIndex:0];
    NSAlert* alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = @"Não foi possível importar o preset";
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
        if (response == NSModalResponseOK)
            [self loadPreset:panel.URL];
    }];
}

- (void)exportPreset:(id)sender
{
    (void)sender;
    NSSavePanel* panel = [NSSavePanel savePanel];
    panel.allowedContentTypes = @[peaceFileType()];
    panel.nameFieldStringValue = [_presetName stringByAppendingPathExtension:@"peace"];
    [panel beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response != NSModalResponseOK)
            return;
        const auto serialized = opus::writePeacePreset(self->_preset);
        NSData* data = [NSData dataWithBytes:serialized.data() length:serialized.size()];
        if (![data writeToURL:panel.URL options:NSDataWritingAtomic error:nullptr]) {
            NSAlert* alert = [NSAlert new];
            alert.messageText = @"Não foi possível salvar o preset";
            alert.informativeText = @"Escolha uma pasta em que você possa salvar arquivos.";
            [alert beginSheetModalForWindow:self->_window completionHandler:nil];
        }
    }];
}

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
