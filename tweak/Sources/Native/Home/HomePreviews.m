// Native Home: whether the preview cards are taken out of the feed (Shared/AdBlock/HomePreviews.m), with their hide
// switch on. HomeDeclutter.x still hides the ones that come under a heading.
#import "Core/SGCore.h"
#import "Core/SGUIMode.h"
#import "Shared/AdBlock/AdBlock.h"
#import "Home.h"

BOOL SGHomeHidesPreviews(void) {
    return SGNativeUI() && SGHidden(SGHideHomePreviews);
}
