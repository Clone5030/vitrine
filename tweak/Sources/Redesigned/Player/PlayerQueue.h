// The queue in the player, in place of the cover: what played above, then the songs the listener queued, the rest of the
// album or playlist and autoplay's. PlayerLyrics.x shows it where the lyrics go, and makes it only as it opens.
#import <UIKit/UIKit.h>

@interface SGRQueueView : UIView
// From the view's sides to the covers and the handles.
@property (nonatomic) CGFloat margin;
@end

// Whether the queue button opens this list now. Spotify's own page opens with the switch off, with Spotify's DJ or Vitrine
// DJ, whose queue has its own page and order, in a Jam, where others choose too, and where this Spotify lacks what the list needs.
BOOL SGRPlayerQueueFits(void);
// Why the songs to come are not the listener's alone, a DJ's or a Jam's, for the log; nil when they are.
NSString *SGRPlayerQueueTaken(void);
