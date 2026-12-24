// The section headings of Search's results ("Jump in: ...", "More results") at the size of every other page's, 22 and bold.
// Spotify's are its 20pt title font (9.1.90, 9.2.10):
//
//   Element_List.CollectionViewCell 402x31 > ... > UIView id=Components.UI.SectionHeadingSearch > UIView
//     > AutoLayoutStackView {16, 4} 370x23 > UIView > SPTEncoreLabel > UILabel
//
// The cell has room for the larger letters, so it is Spotify's own label that takes the font, about the middle it has.
//
// The bar under a song that is on more than one release ("More releases") starts at the page's margin here, with the covers
// under it. Spotify pins its stack 8 pt from both edges of the cell, by two constraints.
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"

%hook SPTEncoreLabel
- (void)layoutSubviews {
    %orig;
    UIView *label = (UIView *)self, *line = label.superview;
    if (![line.superview.superview.superview.accessibilityIdentifier isEqualToString:@"Components.UI.SectionHeadingSearch"]) return;
    UILabel *text = (UILabel *)label.subviews.firstObject;
    if (![text isKindOfClass:UILabel.class] || label.bounds.size.width < 1) return;
    UIFont *font = SGRFont(UIFontTextStyleTitle2, UIFontWeightBold, UIContentSizeCategoryExtraExtraExtraLarge);
    if (![text.font isEqual:font]) text.font = font;
    CGSize size = [text sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    BOOL rtl = SGRRightToLeft(label);
    CGFloat width = MIN(ceil(size.width), rtl ? CGRectGetMaxX(label.frame) : line.bounds.size.width - label.frame.origin.x);
    CGRect frame = CGRectMake(rtl ? label.bounds.size.width - width : 0, (label.bounds.size.height - ceil(size.height)) / 2, width, ceil(size.height));
    if (!CGRectEqualToRect(text.frame, frame)) text.frame = frame;
}
%end

static void insetVersions(UIView *background) {
    UIView *bar = background.superview;
    for (NSLayoutConstraint *edge in bar.superview.constraints) {
        if (edge.firstItem != bar || (edge.firstAttribute != NSLayoutAttributeLeading && edge.firstAttribute != NSLayoutAttributeTrailing)) continue;
        CGFloat constant = copysign(SGRSideMargin, edge.constant);
        if (edge.constant != 0 && edge.constant != constant) edge.constant = constant;
    }
}

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRPassView(NSClassFromString(@"_TtC18Search_FeatureImplP33_C487A23DE67BE7155768DE3A0EC24AA927TrackVersionsBackgroundView"), ^(UIView *v) { insetVersions(v); });
}
