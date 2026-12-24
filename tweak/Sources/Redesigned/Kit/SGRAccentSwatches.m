#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "SGRAccent.h"
#import "SGRAccentSwatches.h"

// The preset is read off the color stored, so the hooks keep the one key they read and a color set before stays in
// effect: a color not among the presets is a custom one. The custom color is put aside while a preset is in place, so
// the picker opens on it again.

// What a row of circles picks: the presets with their names, then a custom color.
@interface SGRSwatches : NSObject
@property (nonatomic, copy) NSString *title, *identifier;   // the identifier is the row's cell's
@property (nonatomic, copy) NSArray<NSNumber *> *presets;
@property (nonatomic, copy) NSArray<NSString *> *names;     // the presets', then Custom
@property (nonatomic, copy) NSInteger (^stored)(void);
@property (nonatomic, copy) void (^store)(NSInteger value);
@property (nonatomic, copy) UIColor *(^fill)(NSInteger preset);   // nil for a preset that is no color
@property (nonatomic, copy) NSString *asideKey;             // the custom color while a preset is in place
@end

@implementation SGRSwatches

- (NSInteger)custom {
    return (NSInteger)self.presets.count;
}

- (NSInteger)chosen {
    NSInteger rgb = self.stored();
    NSUInteger index = [self.presets indexOfObject:@(rgb)];
    if (index != NSNotFound) return (NSInteger)index;
    return rgb < 0 || rgb > 0xFFFFFF ? 0 : self.custom;
}

- (void)choosePreset:(NSInteger)index {
    NSInteger current = self.stored(), next = self.presets[(NSUInteger)index].integerValue;
    if (next == current) return;
    if (self.chosen == self.custom) SGSetInt(self.asideKey, current);
    self.store(next);
}

- (void)pickCustom:(void (^)(void))picked {
    NSInteger aside = SGInt(self.asideKey, -1);
    NSInteger initial = self.chosen == self.custom ? self.stored() : aside < 0 || aside > 0xFFFFFF ? SGRAccentRGB() : aside;
    SGPickColor(self.title, initial, ^(NSInteger rgb) {
        self.store(rgb);
        SGSetInt(self.asideKey, rgb);
        picked();
    });
}

@end

// Drawn into an image, past the accent hooks on layer colors (see SGColorRGB). The rainbow circle carries a plus until a
// custom color is chosen and that color, `fill`, in its middle after. No fill is a struck-out circle.
static UIImage *circle(UIColor *fill, BOOL rainbow, BOOL chosen) {
    CGFloat side = 40, middle = side / 2, radius = 15;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGPoint center = CGPointMake(middle, middle);
        if (!rainbow && fill) {
            [fill setFill];
            [[UIBezierPath bezierPathWithArcCenter:center radius:radius startAngle:0 endAngle:2 * M_PI clockwise:YES] fill];
        } else if (!rainbow) {
            UIBezierPath *line = [UIBezierPath bezierPathWithArcCenter:center radius:radius - 1 startAngle:0 endAngle:2 * M_PI clockwise:YES];
            CGFloat reach = (radius - 1) * M_SQRT1_2;
            [line moveToPoint:CGPointMake(middle - reach, middle + reach)];
            [line addLineToPoint:CGPointMake(middle + reach, middle - reach)];
            line.lineWidth = 2;
            [SGGrey() setStroke];
            [line stroke];
        } else {
            for (int i = 0; i < 36; i++) {
                UIBezierPath *wedge = [UIBezierPath bezierPathWithArcCenter:center radius:radius startAngle:i * M_PI / 18
                                                                  endAngle:(i + 1.3) * M_PI / 18 clockwise:YES];
                [wedge addLineToPoint:center];
                [[UIColor colorWithHue:i / 36.0 saturation:0.85 brightness:1 alpha:1] setFill];
                [wedge fill];
            }
            [chosen ? fill : UIColor.blackColor setFill];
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
@interface SGRSwatchCell : UITableViewCell
@property (nonatomic, copy) void (^changed)(void);
- (instancetype)initWithSwatches:(SGRSwatches *)swatches;
- (void)show;
@end

@implementation SGRSwatchCell {
    SGRSwatches *_swatches;
    UILabel *_title, *_name;
    UIStackView *_heading;
    NSMutableArray<UIButton *> *_circles;
}

- (instancetype)initWithSwatches:(SGRSwatches *)swatches {
    if (!(self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:swatches.identifier])) return nil;
    _swatches = swatches;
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
    for (NSInteger i = 0; i <= swatches.custom; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = i;
        button.accessibilityLabel = SGL(swatches.names[(NSUInteger)i]);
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
    NSInteger chosen = _swatches.chosen, custom = _swatches.custom;
    NSString *hex = chosen == custom ? [NSString stringWithFormat:@"#%06lX", (long)_swatches.stored()] : nil;
    BOOL large = SGAccessibilityTextSize();
    _heading.axis = large ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    _title.font = SGTitleFont();
    _title.text = SGL(_swatches.title);
    _name.font = SGTitleFont();
    _name.textColor = SGGrey();
    _name.textAlignment = large ? NSTextAlignmentNatural : NSTextAlignmentRight;
    _name.text = hex ?: SGL(_swatches.names[(NSUInteger)chosen]);
    for (NSInteger i = 0; i <= custom; i++) {
        UIButton *button = _circles[(NSUInteger)i];
        UIColor *fill = i == custom ? SGColorRGB(_swatches.stored()) : _swatches.fill(_swatches.presets[(NSUInteger)i].integerValue);
        [button setImage:circle(fill, i == custom, i == chosen) forState:UIControlStateNormal];
        button.selected = i == chosen;
        button.accessibilityValue = i == chosen ? hex : nil;
    }
}

- (void)tapped:(UIButton *)button {
    __weak typeof(self) weakSelf = self;
    void (^redraw)(void) = ^{
        [weakSelf show];
        if (weakSelf.changed) weakSelf.changed();
    };
    if (button.tag == _swatches.custom) {
        [_swatches pickCustom:redraw];
        return;
    }
    [_swatches choosePreset:button.tag];
    redraw();
}

@end

static SGModRow *swatchRow(SGRSwatches *swatches) {
    SGModRow *row = [SGModRow new];
    row.title = swatches.title;
    row.searchTerms = swatches.names;
    row.cell = ^UITableViewCell *(UITableView *table) {
        SGRSwatchCell *cell = [table dequeueReusableCellWithIdentifier:swatches.identifier] ?: [[SGRSwatchCell alloc] initWithSwatches:swatches];
        cell.backgroundColor = SGCardBackground();
        cell.separatorInset = UIEdgeInsetsMake(0, 16, 0, 0);
        // The other rows' switches wear the accent: they are read again, this one stays for VoiceOver to stay on.
        __weak UITableView *weakTable = table;
        __weak SGRSwatchCell *weakCell = cell;
        cell.changed = ^{
            NSMutableArray<NSIndexPath *> *others = [weakTable.indexPathsForVisibleRows mutableCopy];
            NSIndexPath *own = weakCell ? [weakTable indexPathForCell:weakCell] : nil;
            if (own) [others removeObject:own];
            [weakTable reloadRowsAtIndexPaths:others withRowAnimation:UITableViewRowAnimationNone];
        };
        [cell show];
        return cell;
    };
    return row;
}

// -1 is Spotify's own green.
SGModRow *SGRAccentRow(void) {
    SGRSwatches *swatches = [SGRSwatches new];
    swatches.title = @"Accent color";
    swatches.identifier = @"accent";
    swatches.presets = @[@(-1), @(SGAppleMusicBlue), @(SGAppleMusicRed), @(SGRDefaultAccent), @0xFF9F0A, @0xBF5AF2];
    swatches.names = @[@"Spotify", @"Apple Music", @"Apple Music (Classic)", @"Vitrine", @"Orange", @"Purple", @"Custom"];
    swatches.stored = ^NSInteger{ return SGInt(SGRKeyAccent, SGRDefaultAccent); };
    swatches.store = ^(NSInteger rgb) {
        SGRestartWillChange(SGRKeyAccent, ^id { return @(SGInt(SGRKeyAccent, SGRDefaultAccent)); });
        SGSetInt(SGRKeyAccent, rgb);
    };
    swatches.fill = ^UIColor *(NSInteger preset) { return SGColorRGB(preset < 0 ? SGSpotifyGreen : preset); };
    swatches.asideKey = SGRKeyAccentCustom;
    return SGWithSymbol(swatchRow(swatches), @"paintpalette");
}

SGModRow *SGRGlassColorRow(NSString *title, NSString *key, NSString *asideKey, void (^changed)(void)) {
    SGRSwatches *swatches = [SGRSwatches new];
    swatches.title = title;
    swatches.identifier = key;
    swatches.presets = @[@(SGRGlassColorNone), @(SGRGlassColorAccent), @(SGAppleMusicBlue), @(SGAppleMusicRed), @0xFF9F0A, @0xBF5AF2];
    swatches.names = @[@"None", @"Accent color", @"Blue", @"Red", @"Orange", @"Purple", @"Custom"];
    swatches.stored = ^NSInteger{ return SGInt(key, SGRGlassColorNone); };
    swatches.store = ^(NSInteger value) {
        SGSetInt(key, value);
        changed();
    };
    swatches.fill = ^UIColor *(NSInteger preset) {
        return preset == SGRGlassColorNone ? nil : SGColorRGB(preset == SGRGlassColorAccent ? SGRAccentRGB() : preset);
    };
    swatches.asideKey = asideKey;
    return swatchRow(swatches);
}
