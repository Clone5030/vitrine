#import "SGVideoSurface.h"

// The video is a layer of its own in the surface, among the layers of its views. Switch to audio takes that layer away and
// says nothing (9.2.10).
BOOL SGVideoSurfaceDraws(id surface) {
    if (![surface isKindOfClass:UIView.class]) return NO;
    for (CALayer *layer in ((UIView *)surface).layer.sublayers) {
        if (![layer.delegate isKindOfClass:UIView.class]) return YES;
    }
    return NO;
}
