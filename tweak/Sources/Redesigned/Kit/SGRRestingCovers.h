// Albums' covers that move once the page they are on has been still for a second, where Apple Music has them animated (Mod
// Settings > Albums, "Animated covers on Home and Search", off until switched on). Home notes its album cards
// (Home/HomeMovingCovers.m), Search the card of its top result (Search/SearchTopCard.x).
//
// Each plays through once (SGRMovingCover.h), one at a time and at most two in a rest, the largest first and then from the
// top. The next scroll, or a key typed, ends it at once. A cover that has moved holds still until the app has been in the
// background, unless it was cut off in its first seconds. Only covers wholly on screen count.
//
// The catalog is asked one album at a time, while the page rests, over Wi-Fi only, and its answers are kept a week
// (SGMotionCatalog.m). An album without a clip, about three in four, is passed over for the next one on screen.
// So is one it gives no answer for, which has its turn again in a later rest, once the others had theirs.
//
// Nothing runs while a page scrolls but one comparison for each new offset, and nothing at all while it rests with nothing
// left to play. Threading: main thread only.
#import <UIKit/UIKit.h>

#define SGRKeyRestingCovers @"spotifyglass.redesign.home.motion"

@interface SGRRestingCover : NSObject
@property (nonatomic, copy) NSString *link, *title, *artist;  // of the album
// Cut off in its first seconds because its page went, it may move on the next page.
@property (nonatomic) BOOL movesOnNextPage;
@end

// The still cover in `view`, of whatever it shows; nil for none. The lists around it are watched for scrolls.
typedef UIImageView *(^SGRRestingPicture)(UIView *view);
// The album `view` shows now, nil for anything else. Asked with its picture wholly on screen: once the page rests, before
// the clip plays, and when the view is laid out while it does.
typedef SGRRestingCover *(^SGRRestingAlbum)(UIView *view);

// `view`, kept weakly, may show an album: it was laid out, or came on screen (`entered`). Returns at once with the switch
// off.
void SGRRestingCoverNote(UIView *view, BOOL entered, SGRRestingPicture picture, SGRRestingAlbum album);
// The page shows something else in the views it has.
void SGRRestingCoversMoved(void);
