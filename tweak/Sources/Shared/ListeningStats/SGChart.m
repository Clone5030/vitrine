#import "Settings/SGPageStyle.h"
#import "SGChart.h"

static const CGFloat kSide = 16;

UIFont *SGChartLabelFont(void) { return SGCappedFont(SGSubtitleFont(), 15); }

UIColor *SGChartRest(void) { return [UIColor colorWithWhite:UIAccessibilityDarkerSystemColorsEnabled() ? 0.6 : 0.42 alpha:1]; }

@interface SGChartPlot () <UIGestureRecognizerDelegate>
@end

@implementation SGChartPlot {
    UIPanGestureRecognizer *_drag;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentMode = UIViewContentModeRedraw;
    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]];
    _drag = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragged:)];
    _drag.maximumNumberOfTouches = 1;
    _drag.delegate = self;
    [self addGestureRecognizer:_drag];
    return self;
}

- (void)touchedAt:(CGPoint)at tap:(BOOL)tap {}

- (void)tapped:(UITapGestureRecognizer *)tap { [self touchedAt:[tap locationInView:self] tap:YES]; }

- (void)dragged:(UIPanGestureRecognizer *)drag {
    if (drag.state == UIGestureRecognizerStateBegan || drag.state == UIGestureRecognizerStateChanged) [self touchedAt:[drag locationInView:self] tap:NO];
}

// Sideways only: up and down is the page's. UIKit asks the touched view for the recognizers of the views around it too,
// the page's scrolling among them.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (recognizer != _drag) return YES;
    CGPoint speed = [_drag velocityInView:self];
    return fabs(speed.x) > fabs(speed.y);
}

// iOS 26 goes back from a drag that starts anywhere on the page; from one on the chart it does not. The one from the
// screen's edge still does.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    return [other isKindOfClass:UIPanGestureRecognizer.class] && ![other isKindOfClass:UIScreenEdgePanGestureRecognizer.class]
        && ![other.view isKindOfClass:UIScrollView.class];
}

@end

@implementation SGChartCell

- (instancetype)initWithPlot:(SGChartPlot *)plot height:(CGFloat)height {
    if (!(self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil])) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.backgroundColor = SGCardBackground();
    _name = [UILabel new];
    _name.textColor = UIColor.whiteColor;
    _readout = [UILabel new];
    _readout.textColor = SGGrey();
    _readout.numberOfLines = 2;
    _name.isAccessibilityElement = _readout.isAccessibilityElement = NO;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_name, _readout, plot]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 2;
    [stack setCustomSpacing:12 afterView:_readout];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:stack];
    NSLayoutConstraint *foot = [stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-11];
    foot.priority = UILayoutPriorityRequired - 1;   // against the height the table gives a cell before it has measured it
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:11],
        [stack.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:kSide],
        [stack.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-kSide],
        foot,
        [plot.heightAnchor constraintEqualToConstant:height],
    ]];
    [self fitText];
    return self;
}

- (void)fitText {
    _name.font = SGTitleFont();
    _readout.font = SGSubtitleFont();
}

@end
