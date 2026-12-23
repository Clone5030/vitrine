#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "SGRAccent.h"
#import "SGRAccentSwatches.h"

// The preset is read off the color stored, so the hooks keep the one key they read and a color set before stays in
// effect: -1 is Spotify's own green, any color not listed here is a custom one. The custom color is put aside while
// a preset is in place, so the picker opens on it again.
static const NSInteger kColors[] = {-1, SGAppleMusicBlue, SGAppleMusicRed, SGRDefaultAccent, 0xFF9F0A, 0xBF5AF2};
static const NSInteger kCustom = sizeof(kColors) / sizeof(kColors[0]);   // the circle after the presets

static NSArray<NSString *> *names(void) {
    return @[@"Spotify", @"Apple Music", @"Apple Music (Classic)", @"Vitrine", @"Orange", @"Purple", @"Custom"];
}

static NSInteger stored(void) {
    return SGInt(SGRKeyAccent, SGRDefaultAccent);
}

static NSInteger chosenIndex(void) {
    NSInteger rgb = stored();
    if (rgb < 0 || rgb > 0xFFFFFF) return 0;
    for (NSInteger i = 1; i < kCustom; i++) if (kColors[i] == rgb) return i;
    return kCustom;
}

static void setAccent(NSInteger rgb) {
    SGRestartWillChange(SGRKeyAccent, ^id { return @(stored()); });
    SGSetInt(SGRKeyAccent, rgb);
}

static void choosePreset(NSInteger index) {
    NSInteger current = stored(), next = kColors[index];
    if (next == current) return;
    if (chosenIndex() == kCustom) SGSetInt(SGRKeyAccentCustom, current);
    setAccent(next);
}

static void pickCustom(void (^picked)(void)) {
    NSInteger aside = SGInt(SGRKeyAccentCustom, -1);
    NSInteger initial = chosenIndex() == kCustom || aside < 0 || aside > 0xFFFFFF ? SGRAccentRGB() : aside;
    SGPickColor(SGL(@"Accent color"), initial, ^(NSInteger rgb) {
        setAccent(rgb);
        SGSetInt(SGRKeyAccentCustom, rgb);
        picked();
    });
}

// Drawn into an image, past the accent hooks on layer colors (see SGColorRGB). `fill` nil is the rainbow circle,
// which carries a plus until a custom color is chosen and that color in its middle after.
static UIImage *circle(UIColor *fill, BOOL chosen) {
    CGFloat side = 40, middle = side / 2, radius = 15;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGPoint center = CGPointMake(middle, middle);
        if (fill) {
            [fill setFill];
            [[UIBezierPath bezierPathWithArcCenter:center radius:radius startAngle:0 endAngle:2 * M_PI clockwise:YES] fill];
        } else {
            for (int i = 0; i < 36; i++) {
                UIBezierPath *wedge = [UIBezierPath bezierPathWithArcCenter:center radius:radius startAngle:i * M_PI / 18
                                                                  endAngle:(i + 1.3) * M_PI / 18 clockwise:YES];
                [wedge addLineToPoint:center];
                [[UIColor colorWithHue:i / 36.0 saturation:0.85 brightness:1 alpha:1] setFill];
                [wedge fill];
            }
            [chosen ? SGColorRGB(SGRAccentRGB()) : UIColor.blackColor setFill];
            [[UIBezierPath bezierPathWithArcCenter:center radius:10 startAngle:0 endAngle:2 * M_PI clockwise:YES] fill];
            if (!chosen) {
                [UIColor.whiteColor setFill];
                UIRectFill(CGRectMake(middle - 5, middle - 1, 10, 2));
                UIRectFill(CGRectMake(middle - 1, middle - 5, 2, 10));
            }
        }
        if (!chosen) return;
        UIBezierPath *ring = [UIBezierPath bezierPathWithArcCenter:center radius:18.5 startAngle:0 endAngle:2 * M_PI clockwise:YES];
        ring.lineWidth = 2;
        [UIColor.whiteColor setStroke];
        [ring stroke];
    }];
}

#pragma mark - the row

// The title, the chosen color's name across from it (under it at the accessibility sizes), and the circles.
@interface SGRAccentCell : UITableViewCell
@property (nonatomic, copy) void (^changed)(void);
- (void)show;
@end

@implementation SGRAccentCell {
    UILabel *_title, *_name;
    UIStackView *_heading;
    NSMutableArray<UIButton *> *_circles;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if (!(self = [super initWithStyle:style reuseIdentifier:identifier])) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    _title = [UILabel new];
    _title.textColor = UIColor.whiteColor;
    _title.numberOfLines = 0;
    _name = [UILabel new];
    _name.numberOfLines = 0;
    _name.isAccessibilityElement = NO;   // the chosen circle says it
    _heading = [[UIStackView alloc] initWithArrangedSubviews:@[_title, _name]];
    _heading.spacing = 3;
    _heading.layoutMargins = UIEdgeInsetsMake(0, 4, 0, 4);
    _heading.layoutMarginsRelativeArrangement = YES;

    UIStackView *row = [UIStackView new];
    // shortcut: seven equal columns, 44 pt wide from a 375 pt screen up; wrap them if more colors are added.
    row.distribution = UIStackViewDistributionFillEqually;
    _circles = [NSMutableArray array];
    for (NSInteger i = 0; i <= kCustom; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = i;
        button.accessibilityLabel = SGL(names()[(NSUInteger)i]);
        [button addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
        [button.heightAnchor constraintEqualToConstant:44].active = YES;
        [row addArrangedSubview:button];
        [_circles addObject:button];
    }

    UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[_heading, row]];
    all.axis = UILayoutConstraintAxisVertical;
    all.spacing = 4;
    all.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:all];
    NSLayoutConstraint *bottom = [all.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-6];
    bottom.priority = UILayoutPriorityDefaultHigh;   // gives way to the height the table tries first
    [NSLayoutConstraint activateConstraints:@[
        [all.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:11],
        [all.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:12],
        [all.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-12],
        bottom,
    ]];
    return self;
}

- (void)show {
    NSInteger chosen = chosenIndex();
    NSString *hex = [NSString stringWithFormat:@"#%06lX", (long)SGRAccentRGB()];
    BOOL large = SGAccessibilityTextSize();
    _heading.axis = large ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    _title.font = SGTitleFont();
    _title.text = SGL(@"Accent color");
    _name.font = SGTitleFont();
    _name.textColor = SGGrey();
    _name.textAlignment = large ? NSTextAlignmentNatural : NSTextAlignmentRight;
    _name.text = chosen == kCustom ? hex : SGL(names()[(NSUInteger)chosen]);
    for (NSInteger i = 0; i <= kCustom; i++) {
        UIButton *button = _circles[(NSUInteger)i];
        UIColor *fill = i == kCustom ? nil : SGColorRGB(kColors[i] < 0 ? SGSpotifyGreen : kColors[i]);
        [button setImage:circle(fill, i == chosen) forState:UIControlStateNormal];
        button.selected = i == chosen;
        button.accessibilityValue = i == kCustom && i == chosen ? hex : nil;
    }
}

- (void)tapped:(UIButton *)button {
    __weak typeof(self) weakSelf = self;
    void (^redraw)(void) = ^{
        [weakSelf show];
        if (weakSelf.changed) weakSelf.changed();
    };
    if (button.tag == kCustom) {
        pickCustom(redraw);
        return;
    }
    choosePreset(button.tag);
    redraw();
}

@end

static UITableViewCell *accentCell(UITableView *table) {
    SGRAccentCell *cell = [table dequeueReusableCellWithIdentifier:@"accent"]
        ?: [[SGRAccentCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"accent"];
    cell.backgroundColor = SGCardBackground();
    cell.separatorInset = UIEdgeInsetsMake(0, 16, 0, 0);
    // The other rows' switches wear the accent: they are read again, this one stays for VoiceOver to stay on.
    __weak UITableView *weakTable = table;
    __weak SGRAccentCell *weakCell = cell;
    cell.changed = ^{
        NSMutableArray<NSIndexPath *> *others = [weakTable.indexPathsForVisibleRows mutableCopy];
        NSIndexPath *own = weakCell ? [weakTable indexPathForCell:weakCell] : nil;
        if (own) [others removeObject:own];
        [weakTable reloadRowsAtIndexPaths:others withRowAnimation:UITableViewRowAnimationNone];
    };
    [cell show];
    return cell;
}

SGModRow *SGRAccentRow(void) {
    SGModRow *row = [SGModRow new];
    row.title = @"Accent color";
    row.searchTerms = names();
    row.cell = ^UITableViewCell *(UITableView *table) { return accentCell(table); };
    return SGWithSymbol(row, @"paintpalette");
}
