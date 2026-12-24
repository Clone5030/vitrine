// A compact disc drawn here, or a vinyl record when that is picked (SGRKeyDiscVinyl, read as the view is made): the CD
// cover of an album's page (Album/AlbumHeader.x) and a playlist's (Playlist/PlaylistHeader.x). A CD has clear plastic
// around the hole, silver with nothing printed on it and a rim; a record is black with grooves and the cover on its
// label. Over it lie a soft highlight and reflections, a CD's in rainbow colors, that swing as the phone moves, and the
// reflections, and a record's label, turn as the page is scrolled too (neither with Reduce Motion). The disc itself stays flat. Its size is its
// view's, square. Drawn once per size (and cover, on a record); nothing per frame of ours.
//
// Threading: main thread only.
#import <UIKit/UIKit.h>

// Puts a disc beside `*square` in a page `width` wide: moves the square left by half of what shows of the disc, so
// the two are centered together, and returns the disc's frame.
CGRect SGRDiscBeside(CGRect *square, CGFloat width);

// The side of the square cover a disc stands beside, in a page `width` wide under a status bar `safeTop` tall: Spotify's
// own, less what keeps it under the pinned buttons.
CGFloat SGRDiscCoverSide(CGFloat width, CGFloat safeTop);

@interface SGRDiscView : UIView
// Once, from behind a square centered at `x`, when there is a cover and the disc has its frame. Only
// the drawing moves, so a pull or a scroll meanwhile takes it along.
- (void)slideOutFrom:(CGFloat)x;
// The cover: with none there is no disc. A record has it on its label; a CD has nothing printed on it.
@property (nonatomic, strong) UIImage *artwork;
// How far the page is scrolled, in points, below 0 for a pull: turns the reflections, and a record with its label. Scrolled off the screen, nothing is
// turned and the tilt is not followed.
- (void)turnForScroll:(CGFloat)scrolled;
// Something opaque lies over the whole disc: it is not drawn, and the tilt is not followed.
@property (nonatomic) BOOL covered;
@end
