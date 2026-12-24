// Shared/Navigation/StockTabs.m against string tables in the shape of Spotify's: build.sh's stand-ins, or a real
// Spotify's when it is given one.
#import <Foundation/Foundation.h>
#import "Core/SGPrefs.h"
#import "Shared/Gestures/Gestures.h"
#import "Shared/Gestures/TapActions.h"
#import "Shared/Navigation/BarTabs.h"
#import "Shared/Navigation/StockTabs.h"
#import "Native/Navbar/Navbar.h"
#import "Redesigned/Navbar/Navbar.h"

void SGLog(NSString *format, ...) {
    va_list list;
    va_start(list, format);
    printf("     %s\n", [[NSString alloc] initWithFormat:format arguments:list].UTF8String);
    va_end(list);
}

static BOOL applies = YES;
BOOL SGRedesignedUI(void) { return applies; }
BOOL SGRLegacyTabBarOn(void) { return NO; }
BOOL SGRSystemTabBarOn(void) { return NO; }   // only an iPhone Duo has that bar
NSURL *SGSpotifyURIFromText(NSString *text) { return [NSURL URLWithString:text]; }
BOOL SGVitrineDJOn(void) { return applies; }

static int performed;
NSArray<NSString *> *SGGestureActionNames(void) { return @[@"Nothing", @"", @"", @"", @"", @"", @"", @"", @"Like"]; }
void SGTapPerform(NSString *place, SGTapKind kind) { performed++; }

static void settle(NSTimeInterval seconds) {
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

static int failures;
static void expect(BOOL ok, NSString *what) {
    if (!ok) failures++;
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
}

int main(void) {
    @autoreleasepool {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"spotifyglass.tabNames"];
        NSString *own = NSUUID.UUID.UUIDString;
        // A bar composed in English, Search hidden and a tab of the mod's own added, as it was stored by name.
        NSArray *layout = @[@{@"id": @"Search", @"title": @"Search", @"hidden": @YES}, @{@"id": own, @"title": @"Home", @"uri": @"spotify:x"},
                            @{@"id": @"Home", @"title": @"Home"}, @{@"id": @"No tab of Spotify's", @"title": @"?"}];
        NSArray *now = SGStockTabsByID(layout);
        expect([[now valueForKey:@"id"] isEqual:@[@"tab:search", own, @"tab:home", @"No tab of Spotify's"]], @"a stored layout is moved over to identities, in its order");
        expect([now[0][@"hidden"] boolValue] && [now[1] isEqual:layout[1]], @"what the entries say besides stays");
        expect([SGStockTabsByID(now) isEqual:now], @"and moving it over again changes nothing");
        expect([(SGStockTabsByID(@[@"Search", own])) isEqual:(@[@"tab:search", own])], @"so is a list of ids alone");
        // Spotify in German: the same tabs, and the names of now.
        expect([SGStockTabOnBar(@"Start") isEqual:@"tab:home"] && [SGStockTabOnBar(@"Suche") isEqual:@"tab:search"], @"the bar in another language has the same tabs");
        expect([SGStockTabTitle(@"tab:home") isEqual:@"Start"], @"and the settings show its names");
        expect([SGStockTabID(@"Premium") isEqual:@"tab:upsell"] && [SGStockTabID(@"Your Library") isEqual:@"tab:collection"] && [SGStockTabID(@"Create") isEqual:@"tab:create"], @"the other tabs are known too");
        // A control known by its words alone, in German too, where one English word has more than one.
        expect([NSBundle.mainBundle.preferredLocalizations.firstObject isEqual:@"de"], @"the check runs in German");
        expect(SGSpotifySays(@"Edit", @"Edit") && SGSpotifySays(@"Bearbeiten", @"Edit"), @"a word of Spotify's is known in its language");
        expect(!SGSpotifySays(@"Suche", @"Edit") && !SGSpotifySays(nil, @"Edit") && !SGSpotifySays(@"", @"Edit"), @"and another word, or none, is not it");
        expect(SGSpotifySays(@"Not in the tables", @"Not in the tables") && SGSpotifyWords(@"Not in the tables").count == 1, @"a text the tables do not have stays English");
        // The bar's items by identity: known while they are on it, under the name they last had, and gone with it.
        NSView *row = [NSView new], *item = [NSView new];
        [row addSubview:item];
        SGBarTabPlaced(@"SomeItemView", item);   // Spotify's item before its label is in
        SGBarTabPlaced(@"tab:search", item);
        expect(SGBarTab(@"tab:search") == item && [SGBarTabID(item) isEqual:@"tab:search"], @"a tab is found by its identity once its label is in");
        [item removeFromSuperview];
        expect(!SGBarTab(@"tab:search") && !SGBarTab(own), @"a tab taken off the bar is not, nor one that never was on it");
        NSArray *pages = SGBarTabsWithPage(@[@{@"id": @"tab:home"}, @{@"id": @"tab:create"}, @{@"id": own, @"uri": @"spotify:collection:tracks"},
                                             @{@"id": @"q", @"uri": @"spotify:now-playing:queue"}]);
        expect([[pages valueForKey:@"id"] isEqual:@[@"tab:home", own]], @"Spotify can start on tabs with a page, not on Create or the queue");
        // Layouts from a settings file that was edited by hand.
        NSArray *good = @[@{@"id": @"tab:home", @"title": @"Home", @"hidden": @NO}, @{@"id": own, @"uri": @"spotify:x", @"title": @"x", @"icon": @"heart"}];
        NSArray *bad = @[@{@"id": @"x", @"uri": @"spotify:collection", @"title": @"x", @"icon": @5}, @{@"id": @"x", @"hidden": @[@1]}, @{@"id": @7},
                         @{@"title": @"x"}, @{@"id": @"x", @"uri": @{}}, @{@"id": @"x", @"title": @1}, @{@"id": @"x", @"icon": @"star", @"iconSet": @2}];
        for (NSString *key in @[@"spotifyglass.navbar.layout", @"spotifyglass.redesign.navbar.layout", @"spotifyglass.redesign.navbar.apart"])
            [NSUserDefaults.standardUserDefaults setObject:[good arrayByAddingObjectsFromArray:bad] forKey:key];
        SGPrefsChanged();
        expect([SGNavbarLayout() isEqual:good], @"the native bar's layout loses its broken entries and keeps the rest");
        expect([SGRNavbarLayout() isEqual:good] && [SGRNavbarSplit() isEqual:good], @"so do the redesign's layout and split tabs");
        for (NSString *key in @[@"spotifyglass.navbar.layout", @"spotifyglass.redesign.navbar.layout", @"spotifyglass.redesign.navbar.apart"])
            [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
        SGPrefsChanged();
        // The double taps and holds: none until set, one place at a time, and how one tap is told from two.
        __block int singles = 0;
        void (^single)(void) = ^{ singles++; };
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"spotifyglass.taps"];
        expect(!SGTapAnySet() && !SGTapWaits(@"tab:home", single, nil), @"with nothing set a tap does not wait");
        SGSetTapAction(@"tab:search", SGTapDouble, SGTapSearch);
        SGSetTapAction(@"tab:search", SGTapHold, SGGestureLike);
        SGSetTapAction(@"tab:home", SGTapHold, SGGestureLike);
        expect(SGTapActionOf(@"tab:search", SGTapDouble) == SGTapSearch && SGTapActionOf(@"tab:search", SGTapHold) == SGGestureLike, @"a place keeps both its actions");
        expect(!SGTapActionOf(@"tab:home", SGTapHold) && !SGTapActionOf(own, SGTapDouble), @"holding Home stays Vitrine settings, and other places have none");
        expect(!SGTapWaits(own, single, nil), @"a place with none set does not wait either");
        expect(SGTapWaits(@"tab:search", single, nil) && !singles, @"a tap on a place with a double tap waits");
        settle(0.4);
        expect(singles == 1 && !performed, @"and goes through once no second one came");
        SGTapWaits(@"tab:search", single, nil);
        SGTapWaits(@"tab:search", single, nil);
        settle(0.4);
        expect(singles == 1 && performed == 1, @"two taps do the action alone");
        SGTapWaits(@"tab:search", single, nil);
        SGTapWaits(own, single, nil);
        settle(0.4);
        expect(singles == 1 && performed == 1, @"a tap on another tab drops the waiting one");
        SGTapWaits(@"tab:search", single, nil);
        SGTapForget(own);
        settle(0.4);
        expect(singles == 2, @"forgetting another place leaves it");
        singles = 1;
        SGTapWaits(@"tab:search", single, nil);
        SGTapForget(@"tab:search");
        settle(0.4);
        expect(singles == 1 && performed == 1, @"forgetting its own drops it");
        SGTapWaits(@"tab:search", single, nil);
        SGTapWaits(SGTapNowPlayingBar, single, nil);
        expect(singles == 2, @"one on the now playing bar runs it at once");
        settle(0.4);
        expect(singles == 2 && performed == 1, @"and only once");
        SGSetTapAction(own, SGTapDouble, SGTapDJ);
        SGSetTapAction(own, SGTapHold, SGTapLyrics);
        expect(SGTapActionOf(own, SGTapDouble) == SGTapDJ && SGTapActionOf(own, SGTapHold) == SGTapLyrics, @"Vitrine DJ and lyrics are actions while they apply");
        applies = NO;
        expect(!SGTapWaits(own, single, nil) && !SGTapActionOf(own, SGTapHold), @"and none while they do not");
        expect(SGTapPickedOf(own, SGTapDouble) == SGTapDJ && SGTapPickedOf(own, SGTapHold) == SGTapLyrics, @"but stay picked");
        applies = YES;
        for (NSNumber *kind in @[@(SGTapDouble), @(SGTapHold)]) SGSetTapAction(own, (SGTapKind)kind.integerValue, SGGestureNothing);
        for (NSNumber *kind in @[@(SGTapDouble), @(SGTapHold)]) SGSetTapAction(@"tab:search", (SGTapKind)kind.integerValue, SGGestureNothing);
        SGSetTapAction(@"tab:home", SGTapHold, SGGestureNothing);
        expect(!SGTapAnySet(), @"set back to Nothing, nothing is stored");
        // A list from a settings file that was edited by hand.
        [NSUserDefaults.standardUserDefaults setObject:@[@"text", @7, @{@"double": @8}, @{@"place": @3, @"double": @8},
            @{@"place": @"tab:search", @"double": @"8", @"hold": @[@8]}, @{@"place": @"tab:collection", @"double": @50, @"hold": @(-1)},
            @{@"place": own, @"double": @999, @"hold": @(SGGestureLike)}] forKey:@"spotifyglass.taps"];
        SGPrefsChanged();
        expect(!SGTapActionOf(@"tab:search", SGTapDouble) && !SGTapActionOf(@"tab:search", SGTapHold), @"an action that is no number is none");
        expect(!SGTapActionOf(@"tab:collection", SGTapDouble) && !SGTapActionOf(@"tab:collection", SGTapHold), @"nor is a number no action has");
        expect(!SGTapActionOf(own, SGTapDouble) && SGTapActionOf(own, SGTapHold) == SGGestureLike, @"and what is right beside them stays");
        expect([SGTapActionName(50) isEqual:@"Nothing"] && [SGTapActionName(-1) isEqual:@"Nothing"], @"an unknown action goes by the name of Nothing");
        SGSetTapAction(own, SGTapHold, SGGestureNothing);
        expect(!SGTapAnySet(), @"a change writes the list without the broken entries");
        [NSUserDefaults.standardUserDefaults setObject:@"text" forKey:@"spotifyglass.taps"];
        SGPrefsChanged();
        expect(!SGTapAnySet(), @"a list that is no list is empty");
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"spotifyglass.taps"];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"spotifyglass.tabNames"];
        printf(failures ? "%d failed\n" : "all hold\n", failures);
        return failures != 0;
    }
}
