// The two names on Spotify's DJ screen, while Vitrine DJ is on. Checked on Spotify 9.1.90 and 9.2.10.
//  - The player's heading: Spotify words it by the kind of address that plays, and leaves it empty over the mod's own, or
//    reads "Queue" over the songs of later sets. Over Spotify's DJ it reads "DJ". A small chevron after it says that a tap opens
//    the DJ's menu, whose title is why the set that plays was picked: a second line for it cut off long ones and crowded the player.
//    VoiceOver reads it with the name. The row is 48 pt high between the close button and the ⋯; the redesign moves it (PlayerHeader.x).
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

static char kHeadingKey, kFoundKey, kShownKey;
static const CGFloat kRow = 48, kWidth = 160;   // the row's height, and how wide a tap on the name counts
static __weak UIButton *sHeading;

void SGVitrineDJReasonChanged(void) {
    UIButton *heading = sHeading;
    if (!heading) return;
    BOOL plays = SGVitrineDJPlays();
    NSString *reason = SGVitrineDJReason();
    // As Spotify writes the name of an ordinary playlist. The label of its own under the button is no measure: it has no font yet while it is empty.
    UIFont *face = [UIFont fontWithName:@"SpotifyMixUI-Bold" size:13] ?: [UIFont boldSystemFontOfSize:13];
    UIFont *font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleFootnote] scaledFontForFont:face compatibleWithTraitCollection:heading.traitCollection];
    NSString *shown = [NSString stringWithFormat:@"%d %f %@", plays, font.pointSize, reason];
    if ([shown isEqualToString:objc_getAssociatedObject(heading, &kShownKey)]) return;
    objc_setAssociatedObject(heading, &kShownKey, shown, OBJC_ASSOCIATION_COPY_NONATOMIC);
    UIButtonConfiguration *look = heading.configuration;
    look.attributedTitle = [[NSAttributedString alloc] initWithString:@"DJ" attributes:@{NSFontAttributeName: font}];
    look.image = plays ? [UIImage systemImageNamed:@"chevron.down"] : nil;
    look.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:font.pointSize - 3 weight:UIImageSymbolWeightSemibold scale:UIImageSymbolScaleMedium];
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
        look.imagePlacement = NSDirectionalRectEdgeTrailing;
        look.imagePadding = 4;
        look.imageColorTransformer = ^UIColor *(UIColor *color) {
            return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
                return traits.accessibilityContrast == UIAccessibilityContrastHigh ? color : [color colorWithAlphaComponent:0.7 * CGColorGetAlpha(color.CGColor)];
            }];
        };
        look.contentInsets = NSDirectionalEdgeInsetsZero;
        UIButton *button = [UIButton buttonWithConfiguration:look primaryAction:nil];
        button.accessibilityIdentifier = @"vitrine-dj-heading";
        button.maximumContentSizeCategory = UIContentSizeCategoryExtraExtraExtraLarge;   // the row does not grow with the text
        button.menu = [UIMenu menuWithChildren:@[[UIDeferredMenuElement elementWithUncachedProvider:^(void (^done)(NSArray<UIMenuElement *> *)) { done(SGVitrineDJMenu()); }]]];
        button.showsMenuAsPrimaryAction = YES;
        button.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        button.translatesAutoresizingMaskIntoConstraints = NO;
        [view addSubview:button];
        [NSLayoutConstraint activateConstraints:@[[button.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
                                                  [button.centerYAnchor constraintEqualToAnchor:host.centerYAnchor],
                                                  [button.heightAnchor constraintEqualToConstant:kRow],
                                                  [button.widthAnchor constraintEqualToConstant:kWidth]]];
        return button;
    });
    theirs.alpha = 0;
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
