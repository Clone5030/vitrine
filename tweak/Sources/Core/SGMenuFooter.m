#import "SGMenuFooter.h"
#import "SGViewTree.h"

@interface SGMenuFooter : UIView
@end
@implementation SGMenuFooter
@end

// The sheet's own measures.
static const CGFloat kSideMargin = 16, kIconSide = 24, kTitleGap = 12;

@implementation SGSheetMenuRow {
    UILabel *_title;
    UIImageView *_icon;
}

- (instancetype)initWithIdentifier:(NSString *)identifier {
    CGFloat height = MAX(56, [UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight + 24);
    if (!(self = [super initWithFrame:CGRectMake(0, 0, 0, height)])) return nil;
    _title = [UILabel new];
    _title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    _title.textColor = UIColor.whiteColor;
    _icon = [UIImageView new];
    _icon.contentMode = UIViewContentModeCenter;
    for (UIView *view in @[_title, _icon]) {
        view.userInteractionEnabled = NO;
        [self addSubview:view];
    }
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityIdentifier = identifier;
    return self;
}

- (void)showTitle:(NSString *)title symbol:(NSString *)symbol {
    self.accessibilityLabel = _title.text = title;
    UIColor *secondary = [UIColor colorWithWhite:1 alpha:UIAccessibilityDarkerSystemColorsEnabled() ? 0.80 : 0.65];
    UIImage *glyph = [UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightRegular]];
    _icon.image = [glyph imageWithTintColor:secondary renderingMode:UIImageRenderingModeAlwaysOriginal];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat height = self.bounds.size.height, titleX = kSideMargin + kIconSide + kTitleGap;
    _icon.frame = SGMirrored(self, CGRectMake(kSideMargin, (height - kIconSide) / 2, kIconSide, kIconSide));
    _title.frame = SGMirrored(self, CGRectMake(titleX, 0, MAX(0, self.bounds.size.width - titleX - kSideMargin), height));
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.backgroundColor = [UIColor colorWithWhite:1 alpha:highlighted ? 0.08 : 0];
}

@end

static BOOL isRow(UIView *view) { return [view isKindOfClass:UIControl.class] && [NSStringFromClass(view.class) hasPrefix:@"SG"]; }

// A view with rows of the mod's and nothing else. Besides SGMenuFooter that is what Shared/AlbumQueue and
// Shared/LyricsTranslation put in the menu of an album or a playlist, who place their rows themselves.
static BOOL holdsRows(UIView *footer) {
    for (UIView *view in footer.subviews) if (!isRow(view)) return NO;
    return footer.subviews.count > 0;
}

BOOL SGMenuFooterPlace(UITableView *table, UIControl *row) {
    CGFloat width = table.bounds.size.width;
    UIView *placed = table.tableFooterView, *footer = placed, *alone = isRow(placed) ? placed : nil;
    if (alone) {
        footer = [SGMenuFooter new];
        [footer addSubview:alone];
    } else if (![footer isKindOfClass:SGMenuFooter.class] && !holdsRows(footer)) {
        if (footer.bounds.size.height >= 1) return NO;
        // Spotify took the footer back: the rows come back together, in the view they were in.
        footer = row.superview ?: [SGMenuFooter new];
    }
    // The row's own width: the table widens its footer by itself, and not what stands in it.
    if (footer == placed && row.superview == footer && fabs(row.bounds.size.width - width) < 0.5) return YES;
    if (row.superview != footer) [footer addSubview:row];
    CGFloat y = 0;
    for (UIView *view in footer.subviews) {
        view.frame = CGRectMake(0, y, width, view.bounds.size.height);
        y = CGRectGetMaxY(view.frame);
    }
    footer.frame = CGRectMake(0, 0, width, y);
    // A new content size lays the menu out at once, which can come back here and to the other rows: the footer is never
    // without a row in between, or they would put it back in turns for ever.
    table.tableFooterView = footer;
    // The table takes the footer it had out of whatever it stands in by now.
    if (alone && alone.superview != footer && table.tableFooterView == footer) [footer insertSubview:alone atIndex:0];
    [table invalidateIntrinsicContentSize];
    return YES;
}
