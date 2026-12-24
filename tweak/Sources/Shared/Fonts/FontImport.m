// A font family of the user's own for Fonts.x: the .ttf, .otf, .ttc or .otc files of one family picked together in
// Files are copied into Application Support and named by the family name read from them. Their faces are made from the
// files, never looked up by name: a file can carry a name that iOS or Spotify already uses. Like every other font choice
// it takes over when Spotify starts again.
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
@property (nonatomic, copy) void (^done)(void);   // the page's refresh, once the files are in or refused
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

static UIFont *builtInFont(SGAppFont choice, CGFloat size) {
    // The redesign's default is the system's (Fonts.x).
    if (choice == SGAppFontSpotify && !SGRedesignedUI()) return previewFont(@"SpotifyMixUI-Regular", NO, size);
    UIFontDescriptor *system = ((__bridge_transfer UIFont *)CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, size, NULL)).fontDescriptor;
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
    return SGAppFontNames()[font];
}

// With an imported family its files count too: a bold added to it needs the restart under the same name.
static void fontWillChange(void) {
    SGRestartWillChange(SGKeyAppFont, ^id {
        NSString *label = chosenLabel();   // first: it moves an older import to SGKeyAppFontFiles
        NSArray *files = SGAppFontChosen() == SGAppFontCustom ? [NSUserDefaults.standardUserDefaults arrayForKey:SGKeyAppFontFiles] : nil;
        return @[label, files ?: @[]];
    });
}

typedef NS_ENUM(NSInteger, SGFontSection) { SGFontBuiltIn, SGFontMore, SGFontYours };

@interface SGFontPage : SGPage
@end

@implementation SGFontPage {
    NSArray<NSString *> *_families;
    NSArray<UIFontDescriptor *> *_own;   // the imported family's faces
    UIView *_footer;
}

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = SGL(@"Font");
    _families = SGAppFontFamilies();
    _own = SGCustomFontFaces();
    return self;
}

// A one-face import says why bold comes out regular; otherwise the note says how to bring the bold along.
- (void)refreshFooter {
    NSString *own = SGL(_own.count == 1
        ? @"A font of your own is a .ttf or .otf file from Files. This one has a single style, so bold text comes out regular. Pick all the files of a family together to keep bold."
        : @"A font of your own comes from Files: a .ttf or .otf file, or all the files of one family picked together, so bold and italic stay.");
    // Each part is looked up by itself: the tables have no line for the two joined.
    _footer = SGNote([NSString stringWithFormat:@"%@ %@", own, SGL(@"Text Spotify draws itself may keep its own font.")]);
    self.tableView.tableFooterView = _footer;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self refreshFooter];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    SGFitNote(self.tableView, _footer, 8, 24);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGInsetForBars(self.tableView);
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refresh];
}

- (void)refresh {
    _own = SGCustomFontFaces();
    [self refreshFooter];
    [self.tableView reloadData];
}

- (NSString *)importedName {
    return importedFamily();
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
    return 3;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    if (section == SGFontBuiltIn) return (NSInteger)SGAppFontNames().count;
    if (section == SGFontMore) return (NSInteger)_families.count;
    return self.importedName.length ? 2 : 1;
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    return section == SGFontBuiltIn ? nil : SGSectionHeader(table, section == SGFontMore ? @"More fonts" : @"Your fonts");
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    return section == SGFontBuiltIn ? SGSectionGap : SGSectionHeaderHeight();
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = SGDequeueCell(table, @"font");
    CGFloat size = SGTitleFont().pointSize;
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    SGAppFont chosen = SGAppFontChosen();
    NSString *title, *subtitle = nil;
    UIFont *font;
    BOOL selected;
    if (path.section == SGFontBuiltIn) {
        title = SGL(SGAppFontNames()[(NSUInteger)path.row]);
        font = builtInFont(path.row, size);
        selected = chosen == path.row;
    } else if (path.section == SGFontMore) {
        title = _families[(NSUInteger)path.row];
        font = previewFont(title, YES, size);
        selected = chosen == SGAppFontFamily && [title isEqualToString:[store stringForKey:SGKeyAppFontFamily]];
    } else if (path.row == 0 && self.importedName.length) {
        title = self.importedName;
        UIFontDescriptor *plain = SGFontFaceNearest(_own, UIFontWeightRegular);
        font = plain ? fontFrom(plain, size) : nil;
        selected = chosen == SGAppFontCustom;
        subtitle = [NSString stringWithFormat:SGL(_own.count == 1 ? @"%lu style" : @"%lu styles"), (unsigned long)_own.count];
    } else {
        SGFillActionCell(cell, SGL(@"Add a font file"), nil, NO);
        return cell;
    }
    SGFillCell(cell, title, subtitle, nil, nil);
    UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
    if (font) content.textProperties.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:font maximumPointSize:18];
    cell.contentConfiguration = content;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    SGCheckCell(cell, selected, SGAccentMark());
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    fontWillChange();
    if (path.section == SGFontBuiltIn) {
        SGSetInt(SGKeyAppFont, path.row);
    } else if (path.section == SGFontMore) {
        [NSUserDefaults.standardUserDefaults setObject:_families[(NSUInteger)path.row] forKey:SGKeyAppFontFamily];
        SGSetInt(SGKeyAppFont, SGAppFontFamily);
    } else if (path.row == 0 && self.importedName.length) {
        SGSetInt(SGKeyAppFont, SGAppFontCustom);
    } else {
        __weak SGFontPage *page = self;
        pickFont(^{
            fontWillChange();   // again, for the bar to count the font just stored
            [page refresh];
        });
        return;
    }
    [table reloadData];
}

// Swiping the imported family away deletes its files; Default comes back if it was the choice.
- (UISwipeActionsConfiguration *)tableView:(UITableView *)table trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)path {
    if (path.section != SGFontYours || path.row != 0 || !self.importedName.length) return nil;
    UIContextualAction *delete = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:SGL(@"Delete")
        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
            fontWillChange();
            removeImported();
            [self refresh];
            done(YES);
        }];
    delete.image = [UIImage systemImageNamed:@"trash"];
    return [UISwipeActionsConfiguration configurationWithActions:@[delete]];
}

@end

NSArray<SGModRow *> *SGAppFontRows(void) {
    SGModRow *font = SGPageRow(@"Font", ^UIViewController *{ return [SGFontPage new]; });
    font.value = ^NSString *{ return chosenLabel(); };
    return @[font];
}
