#import "Core/SGCore.h"
#import "SGRSearchDock.h"

%ctor {
    if (!SGRedesignedUI()) return;
    SGRSearchDockInstall();
}
