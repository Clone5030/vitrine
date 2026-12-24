// A playlist's or an album's page on a wide screen: an iPad on its side and an iPhone Duo open on its side. The cover, the
// title and the buttons stay in a pane of ours on the leading side, and the songs scroll beside it.
//
//   +-----------------------------------------------+
//   |  ( < )                                 ( ... ) |
//   |   +-----------+    1  First song               |
//   |   |   cover   |    2  Second song              |
//   |   |           |    3  Third song               |
//   |   +-----------+    4  Fourth song              |
//   |   Title                                        |
//   |   shuffle  [Play]                              |
//
// The songs' part is Spotify's own view made narrower, which it lays out as it does with the player open beside the page.
// Threading: main thread only.
#import <UIKit/UIKit.h>

@class SGRHeaderInfo;

typedef struct {
    CGFloat pane;     // how wide the leading side is, from the page's edge to where the songs' part starts; 0 on a page of one column
    CGFloat leading;  // the cover's leading edge
    CGFloat cover;    // how wide the cover and the text under it are at most
} SGRWideSides;

// The rule by itself. `safe` has the leading side at its left, `fold` is the Duo's (SGFoldIn), zero without one.
SGRWideSides SGRWideSidesFor(CGSize page, UIEdgeInsets safe, CGRect fold);
// Whether `page` has two columns now. Never on a phone on its side, which has its own header (SGRSideways.h). A page that is on
// no screen keeps what it had.
BOOL SGRIsWide(UIView *page);
// How far down such a page its first song starts: level with the cover, or below the ⋯ on an iPhone Duo, whose cover is higher.
CGFloat SGRWideSongsTop(UIView *page);

// The pane, as tall as the page.
@interface SGRWidePane : UIView
// The pane `page` shows now, or nil on a page of one column.
+ (instancetype)on:(UIView *)page;
// `page` as it is now: with the pane on it, which is returned, or put back as it was before one. Asked on every pass of the page.
// `songs` are the views to move in from the leading edge, by the constraint each has there; without the first one's the page
// keeps its one column. The drags that scroll `list` become the page's, so that one over the pane scrolls the songs too, and
// the name in UIKit's bar goes, which the pane shows all the time.
+ (instancetype)fit:(UIView *)page songs:(NSArray<UIView *> *)songs list:(UIScrollView *)list;
// Lays out the pane with the text in it, and moves the songs in beside them. The cover gives way to the text where the page is
// too low for both, and the songs follow it.
- (void)layOut:(SGRHeaderInfo *)info;
// Gives `constraint` another constant for as long as there is a pane.
- (void)set:(NSLayoutConstraint *)constraint to:(CGFloat)constant;
@property (nonatomic, readonly) CGRect cover;    // where the cover goes in the pane
@property (nonatomic, readonly) CGFloat width;   // where the songs' part starts
@end
