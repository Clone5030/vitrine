#import "Core/SGCore.h"
#import "SGRAccent.h"
#import "SGRGlassLook.h"

NSInteger SGRGlassStyle(void) {
    return SGInt(SGRKeyGlassStyle, 0) == 1 ? 1 : 0;
}

// Before any glass is made: UIKit view code runs after every constructor of the image has finished.
%ctor {
    if (!SGRedesignedUI() || !SGRedesignAvailable()) return;
    UIColor *tint = SGFlag(SGRKeyGlassTint, NO) ? [SGColorRGB(SGRAccentRGB()) colorWithAlphaComponent:0.2] : nil;
    SGGlassSetLook(SGRGlassStyle(), tint, SGFlag(SGRKeyGlassTouch, NO));
}
