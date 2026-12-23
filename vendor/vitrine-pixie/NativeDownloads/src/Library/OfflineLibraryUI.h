#pragma once
#import <UIKit/UIKit.h>

// Pushes the downloaded-tracks library onto the presenter's navigation stack.
FOUNDATION_EXPORT void SAPShowOfflineLibrary(UIViewController *presenter);
// The same library to stand inside another page of `navigation`, or nil while Offline access is off. It draws its own
// rows; its Select and Refresh buttons are on its navigationItem, for the page around it to show. Vitrine finds it with dlsym.
__attribute__((visibility("default"))) UIViewController *SAPCreateOfflineLibrary(UINavigationController *navigation);
