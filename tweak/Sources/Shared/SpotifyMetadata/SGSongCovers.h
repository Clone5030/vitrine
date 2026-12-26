// Songs' covers in the rows of a list. Main thread only.
#import <UIKit/UIKit.h>

static const CGFloat SGSongCoverSide = 48;   // points; what a cover is scaled down to

// The address of a picture by its id at i.scdn.co.
NSURL *SGSongCoverURL(NSString *picture);
// A cover the size of a row, from the one kept for the launch or fetched. `done` runs on the main queue, at once for a kept
// one, and never when the picture does not come.
void SGSongCover(NSURL *url, void (^done)(UIImage *cover));
// In place of a cover that is not there: a note on a light square, where SGPlaceholderArtwork's near black looks like a hole.
UIImage *SGNoSongCover(void);
