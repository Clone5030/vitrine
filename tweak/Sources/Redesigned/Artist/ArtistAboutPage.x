// Artist About: keep rank, listeners, biography and social links native.
// Only Artist details has a glass card; the navigation controls and title
// use the ordinary floating glass bar. iOS 26+ is untouched.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Pages/Pages.h"

static char kFactsGlass;

static void dressFacts(UIView *root) {
    UIView *facts = SGRFindByIdentifier(root, @"ArtistFactsView.Card", &kFactsGlass);
    if (!facts || facts.bounds.size.width < 1 || facts.bounds.size.height < 1) return;
    static char kFactsPane;
    facts.backgroundColor = UIColor.clearColor;
    facts.layer.backgroundColor = NULL;
    facts.layer.cornerRadius = 28;
    facts.layer.cornerCurve = kCACornerCurveContinuous;
    SGRGlassPaneIn(facts, &kFactsPane, 28);
}

static void dressAbout(UIViewController *page) {
    if (!page.viewIfLoaded.window) return;
    SGRDressBarPage(page);
    SGRClearPageNavigationAppearance(page);
    dressFacts(page.viewIfLoaded);
}

%hook SPTArtistAboutViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig(animated);
    // Prepare the transparent bar before the first displayed layout frame.
    SGRClearPageNavigationAppearance((UIViewController *)self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    dressAbout((UIViewController *)self);
}

- (void)viewWillDisappear:(BOOL)animated {
    UIViewController *page = (UIViewController *)self;
    SGRUndressBarPage(page);
    %orig(animated);
}
%end

%ctor {
    if (!SGRedesignedUI() || !SGBelowiOS26()) return;
    %init;
}
