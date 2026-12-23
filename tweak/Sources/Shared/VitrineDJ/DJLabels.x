// The two names on Spotify's DJ screen, while Vitrine DJ is on. Checked on Spotify 9.1.90 and 9.2.10.
//  - The player's heading: Spotify words it by the kind of address that plays, and leaves it empty over the mod's own, or
//    reads "Queue" over the songs of later sets. Over Spotify's DJ it reads "DJ".
//  - The sheet's greeting names the DJ's voice ("Your DJ X here. What can I play for you?"), which Vitrine DJ has none of.
//    Its server words one for each voice (lexicon-formatlist-provider/v1/dj/available-personas), all with "DJ" in them.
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

static char kHeadingKey, kFoundKey, kTextKey;

%hook DJHeader
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *view = ((UIViewController *)self).view;
    UIView *theirs = SGFindIdentifier(view, @"now-playing-navigation-unit-title-label", &kFoundKey);
    UIView *host = theirs.superview;
    if (!host) return;
    UILabel *heading = (UILabel *)SGLazyChild(host, &kHeadingKey, ^UIView *{
        UILabel *label = [UILabel new];
        label.text = @"DJ";
        label.textColor = UIColor.whiteColor;
        label.accessibilityTraits = UIAccessibilityTraitHeader;
        label.translatesAutoresizingMaskIntoConstraints = NO;
        [host addSubview:label];
        [NSLayoutConstraint activateConstraints:@[[label.centerXAnchor constraintEqualToAnchor:host.centerXAnchor],
                                                  [label.centerYAnchor constraintEqualToAnchor:host.centerYAnchor]]];
        return label;
    });
    theirs.alpha = 0;
    UIFont *font = ((UILabel *)SGFindIdentifier(theirs, @"Encore.Label-internal", &kTextKey)).font;
    if (font && ![font isEqual:heading.font]) heading.font = font;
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
