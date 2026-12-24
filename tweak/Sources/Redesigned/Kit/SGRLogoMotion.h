// Plays a moving logo in the image view that shows its still picture.
//
// One frame is on screen and the next one is drawn, off the main thread, while it is; nothing else of the logo is held.
// It moves where a page's animated cover does: on screen, with Spotify in front, the player closed, and neither Reduce
// Motion nor Low Power Mode on. Otherwise it stands on the frame it was at, and under Reduce Motion on its still picture.
//
// Threading: main thread only.
#import <UIKit/UIKit.h>
#import "SGRLogoPicture.h"

// `frames` in `view`, whose image is `still`, in place of what played there before; nil only stops that.
void SGRPlayLogo(UIImageView *view, SGRLogoFrames *frames, UIImage *still);
