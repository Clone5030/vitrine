// The two names on Spotify's DJ screen, while Vitrine DJ is on. Checked on Spotify 9.1.90 and 9.2.10.
//  - The player's heading: Spotify words it by the kind of address that plays, and leaves it empty over the mod's own, or
//    reads "Queue" over the songs of later sets. Over Spotify's DJ it reads "DJ". Under it is why the set that plays was picked, and
//    a tap on the two opens the DJ's menu (not seen in Spotify yet). The row they are in is 48 pt high between the close button and the ⋯,
//    in Spotify's ordinary player, which has two lines there too.
//  - The sheet's greeting names the DJ's voice ("Your DJ X here. What can I play for you?"), which Vitrine DJ has none of.
//    Its server words one for each voice (lexicon-formatlist-provider/v1/dj/available-personas), all with "DJ" in them.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Core/SGLanguage.h"
#import "VitrineDJ.h"

@interface SPTEncoreAttributedString : NSObject
@property (nonatomic, readonly) NSString *text;
@property (nonatomic, readonly) id textStyle, attributes;
- (instancetype)initWithString:(NSString *)string textStyle:(id)style attributes:(id)attributes;
@end
@interface SPTEncoreLabel : UIView
@property (nonatomic, copy) NSArray<SPTEncoreAttributedString *> *text;
@end

static char kHeadingKey, kFoundKey, kTextKey, kShownKey;
static const CGFloat kRow = 48, kBeside = 56;   // the row's height, and what a button at its end takes
static __weak UIButton *sHeading;
static UIFont *sFont;                           // Spotify's own of this heading

void SGVitrineDJReasonChanged(void) {
    UIButton *heading = sHeading;
    if (!heading) return;
    BOOL plays = SGVitrineDJPlays();
    NSString *reason = SGVitrineDJReason();
    UIButtonConfiguration *look = heading.configuration;
    NSString *shown = [NSString stringWithFormat:@"%d %f %@", plays, sFont.pointSize, reason];
    if ([shown isEqualToString:objc_getAssociatedObject(heading, &kShownKey)]) return;
    objc_setAssociatedObject(heading, &kShownKey, shown, OBJC_ASSOCIATION_COPY_NONATOMIC);
    NSMutableAttributedString *title = [[NSMutableAttributedString alloc] initWithString:@"DJ" attributes:@{NSFontAttributeName: sFont}];
    if (plays) {
        // The mark of a title that has a menu.
        NSTextAttachment *mark = [NSTextAttachment new];
        UIImageSymbolConfiguration *size = [UIImageSymbolConfiguration configurationWithPointSize:sFont.pointSize - 2 weight:UIImageSymbolWeightSemibold];
        mark.image = [[UIImage systemImageNamed:@"chevron.down.circle.fill" withConfiguration:size] imageWithTintColor:[UIColor colorWithWhite:1 alpha:0.7] renderingMode:UIImageRenderingModeAlwaysOriginal];
        [title appendAttributedString:[[NSAttributedString alloc] initWithString:@" " attributes:@{NSFontAttributeName: sFont}]];
        [title appendAttributedString:[NSAttributedString attributedStringWithAttachment:mark]];
    }
    look.attributedTitle = title;
    look.attributedSubtitle = reason ? [[NSAttributedString alloc] initWithString:reason attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:13], NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.7]}] : nil;
    heading.configuration = look;
    heading.userInteractionEnabled = plays;
    heading.accessibilityLabel = @"DJ";
    heading.accessibilityValue = reason;
    heading.accessibilityTraits = UIAccessibilityTraitHeader | (plays ? UIAccessibilityTraitButton : 0);
}

%hook DJHeader
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *view = ((UIViewController *)self).view;
    UIView *theirs = SGFindIdentifier(view, @"now-playing-navigation-unit-title-label", &kFoundKey);
    UIView *host = theirs.superview;
    if (!host) return;
    // In the whole row, since a button takes no touches outside the view it is in.
    sHeading = (UIButton *)SGLazyChild(view, &kHeadingKey, ^UIView *{
        UIButtonConfiguration *look = [UIButtonConfiguration plainButtonConfiguration];
        look.baseForegroundColor = UIColor.whiteColor;
        look.titleAlignment = UIButtonConfigurationTitleAlignmentCenter;
        look.titleLineBreakMode = look.subtitleLineBreakMode = NSLineBreakByTruncatingTail;
        look.titlePadding = 1;
        look.contentInsets = NSDirectionalEdgeInsetsMake(0, 8, 0, 8);
        UIButton *button = [UIButton buttonWithConfiguration:look primaryAction:nil];
        button.accessibilityIdentifier = @"vitrine-dj-heading";
        button.menu = [UIMenu menuWithChildren:@[[UIDeferredMenuElement elementWithUncachedProvider:^(void (^done)(NSArray<UIMenuElement *> *)) { done(SGVitrineDJMenu()); }]]];
        button.showsMenuAsPrimaryAction = YES;
        button.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        button.translatesAutoresizingMaskIntoConstraints = NO;
        [view addSubview:button];
        [NSLayoutConstraint activateConstraints:@[[button.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
                                                  [button.centerYAnchor constraintEqualToAnchor:host.centerYAnchor],
                                                  [button.heightAnchor constraintEqualToConstant:kRow],
                                                  [button.widthAnchor constraintLessThanOrEqualToAnchor:view.widthAnchor constant:-2 * kBeside]]];
        return button;
    });
    theirs.alpha = 0;
    UIFont *font = ((UILabel *)SGFindIdentifier(theirs, @"Encore.Label-internal", &kTextKey)).font;
    if (font || !sFont) sFont = font ?: [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    SGVitrineDJReasonChanged();
}
%end

%hook DJSheet
- (void)layoutSubviews {
    for (SPTEncoreLabel *label in ((UIView *)self).subviews) {
        if (!SGClassIs(label.class, @"SPTEncoreLabel")) continue;
        SPTEncoreAttributedString *theirs = label.text.firstObject;
        NSString *greeting = SGL(@"Your DJ here. What can I play for you?");
        if (![theirs.text containsString:@"DJ"] || [theirs.text isEqualToString:greeting]) continue;
        label.text = @[[[NSClassFromString(@"SPTEncoreAttributedString") alloc] initWithString:greeting textStyle:theirs.textStyle attributes:theirs.attributes]];
    }
    %orig;
}
%end

%ctor {
    if (!SGVitrineDJOn()) return;
    %init(DJHeader = objc_getClass("_TtC19Endless_DJMusicImpl35DJMHeaderElementsUnitViewController"),
          DJSheet = objc_getClass("_TtC42Endless_AIDJInteractivityContainerPageImpl10TextUIView"));
    SGRequireClasses(@[@"_TtC19Endless_DJMusicImpl35DJMHeaderElementsUnitViewController",
                       @"_TtC42Endless_AIDJInteractivityContainerPageImpl10TextUIView", @"SPTEncoreAttributedString"]);
}
