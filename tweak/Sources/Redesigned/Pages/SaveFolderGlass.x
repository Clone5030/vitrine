// "New folder" in Save in: its row's plus is a 48pt grey square, unlike
// The grey Add songs square. Make it the same round glass.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Navigation/StockTabs.h"

static char kNewRow, kPlusGlass, kHeader, kBack, kBackGlass;

static void dressFolderRoot(UIView *root) {
    if (!root) return;
    UIView *row = SGRFindByIdentifier(root, @"NewPlaylist.Row.AddToPlaylist", &kNewRow);
    __block UIView *box = nil;
    if (row) SGFirstView(row, ^BOOL(UIView *v) {
        if (![v isMemberOfClass:UIView.class] || v.bounds.size.width != 48 || v.bounds.size.height != 48) return NO;
        if (SGRChildNamed(v, @"SPTEncoreIconView")) box = v;
        return box != nil;
    });
    if (box) {
        SGRGlassFlatBox(box, &kPlusGlass, NO);
        SGRUnclipUpTo(box, ^BOOL(UIView *v) {
            return SGClassNamed(v.class, @"ListRow");
        });
    }
    // The title and Back share a stack. Move both, not the scrollable rows,
    // and style the Back button from its own header view's layout pass.
    UIView *heading = SGRFindByIdentifier(root, @"Components.UI.SavedInHeaderAddToPlaylist", &kHeader);
    BOOL newFolder = SGFirstView(heading, ^BOOL(UIView *v) {
        return [v isKindOfClass:UILabel.class] && !v.hidden && SGSpotifySays(((UILabel *)v).text, @"New folder");
    }) != nil;
    if (newFolder && heading) {
        if (heading.transform.ty != 24) heading.transform = CGAffineTransformMakeTranslation(0, 24);
        UIView *back = SGRFindByIdentifier(heading, @"SavedInHeaderAddToPlaylist.back", &kBack);
        if (back && back.bounds.size.width > 1) {
            SGRUnclipUpTo(back, ^BOOL(UIView *v) { return v == heading; });
            SGRGlassInside(back, &kBackGlass, 36);
        }
    } else if (heading.transform.ty == 24) {
        heading.transform = CGAffineTransformIdentity;
    }
}

%ctor {
    if (!SGRedesignedUI() || !SGBelowiOS26()) return;
    Class page = SGRSwiftClass(@"PlaylistCuration_AddToPlaylistImpl", @"ATPContainerViewController");
    if (page) SGRPassController(page, ^(UIViewController *c) { dressFolderRoot(c.viewIfLoaded); });
    // ATPMainView is made after the controller's first appearance and does
    // not always cause another controller layout until the user drags it.
    Class main = SGRSwiftClass(@"PlaylistCuration_AddToPlaylistImpl", @"ATPMainView");
    if (main) SGRPassView(main, ^(UIView *v) { dressFolderRoot(v); });
    // The title's real Swift StackView lays out before the owning page is in
    // a window. Dress that first frame instead of waiting for a sheet drag.
    Class header = NSClassFromString(@"_TtCE19Encore_StackViewKitO16EncoreFoundation6Encore9StackView");
    if (header) SGRPassView(header, ^(UIView *v) {
        if ([v.accessibilityIdentifier isEqualToString:@"Components.UI.SavedInHeaderAddToPlaylist"])
            dressFolderRoot(v);
    });
}
