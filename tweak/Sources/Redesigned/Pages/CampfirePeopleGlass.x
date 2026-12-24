// People has an ordinary Back/title navigation bar but its Invite people row
// holds a separate 48pt grey icon. Keep the row's existing tap handling.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Navigation/StockTabs.h"
#import "Pages.h"

static char kInviteRow, kInvitePlus;

static void peopleGlass(UIViewController *c) {
    UIView *root = c.viewIfLoaded;
    if (!root.window) return;
    SGRDressBarPageBackOnly(c);
    UIView *row = SGRFindByIdentifier(root, @"CreateGroup.Row", &kInviteRow);
    if (!row || !row.accessibilityLabel || ![row.accessibilityLabel containsString:@"Invite"]) {
        // The row often has no accessibility label; identify its visible text.
        BOOL invited = SGFirstView(row, ^BOOL(UIView *v) {
            return [v isKindOfClass:UILabel.class] && SGSpotifySays(((UILabel *)v).text, @"Invite people");
        }) != nil;
        if (!invited) return;
    }
    __block UIView *box = nil;
    SGFirstView(row, ^BOOL(UIView *v) {
        if (![v isMemberOfClass:UIView.class] || fabs(v.bounds.size.width - 48) > 1 ||
            fabs(v.bounds.size.height - 48) > 1) return NO;
        if (SGRChildNamed(v, @"SPTEncoreIconView")) box = v;
        return box != nil;
    });
    if (!box) return;
    SGRGlassFlatBox(box, &kInvitePlus, NO);
    SGRUnclipUpTo(box, ^BOOL(UIView *v) { return [v isKindOfClass:UICollectionView.class]; });
}

%ctor {
    if (!SGRedesignedUI() || !SGBelowiOS26()) return;
    SGRDressBarPagesWith(SGRSwiftClass(@"Campfire_ChatMemberPageImpl", @"ChatMemberViewController"), YES, ^(UIViewController *c) { peopleGlass(c); });
}
