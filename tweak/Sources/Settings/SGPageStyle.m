#import "SGPageStyle.h"
#import "SGRestartBar.h"
#import "Core/SGBackdropLuma.h"
#import "Core/SGCore.h"

// The rows' title font of Spotify's settings list ([0]) and of its side drawer ([1]).
static UIFont *sg_spotifyFont[2];
static UIContentSizeCategory sg_spotifyFontCategory[2];   // the text size it was read at

// Fixed rather than dynamic, so a view that is not set dark reads it too. 9:1 on a card, for text as small as 11pt.
UIColor *SGGrey(void) { return [UIColor colorWithWhite:1 alpha:UIAccessibilityDarkerSystemColorsEnabled() ? 0.85 : 0.7]; }

// Spotify's typeface at the sizes of its own lists, asked for by name so the app font of Shared/Fonts follows,
// and the system font before Spotify has registered it. Grown with Dynamic Type through the accessibility
// sizes, with no cap: the rows laid out by hand measure their text from these fonts.
static UIFont *scaled(UIFontTextStyle style, CGFloat size, BOOL bold) {
    UIFont *font = [UIFont fontWithName:bold ? @"SpotifyMixUI-Bold" : @"SpotifyMixUI-Regular" size:size]
        ?: [UIFont systemFontOfSize:size weight:bold ? UIFontWeightSemibold : UIFontWeightRegular];
    return [[UIFontMetrics metricsForTextStyle:style] scaledFontForFont:font];
}

UIFont *SGTitleFont(void) { return scaled(UIFontTextStyleBody, 13, NO); }
UIFont *SGBoldTitleFont(void) { return scaled(UIFontTextStyleBody, 13, YES); }
UIFont *SGSearchFont(void) { return scaled(UIFontTextStyleSubheadline, 15, NO); }
UIFont *SGPageFont(CGFloat size, BOOL bold) { return scaled(UIFontTextStyleBody, size, bold); }
UIFont *SGSubtitleFont(void) { return scaled(UIFontTextStyleFootnote, 11, NO); }
UIFont *SGCappedFont(UIFont *font, CGFloat largest) {
    return font.pointSize > largest ? [font fontWithSize:largest] : font;
}

BOOL SGAccessibilityTextSize(void) {
    return UIContentSizeCategoryIsAccessibilityCategory(UIApplication.sharedApplication.preferredContentSizeCategory);
}

CGFloat SGTextHeight(NSString *text, UIFont *font, CGFloat width) {
    if (!text.length) return 0;
    return ceil([text boundingRectWithSize:CGSizeMake(MAX(1, width), CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin
                                attributes:@{NSFontAttributeName: font} context:nil].size.height);
}

CGFloat SGSliderTextHeight(NSString *title, NSString *subtitle, CGFloat width) {
    CGFloat line = ceil(SGTitleFont().lineHeight);
    CGFloat height = SGAccessibilityTextSize() ? SGTextHeight(title, SGTitleFont(), width) + line : line;
    return height + SGTextHeight(subtitle, SGSubtitleFont(), width);
}

CGFloat SGLayOutSliderText(UILabel *title, UILabel *value, UILabel *subtitle, CGFloat x, CGFloat y, CGFloat width) {
    CGFloat line = ceil(title.font.lineHeight);
    BOOL stacked = SGAccessibilityTextSize();
    title.numberOfLines = stacked ? 0 : 1;
    BOOL rtl = title.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    value.textAlignment = stacked ? NSTextAlignmentNatural : rtl ? NSTextAlignmentLeft : NSTextAlignmentRight;
    if (stacked) {
        CGFloat height = SGTextHeight(title.text, title.font, width);
        title.frame = CGRectMake(x, y, width, height);
        y += height;
        value.frame = CGRectMake(x, y, width, line);
    } else {
        [value sizeToFit];
        CGFloat valueWidth = MIN(width, MAX(value.bounds.size.width, 44));
        CGFloat titleWidth = MAX(1, width - valueWidth - 8);
        value.frame = CGRectMake(rtl ? x : x + width - valueWidth, y, valueWidth, line);
        title.frame = CGRectMake(rtl ? x + width - titleWidth : x, y, titleWidth, line);
    }
    y += line;
    if (subtitle && !subtitle.hidden && subtitle.text.length) {
        subtitle.numberOfLines = 0;
        CGFloat height = SGTextHeight(subtitle.text, subtitle.font, width);
        subtitle.frame = CGRectMake(x, y, width, height);
        y += height;
    }
    return y;
}

// What Spotify adds to every size in its lists at the current text size, the same for a title and a subtitle: the
// subheadline's own growth, and 22 pt from the third accessibility size on (9.2.10's drawer: titles of 16, 22, 26, 30
// and 38 pt).
static CGFloat listGrowth(void) {
    CGFloat growth = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline].pointSize - 15;
    return growth > 20 ? 22 : growth;
}

static BOOL hasSpotifyFont(BOOL drawer) {
    return sg_spotifyFont[drawer] && [sg_spotifyFontCategory[drawer] isEqualToString:UIApplication.sharedApplication.preferredContentSizeCategory];
}

UIFont *SGSpotifyListFont(BOOL drawer) {
    if (sg_spotifyFont[drawer]) return sg_spotifyFont[drawer];
    return [UIFont systemFontOfSize:13 + listGrowth() weight:UIFontWeightBold];
}

UIImageView *SGSymbolView(NSString *name, CGFloat size, UIImageSymbolWeight weight, CGFloat box) {
    UIImage *image = [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size weight:weight]];
    UIImageView *view = [[UIImageView alloc] initWithImage:image];
    view.tintColor = UIColor.whiteColor;
    view.contentMode = UIViewContentModeCenter;
    view.frame = CGRectMake(0, 0, box, box);
    return view;
}

UIView *SGNote(NSString *text) {
    UILabel *label = [UILabel new];
    label.text = SGL(text);
    label.font = SGSubtitleFont();
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = SGGrey();
    label.numberOfLines = 0;
    UIView *wrapper = [UIView new];
    [wrapper addSubview:label];
    return wrapper;
}

// Header and footer views keep the height they are given, so size them to their text. Only the
// size is compared: the table moves the footer's origin itself, and reassigning on that would
// loop forever.
void SGFitNote(UITableView *table, UIView *wrapper, CGFloat top, CGFloat bottom) {
    UILabel *label = wrapper.subviews.firstObject;
    label.font = SGSubtitleFont();
    CGFloat inset = table.layoutMargins.left + 16;   // the rows' text
    CGFloat width = table.bounds.size.width - inset - table.layoutMargins.right - 16;
    CGFloat height = ceil([label sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height);
    label.frame = CGRectMake(inset, top, width, height);
    CGSize size = CGSizeMake(table.bounds.size.width, top + height + bottom);
    if (CGSizeEqualToSize(wrapper.bounds.size, size)) return;
    wrapper.frame = (CGRect){wrapper.frame.origin, size};
    if (wrapper == table.tableHeaderView) table.tableHeaderView = wrapper;
    else table.tableFooterView = wrapper;
}

CGFloat (^SGPlayerBarDrop)(void);
NSNotificationName const SGPlayerBarMovedNotification = @"SGPlayerBarMoved";

void SGPlayerBarMoved(void) {
    SGRestartBarFollowPlayer();
    [NSNotificationCenter.defaultCenter postNotificationName:SGPlayerBarMovedNotification object:nil];
}

// The now playing bar and the tab bar float over the content, and the safe area does not cover
// them, so the pages inset themselves by however much of the window the bars take.
CGFloat SGBarBottomInsetForView(UIView *view, CGFloat *floating) {
    UIWindow *window = view.window;
    // The bar's own view stays in place while the card inside it moves into the tab bar's row.
    CGFloat drop = SGPlayerBarDrop ? MAX(0, SGPlayerBarDrop()) : 0;
    __block CGFloat top = window.bounds.size.height, moved = top;
    // On a phone on its side the now playing bar stands in the tab bar's row, but Spotify's container of it stays a row up.
    BOOL oneRow = window.traitCollection.verticalSizeClass == UIUserInterfaceSizeClassCompact;
    SGForEachView(window, ^(UIView *v) {
        // The cached class tests: this walks the whole window on every layout of every settings page.
        BOOL player = !oneRow && SGClassNamed(v.class, @"NowPlaying_BarPageImpl");
        BOOL bar = player || SGClassIs(v.class, @"_TtC23NavigationUI_TabBarImpl10TabBarView");
        if (!bar || v.hidden || v.alpha == 0 || v.bounds.size.height == 0) return;
        CGFloat y = SGFrameIn(v, window).origin.y;
        top = MIN(top, y);
        moved = MIN(moved, y + (player ? drop : 0));
    });
    CGFloat height = window.bounds.size.height, safe = view.safeAreaInsets.bottom;
    if (floating) *floating = MAX(0, height - moved - safe);
    return MAX(0, height - top - safe);
}

void SGInsetForBars(UITableView *table) {
    CGFloat floating, bottom = SGBarBottomInsetForView(table, &floating);
    SGPlaceRestartBar(table, floating);
    bottom += SGRestartBarRoom(table);
    if (table.contentInset.bottom == bottom) return;
    UIEdgeInsets inset = table.contentInset;
    inset.bottom = bottom;
    table.contentInset = inset;
    table.verticalScrollIndicatorInsets = inset;
}

static const CGFloat kColumn = 672, kLeastBar = 200;

static BOOL roomy(UIView *view) {
    UITraitCollection *traits = view.traitCollection;
    return traits.horizontalSizeClass == UIUserInterfaceSizeClassRegular && traits.verticalSizeClass == UIUserInterfaceSizeClassRegular;
}

// A closed iPhone Duo, whose controls are down one side. A phone turned on its side has the same room kept on both.
static BOOL oneSided(UIView *view) {
    return fabs(view.safeAreaInsets.left - view.safeAreaInsets.right) >= 1;
}

void SGFitPageColumn(UITableViewController *page) {
    UITableView *table = page.tableView;
    UIEdgeInsets added = page.additionalSafeAreaInsets, safe = table.safeAreaInsets;
    CGFloat side = 0;
    if (roomy(table)) {
        CGFloat margin = table.layoutMargins.left - safe.left;   // the system's own, 16 or 20
        CGFloat room = table.bounds.size.width - (safe.left - added.left) - (safe.right - added.right);
        side = MAX(0, floor((room - kColumn) / 2 - margin));
    }
    if (added.left == side && added.right == side) return;
    added.left = added.right = side;
    page.additionalSafeAreaInsets = added;
}

UIEdgeInsets SGPageColumnSides(UIView *view) {
    UIEdgeInsets safe = view.safeAreaInsets;
    return roomy(view) || oneSided(view) ? UIEdgeInsetsMake(0, safe.left, 0, safe.right) : UIEdgeInsetsZero;
}

BOOL SGPageBarSpan(UIView *host, UITableView *table, CGFloat widest, CGFloat *x, CGFloat *width) {
    if (!roomy(table) && !oneSided(table)) return NO;
    UIEdgeInsets margins = table.layoutMargins;
    CGFloat left = margins.left, right = host.bounds.size.width - margins.right, fold = CGRectGetMaxX(SGFoldIn(host));
    if (fold > left && right - fold >= kLeastBar) left = fold;
    *width = MIN(right - left, widest);
    *x = left == fold ? left : (left + right - *width) / 2;
    return YES;
}

// The pages follow the running look's accent color, read here by its key so the page framework depends on no
// layer: the native look's (Native/Appearance) or the redesign's (Redesigned/Kit/SGRAccent.h).
static NSString *const kAccentKey = @"spotifyglass.accent";
static NSString *const kRedesignAccentKey = @"spotifyglass.redesign.accent";

static UIColor *lookAccent(void) {
    NSInteger rgb = SGInt(SGRedesignedUI() ? kRedesignAccentKey : kAccentKey, -1);
    if (rgb < 0 || rgb > 0xFFFFFF) return nil;
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0 green:((rgb >> 8) & 0xFF) / 255.0 blue:(rgb & 0xFF) / 255.0 alpha:1];
}

UIColor *SGGreen(void) { return lookAccent() ?: [UIColor colorWithRed:0x1E / 255.0 green:0xD7 / 255.0 blue:0x60 / 255.0 alpha:1]; }
CGFloat SGLuminance(UIColor *color) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [color getRed:&r green:&g blue:&b alpha:&a];
    CGFloat (^linear)(CGFloat) = ^CGFloat(CGFloat c) { return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4); };
    return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b);
}

UIColor *SGOnAccent(void) {
    CGFloat light = SGLuminance(SGGreen());
    return (light + 0.05) / 0.05 >= 1.05 / (light + 0.05) ? UIColor.blackColor : UIColor.whiteColor;
}

static BOOL showsOnCard(UIColor *color, CGFloat least) {
    return (SGLuminance(color) + 0.05) / (SGLuminance(SGCardBackground()) + 0.05) >= least;
}

UIColor *SGAccentMark(void) {
    return showsOnCard(SGGreen(), UIAccessibilityDarkerSystemColorsEnabled() ? 4.5 : 3) ? SGGreen() : UIColor.whiteColor;
}

UIColor *SGAccentFill(void) {
    UIColor *accent = SGGreen();
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [accent getRed:&r green:&g blue:&b alpha:&a];
    for (CGFloat white = 0; white < 1; white += 0.05) {
        UIColor *fill = white == 0 ? accent : [UIColor colorWithRed:r + (1 - r) * white green:g + (1 - g) * white blue:b + (1 - b) * white alpha:1];
        if (showsOnCard(fill, 3)) return fill;
    }
    return accent;
}

// The dark appearance's system red, and its grouped background and the cards on it, whichever look runs.
UIColor *SGRed(void) { return [UIColor colorWithRed:0xFF / 255.0 green:0x45 / 255.0 blue:0x3A / 255.0 alpha:1]; }
UIColor *SGPageBackground(void) { return UIColor.blackColor; }
UIColor *SGCardBackground(void) { return [UIColor colorWithRed:0x1C / 255.0 green:0x1C / 255.0 blue:0x1E / 255.0 alpha:1]; }

const CGFloat SGCardRadius = 26;

void SGDressTable(UITableView *table) {
    table.backgroundColor = SGPageBackground();
    table.separatorColor = [UIColor colorWithWhite:1 alpha:0.1];
    table.sectionHeaderTopPadding = 0;
}

// 29pt with a 7pt continuous corner and the glyph at 16pt, the size Settings draws its own; a row's title
// starts 13pt after it, as before the tiles grew, so the pages' own separator insets still line up.
const CGFloat SGTileRowInset = 16 + 29 + 13;

UIImage *SGTileImageTinted(NSString *symbol, UIColor *color) {
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightMedium];
    UIImage *glyph = [[UIImage systemImageNamed:symbol withConfiguration:config] imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
    CGRect box = CGRectMake(0, 0, 29, 29);
    // A system color is drawn in its dark appearance, the one the pages wear, whatever the phone's.
    color = [color resolvedColorWithTraitCollection:[UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark]];
    UIImage *tile = [[[UIGraphicsImageRenderer alloc] initWithSize:box.size] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [color setFill];
        [[UIBezierPath bezierPathWithRoundedRect:box cornerRadius:7] fill];
        // A wide glyph is fitted inside the square's padding rather than over its edge.
        CGSize size = glyph.size;
        CGFloat fit = MIN(1, MIN(21 / size.width, 21 / size.height));
        size = CGSizeMake(size.width * fit, size.height * fit);
        [glyph drawInRect:CGRectMake((box.size.width - size.width) / 2, (box.size.height - size.height) / 2, size.width, size.height)];
    }];
    return [tile imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

UIImage *SGTileImage(NSString *symbol) {
    return SGTileImageTinted(symbol, [UIColor colorWithRed:0x8E / 255.0 green:0x8E / 255.0 blue:0x93 / 255.0 alpha:1]);
}

UIImageView *SGChevronView(void) {
    UIImageView *view = SGSymbolView(@"chevron.forward", 13, UIImageSymbolWeightSemibold, 16);
    // The dark appearance's tertiary label, whatever appearance the view inherits.
    view.tintColor = [UIColor colorWithRed:0xEB / 255.0 green:0xEB / 255.0 blue:0xF5 / 255.0 alpha:UIAccessibilityDarkerSystemColorsEnabled() ? 0.55 : 0.3];
    return view;
}

UIImageView *SGOutsideArrow(void) {
    UIImageView *arrow = SGSymbolView(@"arrow.up.right", 13, UIImageSymbolWeightSemibold, 16);
    arrow.tintColor = SGChevronView().tintColor;
    return arrow;
}

static const CGFloat kValueMaxWidth = 170;

BOOL SGValueTooWide(NSString *value, BOOL besideInfo) {
    CGFloat room = kValueMaxWidth - (besideInfo ? 50 : 0);   // the ⓘ and its gap
    return ceil([value sizeWithAttributes:@{NSFontAttributeName: SGTitleFont()}].width) > room;
}

UILabel *SGValueLabel(NSString *value) {
    UILabel *label = [UILabel new];
    label.font = SGTitleFont();
    label.textColor = SGGrey();
    label.text = value;
    [label sizeToFit];
    return label;
}

UIView *SGValueAndChevron(NSString *text) { return SGLabelAndChevron(SGValueLabel(text)); }

UIView *SGLabelAndChevron(UILabel *label) {
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [label sizeToFit];
    if (label.bounds.size.width > kValueMaxWidth) label.bounds = CGRectMake(0, 0, kValueMaxWidth, label.bounds.size.height);
    UIImageView *chevron = SGChevronView();
    CGFloat height = MAX(label.bounds.size.height, chevron.bounds.size.height);
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, label.bounds.size.width + 6 + chevron.bounds.size.width, height)];
    label.center = CGPointMake(label.bounds.size.width / 2, height / 2);
    chevron.center = CGPointMake(box.bounds.size.width - chevron.bounds.size.width / 2, height / 2);
    [box addSubview:label];
    [box addSubview:chevron];
    return box;
}

CGFloat SGSectionHeaderHeight(void) { return UITableViewAutomaticDimension; }
const CGFloat SGSectionGap = 20;

// The system stands the switch, the value or the chevron 20pt in on wider iPhones: on the 16pt of the rest of the page here.
// A plain table's cells go under the notch of a phone on its side, which the safe area leaves out.
@interface SGPageCell : UITableViewCell
@property (nonatomic) CGFloat endAlpha;
@end

@implementation SGPageCell
- (void)layoutSubviews {
    [super layoutSubviews];
    [self placeEnd];
}

// Measuring a row puts its end back on the system's place, and not every measure is followed by a layout.
- (CGSize)systemLayoutSizeFittingSize:(CGSize)size withHorizontalFittingPriority:(UILayoutPriority)horizontal verticalFittingPriority:(UILayoutPriority)vertical {
    CGSize fitting = [super systemLayoutSizeFittingSize:size withHorizontalFittingPriority:horizontal verticalFittingPriority:vertical];
    [self placeEnd];
    return fitting;
}

- (void)placeEnd {
    UIView *end = self.accessoryView;
    if (!end) return;
    if (end.alpha != self.endAlpha) end.alpha = self.endAlpha;
    if (self.editing) return;
    CGRect frame = end.frame;
    BOOL mirrored = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    frame.origin.x = mirrored ? self.safeAreaInsets.left + 16 : self.bounds.size.width - self.safeAreaInsets.right - 16 - frame.size.width;
    end.frame = frame;
}
@end

void SGSetEndAlpha(UITableViewCell *cell, CGFloat alpha) {
    if ([cell isKindOfClass:SGPageCell.class]) ((SGPageCell *)cell).endAlpha = alpha;
    cell.accessoryView.alpha = alpha;
}

void SGSeparatorFrom(UITableViewCell *cell, CGFloat start) {
    static CGFloat end;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        end = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil].separatorInset.right;
        SGLog(@"settings: separators end %g pt before the card", end);
    });
    cell.separatorInset = UIEdgeInsetsMake(0, start, 0, end);
}

// The type the titles are drawn in. Equal parts, while each word fits one in type no smaller than 11 pt; where the
// longest does not ("Meilleure qualité" among four), `byWords` is set and each part is as wide as its word.
static UIFont *segmentFont(NSArray<NSString *> *titles, CGFloat width, BOOL *byWords) {
    static const CGFloat kSmallest = 11, kPadding = 12;   // a segment's own, both sides
    UIFont *font = SGTitleFont();
    CGFloat widest = 0, all = 0, room = width / MAX((CGFloat)1, titles.count) - kPadding;
    for (NSString *title in titles) {
        CGFloat word = [title sizeWithAttributes:@{NSFontAttributeName: font}].width;
        widest = MAX(widest, word);
        all += word;
    }
    if (byWords) *byWords = NO;
    if (room <= 0 || widest <= room) return font;
    CGFloat equal = floor(font.pointSize * room / widest);
    if (equal >= kSmallest) return [font fontWithSize:equal];
    if (byWords) *byWords = YES;
    CGFloat space = width - kPadding * titles.count;
    return all <= space ? font : [font fontWithSize:MAX(kSmallest, floor(font.pointSize * space / all))];
}

static CGFloat segmentHeight(UIFont *font) { return MAX(32, ceil(font.lineHeight) + 14); }

CGFloat SGSegmentsHeight(NSArray<NSString *> *titles, CGFloat width) {
    return segmentHeight(segmentFont(titles, width, NULL));
}

CGFloat SGFitSegments(UISegmentedControl *control, CGFloat width) {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (NSUInteger i = 0; i < control.numberOfSegments; i++) [titles addObject:[control titleForSegmentAtIndex:i] ?: @""];
    BOOL byWords;
    UIFont *font = segmentFont(titles, width, &byWords);
    // Called from layout, and setting the same font or widths again would ask for another.
    if (control.apportionsSegmentWidthsByContent != byWords) control.apportionsSegmentWidthsByContent = byWords;
    if (![[control titleTextAttributesForState:UIControlStateNormal][NSFontAttributeName] isEqual:font]) {
        [control setTitleTextAttributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: UIColor.whiteColor} forState:UIControlStateNormal];
    }
    return segmentHeight(font);
}

void SGDressSearchBar(UISearchBar *bar) {
    bar.searchBarStyle = UISearchBarStyleMinimal;
    bar.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    bar.keyboardAppearance = UIKeyboardAppearanceDark;
    bar.tintColor = SGAccentMark();
    bar.searchTextField.font = SGSearchFont();
    bar.searchTextField.textColor = UIColor.whiteColor;
    bar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    bar.autocorrectionType = UITextAutocorrectionTypeNo;
}

CGFloat SGSearchBarHeight(void) { return MAX(44, ceil(SGSearchFont().lineHeight) + 22); }

// Every page below draws the same row: a 13pt white title over an 11pt gray subtitle in Spotify's typeface,
// with an optional symbol in the leading slot.
void SGFillCell(UITableViewCell *cell, NSString *title, NSString *subtitle, UIColor *color, NSString *symbolName) {
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.text = title;
    content.secondaryText = subtitle;
    content.textProperties.font = SGTitleFont();
    content.textProperties.color = color ?: UIColor.whiteColor;
    content.secondaryTextProperties.font = SGSubtitleFont();
    content.secondaryTextProperties.color = SGGrey();
    content.textToSecondaryTextVerticalPadding = 2;
    content.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(11, 16, 11, 16);
    // Only these: the cell's own margins are 20 on the widest iPhones, past the sliders and the separators.
    content.axesPreservingSuperviewLayoutMargins = UIAxisNeither;
    if (symbolName) {
        content.image = [UIImage systemImageNamed:symbolName withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightRegular]];
        content.imageProperties.tintColor = color ?: UIColor.whiteColor;
        content.imageToTextPadding = 13;
    }
    cell.contentConfiguration = content;
    SGSeparatorFrom(cell, symbolName ? 48 : 16);
    cell.backgroundColor = SGCardBackground();
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
}

void SGFillActionCell(UITableViewCell *cell, NSString *title, NSString *subtitle, BOOL erases) {
    SGFillCell(cell, title, subtitle, erases ? SGRed() : SGAccentMark(), nil);
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.accessibilityTraits = UIAccessibilityTraitButton;
}

UIView *SGSectionHeader(UITableView *table, NSString *title) {
    return SGSectionHeaderAsIs(table, SGL(title));
}

UIView *SGSectionHeaderAsIs(UITableView *table, NSString *title) {
    UILabel *label = [UILabel new];
    label.text = title;
    label.font = SGSubtitleFont();
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = SGGrey();
    label.numberOfLines = 0;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.accessibilityTraits = UIAccessibilityTraitHeader;
    UIView *header = [UIView new];
    [header addSubview:label];
    // On the header's foot, 7pt over the card, however many lines the text takes.
    NSLayoutConstraint *trailing = [label.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-16];
    trailing.priority = UILayoutPriorityRequired - 1;   // the table first lays it out with no width
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:16], trailing,
        [label.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-7],
        [label.topAnchor constraintGreaterThanOrEqualToAnchor:header.topAnchor constant:7],
        [header.heightAnchor constraintGreaterThanOrEqualToConstant:38],
    ]];
    return header;
}

static const CGFloat kFooterTop = 8, kFooterBottom = 4;

static CGFloat footerTextHeight(UITableView *table, NSString *text) {
    // An inset grouped table narrows its footers by its side margins, and the label wraps at that width.
    CGFloat inset = table.style == UITableViewStyleInsetGrouped ? table.layoutMargins.left + table.layoutMargins.right : 0;
    CGFloat width = MAX(table.bounds.size.width - inset - 32, 100);
    return ceil([text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                   options:NSStringDrawingUsesLineFragmentOrigin
                                attributes:@{NSFontAttributeName: SGSubtitleFont()}
                                   context:nil].size.height);
}

UIView *SGSectionFooter(UITableView *table, NSString *text) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = SGSubtitleFont();
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = SGGrey();
    label.numberOfLines = 0;
    label.frame = CGRectMake(16, kFooterTop, table.bounds.size.width - 32, footerTextHeight(table, text));
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, table.bounds.size.width, SGSectionFooterHeight(table, text))];
    [footer addSubview:label];
    return footer;
}

CGFloat SGSectionFooterHeight(UITableView *table, NSString *text) {
    return kFooterTop + footerTextHeight(table, text) + kFooterBottom;
}

UITableViewCell *SGDequeueCell(UITableView *table, NSString *identifier) {
    SGPageCell *cell = [table dequeueReusableCellWithIdentifier:identifier]
        ?: [[SGPageCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    if ([cell isKindOfClass:SGPageCell.class]) cell.endAlpha = 1;
    return cell;
}

void SGEndWithValue(UITableViewCell *cell, NSString *value) {
    if (!SGAccessibilityTextSize()) {
        cell.accessoryView = SGValueAndChevron(value);
        return;
    }
    UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
    content.secondaryText = content.secondaryText.length ? [NSString stringWithFormat:@"%@\n%@", value, content.secondaryText] : value;
    cell.contentConfiguration = content;
    cell.accessoryView = SGChevronView();
}

UIButton *SGMenuButton(NSString *title, NSString *value, BOOL besideInfo, NSArray<UIMenuElement *> *items) {
    UIButtonConfiguration *look = [UIButtonConfiguration plainButtonConfiguration];
    NSString *shown = SGAccessibilityTextSize() || SGValueTooWide(value, besideInfo) ? nil : value;   // under the title instead
    look.attributedTitle = shown ? [[NSAttributedString alloc] initWithString:shown attributes:@{NSFontAttributeName: SGTitleFont()}] : nil;
    look.titleLineBreakMode = NSLineBreakByTruncatingTail;
    look.image = [UIImage systemImageNamed:@"chevron.up.chevron.down" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightSemibold]];
    look.imagePlacement = NSDirectionalRectEdgeTrailing;
    look.imagePadding = 5;
    look.baseForegroundColor = SGGrey();
    // With the value under the title the arrows are all there is to touch, so they keep about 44pt of width.
    look.contentInsets = NSDirectionalEdgeInsetsMake(14, shown ? 12 : 32, 14, 0);
    UIButton *button = [UIButton buttonWithConfiguration:look primaryAction:nil];
    button.menu = [UIMenu menuWithChildren:items];
    button.showsMenuAsPrimaryAction = YES;
    button.accessibilityLabel = title;
    button.accessibilityValue = value;
    [button sizeToFit];
    // As much of the row as a value before a chevron takes; the insets and the arrows are the rest.
    CGFloat most = kValueMaxWidth + 30;
    if (button.bounds.size.width > most) button.bounds = CGRectMake(0, 0, most, button.bounds.size.height);
    return button;
}

void SGEndWithMenu(UITableViewCell *cell, UIView *end, NSString *value) {
    cell.accessoryView = end;
    if (!SGAccessibilityTextSize() && !SGValueTooWide(value, end != SGEndWithoutInfo(end))) return;
    UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
    content.secondaryText = content.secondaryText.length ? [NSString stringWithFormat:@"%@\n%@", value, content.secondaryText] : value;
    cell.contentConfiguration = content;
}

// The ⓘ before a row's switch, menu, value or chevron.
@interface SGInfoBox : UIView
@property (nonatomic, strong) UIView *end;
@end

@implementation SGInfoBox
@end

UIView *SGEndWithoutInfo(UIView *end) {
    return [end isKindOfClass:SGInfoBox.class] ? ((SGInfoBox *)end).end : end;
}

UIView *SGWithInfo(UIView *end, void (^tapped)(void)) {
    static const CGFloat side = 44;   // what it answers a touch in
    UIButton *info = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *symbol = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightRegular];
    [info setImage:[UIImage systemImageNamed:@"info.circle" withConfiguration:symbol] forState:UIControlStateNormal];
    info.tintColor = SGGrey();
    info.accessibilityLabel = SGL(@"About this setting");
    [info addAction:[UIAction actionWithHandler:^(UIAction *action) { tapped(); }] forControlEvents:UIControlEventTouchUpInside];
    if ([end isKindOfClass:UISwitch.class]) [end sizeToFit];
    CGFloat height = MAX(side, end.bounds.size.height);
    SGInfoBox *box = [[SGInfoBox alloc] initWithFrame:CGRectMake(0, 0, side + end.bounds.size.width, height)];
    info.frame = CGRectMake(0, (height - side) / 2, side, side);
    end.frame = CGRectMake(side, (height - end.bounds.size.height) / 2, end.bounds.size.width, end.bounds.size.height);
    [box addSubview:info];
    if (end) [box addSubview:end];
    box.end = end;
    return box;
}

static char kGlassSheetKey;

void SGGlassSheet(UINavigationController *sheet) {
    if (SGBelowiOS26()) return;
    sheet.view.backgroundColor = UIColor.clearColor;
    objc_setAssociatedObject(sheet, &kGlassSheetKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

BOOL SGOnGlassSheet(UIViewController *page) {
    UINavigationController *nav = page.navigationController;
    return nav && objc_getAssociatedObject(nav, &kGlassSheetKey) != nil;
}

void SGCheckCell(UITableViewCell *cell, BOOL checked, UIColor *color) {
    UIImageView *tick = checked ? SGSymbolView(@"checkmark", 13, UIImageSymbolWeightSemibold, 16) : nil;
    tick.tintColor = color;
    cell.accessoryView = tick;
    cell.accessibilityTraits = UIAccessibilityTraitButton | (checked ? UIAccessibilityTraitSelected : 0);
}

// The rows' titles are the font most of the list's labels between 13 and 18 pt have: 13 pt in 9.1.78's settings
// list (App/ModSettings.x), larger in the drawer and in 9.1.90's, where the 13 pt subtitles are as many as the
// titles, so a tie goes to the larger. The drawer's 13 pt labels count only when it has no larger one: the
// first 13 pt label, which it once took, was there a badge another tweak adds, bold, and the row read smaller and
// heavier than its neighbours (the phone, 2026-10-23). Those are the sizes at the default text size: the growth at a
// larger one is taken off first, which also passes by labels that still have the size from before a change. A small one
// stands in only until a title is found: the subtitles can have a new text size before the titles do.
BOOL SGAdoptFonts(UIView *list, UIView *row, BOOL drawer) {
    if (hasSpotifyFont(drawer)) return NO;
    CGFloat growth = listGrowth();
    NSCountedSet<UIFont *> *titles = [NSCountedSet set];
    __block UIFont *best = nil, *small = nil;
    SGForEachView(list, ^(UIView *v) {
        if (![v isKindOfClass:UILabel.class] || SGIsInside(v, row)) return;
        UILabel *label = (UILabel *)v;
        CGFloat size = label.font.pointSize - growth;
        if (label.text.length < 2 || size < 13 || size > 18) return;
        if (drawer && size <= 14) {
            if (!small) small = label.font;
            return;
        }
        [titles addObject:label.font];
        NSUInteger count = [titles countForObject:label.font], most = [titles countForObject:best];
        if (!best || count > most || (count == most && label.font.pointSize > best.pointSize)) best = label.font;
    });
    UIFont *found = best ?: small, *before = sg_spotifyFont[drawer];
    if (!found) return NO;
    sg_spotifyFont[drawer] = found;
    sg_spotifyFontCategory[drawer] = best ? UIApplication.sharedApplication.preferredContentSizeCategory : nil;
    return ![found isEqual:before];
}

UIViewController *SGTopController(void) {
    UIViewController *top = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.hidden) continue;
            if (!top || window.isKeyWindow) top = window.rootViewController;
        }
    }
    while (top.presentedViewController) top = top.presentedViewController;
    return top;
}

void SGAskToErase(NSString *title, NSString *message, NSString *button, void (^then)(void)) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:button style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) { then(); }]];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentAfterMenu(alert);   // asked from a menu too, which is still going away then
}

void SGShareFile(NSURL *file, UIActivityViewControllerCompletionWithItemsHandler done) {
    UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[file] applicationActivities:nil];
    if (done) sheet.completionWithItemsHandler = done;
    // The window, since a menu this was chosen in can still be the top controller, and takes its view away with it.
    sheet.popoverPresentationController.sourceView = SGTopController().view.window;
    SGPresentAfterMenu(sheet);
}

BOOL SGIsAlertController(UIViewController *controller) {
    return [controller isKindOfClass:UIAlertController.class] || [controller conformsToProtocol:@protocol(SGAlertScreen)];
}

@interface SGPopoverStyle : NSObject <UIPopoverPresentationControllerDelegate>
@end

@implementation SGPopoverStyle
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller
                                                               traitCollection:(UITraitCollection *)traits {
    return UIModalPresentationNone;
}
@end

// Runs `then` with the top controller once no menu or file picker is still going away.
static void whenSettled(void (^then)(UIViewController *top)) {
    __block int tries = 0;
    __block void (^again)(void);
    again = ^{
        UIViewController *top = SGTopController();
        // A file picker calls its delegate before it starts to close, and takes what is presented over it along.
        BOOL picker = [top isKindOfClass:UIDocumentPickerViewController.class];
        if ((picker || top.isBeingDismissed || top.isBeingPresented || top.transitionCoordinator) && ++tries < (picker ? 100 : 20)) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), again);
            return;
        }
        again = nil;
        then(top);
    };
    dispatch_async(dispatch_get_main_queue(), again);
}

void SGPresentAfterMenu(UIViewController *controller) {
    SGPresentDark(controller);
    whenSettled(^(UIViewController *top) { [top presentViewController:controller animated:YES completion:nil]; });
}

void SGPresentPopover(UIViewController *panel, UIView *from) {
    if (!from.window) return;
    static SGPopoverStyle *style;
    if (!style) style = [SGPopoverStyle new];
    panel.modalPresentationStyle = UIModalPresentationPopover;
    UIPopoverPresentationController *popover = panel.popoverPresentationController;
    popover.sourceView = from;
    popover.sourceRect = from.bounds;
    // A phone on its side has room for a panel beside the button, not over or under it.
    BOOL sideways = from.traitCollection.verticalSizeClass == UIUserInterfaceSizeClassCompact;
    // Nothing fits beside a whole row.
    sideways = sideways && from.bounds.size.width < from.window.bounds.size.width / 2;
    popover.permittedArrowDirections = sideways ? UIPopoverArrowDirectionLeft | UIPopoverArrowDirectionRight
                                                : UIPopoverArrowDirectionUp | UIPopoverArrowDirectionDown;
    popover.delegate = style;
    SGPresentAfterMenu(panel);
}

#pragma mark - notes that only inform

@interface SGInfoPanel : UIViewController
- (instancetype)initWithTitle:(NSString *)title message:(NSString *)message width:(CGFloat)width;
@end

@implementation SGInfoPanel {
    UILabel *_heading;
    UIScrollView *_scroll;
}

static const CGFloat kInfoPad = 16, kInfoGap = 8;

- (instancetype)initWithTitle:(NSString *)title message:(NSString *)message width:(CGFloat)width {
    if (!(self = [super initWithNibName:nil bundle:nil])) return nil;
    _heading = [UILabel new];
    _heading.font = SGBoldTitleFont();
    _heading.textColor = UIColor.whiteColor;
    _heading.numberOfLines = 0;
    _heading.text = title;
    _heading.accessibilityTraits = UIAccessibilityTraitHeader;
    UILabel *body = [UILabel new];
    body.font = SGTitleFont();
    body.textColor = [UIColor colorWithWhite:1 alpha:0.85];
    body.numberOfLines = 0;
    body.text = message;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_heading, body]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = kInfoGap;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    _scroll = [UIScrollView new];
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [_scroll addSubview:stack];
    [self.view addSubview:_scroll];
    UILayoutGuide *room = self.view.safeAreaLayoutGuide;   // leaves out the arrow
    UILayoutGuide *content = _scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_scroll.topAnchor constraintEqualToAnchor:room.topAnchor], [_scroll.bottomAnchor constraintEqualToAnchor:room.bottomAnchor],
        [_scroll.leadingAnchor constraintEqualToAnchor:room.leadingAnchor], [_scroll.trailingAnchor constraintEqualToAnchor:room.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:kInfoPad],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-kInfoPad],
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kInfoPad],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-kInfoPad],
        [stack.widthAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.widthAnchor constant:-2 * kInfoPad],
    ]];
    CGFloat text = width - 2 * kInfoPad;
    self.preferredContentSize = CGSizeMake(width, SGTextHeight(title, _heading.font, text) + kInfoGap
                                                      + SGTextHeight(message, body.font, text) + 2 * kInfoPad);
    return self;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [_scroll flashScrollIndicators];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, _heading);
}

- (BOOL)accessibilityPerformEscape {
    [self.presentingViewController dismissViewControllerAnimated:YES completion:nil];
    return YES;
}

@end

void SGShowInfo(NSString *title, NSString *message, UIView *from) {
    if (!from.window) return;
    CGFloat width = MIN(SGAccessibilityTextSize() ? 420 : 320, from.window.bounds.size.width - 32);
    SGPresentPopover([[SGInfoPanel alloc] initWithTitle:title message:message width:width], from);
}

UIView *SGWithInfoText(UIView *end, NSString *title, NSString *message) {
    __block __weak UIView *weakBox;
    UIView *box = SGWithInfo(end, ^{ SGShowInfo(title, message, weakBox.subviews.firstObject); });   // the ⓘ
    weakBox = box;
    return box;
}

// A plain view around the glass: UIKit puts a depth of its own on an effect view, and the tracker under the note goes by
// the note's (SGBrightBehind).
@interface SGToast : UIView
@property (nonatomic, strong) UIVisualEffectView *glass;
@end

@implementation SGToast

- (void)willMoveToSuperview:(UIView *)superview {
    [super willMoveToSuperview:superview];
    if (!superview) SGStopBehind(self);
}

- (void)dismiss {
    [UIView animateWithDuration:0.25 animations:^{ self.alpha = 0; } completion:^(BOOL finished) { [self removeFromSuperview]; }];
}

- (BOOL)accessibilityActivate {
    [self dismiss];
    return YES;
}

@end

static __weak SGToast *sg_toast;

void SGShowToast(NSString *title, NSString *message) {
    whenSettled(^(UIViewController *top) {
        UIWindow *window = top.view.window;
        if (!window) return;
        [sg_toast removeFromSuperview];
        SGToast *toast = [SGToast new];
        sg_toast = toast;
        toast.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:SGGlassEffect()];
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        SGShapeGlass(glass, 22, NO);
        toast.glass = glass;
        [toast addSubview:glass];
        NSMutableArray<UILabel *> *lines = [NSMutableArray array];
        for (NSString *text in message.length ? @[title, message] : @[title]) {
            UILabel *label = [UILabel new];
            BOOL first = !lines.count;
            label.font = SGCappedFont(first ? SGBoldTitleFont() : SGSubtitleFont(), first ? 28 : 24);
            label.textColor = first ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.85];
            label.textAlignment = NSTextAlignmentCenter;
            label.numberOfLines = 0;
            label.text = text;
            [lines addObject:label];
        }
        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:lines];
        stack.axis = UILayoutConstraintAxisVertical;
        stack.spacing = 4;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [glass.contentView addSubview:stack];
        NSString *spoken = message.length ? [NSString stringWithFormat:@"%@. %@", title, message] : title;
        toast.isAccessibilityElement = YES;
        toast.accessibilityLabel = spoken;
        [toast addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:toast action:@selector(dismiss)]];
        toast.translatesAutoresizingMaskIntoConstraints = NO;
        // Over its siblings by depth too, so the tracker under it measures what they draw.
        toast.layer.zPosition = 1;
        [window addSubview:toast];
        UILayoutGuide *room = window.safeAreaLayoutGuide;
        NSLayoutConstraint *fill = [toast.widthAnchor constraintEqualToAnchor:room.widthAnchor constant:-32];
        fill.priority = UILayoutPriorityDefaultHigh;
        [NSLayoutConstraint activateConstraints:@[
            fill, [toast.widthAnchor constraintLessThanOrEqualToConstant:420],
            [toast.centerXAnchor constraintEqualToAnchor:room.centerXAnchor],
            [toast.topAnchor constraintEqualToAnchor:room.topAnchor constant:8],
            [stack.topAnchor constraintEqualToAnchor:toast.topAnchor constant:12],
            [stack.bottomAnchor constraintEqualToAnchor:toast.bottomAnchor constant:-12],
            [stack.leadingAnchor constraintEqualToAnchor:toast.leadingAnchor constant:18],
            [stack.trailingAnchor constraintEqualToAnchor:toast.trailingAnchor constant:-18],
        ]];
        // Dimmed as the tab bar is, when what is behind is bright.
        [window layoutIfNeeded];
        SGKeepGlassReadable(toast, glass);
        SGMeasureBehind(toast, toast.bounds);
        toast.alpha = 0;
        [UIView animateWithDuration:0.25 animations:^{ toast.alpha = 1; }];
        // Queued, so that what VoiceOver says of the screen coming back does not cut it off.
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,
            [[NSAttributedString alloc] initWithString:spoken attributes:@{UIAccessibilitySpeechAttributeQueueAnnouncement: @YES}]);
        NSTimeInterval shown = MIN(10, MAX(3, spoken.length * 0.065));
        __weak SGToast *weakToast = toast;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(shown * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakToast dismiss]; });
    });
}

// The fork's repo. Its links stay hidden while this is nil.
NSString *const SGRepoURL = @"https://github.com/My-Name-Is-Jeff/vitrine";

void SGOpenURL(NSString *url) {
    NSURL *target = url ? [NSURL URLWithString:url] : nil;
    if (!target) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIApplication.sharedApplication openURL:target options:@{} completionHandler:nil];
    });
}

void SGOfferRestart(NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Restart Spotify") message:SGL(message) preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Later") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Restart Now") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { SGRestartSpotify(); }]];
    SGPresentDark(alert);
    [SGTopController() presentViewController:alert animated:YES completion:nil];
}

void SGShowNotice(UIViewController *owner, NSString *title, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    // A picker that has just handed over its pick is still on the owner, or is the top controller itself: UIKit presents
    // nothing over the first and takes the alert away with the second.
    if (!owner || owner.presentedViewController) {
        SGPresentAfterMenu(alert);
        return;
    }
    SGPresentDark(alert);
    [owner presentViewController:alert animated:YES completion:nil];
}
