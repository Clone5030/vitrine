// Shared by the harnesses that compile the mod's pages: SGPage.m and the rows it draws call these, and no
// harness compiles what defines them (Core/SGLanguage.m and its tables, Redesigned/Pages/ModPageBar.x).
#import <UIKit/UIKit.h>
#import "Core/SGLanguage.h"
#import "Settings/SGPage.h"

NSString *SGL(NSString *english) { return english; }
void SGDressPageBar(UIViewController *page) {}
void SGPlacePageBar(UIViewController *page) {}
void SGUndressPageBar(UIViewController *page) {}

// The share picker's button (LyricsShare.m); weak, for the harnesses that compile the real ones.
__attribute__((weak)) UIColor *SGRInkOnAccent(UIColor *accent) { return UIColor.blackColor; }
__attribute__((weak)) UIFont *SGTitleFont(void) { return [UIFont systemFontOfSize:13]; }
__attribute__((weak)) UIFont *SGBoldTitleFont(void) { return [UIFont boldSystemFontOfSize:13]; }
