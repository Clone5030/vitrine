// Keeps the empty title view on the navigation item of a page that has its own name in the bar (SGRBarTitle.h).
#import "Core/SGCore.h"
#import "SGRBarTitle.h"

%hook UINavigationItem
- (void)setTitleView:(UIView *)view {
    %orig(view ?: SGRBarTitleStandIn(self));
}
%end

%ctor {
    if (!SGRedesignedUI() || SGBelowiOS26()) return;
    %init;
}
