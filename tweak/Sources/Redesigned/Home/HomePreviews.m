// Home redesign: whether the preview cards are taken out of the feed (Shared/AdBlock/HomePreviews.m). They stay only
// when switched on. HomeSections.x still hides the ones that come under a heading.
#import "Core/SGCore.h"
#import "Core/SGUIMode.h"
#import "Shared/AdBlock/AdBlock.h"
#import "Home.h"

BOOL SGRHomeHidesPreviews(void) {
    return SGRedesignedUI() && !SGHidden(SGRKeyHomePreviews);
}
