// Playlist redesign: Select mode, from the Select chip over the songs. A picked row gets no grey behind it (its tick says
// it is picked), the Select chip is filled with the accent color while the mode is on, the tiles that appear (✕, Add to playlist, Add to queue, Remove) are glass, on iOS 26 with Glass playlist chips on, and their row stays
// on the now playing bar: it goes down with it into the minimized tab bar's row and comes back.
//
// Tree: each row is a ListUXPlatform_ListSelectionKit.SelectableContentView over a 6pt-rounded #2A2A2A view, 0 by 0 and
// clear until the row is picked, when it moves into the row's ListRow. The tiles are Toolbar_ChipKit.ToolbarChipControls,
// each a blur and a flat cover-colored view under its name, in a SecondaryToolbarPinnedChipHost. Three views up, at the
// same 52pt height, stands the row's own container, over the list and at a fixed place above the full tab bar.
#import "Core/SGCore.h"
#import "Headers/SPTEncoreIconView.h"
#import "Settings/SGPageStyle.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRAccent.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Playlist.h"

static char kPaneKey, kDimKey, kInkKey, kWatchedKey, kPaintKey;
static const CGFloat kHighlightRadius = 6;
static Class sHostClass;
// Glass playlist chips, read at launch as PlaylistChipsGlass.x does: off, the tiles keep Spotify's own look. Below
// iOS 26 there is no such switch and the tiles are glass, as the other chips are.
static BOOL sGlassTiles;
static __weak UIView *sg_tiles;

// Spotify fades the grey in by its alpha and moves it about, so the layer is hidden where it is first met.
static void unshadeRow(UIView *row) {
    for (UIView *sub in row.subviews) {
        if ([sub isMemberOfClass:UIView.class] && fabs(sub.layer.cornerRadius - kHighlightRadius) < 0.5 && sub.layer.backgroundColor) sub.layer.hidden = YES;
    }
}

// Spotify measures where the row is as it shows it: moved at that moment, its content stays slid out under the now
// playing bar. So a hidden row is where Spotify put it, and it is moved once Spotify is done showing it.
static void follow(void) {
    UIView *tiles = sg_tiles;
    if (!tiles.window) return;
    CGAffineTransform move = tiles.hidden ? CGAffineTransformIdentity : CGAffineTransformMakeTranslation(0, SGRNowPlayingBarInlineShift());
    if (!CGAffineTransformEqualToTransform(tiles.transform, move)) tiles.transform = move;
}

static void followSoon(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ follow(); });
}

static void paintSelect(UIView *chip);

@interface SGRSelectRowWatch : NSObject
@end

@implementation SGRSelectRowWatch
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)view change:(NSDictionary *)change context:(void *)context {
    if (context == &kPaintKey) {
        paintSelect(((UIView *)view).superview);
        // Spotify colors the glyph after the fill.
        dispatch_async(dispatch_get_main_queue(), ^{ paintSelect(((UIView *)view).superview); });
    } else if (((UIView *)view).hidden) follow();
    else followSoon();
}
@end

// Each view is watched once, for as long as it lives.
static void observe(UIView *view, NSString *path, void *context) {
    static SGRSelectRowWatch *watcher;
    if (!watcher) watcher = [SGRSelectRowWatch new];
    if (objc_getAssociatedObject(view, &kWatchedKey)) return;
    objc_setAssociatedObject(view, &kWatchedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [view addObserver:watcher forKeyPath:path options:0 context:context];
}

static void watch(UIView *tiles) {
    sg_tiles = tiles;
    observe(tiles, @"hidden", NULL);
}

// Spotify fills the Select chip with a color off the cover while the mode is on, and gives it a clear fill or none
// while it is off. The loading overlay over the chip has a clear fill of its own, which stays. On an iPad Spotify can
// fill the chip after its last layout, so the fill is watched too.
static void paintSelect(UIView *chip) {
    if (![chip.accessibilityIdentifier isEqualToString:@"PlaylistCuration.SelectButton"]) return;
    // With Reduce Transparency on, the chip's glass is a plain filled view, which is not Spotify's fill.
    UIView *pane = SGRPlaylistChipGlass(chip);
    UIColor *accent = SGRAccent();
    for (UIView *part in chip.subviews) {
        if (part == pane || [part isKindOfClass:UIVisualEffectView.class] || SGClassNamed(part.class, @"Loading")) continue;
        observe(part, @"backgroundColor", &kPaintKey);
        BOOL on = part.layer.backgroundColor && CGColorGetAlpha(part.layer.backgroundColor) > 0.05;
        if (!on && !objc_getAssociatedObject(part, &kInkKey)) continue;
        if (on && !CGColorEqualToColor(part.layer.backgroundColor, accent.CGColor)) part.backgroundColor = accent;
        UIColor *ink = on ? SGRInkOnAccent(accent) : UIColor.whiteColor;
        objc_setAssociatedObject(part, &kInkKey, on ? ink : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGForEachView(part, ^(UIView *v) {
            if ([v isKindOfClass:UILabel.class]) {
                if (![((UILabel *)v).textColor isEqual:ink]) ((UILabel *)v).textColor = ink;
            } else if ([v isKindOfClass:NSClassFromString(@"SPTEncoreIconView")]) {
                if (![((SPTEncoreIconView *)v).foregroundColor isEqual:ink]) ((SPTEncoreIconView *)v).foregroundColor = ink;
            }
        });
    }
}

// Spotify's control says nothing of it (isSelected stays off): its fill does, which paintSelect keeps an ink for.
BOOL SGRPlaylistSelecting(UIView *chip) {
    for (UIView *part in chip.subviews) {
        if (objc_getAssociatedObject(part, &kInkKey)) return YES;
    }
    return NO;
}

UIView *SGRPlaylistSelectHost(UIView *tile) {
    UIView *host = tile.superview;
    while (host && !(sHostClass && [host isMemberOfClass:sHostClass])) host = host.superview;
    return host;
}

static void glass(UIView *tile) {
    UIView *pane = SGRGlassCapsuleInside(tile, &kPaneKey, tile.bounds.size, NO);
    for (UIView *part in tile.subviews) {
        if (part == pane) continue;
        if (part.layer.backgroundColor) part.backgroundColor = UIColor.clearColor;
        // Spotify's blur lies in the part that has the fill.
        for (UIView *sub in part.subviews) {
            if ([sub isKindOfClass:UIVisualEffectView.class]) SGRConceal(sub);
        }
    }
    SGRDarkenGlass(pane, &kDimKey, tile.bounds.size.height / 2, SGRBarDim);
}

static void glassTile(UIView *tile) {
    if (!tile.window || tile.bounds.size.width <= 1) return;
    paintSelect(tile);
    UIView *host = SGRPlaylistSelectHost(tile);
    if (!host) return;
    if (sGlassTiles) glass(tile);
    UIView *tiles = host;
    while (tiles.superview && fabs(tiles.superview.bounds.size.height - host.bounds.size.height) < 0.5) tiles = tiles.superview;
    watch(tiles);
    followSoon();
}

%ctor {
    if (!SGRedesignedUI()) return;
    sGlassTiles = SGBelowiOS26() || SGHidden(SGRKeyPlaylistGlassChips);
    SGRPassView(SGRSwiftClass(@"ListUXPlatform_ListSelectionKit", @"SelectableContentView"), ^(UIView *row) { unshadeRow(row); });
    sHostClass = SGRSwiftClass(@"ListUXPlatformConsumers_DefaultToolbarImpl", @"SecondaryToolbarPinnedChipHost");
    SGRPassView(NSClassFromString(@"Toolbar_ChipKit.ToolbarChipControl"), ^(UIView *tile) { glassTile(tile); });
    // Posted on the main thread, inside the tab bar's own animation where there is one.
    [NSNotificationCenter.defaultCenter addObserverForName:SGPlayerBarMovedNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *note) { follow(); }];
}
