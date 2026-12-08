// System Sound for macOS: the application. The window has the same parts as the Windows
// interface (preset row, graph of the bands or of the curve, band table, settings with
// Áudio, Geral and Sobre). Presets live in ~/Documents/System Sound.
#import <AppKit/AppKit.h>
#import <CoreServices/CoreServices.h>
#import <ServiceManagement/ServiceManagement.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "MainView.h"
#import "SettingsView.h"
#include "SystemAudio.h"

#include <algorithm>
#include <exception>
#include <string>
#include <vector>

namespace {
NSString* const savedPreset = @"LastPeacePreset";
NSString* const savedName = @"LastPresetName";
NSString* const savedRunning = @"EqualizerEnabled";
NSString* const startupInitialized = @"StartupInitialized";
NSString* const profilesSeeded = @"ProfilesSeeded";
NSString* const lastUpdateCheck = @"LastUpdateCheck";
NSString* const savedAccent = @"AccentColor";
NSString* const savedDevicePresets = @"DevicePresets";     // output device UID -> preset file name
NSString* const savedAutoUpdates = @"AutomaticUpdates";
NSString* const dismissedUpdate = @"DismissedUpdate";
NSString* const oldFlatName = @"Equalização plana";      // name of the unsaved preset before 2.0
NSString* const releasesApi = @"https://api.github.com/repos/oigorbrazil/system-sound/releases/latest";
NSString* const projectPage = @"https://github.com/oigorbrazil/system-sound";
NSString* const releasesPage = @"https://github.com/oigorbrazil/system-sound/releases";
NSToolbarItemIdentifier const powerItem = @"Power";
NSToolbarItemIdentifier const gearItem = @"Settings";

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
    if (data.length >= 2 && ((bytes[0] == 0xff && bytes[1] == 0xfe) || (bytes[0] == 0xfe && bytes[1] == 0xff)))
        return [[NSString alloc] initWithData:data encoding:NSUTF16StringEncoding];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:data encoding:NSWindowsCP1252StringEncoding];
}

UTType* peaceFileType()
{
    return [UTType typeWithFilenameExtension:@"peace" conformingToType:UTTypeData] ?: UTTypeData;
}

std::string presetText(const opus::Preset& preset)
{
    return opus::writePeacePreset(preset);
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

AudioObjectID defaultOutputDevice()
{
    const AudioObjectPropertyAddress address{kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    AudioObjectID device = kAudioObjectUnknown;
    UInt32 size = sizeof(device);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, nullptr, &size, &device) != noErr)
        return kAudioObjectUnknown;
    return device;
}

// UID of the default output device, or nil.
NSString* defaultOutputUID()
{
    const AudioObjectID device = defaultOutputDevice();
    return device == kAudioObjectUnknown ? nil : deviceString(device, kAudioDevicePropertyDeviceUID);
}

// Output devices as {uid, name, device}, without aggregate devices (the equalizer's own capture device is one).
NSArray<NSDictionary<NSString*, id>*>* outputDevices()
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
            [result addObject:@{@"uid": uid, @"name": name.length ? name : uid, @"device": @(device)}];
    }
    return result;
}

bool setDefaultOutput(AudioObjectID device)
{
    const AudioObjectPropertyAddress address{kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    return AudioObjectSetPropertyData(kAudioObjectSystemObject, &address, 0, nullptr, sizeof(device), &device) == noErr;
}

NSString* cleanName(NSString* name)
{
    NSString* clean = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:\\"]] componentsJoinedByString:@"-"];
    clean = [clean stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    while ([clean hasPrefix:@"."])
        clean = [clean substringFromIndex:1];
    return clean;
}
}

@interface OpusController : NSObject <NSApplicationDelegate, NSWindowDelegate, NSToolbarDelegate, NSMenuDelegate, SSMainDelegate, SSSettingsDelegate>
@end

@implementation OpusController {
    NSWindow* _window;
    SSMainView* _view;
    SSTitleButton* _power;
    SSTitleButton* _gear;
    NSWindow* _settings;
    SSSettingsView* _settingsView;
    NSWindow* _picker;
    opus::Preset _preset;
    std::string _saved;        // the preset as last saved or loaded, for the unsaved-changes dot
    NSString* _presetName;     // empty: no saved preset
    opus::SystemAudio _audio;
    NSString* _audioError;
    NSString* _outputUID;      // default output followed for the automatic presets
    NSTimer* _timer;
    NSTimer* _visualizer;
    NSStatusItem* _statusItem;     // menu bar icon: the app keeps running with the window closed
    BOOL _checking, _releaseChecked, _releaseOk;
    NSString* _latest;         // newest version on GitHub, when newer than this one
    NSString* _download;
}

#pragma mark - Presets folder

- (NSURL*)profilesFolder
{
    NSURL* documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    return [documents URLByAppendingPathComponent:@"System Sound" isDirectory:YES];
}

- (NSURL*)urlForName:(NSString*)name
{
    return [self.profilesFolder URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"peace"]];
}

- (void)copyFactoryPresets:(BOOL)overwrite
{
    NSFileManager* files = NSFileManager.defaultManager;
    [files createDirectoryAtURL:self.profilesFolder withIntermediateDirectories:YES attributes:nil error:nullptr];
    for (NSURL* url in [files contentsOfDirectoryAtURL:NSBundle.mainBundle.resourceURL includingPropertiesForKeys:nil options:0 error:nullptr]) {
        if (![url.pathExtension.lowercaseString isEqualToString:@"peace"])
            continue;
        NSURL* target = [self.profilesFolder URLByAppendingPathComponent:url.lastPathComponent];
        const bool exists = [target checkResourceIsReachableAndReturnError:nullptr];
        if (exists && !overwrite)
            continue;
        if (exists)
            [files removeItemAtURL:target error:nullptr];
        [files copyItemAtURL:url toURL:target error:nullptr];
    }
}

- (void)prepareProfiles
{
    [NSFileManager.defaultManager createDirectoryAtURL:self.profilesFolder withIntermediateDirectories:YES attributes:nil error:nullptr];
    auto* preferences = NSUserDefaults.standardUserDefaults;
    if ([preferences boolForKey:profilesSeeded])
        return;
    [self copyFactoryPresets:NO];
    [preferences setBool:YES forKey:profilesSeeded];
}

- (NSArray<NSString*>*)presetNames
{
    NSArray<NSURL*>* items = [NSFileManager.defaultManager contentsOfDirectoryAtURL:self.profilesFolder includingPropertiesForKeys:nil
                                                                            options:NSDirectoryEnumerationSkipsHiddenFiles error:nullptr];
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    for (NSURL* url in items)
        if ([url.pathExtension.lowercaseString isEqualToString:@"peace"])
            [names addObject:url.URLByDeletingPathExtension.lastPathComponent];
    [names sortUsingSelector:@selector(localizedStandardCompare:)];
    return names;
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

#pragma mark - Updates

// Asks GitHub Releases for the newest version. At launch this runs at most once a day.
- (void)checkForUpdates:(BOOL)manual
{
    auto* preferences = NSUserDefaults.standardUserDefaults;
    if (!manual) {
        NSDate* last = [preferences objectForKey:lastUpdateCheck];
        if ([last isKindOfClass:NSDate.class] && -last.timeIntervalSinceNow < 24 * 60 * 60)
            return;
    }
    if (_checking)
        return;
    _checking = YES;
    [self refreshSettings];
    [preferences setObject:NSDate.date forKey:lastUpdateCheck];
    NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:releasesApi]];
    [request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"SystemSound" forHTTPHeaderField:@"User-Agent"];
    NSURLSessionDataTask* task = [NSURLSession.sharedSession dataTaskWithRequest:request
                                                               completionHandler:^(NSData* data, NSURLResponse* response, NSError* error) {
        NSDictionary* release = nil;
        if (!error && data && [response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse*)response).statusCode == 200) {
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([json isKindOfClass:NSDictionary.class])
                release = json;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self handleRelease:release];
        });
    }];
    [task resume];
}

- (void)handleRelease:(NSDictionary*)release
{
    _checking = NO;
    _releaseChecked = YES;
    NSString* current = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"0";
    id tag = release[@"tag_name"];
    _releaseOk = [tag isKindOfClass:NSString.class] && [tag length];
    _latest = nil;
    _download = nil;
    if (_releaseOk) {
        NSString* latest = [tag hasPrefix:@"v"] ? [tag substringFromIndex:1] : tag;
        if (compareVersions(latest, current) > 0) {
            _latest = latest;
            _download = [release[@"html_url"] isKindOfClass:NSString.class] ? release[@"html_url"] : releasesPage;
            id assets = release[@"assets"];
            if ([assets isKindOfClass:NSArray.class])
                for (id asset in assets) {
                    if (![asset isKindOfClass:NSDictionary.class])
                        continue;
                    id name = asset[@"name"], url = asset[@"browser_download_url"];
                    if ([name isKindOfClass:NSString.class] && [url isKindOfClass:NSString.class] && [[name pathExtension].lowercaseString isEqualToString:@"dmg"]) {
                        _download = url;
                        break;
                    }
                }
        }
    }
    [self updateBanner];
    [self refreshSettings];
}

- (void)downloadUpdate
{
    NSURL* url = [NSURL URLWithString:_download ?: releasesPage];
    if (url)
        [NSWorkspace.sharedWorkspace openURL:url];
}

#pragma mark - Life cycle

- (void)applicationDidFinishLaunching:(NSNotification*)notification
{
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    auto* preferences = NSUserDefaults.standardUserDefaults;
    NSNumber* accent = [preferences objectForKey:savedAccent];
    ui::accent = accent ? accent.unsignedIntValue & 0xFFFFFF : ui::color::defaultAccent;
    [self prepareProfiles];
    [self prepareStartup];

    _preset = opus::flatPreset();
    _presetName = @"";
    NSString* last = [preferences stringForKey:savedPreset];
    if (last.length) {
        try {
            _preset = opus::readPeacePreset(last.UTF8String);
            _presetName = [preferences stringForKey:savedName] ?: @"";
        } catch (const std::exception&) {
            // a damaged preference leaves a usable flat preset
        }
    }
    if ([_presetName isEqualToString:oldFlatName])
        _presetName = @"";
    _saved = presetText(_preset);
    if (_presetName.length) {
        // what the file holds, so that edits made before closing still show as unsaved
        NSString* text = readPresetText([NSData dataWithContentsOfURL:[self urlForName:_presetName]]);
        if (text.UTF8String) {
            try {
                _saved = presetText(opus::readPeacePreset(text.UTF8String));
            } catch (const std::exception&) {
            }
        } else {
            _presetName = @"";
        }
    }

    [self buildMenus];
    [self buildWindow];
    _outputUID = defaultOutputUID();
    if ([preferences boolForKey:savedRunning])
        [self startAudio];
    [self updateState];
    [_view presetReplaced];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(poll:) userInfo:nil repeats:YES];
    _visualizer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 30 target:self selector:@selector(visualize:) userInfo:nil repeats:YES];
    [self buildStatusItem];
    if (!self.launchedAtLogin) {
        [_window makeKeyAndOrderFront:nil];
        [NSApp activate];
    }
    // -OpenSettings 0, 1 or 2 opens a page of the settings at launch; 3 the color picker
    if (NSNumber* page = [preferences objectForKey:@"OpenSettings"]) {
        [self showSettings:@(std::min<NSInteger>(page.integerValue, 2))];
        if (page.integerValue == 3)
            [self settingsCustomColor];
    }
    if (self.automaticUpdates)
        [self checkForUpdates:NO];
}

- (NSMenuItem*)item:(NSString*)title action:(SEL)action key:(NSString*)key menu:(NSMenu*)menu
{
    NSMenuItem* item = [menu addItemWithTitle:title action:action keyEquivalent:key];
    item.target = self;
    return item;
}

- (void)buildMenus
{
    NSMenu* bar = [NSMenu new];
    NSMenuItem* app = [[NSMenuItem alloc] initWithTitle:@"System Sound" action:nullptr keyEquivalent:@""];
    NSMenu* appMenu = [[NSMenu alloc] initWithTitle:@"System Sound"];
    [self item:@"Sobre o System Sound" action:@selector(showAbout:) key:@"" menu:appMenu];
    [self item:@"Procurar atualizações…" action:@selector(checkNowFromMenu:) key:@"" menu:appMenu];
    [appMenu addItem:NSMenuItem.separatorItem];
    [self item:@"Configurações…" action:@selector(showSettings:) key:@"," menu:appMenu];
    [appMenu addItem:NSMenuItem.separatorItem];
    [appMenu addItemWithTitle:@"Ocultar System Sound" action:@selector(hide:) keyEquivalent:@"h"];
    [appMenu addItemWithTitle:@"Encerrar System Sound" action:@selector(terminate:) keyEquivalent:@"q"];
    app.submenu = appMenu;
    [bar addItem:app];

    NSMenuItem* file = [[NSMenuItem alloc] initWithTitle:@"Preset" action:nullptr keyEquivalent:@""];
    NSMenu* fileMenu = [[NSMenu alloc] initWithTitle:@"Preset"];
    [self item:@"Salvar" action:@selector(saveFromMenu:) key:@"s" menu:fileMenu];
    [self item:@"Salvar como…" action:@selector(saveAs:) key:@"S" menu:fileMenu];
    [fileMenu addItem:NSMenuItem.separatorItem];
    [self item:@"Importar…" action:@selector(importPreset:) key:@"o" menu:fileMenu];
    [self item:@"Exportar…" action:@selector(exportPreset:) key:@"e" menu:fileMenu];
    [fileMenu addItem:NSMenuItem.separatorItem];
    [self item:@"Abrir pasta de presets" action:@selector(openProfiles:) key:@"" menu:fileMenu];
    file.submenu = fileMenu;
    [bar addItem:file];

    NSMenuItem* edit = [[NSMenuItem alloc] initWithTitle:@"Editar" action:nullptr keyEquivalent:@""];
    NSMenu* editMenu = [[NSMenu alloc] initWithTitle:@"Editar"];
    [editMenu addItemWithTitle:@"Recortar" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"Copiar" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"Colar" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"Selecionar tudo" action:@selector(selectAll:) keyEquivalent:@"a"];
    edit.submenu = editMenu;
    [bar addItem:edit];

    NSMenuItem* window = [[NSMenuItem alloc] initWithTitle:@"Janela" action:nullptr keyEquivalent:@""];
    NSMenu* windowMenu = [[NSMenu alloc] initWithTitle:@"Janela"];
    [windowMenu addItemWithTitle:@"Minimizar" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [windowMenu addItemWithTitle:@"Fechar" action:@selector(performClose:) keyEquivalent:@"w"];
    window.submenu = windowMenu;
    [bar addItem:window];
    NSApp.windowsMenu = windowMenu;
    NSApp.mainMenu = bar;
}

- (void)buildWindow
{
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1040, 660)
                                          styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                                                    NSWindowStyleMaskFullSizeContentView
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.title = @"System Sound";
    _window.titleVisibility = NSWindowTitleHidden;      // the view draws the logo and the name
    _window.titlebarAppearsTransparent = YES;
    _window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    _window.releasedWhenClosed = NO;
    _window.delegate = self;
    _window.backgroundColor = ui::rgb(ui::color::window);
    _window.tabbingMode = NSWindowTabbingModeDisallowed;

    __weak OpusController* weakSelf = self;
    _power = [[SSTitleButton alloc] initWithFrame:NSMakeRect(0, 0, 112, 28)];
    _power.kind = 0;
    _power.action = ^{
        [weakSelf mainPower];
    };
    _gear = [[SSTitleButton alloc] initWithFrame:NSMakeRect(0, 0, 36, 32)];
    _gear.kind = 1;
    _gear.action = ^{
        [weakSelf showSettings:nil];
    };
    NSToolbar* toolbar = [[NSToolbar alloc] initWithIdentifier:@"SystemSoundTitle"];
    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    _window.toolbar = toolbar;
    _window.toolbarStyle = NSWindowToolbarStyleUnified;

    _view = [[SSMainView alloc] initWithFrame:NSMakeRect(0, 0, 1040, 660)];
    _view.delegate = self;
    _view.preset = &_preset;
    _window.contentView = _view;
    [_window setContentSize:NSMakeSize(1040, 660)];
    [_window center];
    [_window setFrameAutosaveName:@"MainWindow"];
}

- (NSArray<NSToolbarItemIdentifier>*)toolbarDefaultItemIdentifiers:(NSToolbar*)toolbar
{
    return @[NSToolbarFlexibleSpaceItemIdentifier, powerItem, gearItem];
}

- (NSArray<NSToolbarItemIdentifier>*)toolbarAllowedItemIdentifiers:(NSToolbar*)toolbar
{
    return [self toolbarDefaultItemIdentifiers:toolbar];
}

- (NSToolbarItem*)toolbar:(NSToolbar*)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier willBeInsertedIntoToolbar:(BOOL)flag
{
    NSToolbarItem* item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    const bool power = [identifier isEqualToString:powerItem];
    item.view = power ? _power : _gear;
    item.label = power ? @"Equalizador" : @"Configurações";
    item.toolTip = power ? @"Ligar ou desligar o equalizador" : @"Configurações";
    item.bordered = NO;
    return item;
}

#pragma mark - State shown

- (BOOL)modified
{
    return presetText(_preset) != _saved;
}

- (NSString*)outputName
{
    if (_audio.running()) {
        NSString* name = [NSString stringWithUTF8String:_audio.outputName().c_str()];
        if (name.length)
            return name;
    }
    NSString* uid = defaultOutputUID();
    for (NSDictionary* output in outputDevices())
        if ([output[@"uid"] isEqualToString:uid])
            return output[@"name"];
    return @"Saída padrão";
}

- (void)updateBanner
{
    NSString* dismissed = [NSUserDefaults.standardUserDefaults stringForKey:dismissedUpdate];
    if (_audioError.length) {
        _view.bannerText = _audioError;
        _view.bannerButton = @"Tentar de novo";
        _view.bannerError = YES;
    } else if (_latest.length && ![_latest isEqualToString:dismissed]) {
        _view.bannerText = [NSString stringWithFormat:@"A versão %@ do System Sound está disponível.", _latest];
        _view.bannerButton = @"Baixar";
        _view.bannerError = NO;
    } else {
        _view.bannerText = @"";
        _view.bannerButton = @"";
        _view.bannerError = NO;
    }
    _gear.badge = _latest.length > 0;
    _statusItem.button.appearsDisabled = !_audio.running();
}

- (void)updateState
{
    const bool running = _audio.running();
    _view.running = running;
    _power.on = running;
    _view.presetName = _presetName;
    _view.modified = self.modified;
    _view.outputName = self.outputName;
    [self updateBanner];
}

- (void)storePreset
{
    auto* preferences = NSUserDefaults.standardUserDefaults;
    [preferences setObject:[NSString stringWithUTF8String:presetText(_preset).c_str()] forKey:savedPreset];
    [preferences setObject:_presetName forKey:savedName];
}

// A whole other preset was loaded or started.
- (void)presetReplaced
{
    if (_audio.running())
        _audio.configure(_preset);
    [self storePreset];
    [_view presetReplaced];
    [self updateState];
}

#pragma mark - Main view

- (void)mainChanged:(BOOL)finished
{
    if (_audio.running())
        _audio.configure(_preset);
    _view.modified = self.modified;
    if (finished)
        [self storePreset];
}

- (void)mainPower
{
    [_view endEditing];
    if (_audio.running()) {
        _audio.stop();
        _audioError = nil;
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:savedRunning];
        [self updateState];
    } else {
        [self startAudio];
    }
}

- (void)mainSettings
{
    [self showSettings:nil];
}

- (void)mainSave
{
    [_view endEditing];
    if (!_presetName.length)
        [self askName:@"Salvar preset" button:@"Salvar" initial:@"" then:^(NSString* name) {
            [self writePresetNamed:name];
        }];
    else
        [self writePresetNamed:_presetName];
}

- (NSMenuItem*)menu:(NSMenu*)menu add:(NSString*)title tag:(NSInteger)tag enabled:(BOOL)enabled checked:(BOOL)checked action:(SEL)action
{
    NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
    item.target = self;
    item.tag = tag;
    item.enabled = enabled;
    item.state = checked ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:item];
    return item;
}

- (void)popUp:(NSMenu*)menu below:(NSRect)box width:(BOOL)wide
{
    if (wide)
        menu.minimumWidth = NSWidth(box);
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(box), NSMaxY(box) + 4) inView:_view];
}

- (void)mainPresetMenu:(NSRect)box
{
    [_view endEditing];
    NSMenu* menu = [NSMenu new];
    menu.autoenablesItems = NO;
    for (NSString* name in self.presetNames)
        [self menu:menu add:name tag:0 enabled:YES checked:[name isEqualToString:_presetName] action:@selector(choosePreset:)].representedObject = name;
    if (menu.numberOfItems)
        [menu addItem:NSMenuItem.separatorItem];
    [self menu:menu add:@"Começar do zero (plano)" tag:1 enabled:YES checked:NO action:@selector(startFlat:)];
    [self menu:menu add:@"Abrir pasta de presets" tag:2 enabled:YES checked:NO action:@selector(openProfiles:)];
    [self popUp:menu below:box width:YES];
}

- (void)mainMoreMenu:(NSRect)box
{
    [_view endEditing];
    const BOOL named = _presetName.length > 0;
    NSMenu* menu = [NSMenu new];
    menu.autoenablesItems = NO;
    [self menu:menu add:@"Salvar como…" tag:0 enabled:YES checked:NO action:@selector(saveAs:)];
    [self menu:menu add:@"Renomear…" tag:0 enabled:named checked:NO action:@selector(renamePreset:)];
    [self menu:menu add:@"Excluir" tag:0 enabled:named checked:NO action:@selector(deletePreset:)];
    [menu addItem:NSMenuItem.separatorItem];
    [self menu:menu add:@"Importar…" tag:0 enabled:YES checked:NO action:@selector(importPreset:)];
    [self menu:menu add:@"Exportar…" tag:0 enabled:YES checked:NO action:@selector(exportPreset:)];
    [menu addItem:NSMenuItem.separatorItem];
    [self menu:menu add:@"Restaurar presets de fábrica" tag:0 enabled:YES checked:NO action:@selector(restoreFactory:)];
    [self menu:menu add:@"Abrir pasta de presets" tag:0 enabled:YES checked:NO action:@selector(openProfiles:)];
    [self popUp:menu below:box width:NO];
}

- (void)mainOutputMenu:(NSRect)box
{
    [_view endEditing];
    NSMenu* menu = [NSMenu new];
    menu.autoenablesItems = NO;
    NSString* current = defaultOutputUID();
    NSArray* outputs = outputDevices();
    for (NSDictionary* output in outputs)
        [self menu:menu add:output[@"name"] tag:[output[@"device"] integerValue] enabled:YES checked:[output[@"uid"] isEqualToString:current]
            action:@selector(chooseOutput:)];
    if (!outputs.count)
        [self menu:menu add:@"Nenhuma saída de áudio encontrada" tag:0 enabled:NO checked:NO action:nil];
    [menu addItem:NSMenuItem.separatorItem];
    [self menu:menu add:@"Ajustes de som do Mac…" tag:0 enabled:YES checked:NO action:@selector(openSoundSettings:)];
    [self popUp:menu below:box width:YES];
}

- (void)mainBannerAction
{
    if (_audioError.length)
        [self startAudio];
    else
        [self downloadUpdate];
}

- (void)mainBannerClose
{
    if (_latest.length)
        [NSUserDefaults.standardUserDefaults setObject:_latest forKey:dismissedUpdate];
    [self updateBanner];
}

#pragma mark - Presets

// When there are unsaved changes, asks whether to drop them; then runs `next`.
- (void)discardChangesThen:(void (^)(void))next
{
    [_view endEditing];
    if (!self.modified) {
        next();
        return;
    }
    [self showMainWindow:nil];     // the question is a sheet on the window
    NSAlert* alert = [NSAlert new];
    alert.messageText = _presetName.length ? [NSString stringWithFormat:@"Salvar as alterações em “%@”?", _presetName] : @"Descartar as alterações?";
    alert.informativeText = _presetName.length ? @"As alterações feitas neste preset ainda não foram salvas." : @"Este ajuste ainda não foi salvo como preset.";
    if (_presetName.length)
        [alert addButtonWithTitle:@"Salvar"];
    [alert addButtonWithTitle:@"Descartar"];
    [alert addButtonWithTitle:@"Cancelar"];
    const BOOL named = _presetName.length > 0;
    [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        const NSInteger index = response - NSAlertFirstButtonReturn;
        if (named && index == 0) {
            if ([self writePresetNamed:self->_presetName])
                next();
        } else if (index == (named ? 1 : 0)) {
            next();
        }
    }];
}

- (BOOL)loadPresetAt:(NSURL*)url name:(NSString*)name
{
    NSNumber* size = nil;
    if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:nullptr] || size.unsignedLongLongValue > 1024 * 1024) {
        [self showError:@"Não foi possível abrir o preset" info:@"Selecione um arquivo .peace de até 1 MB."];
        return NO;
    }
    NSString* text = readPresetText([NSData dataWithContentsOfURL:url]);
    if (!text.UTF8String) {
        [self showError:@"Não foi possível abrir o preset" info:@"O arquivo não pôde ser lido."];
        return NO;
    }
    try {
        _preset = opus::readPeacePreset(text.UTF8String);
    } catch (const std::exception& error) {
        [self showError:@"Não foi possível abrir o preset" info:[NSString stringWithUTF8String:error.what()]];
        return NO;
    }
    _saved = presetText(_preset);
    _presetName = name ?: @"";
    [self presetReplaced];
    return YES;
}

- (void)choosePreset:(NSMenuItem*)item
{
    NSString* name = item.representedObject;
    [self discardChangesThen:^{
        [self loadPresetAt:[self urlForName:name] name:name];
    }];
}

- (void)startFlat:(id)sender
{
    [self discardChangesThen:^{
        self->_preset = opus::flatPreset();
        self->_saved = presetText(self->_preset);
        self->_presetName = @"";
        [self presetReplaced];
    }];
}

- (BOOL)writePresetNamed:(NSString*)name
{
    NSString* clean = cleanName(name);
    if (!clean.length)
        return NO;
    [NSFileManager.defaultManager createDirectoryAtURL:self.profilesFolder withIntermediateDirectories:YES attributes:nil error:nullptr];
    const std::string text = presetText(_preset);
    NSData* data = [NSData dataWithBytes:text.data() length:text.size()];
    NSError* error = nil;
    if (![data writeToURL:[self urlForName:clean] options:NSDataWritingAtomic error:&error]) {
        [self showError:@"Não foi possível salvar o preset" info:error.localizedDescription ?: @"Confira a pasta Documentos/System Sound."];
        return NO;
    }
    _saved = text;
    _presetName = clean;
    [self storePreset];
    [self updateState];
    [self refreshSettings];
    return YES;
}

// Asks for a preset name in a sheet; confirms before replacing another preset.
- (void)askName:(NSString*)title button:(NSString*)button initial:(NSString*)initial then:(void (^)(NSString*))next
{
    NSAlert* alert = [NSAlert new];
    alert.messageText = title;
    alert.informativeText = @"O preset fica na pasta Documentos/System Sound.";
    NSTextField* field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
    field.stringValue = initial ?: @"";
    field.placeholderString = @"Nome do preset";
    alert.accessoryView = field;
    [alert addButtonWithTitle:button];
    [alert addButtonWithTitle:@"Cancelar"];
    alert.window.initialFirstResponder = field;
    [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn)
            return;
        NSString* name = cleanName(field.stringValue);
        if (!name.length)
            return;
        const bool exists = [[self urlForName:name] checkResourceIsReachableAndReturnError:nullptr];
        if (!exists || [name isEqualToString:self->_presetName]) {
            next(name);
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSAlert* replace = [NSAlert new];
            replace.messageText = [NSString stringWithFormat:@"Substituir o preset “%@”?", name];
            replace.informativeText = @"Já existe um preset com esse nome.";
            [replace addButtonWithTitle:@"Substituir"];
            [replace addButtonWithTitle:@"Cancelar"];
            [replace beginSheetModalForWindow:self->_window completionHandler:^(NSModalResponse answer) {
                if (answer == NSAlertFirstButtonReturn)
                    next(name);
            }];
        });
    }];
}

- (void)saveFromMenu:(id)sender
{
    [self mainSave];
}

- (void)saveAs:(id)sender
{
    [_view endEditing];
    [self askName:@"Salvar como" button:@"Salvar" initial:_presetName then:^(NSString* name) {
        [self writePresetNamed:name];
    }];
}

- (void)renameLinks:(NSString*)from to:(NSString*)to
{
    auto* preferences = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary* links = [([preferences dictionaryForKey:savedDevicePresets] ?: @{}) mutableCopy];
    NSString* old = [from stringByAppendingPathExtension:@"peace"];
    for (NSString* uid in links.allKeys)
        if ([links[uid] isEqual:old]) {
            if (to)
                links[uid] = [to stringByAppendingPathExtension:@"peace"];
            else
                [links removeObjectForKey:uid];
        }
    [preferences setObject:links forKey:savedDevicePresets];
}

- (void)renamePreset:(id)sender
{
    NSString* old = _presetName;
    if (!old.length)
        return;
    [self askName:@"Renomear preset" button:@"Renomear" initial:old then:^(NSString* name) {
        if ([name isEqualToString:old])
            return;
        NSFileManager* files = NSFileManager.defaultManager;
        NSURL* target = [self urlForName:name];
        [files removeItemAtURL:target error:nullptr];
        NSError* error = nil;
        if (![files moveItemAtURL:[self urlForName:old] toURL:target error:&error]) {
            [self showError:@"Não foi possível renomear o preset" info:error.localizedDescription ?: @""];
            return;
        }
        [self renameLinks:old to:name];
        self->_presetName = name;
        [self storePreset];
        [self updateState];
        [self refreshSettings];
    }];
}

- (void)deletePreset:(id)sender
{
    NSString* name = _presetName;
    if (!name.length)
        return;
    NSAlert* alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"Excluir o preset “%@”?", name];
    alert.informativeText = @"O arquivo vai para o Lixo. O ajuste atual continua na tela, sem nome.";
    [alert addButtonWithTitle:@"Excluir"];
    [alert addButtonWithTitle:@"Cancelar"];
    alert.buttons.firstObject.hasDestructiveAction = YES;
    [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn)
            return;
        NSError* error = nil;
        if (![NSFileManager.defaultManager trashItemAtURL:[self urlForName:name] resultingItemURL:nil error:&error]) {
            [self showError:@"Não foi possível excluir o preset" info:error.localizedDescription ?: @""];
            return;
        }
        [self renameLinks:name to:nil];
        self->_presetName = @"";
        self->_saved = presetText(self->_preset);
        [self storePreset];
        [self updateState];
        [self refreshSettings];
    }];
}

- (void)importPreset:(id)sender
{
    [self discardChangesThen:^{
        NSOpenPanel* panel = [NSOpenPanel openPanel];
        panel.allowedContentTypes = @[peaceFileType()];
        panel.canChooseDirectories = NO;
        panel.allowsMultipleSelection = NO;
        [panel beginSheetModalForWindow:self->_window completionHandler:^(NSModalResponse response) {
            if (response != NSModalResponseOK || !panel.URL)
                return;
            // a copy in the presets folder, so that it shows in the list
            NSString* name = cleanName(panel.URL.URLByDeletingPathExtension.lastPathComponent);
            NSURL* target = [self urlForName:name];
            if (![target checkResourceIsReachableAndReturnError:nullptr])
                [NSFileManager.defaultManager copyItemAtURL:panel.URL toURL:target error:nullptr];
            if ([target checkResourceIsReachableAndReturnError:nullptr])
                [self loadPresetAt:target name:name];
            else
                [self loadPresetAt:panel.URL name:@""];
            [self refreshSettings];
        }];
    }];
}

- (void)exportPreset:(id)sender
{
    [_view endEditing];
    NSSavePanel* panel = [NSSavePanel savePanel];
    panel.allowedContentTypes = @[peaceFileType()];
    panel.nameFieldStringValue = [(_presetName.length ? _presetName : @"System Sound") stringByAppendingPathExtension:@"peace"];
    [panel beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response != NSModalResponseOK || !panel.URL)
            return;
        const std::string text = presetText(self->_preset);
        NSData* data = [NSData dataWithBytes:text.data() length:text.size()];
        NSError* error = nil;
        if (![data writeToURL:panel.URL options:NSDataWritingAtomic error:&error])
            [self showError:@"Não foi possível exportar o preset" info:error.localizedDescription ?: @""];
    }];
}

- (void)restoreFactory:(id)sender
{
    NSAlert* alert = [NSAlert new];
    alert.messageText = @"Restaurar os presets de fábrica?";
    alert.informativeText = @"Recria os presets que vêm com o System Sound. Os de mesmo nome voltam ao original; os seus continuam.";
    [alert addButtonWithTitle:@"Restaurar"];
    [alert addButtonWithTitle:@"Cancelar"];
    [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn)
            return;
        [self copyFactoryPresets:YES];
        if (self->_presetName.length) {
            // the current preset may have gone back to the original
            NSString* text = readPresetText([NSData dataWithContentsOfURL:[self urlForName:self->_presetName]]);
            if (text.UTF8String)
                try {
                    self->_saved = presetText(opus::readPeacePreset(text.UTF8String));
                } catch (const std::exception&) {
                }
        }
        [self updateState];
        [self refreshSettings];
    }];
}

- (void)openProfiles:(id)sender
{
    [NSFileManager.defaultManager createDirectoryAtURL:self.profilesFolder withIntermediateDirectories:YES attributes:nil error:nullptr];
    [NSWorkspace.sharedWorkspace openURL:self.profilesFolder];
}

- (void)showError:(NSString*)message info:(NSString*)info
{
    NSAlert* alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = message;
    alert.informativeText = info ?: @"";
    [alert addButtonWithTitle:@"OK"];
    NSWindow* parent = _settings.visible ? _settings : _window;
    if (parent.attachedSheet)
        [alert runModal];
    else
        [alert beginSheetModalForWindow:parent completionHandler:nil];
}

#pragma mark - Outputs and automatic presets

- (void)chooseOutput:(NSMenuItem*)item
{
    const auto device = static_cast<AudioObjectID>(item.tag);
    if (device != defaultOutputDevice() && !setDefaultOutput(device))
        [self showError:@"Não foi possível trocar a saída" info:@"Escolha a saída em Ajustes do Sistema > Som."];
    [self poll:nil];
}

- (void)openSoundSettings:(id)sender
{
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Sound-Settings.extension"]];
}

- (NSString*)linkedFileFor:(NSString*)uid
{
    if (!uid.length)
        return nil;
    NSString* file = [NSUserDefaults.standardUserDefaults dictionaryForKey:savedDevicePresets][uid];
    return [file isKindOfClass:NSString.class] && file.length ? file : nil;
}

// Loads the preset linked to an output device, unless there are unsaved changes.
- (void)applyDevicePreset:(NSString*)uid
{
    NSString* file = [self linkedFileFor:uid];
    if (!file)
        return;
    NSString* name = file.stringByDeletingPathExtension;
    NSURL* url = [self.profilesFolder URLByAppendingPathComponent:file];
    if ([name isEqualToString:_presetName] || self.modified || ![url checkResourceIsReachableAndReturnError:nullptr])
        return;
    [_view endEditing];
    [self loadPresetAt:url name:name];
}

#pragma mark - Audio

- (void)startAudio
{
    try {
        _audio.start(_preset);
        _audioError = nil;
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:savedRunning];
    } catch (const std::exception& error) {
        _audioError = [NSString stringWithUTF8String:error.what()];
    }
    [self updateState];
}

- (void)visualize:(NSTimer*)timer
{
    if (!_window.visible || _window.miniaturized || !(_window.occlusionState & NSWindowOcclusionStateVisible))
        return;
    [_view pushSpectrum:_audio.spectrum()];
}

- (void)poll:(NSTimer*)timer
{
    NSString* output = defaultOutputUID();
    if (output.length && ![output isEqualToString:_outputUID]) {     // the default output changed: apply its preset
        _outputUID = output;
        [self applyDevicePreset:output];
        [self refreshSettings];
    }
    if (_audio.running()) {
        if (_audio.formatChanged()) {
            _audio.stop();
            _audioError = @"O formato de áudio mudou. Ligue o equalizador de novo.";
        } else if (_audio.routeChanged()) {
            [self startAudio];
        }
    }
    [self updateState];
}

#pragma mark - Settings

- (void)showSettings:(id)sender
{
    [_view endEditing];
    if (!_settings) {
        _settings = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, settingsWidth, settingsHeight)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
        _settings.titlebarAppearsTransparent = YES;
        _settings.titleVisibility = NSWindowTitleHidden;
        _settings.releasedWhenClosed = NO;
        _settings.backgroundColor = ui::rgb(ui::color::window);
        _settingsView = [[SSSettingsView alloc] initWithFrame:NSMakeRect(0, 0, settingsWidth, settingsHeight)];
        _settingsView.delegate = self;
        _settings.contentView = _settingsView;
    }
    if ([sender isKindOfClass:NSNumber.class])
        _settingsView.page = [sender integerValue];
    [_settingsView setNeedsDisplay:YES];
    if (!_settings.sheetParent) {
        if (_window.attachedSheet)
            return;
        [_window beginSheet:_settings completionHandler:nil];
    }
    [_settings makeFirstResponder:_settingsView];
}

- (void)showAbout:(id)sender
{
    [self showSettings:@2];
}

- (void)checkNowFromMenu:(id)sender
{
    [self showSettings:@2];
    [self checkForUpdates:YES];
}

- (void)refreshSettings
{
    [_settingsView setNeedsDisplay:YES];
}

- (NSArray<NSDictionary<NSString*, id>*>*)settingsOutputs
{
    NSString* current = defaultOutputUID();
    NSMutableArray* result = [NSMutableArray array];
    for (NSDictionary* output in outputDevices())
        [result addObject:@{@"uid": output[@"uid"], @"name": output[@"name"], @"isDefault": @([output[@"uid"] isEqualToString:current])}];
    return result;
}

- (NSArray<NSString*>*)settingsPresetNames
{
    return self.presetNames;
}

- (NSString*)settingsLinkFor:(NSString*)uid
{
    return [self linkedFileFor:uid].stringByDeletingPathExtension;
}

- (void)settingsLink:(NSString*)uid preset:(NSString*)name
{
    auto* preferences = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary* links = [([preferences dictionaryForKey:savedDevicePresets] ?: @{}) mutableCopy];
    if (name.length)
        links[uid] = [name stringByAppendingPathExtension:@"peace"];
    else
        [links removeObjectForKey:uid];
    [preferences setObject:links forKey:savedDevicePresets];
    if (name.length && [uid isEqualToString:defaultOutputUID()])
        [self applyDevicePreset:uid];
}

- (BOOL)settingsStartup
{
    return self.startsWithMac;
}

- (void)settingsSetStartup:(BOOL)on
{
    if (on == self.startsWithMac)
        return;
    NSError* error = nil;
    const BOOL ok = on ? [SMAppService.mainAppService registerAndReturnError:&error] : [SMAppService.mainAppService unregisterAndReturnError:&error];
    if (!ok && error)
        [self showError:@"Não foi possível mudar o início automático" info:error.localizedDescription];
    else if (SMAppService.mainAppService.status == SMAppServiceStatusRequiresApproval)
        [SMAppService openSystemSettingsLoginItems];
    [self refreshSettings];
}

- (BOOL)automaticUpdates
{
    NSNumber* value = [NSUserDefaults.standardUserDefaults objectForKey:savedAutoUpdates];
    return value ? value.boolValue : YES;
}

- (BOOL)settingsUpdates
{
    return self.automaticUpdates;
}

- (void)settingsSetUpdates:(BOOL)on
{
    [NSUserDefaults.standardUserDefaults setBool:on forKey:savedAutoUpdates];
    [self refreshSettings];
}

- (void)applyAccent:(unsigned)color
{
    ui::accent = color & 0xFFFFFF;
    [NSUserDefaults.standardUserDefaults setObject:@(ui::accent) forKey:savedAccent];
    [_view setNeedsDisplay:YES];
    [_power setNeedsDisplay:YES];
    [_gear setNeedsDisplay:YES];
    [self refreshSettings];
}

- (void)settingsAccent:(unsigned)color
{
    [self applyAccent:color];
}

- (void)settingsCustomColor
{
    if (!_settings || _settings.attachedSheet)
        return;
    _picker = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, pickerWidth, pickerHeight)
                                          styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _picker.titlebarAppearsTransparent = YES;
    _picker.titleVisibility = NSWindowTitleHidden;
    _picker.releasedWhenClosed = NO;
    _picker.backgroundColor = ui::rgb(ui::color::window);
    __weak OpusController* weakSelf = self;
    SSColorPicker* picker = [[SSColorPicker alloc] initWithColor:ui::accent done:^(BOOL accepted, unsigned color) {
        OpusController* strongSelf = weakSelf;
        if (!strongSelf)
            return;
        [strongSelf->_settings endSheet:strongSelf->_picker];
        strongSelf->_picker = nil;
        if (accepted)
            [strongSelf applyAccent:color];
    }];
    _picker.contentView = picker;
    [_settings beginSheet:_picker completionHandler:nil];
    [_picker makeFirstResponder:picker];
}

- (NSString*)settingsUpdateStatus:(BOOL*)highlight
{
    *highlight = NO;
    if (_checking)
        return @"Procurando atualizações…";
    if (_latest.length) {
        *highlight = YES;
        return [NSString stringWithFormat:@"A versão %@ está disponível.", _latest];
    }
    if (_releaseChecked)
        return _releaseOk ? @"Você está na versão mais recente." : @"Não foi possível consultar o GitHub.";
    return @"";
}

- (BOOL)settingsChecking
{
    return _checking;
}

- (BOOL)settingsCanDownload
{
    return _latest.length > 0;
}

- (void)settingsCheckNow
{
    [self checkForUpdates:YES];
}

- (void)settingsDownload
{
    [self downloadUpdate];
}

- (void)settingsOpen:(NSInteger)link
{
    if (link == 2)
        [self openProfiles:nil];
    else
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:link == 0 ? releasesPage : projectPage]];
}

- (NSString*)settingsPresetsPath
{
    return [self.profilesFolder.path stringByAbbreviatingWithTildeInPath];
}

- (void)settingsClose
{
    if (_settings.sheetParent)
        [_window endSheet:_settings];
    else
        [_settings orderOut:nil];
}

#pragma mark - Application

// Closing the window leaves the equalizer running; the Dock icon or the menu bar icon opens it again.
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender
{
    return NO;
}

- (BOOL)applicationShouldHandleReopen:(NSApplication*)sender hasVisibleWindows:(BOOL)visible
{
    if (!_window.visible)
        [self showMainWindow:nil];
    return YES;
}

- (void)showMainWindow:(id)sender
{
    [_window makeKeyAndOrderFront:nil];
    [NSApp activate];
}

// Opened by "Iniciar com o Mac": stays in the menu bar, like the Windows version in the tray.
- (BOOL)launchedAtLogin
{
    NSAppleEventDescriptor* event = NSAppleEventManager.sharedAppleEventManager.currentAppleEvent;
    return event.eventID == kAEOpenApplication && [event paramDescriptorForKeyword:keyAEPropData].enumCodeValue == keyAELaunchedAsLogInItem;
}

- (void)buildStatusItem
{
    _statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSImage* image = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:NO drawingHandler:^BOOL(NSRect) {
        // the three bars of the logo
        const CGFloat bar = 3.2, gap = 2.6, bottom = 3, heights[3] = {6.5, 12, 9};
        const CGFloat left = (18 - 3 * bar - 2 * gap) / 2;
        [NSColor.blackColor setFill];
        for (int i = 0; i < 3; ++i)
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(left + i * (bar + gap), bottom, bar, heights[i]) xRadius:bar / 2 yRadius:bar / 2] fill];
        return YES;
    }];
    [image setTemplate:YES];
    _statusItem.button.image = image;
    _statusItem.button.toolTip = @"System Sound";
    _statusItem.button.appearsDisabled = !_audio.running();
    NSMenu* menu = [NSMenu new];
    menu.delegate = self;
    _statusItem.menu = menu;
}

- (void)menuNeedsUpdate:(NSMenu*)menu
{
    if (menu != _statusItem.menu)
        return;
    [menu removeAllItems];
    menu.autoenablesItems = NO;
    [self menu:menu add:@"Abrir o System Sound" tag:0 enabled:YES checked:NO action:@selector(showMainWindow:)];
    [self menu:menu add:@"Equalizador ligado" tag:0 enabled:YES checked:_audio.running() action:@selector(powerFromMenu:)];
    NSArray<NSString*>* names = self.presetNames;
    if (names.count)
        [menu addItem:NSMenuItem.separatorItem];
    for (NSUInteger i = 0; i < names.count && i < 12; ++i)
        [self menu:menu add:names[i] tag:0 enabled:YES checked:[names[i] isEqualToString:_presetName] action:@selector(choosePreset:)].representedObject = names[i];
    [menu addItem:NSMenuItem.separatorItem];
    [self menu:menu add:@"Configurações…" tag:0 enabled:YES checked:NO action:@selector(settingsFromMenu:)];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem* quit = [[NSMenuItem alloc] initWithTitle:@"Encerrar o System Sound" action:@selector(terminate:) keyEquivalent:@""];
    [menu addItem:quit];
}

- (void)powerFromMenu:(id)sender
{
    [self mainPower];
}

- (void)settingsFromMenu:(id)sender
{
    [self showMainWindow:nil];
    [self showSettings:nil];
}

- (void)windowWillClose:(NSNotification*)notification
{
    if (notification.object == _window)
        [_view endEditing];
}

- (void)applicationWillTerminate:(NSNotification*)notification
{
    [_view endEditing];
    [self storePreset];
    [_timer invalidate];
    [_visualizer invalidate];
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
