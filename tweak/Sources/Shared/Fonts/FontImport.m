// A font family of the user's own for Fonts.x: the .ttf, .otf, .ttc or .otc files of one family picked together in
// Files are copied into Application Support and named by the family name read from them. Their faces are made from the
// files, never looked up by name: a file can carry a name that iOS or Spotify already uses. Like every other font choice
// it takes over when Spotify starts again.
#import "Core/SGGlass.h"
#import <CoreText/CoreText.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Core/SGCore.h"
#import "Core/SGFileName.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Fonts/Fonts.h"

static NSURL *fontFolder(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[support URLByAppendingPathComponent:@"Vitrine" isDirectory:YES] URLByAppendingPathComponent:@"Font" isDirectory:YES];
}

// Every face in the file, more than one in a collection or a variable font; empty when Core Text finds no font.
static NSArray<UIFontDescriptor *> *facesIn(NSURL *url) {
    return CFBridgingRelease(CTFontManagerCreateFontDescriptorsFromURL((__bridge CFURLRef)url)) ?: @[];
}

// The family name of every face in the file; a font with no name inside goes by its file's.
static NSArray<NSString *> *familiesIn(NSURL *url) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (UIFontDescriptor *face in facesIn(url)) [names addObject:[face objectForKey:UIFontDescriptorFamilyAttribute] ?: url.lastPathComponent.stringByDeletingPathExtension];
    return names;
}

NSString *SGFontSingleFamily(NSArray<NSString *> *names) {
    NSSet<NSString *> *distinct = [NSSet setWithArray:names];
    return distinct.count == 1 && distinct.anyObject.length ? distinct.anyObject : nil;
}

// An import from before families is one file under SGKeyAppFontFile and a PostScript name under
// SGKeyAppFontName. It becomes a list of one file and its family name, on first use after the update.
static void migrate(void) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    NSString *file = [store stringForKey:SGKeyAppFontFile];
    if (!file.length) return;
    NSString *family = SGIsFileName(file) ? familiesIn([fontFolder() URLByAppendingPathComponent:file]).firstObject : nil;
    if (family.length) {
        [store setObject:@[file] forKey:SGKeyAppFontFiles];
        [store setObject:family forKey:SGKeyAppFontName];
    }
    [store removeObjectForKey:SGKeyAppFontFile];
}

static NSArray<NSURL *> *storedFiles(void) {
    migrate();
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    for (NSString *file in [NSUserDefaults.standardUserDefaults arrayForKey:SGKeyAppFontFiles]) {
        if (!SGIsFileName(file)) continue;
        NSURL *url = [fontFolder() URLByAppendingPathComponent:file];
        if ([NSFileManager.defaultManager fileExistsAtPath:url.path]) [urls addObject:url];
    }
    return urls;
}

static NSString *importedFamily(void) {
    return storedFiles().count ? [NSUserDefaults.standardUserDefaults stringForKey:SGKeyAppFontName] : nil;
}

NSArray<UIFontDescriptor *> *SGCustomFontFaces(void) {
    NSMutableArray<UIFontDescriptor *> *faces = [NSMutableArray array];
    for (NSURL *url in storedFiles()) [faces addObjectsFromArray:facesIn(url)];
    return faces;
}

UIFontDescriptor *SGFontFaceNearest(NSArray<UIFontDescriptor *> *faces, UIFontWeight weight) {
    UIFontDescriptor *nearest = nil;
    double least = INFINITY;
    for (UIFontDescriptor *face in faces) {
        NSDictionary *traits = [face objectForKey:UIFontDescriptorTraitsAttribute];
        NSDictionary *axes = [face objectForKey:(__bridge NSString *)kCTFontVariationAttribute];
        // In this order: upright, neither condensed nor extended (a variable font says so only by its 'wdth' axis), near in
        // weight. A variable font's plain face varies no axis, so it wins among faces of one weight.
        double off = 1000 * ([traits[UIFontSlantTrait] doubleValue] != 0) + 100 * (fabs([traits[UIFontWidthTrait] doubleValue]) + (axes[@(0x77647468)] != nil))
            + fabs([traits[UIFontWeightTrait] doubleValue] - weight) + 0.001 * axes.count;
        if (off >= least) continue;
        least = off;
        nearest = face;
    }
    return nearest;
}

void SGRegisterCustomFont(NSSet<NSString *> *taken) {
    for (NSURL *url in storedFiles()) {
        if ([taken intersectsSet:[NSSet setWithArray:[facesIn(url) valueForKey:@"postscriptName"]]]) continue;
        CFErrorRef error = NULL;
        if (CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, &error)) continue;
        NSError *failure = CFBridgingRelease(error);
        SGLog(@"fonts: a .%@ file not registered: %@ %ld", url.pathExtension, failure.domain, (long)failure.code);
    }
}

static void deleteFiles(NSArray<NSURL *> *urls) {
    for (NSURL *url in urls) [NSFileManager.defaultManager removeItemAtURL:url error:nil];
}

static void removeImported(void) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    deleteFiles(storedFiles());
    for (NSString *key in @[SGKeyAppFontFiles, SGKeyAppFontName]) [store removeObjectForKey:key];
    if (SGAppFontChosen() == SGAppFontCustom) SGSetInt(SGKeyAppFont, SGAppFontSpotify);
}

// The new files are put beside the ones in use, which are deleted only once all the new ones are there: an import that
// fails at any step leaves the font as it was.
static void import(NSArray<NSURL *> *picked) {
    NSMutableArray<NSURL *> *scoped = [NSMutableArray array];
    NSMutableArray<NSString *> *families = [NSMutableArray array];
    BOOL fonts = YES;
    for (NSURL *url in picked) {
        if ([url startAccessingSecurityScopedResource]) [scoped addObject:url];
        NSArray<NSString *> *names = familiesIn(url);
        fonts = fonts && names.count;
        [families addObjectsFromArray:names];
    }
    NSString *family = fonts ? SGFontSingleFamily(families) : nil;
    NSFileManager *files = NSFileManager.defaultManager;
    NSMutableArray<NSURL *> *copied = [NSMutableArray array];
    if (family) {
        [files createDirectoryAtURL:fontFolder() withIntermediateDirectories:YES attributes:nil error:nil];
        for (NSURL *url in picked) {
            NSURL *target = [fontFolder() URLByAppendingPathComponent:url.lastPathComponent];
            // The font in use can have a file of the same name.
            if ([files fileExistsAtPath:target.path])
                target = [fontFolder() URLByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@", NSUUID.UUID.UUIDString, url.lastPathComponent]];
            NSError *error = nil;
            if ([files copyItemAtURL:url toURL:target error:&error]) [copied addObject:target];
            else SGLog(@"fonts: a .%@ file not copied: %@ %ld", url.pathExtension, error.domain, (long)error.code);
        }
    }
    for (NSURL *url in scoped) [url stopAccessingSecurityScopedResource];
    if (family && copied.count == picked.count) {
        NSArray<NSURL *> *old = storedFiles();
        NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
        [store setObject:[copied valueForKey:@"lastPathComponent"] forKey:SGKeyAppFontFiles];
        [store setObject:family forKey:SGKeyAppFontName];
        SGSetInt(SGKeyAppFont, SGAppFontCustom);
        deleteFiles(old);
        return;
    }
    deleteFiles(copied);
    SGShowNotice(nil, SGL(@"Font not imported"), SGL(!fonts ? @"iOS cannot read this file as a font. It may be damaged, or not a font at all. Choose another .ttf, .otf, .ttc or .otc file."
        : !family ? @"These files are more than one family. Pick the files of one family together."
        : @"The font could not be saved. Free some space on this device and add it again."));
}

@interface SGFontPicker : NSObject <UIDocumentPickerDelegate>
@property (nonatomic, copy) void (^done)(void);   // the card's reload, once the files are in or refused
@end

@implementation SGFontPicker

- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    // Reading and copying the files waits for the picker to start closing.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (urls.count) import(urls);
        if (self.done) self.done();
    });
}

@end

static void pickFont(void (^done)(void)) {
    static SGFontPicker *delegate;
    if (!delegate) delegate = [SGFontPicker new];
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeFont] asCopy:YES];
    delegate.done = done;
    picker.delegate = delegate;
    picker.allowsMultipleSelection = YES;
    SGPresentDark(picker);
    [SGTopController() presentViewController:picker animated:YES completion:nil];
}

#pragma mark - the page

static UIFont *fontFrom(UIFontDescriptor *descriptor, CGFloat size) {
    return CFBridgingRelease(CTFontCreateWithFontDescriptor((__bridge CTFontDescriptorRef)descriptor, size, NULL));
}

// Each choice is drawn in its own font. Core Text makes it, so the font chosen now (Fonts.x hooks UIFont) does
// not dress every row in itself.
static UIFont *previewFont(NSString *nameOrFamily, BOOL family, CGFloat size) {
    CTFontRef font = NULL;
    if (family) {
        CTFontDescriptorRef descriptor = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)@{(id)kCTFontFamilyNameAttribute: nameOrFamily});
        font = CTFontCreateWithFontDescriptor(descriptor, size, NULL);
        CFRelease(descriptor);
    } else if (nameOrFamily) {
        font = CTFontCreateWithName((__bridge CFStringRef)nameOrFamily, size, NULL);
    }
    return font ? (__bridge_transfer UIFont *)font : nil;
}

static UIFont *builtInFont(SGAppFont choice, CGFloat size, BOOL bold) {
    // The redesign's default is the system's (Fonts.x).
    if (choice == SGAppFontSpotifyMix || (choice == SGAppFontSpotify && !SGRedesignedUIStored())) return previewFont(bold ? @"SpotifyMixUI-Bold" : @"SpotifyMixUI-Regular", NO, size);
    CTFontUIFontType type = bold ? kCTFontUIFontEmphasizedSystem : kCTFontUIFontSystem;
    UIFontDescriptor *system = ((__bridge_transfer UIFont *)CTFontCreateUIFontForLanguage(type, size, NULL)).fontDescriptor;
    UIFontDescriptorSystemDesign design = choice == SGAppFontRounded ? UIFontDescriptorSystemDesignRounded
        : choice == SGAppFontSerif ? UIFontDescriptorSystemDesignSerif
        : choice == SGAppFontMono ? UIFontDescriptorSystemDesignMonospaced : UIFontDescriptorSystemDesignDefault;
    UIFontDescriptor *descriptor = [system fontDescriptorWithDesign:design] ?: system;
    return fontFrom(descriptor, size);
}

static NSString *chosenLabel(void) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    SGAppFont font = SGAppFontChosen();
    if (font == SGAppFontCustom) return importedFamily() ?: @"Your font";
    if (font == SGAppFontFamily) return [store stringForKey:SGKeyAppFontFamily] ?: SGAppFontNames()[0];
    // In the redesign San Francisco is the default; natively Spotify Mix is.
    if (SGRedesignedUIStored()) return font == SGAppFontSpotifyMix ? @"Spotify Mix" : font == SGAppFontSystem ? SGAppFontNames()[0] : SGAppFontNames()[font];
    return SGAppFontNames()[font == SGAppFontSpotifyMix ? SGAppFontSpotify : font];
}

// With an imported family its files count too: a bold added to it needs the restart under the same name.
static void fontWillChange(void) {
    SGRestartWillChange(SGKeyAppFont, ^id {
        NSString *label = chosenLabel();   // first: it moves an older import to SGKeyAppFontFiles
        NSArray *files = SGAppFontChosen() == SGAppFontCustom ? [NSUserDefaults.standardUserDefaults arrayForKey:SGKeyAppFontFiles] : nil;
        return @[label, files ?: @[]];
    });
}

#pragma mark - the card

// The cards in order: the five built in, the families iOS carries, the imported one when there is one, and last the
// card that adds one.
static NSArray<NSString *> *choiceNames(void) {
    NSMutableArray<NSString *> *names = [SGAppFontNames() mutableCopy];
    // The redesign's default already is San Francisco, so Spotify's own font has that card.
    if (SGRedesignedUIStored()) names[SGAppFontSystem] = @"Spotify Mix";
    [names addObjectsFromArray:SGAppFontFamilies()];
    if (importedFamily()) [names addObject:importedFamily()];
    [names addObject:@"Add font"];
    return names;
}

static NSInteger importedIndex(void) {
    return importedFamily() ? (NSInteger)(SGAppFontNames().count + SGAppFontFamilies().count) : NSNotFound;
}

// The font of one of the first cards.
static SGAppFont builtInAt(NSInteger index) {
    return index == SGAppFontSystem && SGRedesignedUIStored() ? SGAppFontSpotifyMix : (SGAppFont)index;
}

static BOOL addsFont(NSInteger index) { return index == (NSInteger)choiceNames().count - 1; }

// No card for a family this iPhone lacks, or an import whose files are gone.
static NSInteger chosenIndex(void) {
    SGAppFont font = SGAppFontChosen();
    if (font == SGAppFontCustom) return importedFamily() ? importedIndex() : -1;
    if (font == SGAppFontSpotifyMix) return SGRedesignedUIStored() ? SGAppFontSystem : SGAppFontSpotify;
    if (font == SGAppFontSystem && SGRedesignedUIStored()) return SGAppFontSpotify;
    if (font != SGAppFontFamily) return font;
    NSUInteger at = [SGAppFontFamilies() indexOfObject:[NSUserDefaults.standardUserDefaults stringForKey:SGKeyAppFontFamily] ?: @""];
    return at == NSNotFound ? -1 : (NSInteger)(SGAppFontNames().count + at);
}

static UIFont *choiceFont(NSInteger index, CGFloat size, BOOL bold) {
    NSArray<NSString *> *families = SGAppFontFamilies();
    NSInteger builtIn = (NSInteger)SGAppFontNames().count;
    UIFont *font = nil;
    if (index == importedIndex()) {
        UIFontDescriptor *face = SGFontFaceNearest(SGCustomFontFaces(), bold ? UIFontWeightBold : UIFontWeightRegular);
        font = face ? fontFrom(face, size) : nil;
    } else if (index >= builtIn && index < builtIn + (NSInteger)families.count) {
        font = previewFont(families[(NSUInteger)(index - builtIn)], YES, size);
        if (bold && font) {
            CTFontRef made = CTFontCreateCopyWithSymbolicTraits((__bridge CTFontRef)font, size, NULL, kCTFontTraitBold, kCTFontTraitBold);
            if (made) font = (__bridge_transfer UIFont *)made;
        }
    } else if (index >= 0 && index < builtIn) {
        font = builtInFont(builtInAt(index), size, bold);
    }
    return font ?: builtInFont(SGAppFontSystem, size, bold);
}

// A card's picture: "Aa" in its font, or a dashed square with a plus on the card that adds one.
static UIImage *tile(NSInteger index, CGSize size) {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        if (addsFont(index)) {
            CGRect box = CGRectInset((CGRect){CGPointZero, size}, 0.75, 0.75);
            UIBezierPath *edge = [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:size.width * 0.225];
            CGFloat dashes[] = {4, 4};
            [edge setLineDash:dashes count:2 phase:0];
            edge.lineWidth = 1.5;
            [[UIColor colorWithWhite:1 alpha:0.35] setStroke];
            [edge stroke];
            UIImage *plus = [[UIImage systemImageNamed:@"plus" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightMedium]]
                imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
            [plus drawAtPoint:CGPointMake((size.width - plus.size.width) / 2, (size.height - plus.size.height) / 2)];
            return;
        }
        NSDictionary *attributes = @{NSFontAttributeName: choiceFont(index, 28, NO), NSForegroundColorAttributeName: UIColor.whiteColor};
        CGSize text = [@"Aa" sizeWithAttributes:attributes];
        [@"Aa" drawAtPoint:CGPointMake((size.width - text.width) / 2, (size.height - text.height) / 2) withAttributes:attributes];
    }];
}

// A one-face import says why bold comes out regular; otherwise the note says how to bring the bold along.
static NSString *note(void) {
    NSString *own = SGL(SGCustomFontFaces().count == 1
        ? @"A font of your own is a .ttf or .otf file from Files. This one has a single style, so bold text comes out regular. Pick all the files of a family together to keep bold."
        : @"A font of your own comes from Files: a .ttf or .otf file, or all the files of one family picked together, so bold and italic stay.");
    // Each part is looked up by itself: the tables have no line for the two joined.
    return [NSString stringWithFormat:@"%@ %@", own, SGL(@"Text Spotify draws itself may keep its own font.")];
}

static void showChosen(UIView<SGFontPreview> *preview) {
    NSInteger index = chosenIndex();
    [preview showFont:^UIFont *(CGFloat size, BOOL bold) { return choiceFont(index, size, bold); }];
}

// The cards, their pictures and the note again, after a file came or went.
static void reload(SGModSection *section) {
    SGModRow *row = section.rows.firstObject;
    row.segments = choiceNames();
    [row.drawn removeAllObjects];
    section.footer = note();
    showChosen((UIView<SGFontPreview> *)row.preview);
    UIView *view = row.preview;
    while (view && ![view isKindOfClass:UITableView.class]) view = view.superview;
    [(UITableView *)view reloadData];
}

SGModSection *SGAppFontSection(UIView<SGFontPreview> *preview) {
    showChosen(preview);
    __block __weak SGModSection *weakSection;
    SGModRow *row = SGPictureRow(@"Font", choiceNames(), ^NSInteger { return chosenIndex(); }, ^(NSInteger index) {
        if (addsFont(index)) {
            pickFont(^{
                fontWillChange();   // again, for the bar to count the font just stored
                if (weakSection) reload(weakSection);
            });
            return;
        }
        fontWillChange();
        NSInteger builtIn = (NSInteger)SGAppFontNames().count;
        if (index == importedIndex()) {
            SGSetInt(SGKeyAppFont, SGAppFontCustom);
        } else if (index >= builtIn) {
            [NSUserDefaults.standardUserDefaults setObject:SGAppFontFamilies()[(NSUInteger)(index - builtIn)] forKey:SGKeyAppFontFamily];
            SGSetInt(SGKeyAppFont, SGAppFontFamily);
        } else {
            SGSetInt(SGKeyAppFont, builtInAt(index));
        }
        showChosen(preview);
    }, ^UIImage *(NSInteger index, CGSize size) { return tile(index, size); });
    row.iconPictures = YES;
    row.preview = preview;
    row.value = ^NSString *{ return SGL(chosenLabel()); };
    // Deleting the imported family deletes its files; Default comes back if it was the choice.
    row.canDelete = ^BOOL(NSInteger index) { return index == importedIndex(); };
    row.deleteChoice = ^(NSInteger index) {
        fontWillChange();
        removeImported();
        if (weakSection) reload(weakSection);
    };
    // The restart bar is told by fontWillChange, which counts the imported files too.
    SGModSection *section = SGNotedSection(nil, @[SGAppliesAtOnce(row)], note());
    weakSection = section;
    return section;
}
