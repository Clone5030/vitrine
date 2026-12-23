// A compact disc drawn here with a picture printed on it, the album page's CD cover (Album/AlbumHeader.x): clear
// plastic around the hole, a silver band, the print, a rim, and a soft highlight that turns a little as the phone is
// tilted (not with Reduce Motion). Its size is its view's, square. Drawn once per size and picture, the highlight once per size; nothing per frame.
//
// Threading: main thread only.
#import <UIKit/UIKit.h>

@interface SGRDiscView : UIView
// The picture printed on the disc; with none there is no disc.
@property (nonatomic, strong) UIImage *artwork;
// Something opaque lies over the whole disc: it is not drawn, and the tilt is not followed.
@property (nonatomic) BOOL covered;
@end
