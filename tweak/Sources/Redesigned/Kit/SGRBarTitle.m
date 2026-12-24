#import "Core/SGCore.h"
#import "SGRBarTitle.h"
#import "SGRActionRow.h"
#import "SGRField.h"
#import "SGRHeaderInfo.h"
#import "SGRPass.h"
#import "SGRSideways.h"
#import "SGRTokens.h"

static const CGFloat kShadeUnder = 44;   // how far under the buttons the shade is clear
static const CGFloat kShadeOverTabs = 6;   // the same over tabs pinned there, which start that far down
static const CGFloat kGap = 12;          // between the name and a button
static const CGFloat kStep = 0.01;
// Sideways a header starts level with the buttons, its title between them: the bar begins as that leaves by the top of
// the screen instead, as if the buttons ended here.
static const CGFloat kSidewaysBar = 32;

static char kTitleKey, kFollowKey, kStandInKey;

UIView *SGRBarTitleStandIn(UINavigationItem *item) {
    return objc_getAssociatedObject(item, &kStandInKey);
}

static CGFloat share(CGFloat value) {
    return MAX(0, MIN(1, value));
}

CGFloat SGRBarShadeAlpha(CGFloat bottom, CGFloat bar) {
    return share((bar + 18 - bottom) / 26);
}

CGFloat SGRBarTitleAlpha(CGFloat bottom, CGFloat bar) {
    return share((bar - 8 - bottom) / 24);
}

@interface SGRBarShade : UIView
@end
@implementation SGRBarShade
+ (Class)layerClass { return CAGradientLayer.class; }
@end

@interface SGRBarTitleView : UIView
@property (nonatomic, weak) SGRHeaderInfo *info;
@property (nonatomic, weak) UIScrollView *list;
@property (nonatomic) BOOL tabs;
@end

@implementation SGRBarTitleView {
    SGRBarShade *_shade;
    UILabel *_name;
    UIColor *_color;
    UIContentSizeCategory _size;
    BOOL _bold;
    CGFloat _bar;   // the pinned buttons' lower edge
    __weak UIViewController *_controller;   // the page's, on the navigation stack
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _shade = [SGRBarShade new];
    _shade.alpha = 0;
    [self addSubview:_shade];
    _name = [UILabel new];
    _name.textColor = SGRPrimary();
    _name.textAlignment = NSTextAlignmentCenter;
    _name.accessibilityTraits = UIAccessibilityTraitHeader;
    _name.alpha = 0;
    [self addSubview:_name];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(sgr_fieldChanged:) name:SGRFieldColorChangedNotification object:nil];
    return self;
}

// What has gone away under the shade cannot be tapped through it, as under any bar. The pinned buttons are over this view.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return _shade.alpha == 1 && point.y < _bar;
}

- (void)sgr_fieldChanged:(NSNotification *)note {
    SGRArtworkField *field = note.object;
    if (field.superview == self.superview) [self sgr_takeColor:field.fieldColor];
}

- (void)sgr_takeColor:(UIColor *)color {
    if (!color || [color isEqual:_color]) return;
    // The field crosses over to its new color, and the shade with it.
    if (_color && self.window && _shade.alpha > 0) {
        CATransition *fade = [CATransition animation];
        fade.duration = SGRCrossfade;
        [_shade.layer addAnimation:fade forKey:@"color"];
    }
    _color = color;
    ((CAGradientLayer *)_shade.layer).colors = @[(id)color.CGColor, (id)color.CGColor, (id)[color colorWithAlphaComponent:0].CGColor];
}

// Over all the page holds but the pinned buttons and the veil of a page still waiting for its cover.
- (void)sgr_keepUnderButtons {
    UIView *page = self.superview;
    NSArray<UIView *> *subviews = page.subviews;
    for (NSUInteger i = subviews.count; i-- > 0;) {
        UIView *sub = subviews[i];
        if (sub == self || [sub isKindOfClass:SGRMirrorButton.class] || SGClassNamed(sub.class, @"SGRFieldVeil")) continue;
        // Moved only when out of place: a move lays the page out again.
        if (subviews.lastObject != sub && subviews[i + 1] == self) return;
        [page insertSubview:self aboveSubview:sub];
        // What Spotify added last was over the buttons too, and they have to stay over this.
        for (NSUInteger j = 0; j < i; j++) {
            if ([subviews[j] isKindOfClass:SGRMirrorButton.class]) [page bringSubviewToFront:subviews[j]];
        }
        return;
    }
}

// Spotify also gives the page's navigation item the name once its header has gone by, and UIKit's bar shows it over the
// page. An empty title view stands in that bar's place for it; the item keeps its title, for the next page's Back.
// Spotify 9.2.10 takes the title view away again past the header; the item gets this one back as it does
// (SGRBarTitleItem.x).
- (void)sgr_quietNavigationBar {
    if (!_controller) {
        UIResponder *up = self.superview;
        while (up && !([up isKindOfClass:UIViewController.class] && [((UIViewController *)up).parentViewController isKindOfClass:UINavigationController.class]))
            up = up.nextResponder;
        _controller = (UIViewController *)up;
    }
    UINavigationItem *item = _controller.navigationItem;
    if (!item || SGRBarTitleStandIn(item)) return;
    objc_setAssociatedObject(item, &kStandInKey, [UIView new], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    item.titleView = SGRBarTitleStandIn(item);
}

- (void)sgr_place {
    UIView *page = self.superview;
    [self sgr_keepUnderButtons];
    // Level with the buttons, wherever this phone, a sheet or a turn has them, and as far in from both sides as the
    // row of them that reaches furthest, so the name is in the middle of the page, or of what an iPhone Duo's side leaves.
    CGRect room = UIEdgeInsetsInsetRect(page.bounds, SGRSideInsets(page));
    CGFloat width = page.bounds.size.width, top = CGFLOAT_MAX, inset = 0;
    for (UIView *sub in page.subviews) {
        if (![sub isKindOfClass:SGRMirrorButton.class] || CGRectIsEmpty(sub.frame)) continue;
        top = MIN(top, CGRectGetMinY(sub.frame));
        if (sub.hidden) continue;
        inset = MAX(inset, CGRectGetMidX(sub.frame) < CGRectGetMidX(room) ? CGRectGetMaxX(sub.frame) - CGRectGetMinX(room)
                                                                          : CGRectGetMaxX(room) - CGRectGetMinX(sub.frame));
    }
    if (top == CGFLOAT_MAX) return;
    _bar = top + SGRGlassCircleSize;
    CGFloat under = self.tabs ? kShadeOverTabs : kShadeUnder;
    CGRect frame = CGRectMake(0, 0, width, _bar + under);
    if (!CGRectEqualToRect(self.frame, frame)) self.frame = frame;
    if (!CGRectEqualToRect(_shade.frame, self.bounds)) {
        _shade.frame = self.bounds;
        ((CAGradientLayer *)_shade.layer).locations = @[@0, @(_bar / (_bar + under)), @1];
    }
    // Back is Spotify's, of the same size in the same place as ⋯ across from it.
    inset = MAX(inset, SGRSideMargin + SGRGlassCircleSize) + kGap;
    CGRect name = CGRectMake(CGRectGetMinX(room) + inset, top, MAX(0, room.size.width - 2 * inset), SGRGlassCircleSize);
    if (!CGRectEqualToRect(_name.frame, name)) _name.frame = name;
    // An artist's header has a pass on every step of a scroll, so the font is asked for only when it can be another.
    UIContentSizeCategory size = UIApplication.sharedApplication.preferredContentSizeCategory;
    BOOL bold = UIAccessibilityIsBoldTextEnabled();
    if (![size isEqualToString:_size] || bold != _bold) {
        _size = size;
        _bold = bold;
        _name.font = SGRFont(UIFontTextStyleHeadline, UIFontWeightSemibold, UIContentSizeCategoryExtraLarge);
    }
    NSString *text = self.info.titleText;
    if (text != _name.text && ![text isEqualToString:_name.text]) _name.text = text;
    if (text.length) [self sgr_quietNavigationBar];
    if (!_color) {
        for (UIView *sub in page.subviews) {
            if ([sub isKindOfClass:SGRArtworkField.class]) [self sgr_takeColor:((SGRArtworkField *)sub).fieldColor];
        }
    }
}

// Spotify fades an album's whole header as it goes up, and the title was half gone before it reached the bar. At rest its
// alpha is its own, as while the page loads.
- (void)sgr_keepTitleWhole {
    UIScrollView *list = self.list;
    // A playlist's header is beside its list, not in it, and is not faded.
    if (list.contentOffset.y + list.adjustedContentInset.top < 1 || ![self.info isDescendantOfView:list]) return;
    for (UIView *v = self.info.superview; v && v != list; v = v.superview) {
        if (v.alpha < 1) v.alpha = 1;
    }
}

// A step of the scroll, in the layout of the frame it is drawn in: by then Spotify has moved the header, which on a
// playlist comes after the list has told of its offset. This view is laid out after it, being above it on the page.
- (void)layoutSubviews {
    [super layoutSubviews];
    SGRHeaderInfo *info = self.info;
    if (!_bar || ![info isDescendantOfView:self.superview]) return;
    [self sgr_keepTitleWhole];
    CGFloat bottom = [info titleBottomIn:self];
    if (isnan(bottom)) return;
    CGFloat bar = SGRSideways(self) ? kSidewaysBar : _bar;
    CGFloat shade = SGRBarShadeAlpha(bottom, bar), name = SGRBarTitleAlpha(bottom, bar);
    if (fabs(_shade.alpha - shade) > kStep || (_shade.alpha != shade && (shade == 0 || shade == 1))) _shade.alpha = shade;
    if (fabs(_name.alpha - name) > kStep || (_name.alpha != name && (name == 0 || name == 1))) _name.alpha = name;
}
@end

void SGRBarTitleReplace(UIView *bar) {
    BOOL ours = NO;
    for (UIView *v = bar.superview; v && !ours; v = v.superview) ours = objc_getAssociatedObject(v, &kTitleKey) != nil;
    if (!ours) return;
    for (UIView *sub in bar.subviews) {
        // Spotify hides and fades the label as the page scrolls; an empty mask outlasts both.
        // So does the dark gradient of its own glass, which comes in a plain view (9.1.90).
        BOOL name = SGClassNamed(sub.class, @"SPTEncoreLabel");
        if (sub.layer.mask || !(name || SGClassNamed(sub.subviews.firstObject.class, @"GradientView"))) continue;
        sub.layer.mask = [CALayer layer];
        sub.accessibilityElementsHidden = YES;
    }
}

void SGRBarTitleFollow(UIView *page, SGRHeaderInfo *info, UIScrollView *list, BOOL tabs) {
    if (SGBelowiOS26() || !page || !info) return;
    SGRBarTitleView *title = objc_getAssociatedObject(page, &kTitleKey);
    if (!title) {
        title = [[SGRBarTitleView alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(page, &kTitleKey, title, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [page addSubview:title];
        // Its own passes ask again (the callers' hooks); one before this has already gone by.
        SGForEachView(page, ^(UIView *v) {
            if (SGClassNamed(v.class, @"HeaderNavigationBar")) SGRBarTitleReplace(v);
        });
    }
    title.info = info;
    title.list = list;
    title.tabs = tabs;
    [title sgr_place];
    [title setNeedsLayout];
    __weak SGRBarTitleView *weakTitle = title;
    SGRFollowOffset(list, &kFollowKey, ^(UIScrollView *scroll) { [weakTitle setNeedsLayout]; });
}
