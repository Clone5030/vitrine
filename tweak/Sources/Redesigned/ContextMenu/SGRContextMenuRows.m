#import <objc/runtime.h>
#import "SGRContextMenuRows.h"
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Redesigned/Kit/SGRTokens.h"

@implementation SGRSheetRow
@end

static NSString *const kGlyphStoreKey = @"spotifyglass.redesign.player.menuRows.glyphs";
static const NSUInteger kStoredGlyphs = 64;
static NSMutableDictionary<NSString *, UIImage *> *sg_glyphs;

BOOL SGRContextMenuIsSystem(UIViewController *presented) {
    id transition = presented.transitioningDelegate;
    return transition && [NSBundle bundleForClass:[transition class]] == [NSBundle bundleForClass:UIView.class] && !SGIsAlertController(presented);
}

void SGRContextMenuShowPage(UIViewController *page) {
    UIView *container = page.presentationController.containerView;
    UIView *sheet = page.presentationController.presentedView;
    container.userInteractionEnabled = YES;
    if (!SGRReduceMotion()) {
        // Additive, so the sheet's own layout keeps its frame. A spring with no overshoot.
        CASpringAnimation *slide = [CASpringAnimation animationWithKeyPath:@"position.y"];
        slide.additive = YES;
        slide.fromValue = @(CGRectGetHeight(sheet.bounds));
        slide.toValue = @0;
        slide.stiffness = 250;
        slide.damping = 32;
        slide.duration = slide.settlingDuration;
        [sheet.layer addAnimation:slide forKey:@"sgr.menu.page.slide"];
    }
    SGRAnimate(SGRMotionFade, ^{ container.alpha = 1; }, nil);
}

BOOL SGRContextMenuShows(UIView *view) {
    return !view.hidden && view.alpha > 0.01;
}

NSArray<UILabel *> *SGRContextMenuLabels(UIView *root) {
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    SGForEachView(root, ^(UIView *view) {
        if ([view isKindOfClass:UILabel.class] && SGRContextMenuShows(view) && ((UILabel *)view).text.length) [labels addObject:(UILabel *)view];
    });
    [labels sortUsingComparator:^NSComparisonResult(UILabel *a, UILabel *b) {
        CGRect ra = [a convertRect:a.bounds toView:root], rb = [b convertRect:b.bounds toView:root];
        if (fabs(CGRectGetMinY(ra) - CGRectGetMinY(rb)) > 4) return CGRectGetMinY(ra) < CGRectGetMinY(rb) ? NSOrderedAscending : NSOrderedDescending;
        return CGRectGetMinX(ra) < CGRectGetMinX(rb) ? NSOrderedAscending : NSOrderedDescending;
    }];
    return labels;
}

static NSString *identifierIn(UIView *root) {
    __block NSString *found = nil;
    SGFirstView(root, ^BOOL(UIView *view) {
        if (view.accessibilityIdentifier.length) found = view.accessibilityIdentifier;
        return found != nil;
    });
    return found;
}

UIImage *SGRContextMenuGlyph(UIView *root, NSString *title) {
    __block UIImageView *image = nil;
    __block UIView *drawn = nil;
    __block CGFloat drawnX = CGFLOAT_MAX;
    SGForEachView(root, ^(UIView *view) {
        if (view == root || !SGRContextMenuShows(view)) return;
        CGSize size = view.bounds.size;
        if (size.width < 12 || size.width > 40 || size.height < 12 || size.height > 40) return;
        if (!image && [view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image) image = (UIImageView *)view;
        CGFloat x = [view convertRect:view.bounds toView:root].origin.x;
        if (![view isKindOfClass:UILabel.class] && !view.subviews.count && x < drawnX) {
            drawn = view;
            drawnX = x;
        }
    });
    // A cover (Encore's media image view, as Liked Songs' own) would draw as a solid square: a symbol in the
    // menu's color stands in for it.
    if (image && [image.superview.accessibilityIdentifier isEqualToString:@"Encore.ImageView"]) {
        NSString *name = @"music.note.list";
        if ([title containsString:@"Liked Songs"]) name = [title hasPrefix:@"Remove"] ? @"heart.fill" : @"heart";
        UIImageSymbolConfiguration *size = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightRegular];
        return [UIImage systemImageNamed:name withConfiguration:size];
    }
    if (image) return [image.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    if (!drawn || drawnX > root.bounds.size.width / 3) return nil;
    UIImage *picture = [[[UIGraphicsImageRenderer alloc] initWithSize:drawn.bounds.size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [drawn.layer renderInContext:context.CGContext];
    }];
    return [picture imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

// Only mirror a real, visible native playback button, never invent a Play
// action from a DJ title or a cover. The sheet may be intentionally hidden
// by the dropdown; visibility is measured relative to its live content.
BOOL SGRContextMenuIsPlayTitle(NSString *title) {
    NSString *name = [[title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
    return [@[@"play", @"play preview", @"play dj", @"play dj preview", @"preview dj", @"preview", @"pause", @"pause preview", @"stop preview", @"play voice preview", @"pause voice preview", @"stop voice preview", @"preview voice", @"play sample", @"pause sample"] containsObject:name ?: @""] || [name hasPrefix:@"play preview of "] || [name hasPrefix:@"pause preview of "];
}

UIControl *SGRContextMenuPlayControl(UIView *root) {
    if (!root || !SGRContextMenuShows(root)) return nil;
    __block UIControl *found = nil;
    SGForEachView(root, ^(UIView *view) {
        if (found || ![view isKindOfClass:UIControl.class] || !SGRContextMenuShowsIn(view, root) ||
            !SGRContextMenuIsPlayTitle(view.accessibilityLabel) || CGRectIsEmpty(view.bounds)) return;
        found = (UIControl *)view;
    });
    return found;
}

BOOL SGRContextMenuPlayEnabled(UIControl *control, UIView *root) {
    if (!control || !root || !control.enabled || (control.accessibilityTraits & UIAccessibilityTraitNotEnabled) ||
        !SGRContextMenuShows(root) || !SGRContextMenuShowsIn(control, root)) return NO;
    for (UIView *view = control; view; view = view.superview) {
        if (!view.userInteractionEnabled) return NO;
        if (view == root) return YES;
    }
    return NO;
}

static BOOL rowEnabled(UITableView *table, NSIndexPath *path, UITableViewCell *cell, UILabel *title) {
    if (!cell.userInteractionEnabled) return NO;
    id<UITableViewDelegate> delegate = table.delegate;
    if ([delegate respondsToSelector:@selector(tableView:shouldHighlightRowAtIndexPath:)] && ![delegate tableView:table shouldHighlightRowAtIndexPath:path]) return NO;
    CGFloat alpha = 1;
    [title.textColor getRed:NULL green:NULL blue:NULL alpha:&alpha];
    return title.enabled && title.alpha * alpha >= 0.6;
}

BOOL SGRContextMenuShowsIn(UIView *view, UIView *root) {
    for (UIView *v = view; v && v != root; v = v.superview) if (!SGRContextMenuShows(v)) return NO;
    return YES;
}

BOOL SGRContextMenuChecked(UIView *row) {
    __block BOOL checked = NO;
    CGFloat half = row.bounds.size.width / 2;
    SGFirstView(row, ^BOOL(UIView *view) {
        if (view == row || view.bounds.size.width < 8 || !SGClassNamed(view.class, @"IconView")) return NO;
        if (CGRectGetMinX([view convertRect:view.bounds toView:row]) > half && SGRContextMenuShowsIn(view, row)) checked = YES;
        return checked;
    });
    return checked;
}

UIImage *SGRContextMenuStoredGlyph(NSString *title, NSDictionary *row) {
    UIImage *image = sg_glyphs[title];
    if (image) return image;
    NSData *data = [NSUserDefaults.standardUserDefaults dictionaryForKey:kGlyphStoreKey][title];
    // Rows stored before the glyphs had a store of their own carry theirs.
    if (![data isKindOfClass:NSData.class]) data = row[@"image"];
    image = [data isKindOfClass:NSData.class] ? [NSKeyedUnarchiver unarchivedObjectOfClass:UIImage.class fromData:data error:nil] : nil;
    if (!image) return nil;
    if (!sg_glyphs) sg_glyphs = [NSMutableDictionary dictionary];
    sg_glyphs[title] = image;
    return image;
}

void SGRContextMenuStoreGlyphs(NSArray<NSArray<SGRSheetRow *> *> *groups) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *all = nil;
    BOOL changed = NO;
    for (SGRSheetRow *row in [groups valueForKeyPath:@"@unionOfArrays.self"]) {
        if (!row.image || !row.title.length || sg_glyphs[row.title] == row.image) continue;
        if (!sg_glyphs) sg_glyphs = [NSMutableDictionary dictionary];
        sg_glyphs[row.title] = row.image;
        NSData *glyph = [NSKeyedArchiver archivedDataWithRootObject:row.image requiringSecureCoding:YES error:nil];
        if (!glyph.length || glyph.length >= 32 * 1024) continue;
        if (!all) all = [[defaults dictionaryForKey:kGlyphStoreKey] mutableCopy] ?: [NSMutableDictionary dictionary];
        if ([all[row.title] isEqual:glyph] || (!all[row.title] && all.count >= kStoredGlyphs)) continue;
        all[row.title] = glyph;
        changed = YES;
    }
    if (changed) [defaults setObject:all forKey:kGlyphStoreKey];
}

static UITableViewCell *cellAt(UITableView *table, NSIndexPath *path) {
    UITableViewCell *cell = [table cellForRowAtIndexPath:path];
    if (!cell && [table.dataSource respondsToSelector:@selector(tableView:cellForRowAtIndexPath:)]) {
        cell = [table.dataSource tableView:table cellForRowAtIndexPath:path];
        // A row past the hidden sheet's first screen comes from its data source unlaid, its glyph's views without a size, so
        // glyphIn found none: only the first five rows of a menu had their icons. It is given its row's size and laid out
        // before it is read; each row is still read from its own cell, of this sheet.
        CGRect rect = [table rectForRowAtIndexPath:path];
        CGFloat height = rect.size.height >= 1 ? rect.size.height : MAX(table.rowHeight, 48);
        cell.frame = CGRectMake(0, 0, table.bounds.size.width, height);
        [cell setNeedsLayout];
        [cell layoutIfNeeded];
    }
    return cell;
}

static SGRSheetRow *readRow(UITableView *table, NSIndexPath *path, BOOL readPlay) {
    UITableViewCell *cell = cellAt(table, path);
    NSArray<UILabel *> *labels = SGRContextMenuLabels(cell);
    // Some preview rows are icon-only; their native control has a label
    // but no UILabel, and a table delegate is not their tap target.
    UIControl *play = readPlay ? SGRContextMenuPlayControl(cell) : nil;
    if (play && (!labels.count || SGRContextMenuIsPlayTitle(labels.firstObject.text))) {
        SGRSheetRow *row = [SGRSheetRow new];
        row.path = path;
        row.title = play.accessibilityLabel;
        row.identifier = play.accessibilityIdentifier;
        row.image = SGRContextMenuGlyph(play, row.title) ?: [UIImage systemImageNamed:@"play.fill"];
        row.enabled = SGRContextMenuPlayEnabled(play, cell);
        row.nativePlay = YES;
        return row;
    }
    if (!labels.count) return nil;
    SGRSheetRow *row = [SGRSheetRow new];
    row.path = path;
    row.title = labels[0].text;
    if (labels.count > 1) row.subtitle = labels[1].text;
    row.image = SGRContextMenuGlyph(cell, row.title);
    row.identifier = identifierIn(cell);
    row.enabled = rowEnabled(table, path, cell, labels[0]);
    row.checked = SGRContextMenuChecked(cell);
    return row;
}

SGRSheetRow *SGRContextMenuReadRow(UITableView *table, NSIndexPath *path) {
    return readRow(table, path, NO);
}

SGRSheetRow *SGRContextMenuReadDJRow(UITableView *table, NSIndexPath *path) {
    return readRow(table, path, YES);
}

NSIndexPath *SGRContextMenuFindRow(UITableView *table, SGRSheetRow *row) {
    if (!row.path) return nil;
    BOOL (^same)(NSIndexPath *) = ^BOOL(NSIndexPath *path) {
        UITableViewCell *cell = cellAt(table, path);
        NSString *identifier = identifierIn(cell);
        return [SGRContextMenuLabels(cell).firstObject.text isEqualToString:row.title]
            && (identifier == row.identifier || [identifier isEqualToString:row.identifier]);
    };
    NSInteger sections = table.numberOfSections;
    if (row.path.section < sections && row.path.row < [table numberOfRowsInSection:row.path.section] && same(row.path)) return row.path;
    NSIndexPath *found = nil;
    for (NSInteger section = 0; section < sections; section++) {
        for (NSInteger index = 0; index < [table numberOfRowsInSection:section]; index++) {
            NSIndexPath *path = [NSIndexPath indexPathForRow:index inSection:section];
            if (!same(path)) continue;
            if (found) return nil;
            found = path;
        }
    }
    return found;
}

static __weak UIView *sg_libraryCreateSource;
static CFTimeInterval sg_libraryCreateAt;
void SGRNoteLibraryCreateSource(UIView *source) {
    if (!source.window) return;
    sg_libraryCreateSource = source;
    sg_libraryCreateAt = CACurrentMediaTime();
}

@interface SGRLibraryCreateTouch : NSObject <UIGestureRecognizerDelegate>
- (void)markSource:(UILongPressGestureRecognizer *)touch;
@end

@implementation SGRLibraryCreateTouch
- (void)markSource:(UILongPressGestureRecognizer *)touch {
    if (touch.state != UIGestureRecognizerStateBegan) return;
    SGRNoteLibraryCreateSource(touch.view);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
@end

void SGRWatchLibraryCreateMenu(UIView *source) {
    if (![source isKindOfClass:UIControl.class]) return;
    static char kWatched;
    if (objc_getAssociatedObject(source, &kWatched)) return;
    SGRLibraryCreateTouch *observer = [SGRLibraryCreateTouch new];
    UILongPressGestureRecognizer *touch = [[UILongPressGestureRecognizer alloc] initWithTarget:observer action:@selector(markSource:)];
    touch.minimumPressDuration = 0;
    touch.cancelsTouchesInView = NO;
    touch.delaysTouchesEnded = NO;
    touch.delegate = observer;
    [source addGestureRecognizer:touch];
    objc_setAssociatedObject(source, &kWatched, observer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

UIView *SGRTakeLibraryCreateSource(void) {
    UIView *source = sg_libraryCreateSource;
    sg_libraryCreateSource = nil;
    return source.window && CACurrentMediaTime() - sg_libraryCreateAt < 2 ? source : nil;
}

Class SGRLibraryCreateSheetClass(void) {
    static Class sheetClass;
    if (!sheetClass) sheetClass = NSClassFromString(@"_TtC30PlaylistCreation_SheetPageImpl35BICreatePlaylistSheetViewController");
    return sheetClass;
}

NSArray<SGRSheetRow *> *SGRReadLibraryCreateRows(UIView *root) {
    [root layoutIfNeeded];
    NSMutableArray<SGRSheetRow *> *rows = [NSMutableArray array];
    SGForEachView(root, ^(UIView *view) {
        if (![view isKindOfClass:UIControl.class] ||
            ![view.accessibilityIdentifier isEqualToString:@"Components.UI.CreateMenuItemRow"] ||
            !SGRContextMenuShowsIn(view, root)) return;
        // Skip promotional badges while choosing the action title.
        NSArray<UILabel *> *labels = [SGRContextMenuLabels(view) filteredArrayUsingPredicate:
            [NSPredicate predicateWithBlock:^BOOL(UILabel *label, NSDictionary *bindings) {
                NSString *text = [label.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                return text.length && [text caseInsensitiveCompare:@"Beta"] != NSOrderedSame &&
                       [text caseInsensitiveCompare:@"New"] != NSOrderedSame;
            }]];
        if (!labels.count) return;
        SGRSheetRow *row = [SGRSheetRow new];
        row.control = (UIControl *)view;
        row.title = labels.firstObject.text;
        row.image = SGRContextMenuGlyph(view, row.title);
        row.enabled = row.control.enabled;
        [rows addObject:row];
    });
    return rows;
}

#pragma mark - the song's album and artist

static NSString *const kAlbumNumber = @"36", *const kArtistNumber = @"38";

BOOL SGRMenuIsGoRow(NSString *identifier) {
    return [identifier isEqualToString:kAlbumNumber] || [identifier isEqualToString:kArtistNumber];
}

UIMenu *SGRMenuGoGroup(BOOL (^has)(NSString *number), void (^picked)(NSString *number)) {
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    void (^add)(NSString *, NSString *, NSString *) = ^(NSString *number, NSString *title, NSString *symbol) {
        if (!has(number)) return;
        [actions addObject:[UIAction actionWithTitle:title image:[UIImage systemImageNamed:symbol] identifier:nil
                                             handler:^(__unused UIAction *action) { picked(number); }]];
    };
    add(kAlbumNumber, SGL(@"Go to Album"), @"square.stack");
    add(kArtistNumber, SGL(@"Go to Artist"), @"music.mic");
    if (!actions.count) return nil;
    return [UIMenu menuWithTitle:@"" image:nil identifier:SGRMenuGoIdentifier options:UIMenuOptionsDisplayInline children:actions];
}

BOOL SGRMenuKindGoes(NSString *kind) {
    return !kind.length || [kind isEqualToString:@"track"] || [kind isEqualToString:@"dj"];
}
