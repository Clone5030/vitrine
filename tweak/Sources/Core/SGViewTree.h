#import <UIKit/UIKit.h>

void SGForEachView(UIView *view, void (^fn)(UIView *));
// The first view under `view` (itself included) that `match` accepts, depth first as SGForEachView walks; the walk
// stops there. For a search, use this rather than SGForEachView, which visits the whole subtree.
UIView *SGFirstView(UIView *view, BOOL (^match)(UIView *view));
// Keeps `views`, all in `parent`, in front of what else is in it, the last one frontmost. Nothing is moved while they are,
// so a layout pass can ask for it each time.
void SGKeepInFront(UIView *parent, NSArray<UIView *> *views);
// The view `make` builds, made once and kept on `host` under `key`. Not added to the hierarchy.
UIView *SGLazyChild(UIView *host, const void *key, UIView *(^make)(void));
CGRect SGFrameIn(UIView *view, UIView *target);
// A frame laid out left to right in `host`, where it belongs: the same, or mirrored where `host` reads right to left.
static inline CGRect SGMirrored(UIView *host, CGRect frame) {
    if (host.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft)
        frame.origin.x = host.bounds.size.width - CGRectGetMaxX(frame);
    return frame;
}
// Whether `view` sits under `root`, stopping at a visual effect view on the way up.
BOOL SGIsInside(UIView *view, UIView *root);
// Whether no view from `view` up to (not including) `root` is hidden.
BOOL SGShownUnder(UIView *view, UIView *root);
// A wide stack view with at least two arranged children: a player row, or the row of items in the tab bar.
BOOL SGIsRow(UIView *view);
UIStackView *SGRowIn(UIView *host);
// Whether `cls`'s name contains `marker`, worked out once per class and marker, on any thread. `marker` must be a
// string literal: answers are kept by its address.
BOOL SGClassNamed(Class cls, NSString *marker);
// Whether `cls`'s name ends with, is exactly, or starts with the literal, kept as SGClassNamed keeps its answers.
BOOL SGClassEndsWith(Class cls, NSString *suffix);
BOOL SGClassIs(Class cls, NSString *name);
BOOL SGClassStartsWith(Class cls, NSString *prefix);
// Whether any view under `root` has `marker` in its class name.
BOOL SGHasClass(UIView *root, NSString *marker);
// The first view under `root` (itself included) that `match` accepts, remembered weakly on `root` under
// `key` and looked for again once it no longer matches or has left `root`. Nothing found is not remembered.
UIView *SGFindRemembered(UIView *root, const void *key, BOOL (^match)(UIView *view));
// `count` SGFindRemembered lookups on `root` in one walk, for a caller that asks for several views back to back
// with nothing between the lookups that could change the tree. Each key's remembered view is kept by the same
// rule, the keys left are looked for together, each taking the first view `match` accepts for it, and only hits
// are remembered. `out[i]` is key i's view or nil: the same answers the lookups give one after another.
void SGFindRememberedAll(UIView *root, NSUInteger count, const void *const keys[], BOOL (^match)(NSUInteger i, UIView *view), UIView *__strong out[]);
// SGFindRemembered for the first view whose accessibility identifier starts with `prefix`.
UIView *SGFindIdentifier(UIView *root, NSString *prefix, const void *key);
// The view that draws what list cell `cell` shows, which from iOS 26 is not always in it: Spotify can draw a cell's
// content in the page, over the list, and leave a LiquidGlass.ElevatedContentProxyView in the cell that holds it and
// gives it the cell's frame (the playlist's action row on 9.1.90 and 9.2.10). `cell` itself otherwise.
UIView *SGCellContent(UIView *cell);
// SGFindRememberedAll for `count` identifier prefixes.
void SGFindIdentifiers(UIView *root, NSUInteger count, NSString *const prefixes[], const void *const keys[], UIView *__strong out[]);

// Artwork, glyphs, text and thin lines (progress bar) keep their color, everything else goes clear.
BOOL SGKeepsColor(UIView *view);
void SGStripBackgrounds(UIView *view);
BOOL SGIsVisibleColor(CGColorRef color);
BOOL SGIsLightColor(CGColorRef color);
// A translucent white (alpha 0.3 at most): the faint fill Spotify gives a button on a dark sheet.
BOOL SGIsFaintWhite(CGColorRef color);
// Spotify's base surface: the neutral #121212 it paints its pages with, or the black AMOLED turns
// that into.
BOOL SGIsBaseSurface(CGColorRef color);
// A painted, card-sized view: the now playing bar's card, for one.
BOOL SGLooksLikeCard(UIView *view, CGColorRef color);

// Where an iPhone Duo's fold runs down `view`, with the clearance the system asks for; zero where none does, as with the
// device upright. A flat fold is told too, so nothing moves as it bends.
CGRect SGFoldIn(UIView *view);
