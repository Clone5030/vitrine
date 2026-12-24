#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "SGSwatchCell.h"

@implementation SGSwatches
@end

// Drawn into an image, past the accent hooks on layer colors (see SGColorRGB). `fill` nil is the rainbow circle,
// which carries a plus until a custom color is chosen and that color in its middle after.
static UIImage *circle(UIColor *fill, UIColor *custom, BOOL chosen) {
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
            [chosen ? custom : UIColor.blackColor setFill];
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
@interface SGSwatchCell : UITableViewCell
@property (nonatomic, strong) SGSwatches *swatches;
@property (nonatomic, copy) void (^changed)(void);
- (void)show;
@end

@implementation SGSwatchCell {
    UILabel *_title, *_name;
    UIStackView *_heading;
    NSMutableArray<UIButton *> *_circles;
}

- (instancetype)initWithSwatches:(SGSwatches *)swatches reuseIdentifier:(NSString *)identifier {
    if (!(self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier])) return nil;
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

    // Up to seven in a row, 44 pt wide from a 375 pt screen up; more stand in two rows with the same columns.
    NSInteger count = (NSInteger)swatches.names.count, columns = count <= 7 ? count : (count + 1) / 2;
    UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[_heading]];
    _circles = [NSMutableArray array];
    UIStackView *row = nil;
    for (NSInteger i = 0; i < count; i++) {
        if (i % columns == 0) {
            row = [UIStackView new];
            row.distribution = UIStackViewDistributionFillEqually;
            [all addArrangedSubview:row];
        }
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = i;
        button.accessibilityLabel = SGL(swatches.names[(NSUInteger)i]);
        [button addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
        [button.heightAnchor constraintEqualToConstant:44].active = YES;
        [row addArrangedSubview:button];
        [_circles addObject:button];
    }
    for (NSInteger i = count; i % columns; i++) [row addArrangedSubview:[UIView new]];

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
    NSInteger chosen = _swatches.chosen(), last = (NSInteger)_circles.count - 1;
    NSInteger customRGB = _swatches.color(last);
    NSString *hex = [NSString stringWithFormat:@"#%06lX", (long)customRGB];
    BOOL large = SGAccessibilityTextSize();
    _heading.axis = large ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    _title.font = SGTitleFont();
    _title.text = SGL(_swatches.title);
    _name.font = SGTitleFont();
    _name.textColor = SGGrey();
    _name.textAlignment = large ? NSTextAlignmentNatural : NSTextAlignmentRight;
    _name.text = chosen == last ? hex : SGL(_swatches.names[(NSUInteger)chosen]);
    for (NSInteger i = 0; i <= last; i++) {
        UIButton *button = _circles[(NSUInteger)i];
        UIColor *fill = i == last ? nil : SGColorRGB(_swatches.color(i));
        [button setImage:circle(fill, SGColorRGB(customRGB), i == chosen) forState:UIControlStateNormal];
        button.selected = i == chosen;
        button.accessibilityValue = i == last && i == chosen ? hex : nil;
    }
}

- (void)tapped:(UIButton *)button {
    __weak typeof(self) weakSelf = self;
    void (^redraw)(void) = ^{
        [weakSelf show];
        if (weakSelf.changed) weakSelf.changed();
    };
    if (button.tag == (NSInteger)_circles.count - 1) {
        _swatches.pickCustom(redraw);
        return;
    }
    _swatches.pick(button.tag);
    redraw();
}

@end

UITableViewCell *SGSwatchCellFor(UITableView *table, SGSwatches *swatches) {
    NSString *identifier = [@"spotifySwatches." stringByAppendingString:swatches.title];
    SGSwatchCell *cell = [table dequeueReusableCellWithIdentifier:identifier]
        ?: [[SGSwatchCell alloc] initWithSwatches:swatches reuseIdentifier:identifier];
    cell.swatches = swatches;
    cell.backgroundColor = SGCardBackground();
    SGSeparatorFrom(cell, 16);
    // The other rows' switches wear the accent: they are read again, this one stays for VoiceOver to stay on.
    __weak UITableView *weakTable = table;
    __weak SGSwatchCell *weakCell = cell;
    cell.changed = !swatches.recolorsPage ? nil : ^{
        NSMutableArray<NSIndexPath *> *others = [weakTable.indexPathsForVisibleRows mutableCopy];
        NSIndexPath *own = weakCell ? [weakTable indexPathForCell:weakCell] : nil;
        if (own) [others removeObject:own];
        [weakTable reloadRowsAtIndexPaths:others withRowAnimation:UITableViewRowAnimationNone];
    };
    [cell show];
    return cell;
}
