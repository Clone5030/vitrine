#import <CoreText/SFNTLayoutTypes.h>
#import "Core/SGCore.h"
#import "PanelParts.h"

static const CGFloat kNameTop = 4, kNameHeight = 24, kSliderHeight = 36, kValueWidth = 44;

UIColor *SGPanelPrimary(void) {
    return UIColor.whiteColor;
}

UIColor *SGPanelSecondary(void) {
    return [UIColor colorWithWhite:1 alpha:UIAccessibilityDarkerSystemColorsEnabled() ? 0.80 : 0.65];
}

UIFont *SGPanelFont(UIFontTextStyle style, UIFontWeight weight, UIContentSizeCategory largest) {
    UIContentSizeCategory current = UIApplication.sharedApplication.preferredContentSizeCategory;
    if (UIContentSizeCategoryCompareToCategory(current, largest) == NSOrderedDescending) current = largest;
    UITraitCollection *traits = [UITraitCollection traitCollectionWithPreferredContentSizeCategory:current];
    CGFloat size = [UIFont preferredFontForTextStyle:style compatibleWithTraitCollection:traits].pointSize;
    return [UIFont systemFontOfSize:size weight:weight];
}

UIFont *SGPanelDigits(UIFont *base) {
    NSArray *features = @[@{UIFontFeatureTypeIdentifierKey: @(kNumberSpacingType), UIFontFeatureSelectorIdentifierKey: @(kMonospacedNumbersSelector)}];
    UIFontDescriptor *descriptor = [base.fontDescriptor fontDescriptorByAddingAttributes:@{UIFontDescriptorFeatureSettingsAttribute: features}];
    return [UIFont fontWithDescriptor:descriptor size:base.pointSize];
}

UILabel *SGPanelLabel(UIFont *font, UIColor *color) {
    UILabel *label = [UILabel new];
    label.font = font;
    label.textColor = color;
    label.adjustsFontForContentSizeCategory = NO;
    return label;
}

UIImage *SGPanelSymbol(NSString *name, CGFloat size, UIImageSymbolWeight weight, UIColor *color) {
    UIImage *symbol = [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size weight:weight]];
    return [symbol imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
}

void SGPanelMirror(UIView *row, CGFloat width) {
    for (UIView *view in row.subviews) view.center = CGPointMake(width - view.center.x, view.center.y);
}

// At 16pt the letters of the first line still stood 13pt under the edge of the mod's glass, closer than the side margin
// under the popover's large corners.
CGFloat SGPanelTop(void) {
    return SGBelowiOS26() ? 3 * SGPanelGrid : SGPanelGrid;
}

@implementation SGStepSlider
- (void)moveBySteps:(float)steps {
    if (!self.enabled) return;
    self.value = (roundf(self.value / self.step) + steps) * self.step;
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}
- (void)accessibilityIncrement { [self moveBySteps:1]; }
- (void)accessibilityDecrement { [self moveBySteps:-1]; }
@end

// A glyph centered in a box of one size, so all sliders' tracks start and end at the same x.
static UIImage *endImage(NSString *name, CGFloat size) {
    UIImage *glyph = SGPanelSymbol(name, size, UIImageSymbolWeightMedium, SGPanelSecondary());
    CGSize box = CGSizeMake(24, 24);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:box] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [glyph drawAtPoint:CGPointMake((box.width - glyph.size.width) / 2, (box.height - glyph.size.height) / 2)];
    }];
}

@implementation SGPanelSlider {
    UIView *_tick;
    float _normal;
}

- (instancetype)initWithName:(NSString *)name min:(float)min max:(float)max normal:(float)normal step:(float)step
                    minImage:(NSString *)minImage maxImage:(NSString *)maxImage largest:(UIContentSizeCategory)largest {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _name = SGPanelLabel(SGPanelFont(UIFontTextStyleSubheadline, UIFontWeightRegular, largest), SGPanelSecondary());
    _name.text = name;

    _value = [UIButton buttonWithType:UIButtonTypeSystem];
    _value.titleLabel.font = SGPanelDigits(SGPanelFont(UIFontTextStyleSubheadline, UIFontWeightSemibold, largest));
    _value.titleLabel.adjustsFontSizeToFitWidth = YES;
    _value.titleLabel.minimumScaleFactor = 0.6;
    _value.tintColor = SGPanelPrimary();
    [_value setTitleColor:SGPanelPrimary() forState:UIControlStateNormal];
    [_value setTitleColor:[SGPanelPrimary() colorWithAlphaComponent:0.4] forState:UIControlStateHighlighted];
    [_value setTitleColor:SGPanelPrimary() forState:UIControlStateDisabled];
    _value.contentHorizontalAlignment = UIControlContentHorizontalAlignmentTrailing;
    _value.accessibilityHint = SGL(@"Resets it");

    _slider = [SGStepSlider new];
    _slider.step = step;
    _slider.minimumValue = min;
    _slider.maximumValue = max;
    UIColor *track = [UIColor colorWithWhite:1 alpha:0.2];
    _slider.minimumTrackTintColor = track;
    _slider.maximumTrackTintColor = track;
    _slider.minimumValueImage = endImage(minImage, 13);
    _slider.maximumValueImage = endImage(maxImage, 17);
    _slider.accessibilityLabel = name;
    _normal = normal;
    _tick = [UIView new];
    _tick.backgroundColor = SGPanelSecondary();
    _tick.layer.cornerRadius = 1;
    _tick.userInteractionEnabled = NO;
    _tick.hidden = normal == min || normal == max;
    [_slider insertSubview:_tick atIndex:0];
    for (UIView *view in @[_name, _value, _slider]) [self addSubview:view];
    return self;
}

- (CGFloat)nameHeight {
    return MAX(kNameHeight, ceil(_name.font.lineHeight));
}

- (CGFloat)height {
    return kNameTop + [self nameHeight] + 2 + kSliderHeight + 6;
}

- (void)showValue:(NSString *)text {
    [UIView performWithoutAnimation:^{
        [self->_value setTitle:text forState:UIControlStateNormal];
        [self->_value layoutIfNeeded];
    }];
    _value.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", _name.text, text];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, inner = width - 2 * SGPanelSide, line = [self nameHeight];
    CGFloat name = MIN(ceil([_name sizeThatFits:CGSizeZero].width), inner * 0.6);
    _name.frame = CGRectMake(SGPanelSide, kNameTop, name, line);
    // As wide as its text, so a tap beside it resets nothing, and taller than its line, for a finger.
    CGFloat value = MIN(MAX(kValueWidth, ceil([_value.titleLabel sizeThatFits:CGSizeZero].width)), inner - name - SGPanelGrid);
    _value.frame = CGRectMake(width - SGPanelSide - value, 0, value, kNameTop + line + 4);
    _slider.frame = CGRectMake(SGPanelSide, kNameTop + line + 2, inner, kSliderHeight);
    [_slider layoutIfNeeded];
    // The tick at the normal value's x on the track, found the way the thumb is placed.
    CGRect track = [_slider trackRectForBounds:_slider.bounds];
    CGRect thumb = [_slider thumbRectForBounds:_slider.bounds trackRect:track value:_normal];
    _tick.frame = CGRectMake(roundf(CGRectGetMidX(thumb)) - 1, CGRectGetMidY(track) - 6, 2, 12);
    [_slider sendSubviewToBack:_tick];
    // The redesign's thumb below iOS 26: a white capsule that swells into glass while it is dragged.
    if (SGRedesignedUI()) SGGlassThumbAttach(_slider, CGSizeMake(34, 22));
    if (self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) SGPanelMirror(self, width);
}

@end
