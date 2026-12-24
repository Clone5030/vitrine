// The Double tap and hold page: a section for the now playing bar and for each tab on the bar, with a menu for each of
// the two gestures.
#import "Core/SGCore.h"
#import "TapActions.h"
#import "Settings/SGModPage.h"
#import "Shared/Navigation/BarTabs.h"
#import "Shared/VitrineDJ/VitrineDJ.h"

static SGModRow *actionRow(NSString *title, NSString *place, SGTapKind kind, void (^changed)(void)) {
    NSArray<NSNumber *> *choices = SGTapActionChoices(SGVitrineDJOn(), SGRedesignedUIStored());
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSNumber *choice in choices) [names addObject:SGTapActionName(choice.integerValue)];
    return SGMenuRow(title, names, ^NSString *{
        NSInteger picked = SGTapPickedOf(place, kind);
        return SGTapActionName([choices containsObject:@(picked)] ? picked : 0);
    }, ^(NSInteger index) {
        SGSetTapAction(place, kind, choices[(NSUInteger)index].integerValue);
        SGTapActionsChanged();
        changed();
    });
}

static SGModSection *section(NSString *title, NSString *place, void (^changed)(void)) {
    NSMutableArray<SGModRow *> *rows = [NSMutableArray arrayWithObject:actionRow(@"Double tap", place, SGTapDouble, changed)];
    BOOL holds = SGTapTakesHold(place);
    if (holds) [rows addObject:actionRow(@"Touch and hold", place, SGTapHold, changed)];
    return SGNotedSection(title, rows, holds ? nil : @"Holding this tab opens Vitrine settings.");
}

UIViewController *SGTapActionsSettingsPage(NSArray<NSDictionary *> *tabs, void (^changed)(void)) {
    NSMutableArray<SGModSection *> *sections = [NSMutableArray arrayWithObject:section(SGL(@"Mini player"), SGTapNowPlayingBar, changed)];
    for (NSDictionary *tab in SGBarTabsWithPage(tabs)) [sections addObject:section(tab[SGBarTabKeyTitle], tab[SGBarTabKeyID], changed)];
    return [[SGModPage alloc] initWithTitle:@"Double tap and hold"
        intro:@"Where a double tap is set, a single tap waits 0.3 seconds for a second one. With Nothing set, taps are as fast as before."
        sections:sections footer:nil];
}
