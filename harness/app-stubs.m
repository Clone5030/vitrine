// Shared by the harnesses that compile the mod's pages: SGPage.m and the rows it draws call these, and no
// harness compiles what defines them (Core/SGLanguage.m and its tables, Redesigned/Pages/ModPageBar.x).
#import <UIKit/UIKit.h>
#import "Core/SGLanguage.h"
#import "Settings/SGPage.h"

NSString *SGL(NSString *english) { return english; }
void SGDressPageBar(UIViewController *page) {}
void SGPlacePageBar(UIViewController *page) {}
void SGUndressPageBar(UIViewController *page) {}
