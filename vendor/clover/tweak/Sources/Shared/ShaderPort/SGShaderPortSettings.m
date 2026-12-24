// The Shader port's settings: a page under Mod. The master switch applies live (the
// attach hooks read it on every layout), and each spot opens a picker page of its own, built when
// it opens, so a shader imported or a rescan run while the page sat open is on the list the next
// time the picker opens. The strings are plain literals, not SGL: they are new and the translation
// tables are not touched by this feature yet.
#import "SGShaderPort.h"
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"

UIImage *SGCloverTile(void) {
    static UIImage *tile;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CGRect box = CGRectMake(0, 0, 29, 29);
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:box.size];
        tile = [[renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [[UIColor colorWithRed:.045 green:.075 blue:.065 alpha:1] setFill];
            [[UIBezierPath bezierPathWithRoundedRect:box cornerRadius:7] fill];
            CGContextRef c = ctx.CGContext;
            CGContextTranslateCTM(c, 14.5, 14.5);
            CGContextRotateCTM(c, -M_PI / 12);
            UIBezierPath *leaf = [UIBezierPath bezierPath];
            [leaf moveToPoint:CGPointMake(0, -.55)];
            [leaf addCurveToPoint:CGPointMake(0, -9.5) controlPoint1:CGPointMake(-10, -7)
                     controlPoint2:CGPointMake(-3.2, -14)];
            [leaf addCurveToPoint:CGPointMake(0, -.55) controlPoint1:CGPointMake(3.2, -14)
                     controlPoint2:CGPointMake(10, -7)];
            [leaf closePath];
            for (int i = 0; i < 4; i++) {
                [[UIColor colorWithRed:.18 green:i % 2 ? .78 : .95 blue:.48 alpha:1] setFill];
                [leaf fill];
                CGContextRotateCTM(c, M_PI_2);
            }
        }] imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    });
    return tile;
}

static NSString *spotTitle(SGShaderPortSpot spot) {
    switch (spot) {
        case SGShaderPortSpotPlayer: return @"Player shader";
        case SGShaderPortSpotTabBar: return @"Tab bar shader";
        case SGShaderPortSpotLyrics: return @"Lyrics shader";
        case SGShaderPortSpotLockScreen: return @"Lock Screen shader";
    }
    return @"Shader";
}

static NSString *spotSubtitle(SGShaderPortSpot spot) {
    switch (spot) {
        case SGShaderPortSpotPlayer: return @"Drawn over the player's background field";
        case SGShaderPortSpotTabBar: return @"Drawn behind the glass tab bar";
        case SGShaderPortSpotLyrics: return @"Styled lines or a background for player, fullscreen and landscape lyrics";
        case SGShaderPortSpotLockScreen: return @"Overrides the host's Lock Screen lyrics until turned off";
    }
    return nil;
}

// The page can hold a shader that a later reading of the files replaced, so the one in use gets the value too.
static void setParameter(SGShaderPortSpot spot, SGPortShaderParam *p, float value) {
    p.value = value;
    for (SGPortShaderParam *live in SGShaderPortPick(spot).params)
        if ([live.preference isEqual:p.preference]) live.value = value;
}

static UIViewController *parameters(SGShaderPortSpot spot) {
    SGPortShader *shader = SGShaderPortPick(spot);
    NSMutableArray *rows = [NSMutableArray array];
    for (SGPortShaderParam *p in shader.params) {
        void (^change)(double) = ^(double value) {
            if (p.value == (float)value) return;
            setParameter(spot, p, value);
            [NSUserDefaults.standardUserDefaults setDouble:value forKey:p.preference];
        };
        SGModRow *row = nil;
        if (p.color) {
            row = SGStatActionRow(p.label, nil, ^{ return [NSString stringWithFormat:@"#%06X",(unsigned)p.value]; }, ^{
                SGPickColor(p.label,p.value,^(NSInteger rgb) { change(rgb); });
            });
            row.swatch = ^{ return SGColorRGB(p.value); };
        } else if (p.toggle || p.options.count) {
            NSArray *choices = p.toggle ? @[@"Off",@"On"] : p.options;
            row = SGMenuRow(p.label,choices,^{
                return choices[MIN((NSUInteger)MAX(0,p.value),choices.count-1)];
            },^(NSInteger index) { change(index); });
        } else if (p.maximum > p.minimum && p.step > 0) {
            row = SGSliderRow(p.label,nil,p.minimum,p.maximum,p.step,^{ return (double)p.value; },change,
                ^(double value) { return [NSString stringWithFormat:@"%.4g",value]; });
        }
        if (row) [rows addObject:row];
    }
    if (rows.count) {
        [rows addObject:SGActionRow(@"Reset to defaults",nil,^{
            for (SGPortShaderParam *p in shader.params) {
                [NSUserDefaults.standardUserDefaults removeObjectForKey:p.preference];
                setParameter(spot, p, p.initial);
            }
        })];
    }
    NSString *title = shader.name ?: spotTitle(spot);
    NSString *intro = rows.count ? nil : @"Select a shader with adjustable parameters first.";
    NSArray *sections = rows.count ? @[SGSection(nil,rows)] : @[];
#ifdef SG_SHADER_COMPANION
    return ShaderHostPage(title, intro, sections, nil);
#else
    return [[SGModPage alloc] initWithTitle:title intro:intro sections:sections footer:nil];
#endif
}

// The spot's picker: Off, then the imported shaders of that kind with a checkmark against the one
// in use. A file the store marked broken shows grayed out with the reason, whatever its kind, so
// an import that did not take says why without leaving the app.
static NSArray<SGModSection *> *pickSections(SGShaderPortSpot spot, void (^select)(SGPortShader *)) {
    NSMutableArray<SGModRow *> *rows = [NSMutableArray array];
    SGModRow *off = SGActionRow(@"Off", nil, ^{
        select(nil);
    });
    off.checked = ^{
        return [SGShaderPortPickIdentifier(spot) isEqualToString:@"off"];
    };
    [rows addObject:off];
    NSMutableArray<SGModRow *> *designs = [NSMutableArray array];
    NSArray<SGPortShader *> *library = SGShaderPortLibrary();
    for (SGPortShader *shader in library) {
        BOOL broken = shader.problem.length > 0;
        if (shader.spot != spot) continue;
        SGModRow *row = SGActionRow(shader.name, broken ? shader.problem : shader.lockStyle ? @"Synced Lock Screen card" : nil, ^{
            if (broken) return;
            select(shader);
        });
        row.checked = ^{
            return [SGShaderPortPickIdentifier(spot) isEqualToString:shader.identifier];
        };
        if (broken) row.color = UIColor.secondarySystemFillColor;
        if (!broken && shader.webLayoutPreference.length) {
            NSArray *modes = @[@"Native", @"Original"];
            SGModRow *design = SGMenuRow(shader.name, modes, ^{
                return modes[SGPortUsesWebLayout(shader) ? 1 : 0];
            }, ^(NSInteger index) {
                BOOL original = index == 1;
                if (original == SGPortUsesWebLayout(shader)) return;
                [NSUserDefaults.standardUserDefaults setBool:original forKey:shader.webLayoutPreference];
                SGPrefsChanged();
                if (SGShaderPortPick(spot) == shader)
                    [NSNotificationCenter.defaultCenter postNotificationName:SGShaderPortDidChangeNotification object:@(spot)];
            });
            [designs addObject:design];
        }
        [rows addObject:row];
    }
    NSMutableArray<SGModSection *> *sections = [NSMutableArray array];
    if (spot != SGShaderPortSpotLockScreen && library.count)
        [sections addObject:SGSection(nil,@[SGPageRow(@"Adjust selected shader",^{ return parameters(spot); })])];
    [sections addObject:SGSection(nil, rows)];
    if (designs.count)
        [sections addObject:SGNotedSection(@"Card design", designs,
            @"Native uses Clover’s artwork and typography. Choose Original to use the file’s original design in WebKit. Original can use more battery and needs foreground time to prepare.")];
    return sections;
}

static UIViewController *pickPage(SGShaderPortSpot spot) {
    // SGModPage's readValues updates value labels, not checked accessories.
    __block __weak SGModPage *picker;
    void (^select)(SGPortShader *) = ^(SGPortShader *shader) {
        SGShaderPortPrepare(spot, SGShaderPortOn() ? shader : nil);
        SGShaderPortSetPick(spot, shader.identifier);
        [UIView performWithoutAnimation:^{ [picker.tableView reloadData]; }];
    };
    NSArray<SGModSection *> *sections = pickSections(spot, select);
    NSString *intro = nil;
#ifdef SG_SHADER_COMPANION
    SGModPage *page = ShaderHostPage(spotTitle(spot), intro, sections, nil);
#else
    SGModPage *page = [[SGModPage alloc] initWithTitle:spotTitle(spot) intro:intro sections:sections footer:nil];
#endif
    picker = page;
    // The page can be open when the files have been read. The list then shows the new library.
    __block id token = [NSNotificationCenter.defaultCenter addObserverForName:SGShaderPortDidChangeNotification object:nil queue:nil
        usingBlock:^(NSNotification *note) {
            if (!picker) {
                [NSNotificationCenter.defaultCenter removeObserver:token];
                token = nil;
            } else if (!note.object) [picker replaceSettingsSections:pickSections(spot, select)];
        }];
    return page;
}

static SGModRow *pickRow(SGShaderPortSpot spot, NSString *symbol, UIColor *tint) {
#ifdef SG_SHADER_COMPANION
    SGModRow *row = SGPageRow(spotTitle(spot), ^UIViewController *{ return pickPage(spot); });
#else
    SGModRow *row = SGIndexedPageRow(spotTitle(spot), ^UIViewController *{ return pickPage(spot); });
    row.searchChildren = NO;
    row.searchAliases = @[spotTitle(spot)];
#endif
    row.subtitle = spotSubtitle(spot);
    row.symbol = symbol;
    row.tint = tint;
    row.value = ^NSString *{
        if (spot == SGShaderPortSpotLockScreen && SGShaderPortOn()) {
            NSString *status = SGShaderPortPick(spot).clipStatus;
            if (status) return status;
        }
        return SGShaderPortPickName(spot);
    };
    row.waitsOn = SGKeyShaderPort;
    return row;
}

// The section, shown under both looks. The attach hooks live in the redesign for
// now, so the spot rows say where each one draws today.
static SGModRow *cloverLink(NSString *title, NSString *symbol, NSString *url) {
    SGModRow *row = SGActionRow(title, nil, ^{
        [UIApplication.sharedApplication openURL:[NSURL URLWithString:url] options:@{} completionHandler:nil];
    });
    row.symbol = symbol;
    return row;
}

#import "SGPortPerformance.h"

static SGModRow *performanceRow(void) {
    NSArray<NSString *> *names = @[@"Automatic", @"Battery Saver", @"Balanced", @"Quality"];
    SGModRow *entry = SGPageRow(@"Performance", ^UIViewController *{
        __block __weak SGModPage *picker;
        NSArray *details = @[
            [@"On this device: " stringByAppendingString:names[SGDeviceMode(MTLCreateSystemDefaultDevice())]],
            @"Up to 20 FPS · 40% player resolution",
            @"Up to 30 FPS · 55% player resolution",
            @"Up to 60 FPS · Original shader resolution"
        ];
        NSMutableArray *rows = [NSMutableArray array];
        for (NSInteger i = SGAutomatic; i <= SGQuality; i++) {
            SGModRow *row = SGActionRow(names[i], details[i], ^{
                [NSUserDefaults.standardUserDefaults setInteger:i forKey:SGPerformanceKey];
                [NSNotificationCenter.defaultCenter postNotificationName:SGPerformanceChanged object:nil];
                [picker.tableView reloadData];
            });
            row.checked = ^BOOL{ return SGSelectedMode() == i; };
            [rows addObject:row];
        }
        NSArray *sections = @[SGNotedSection(nil, rows, @"Applies to player and lyrics effects. Clover reduces effects when your device gets hot. Low Power Mode pauses them.")];
#ifdef SG_SHADER_COMPANION
        SGModPage *page = ShaderHostPage(@"Performance", nil, sections, nil);
#else
        SGModPage *page = [[SGModPage alloc] initWithTitle:@"Performance" intro:nil sections:sections footer:nil];
#endif
        picker = page;
        return page;
    });
    entry.symbol = @"speedometer";
    entry.tint = UIColor.systemGreenColor;
    entry.value = ^NSString *{ return names[SGSelectedMode()]; };
    return entry;
}

NSArray<SGModSection *> *SGShaderPortSections(void) {
    SGModRow *toggle = SGOptionRow(SGCloverSwitch, SGRedesignedUI()
        ? @"Select a shader for each surface below"
        : @"Enable Redesigned UI and restart Spotify for in-app shaders", SGKeyShaderPort);
    toggle.changed = ^(BOOL on) {
        SGShaderPortPrepare(SGShaderPortSpotPlayer, on ? SGShaderPortPick(SGShaderPortSpotPlayer) : nil);
        SGShaderPortPrepare(SGShaderPortSpotLyrics, on ? SGShaderPortPick(SGShaderPortSpotLyrics) : nil);
        SGShaderPortChanged();
    };
    toggle.symbol = SGCloverSymbol;
    toggle.tint = UIColor.systemGreenColor;
#ifndef SG_SHADER_COMPANION
    toggle.tileImage = SGCloverTile();
#endif
    toggle.info = @"Import a shader pack in one ZIP, a Workshop JSON package or a Metal source file from Files. "
                  @"The port compiles it on the iPhone and draws it over the spot it is picked for, filling the "
                  @"shader's uniforms from what the app knows: the time, the song's position, the cover's palette, "
                   @"the sound's bands. Lock Screen shaders use short videos. Synced lyrics are drawn when iOS requests artwork.";

    SGModRow *rescan = SGActionRow(@"Rescan library", nil, ^{
        static BOOL reading;
        if (reading) return;
        reading = YES;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            SGShaderPortReloadLibraryFromWorker();
            dispatch_async(dispatch_get_main_queue(), ^{ reading = NO; });
        });
    });
    rescan.value = ^NSString *{
        NSUInteger imported = 0, broken = 0;
        NSArray<SGPortShader *> *library = SGShaderPortLibrary();
        if (!library.count) return @"";
        for (SGPortShader *shader in library) {
            if (![shader.identifier hasPrefix:@"builtin:"]) imported++;
            if (shader.problem) broken++;
        }
        return broken ? [NSString stringWithFormat:@"%lu issues", (unsigned long)broken]
                      : [NSString stringWithFormat:@"%lu shaders", (unsigned long)imported];
    };

    NSMutableArray *rows = [@[
        pickRow(SGShaderPortSpotPlayer, @"music.note.house.fill", UIColor.systemPurpleColor),
        pickRow(SGShaderPortSpotLyrics, @"music.quarternote.3", UIColor.systemPinkColor),
    ] mutableCopy];
    if (@available(iOS 26.0, *))
        [rows addObject:pickRow(SGShaderPortSpotLockScreen, @"lock.fill", UIColor.systemBlueColor)];
    SGModRow *import = SGActionRow(@"Import shader from Files",
#ifdef SG_SHADER_COMPANION
        @"A whole pack as a ZIP, or one shader",
#else
        @"Workshop JSON or Metal source",
#endif
        ^{ SGShaderPortImport(); });
    import.symbol = @"square.and.arrow.down";
    import.tint = UIColor.systemGreenColor;
    rescan.symbol = @"arrow.clockwise";
    rescan.tint = UIColor.systemOrangeColor;
    SGModRow *version = SGStatActionRow(@"Version", nil, ^NSString *{ return SGCloverVersion; }, nil);
    version.symbol = @"info.circle";
    return @[
        SGSection(nil, @[toggle, performanceRow()]),
        SGSection(nil, rows),
        SGNotedSection(nil, @[import, rescan], @"Low Power Mode or high device temperatures pause effects."),
        SGSection(nil, @[version,
            cloverLink(@"GitHub", @"chevron.left.forwardslash.chevron.right", @"https://github.com/SpyGdev/Clover"),
            cloverLink(@"Telegram", @"paperplane", @"https://t.me/spyg_vault"),
            cloverLink(@"Discord", @"bubble.left.and.bubble.right", @"https://discord.gg/JsJBJE4AvX")
        ])
    ];
}
