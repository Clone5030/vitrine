// Device name (the Player page, off until switched on): the name of what the sound goes to, small, under the player's
// device button, as the Music app writes it. Only for something else than the phone: SGRPlayerRouteName has the name of
// headphones, a speaker or a car from the audio session, of another device from Spotify's own button, and none for the
// phone's speaker. One line, cut at its end; it never scrolls, which would draw the whole player again and again.
//
// In the footer row the name hangs out under the row's view, over the home indicator. The row's glyphs stay where they
// are, and SGRFooterReach (PlayerFooter.x) hands it the touches out there. The landscape player has a name of its own,
// always shown (PlayerLandscape.x). Main thread only.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Player.h"

// From the glyph's middle to the name's top, and what a name leaves free beside the glyphs next to it.
static const CGFloat kUnderGlyph = 16, kBesideGlyph = 14;
static const CGFloat kTouchBelow = 8, kTouchSide = 12, kNeighbourTouch = 22;
// More of the row than this under the glyph's middle is Spotify's AI prompt bar (Labs > Agent button), not the row's own room.
static const CGFloat kRowBelowGlyph = 44;

@interface SGRDeviceName ()
@property (nonatomic) CGFloat touchInset;   // of a long name, on each side
- (void)setCovered:(BOOL)covered;
@end

@implementation SGRDeviceName {
    UILabel *_label;
    BOOL _covered;   // something of Spotify's stands where the name would
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _label = [UILabel new];
    _label.textAlignment = NSTextAlignmentCenter;
    _label.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:_label];
    self.accessibilityElementsHidden = YES;   // the device button above it says the name
    [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh) name:SGRPlayerRouteDidChangeNotification object:nil];
    [self refresh];
    return self;
}

- (UIFont *)font { return _label.font; }
- (void)setFont:(UIFont *)font { if (![_label.font isEqual:font]) _label.font = font; }
- (UIColor *)textColor { return _label.textColor; }
- (void)setTextColor:(UIColor *)color { if (![_label.textColor isEqual:color]) _label.textColor = color; }

- (void)refresh {
    NSString *name = !_covered && SGHidden(SGRKeyPlayerDeviceName) ? SGRPlayerRouteName() : nil;
    if (name != _label.text && ![name isEqualToString:_label.text]) _label.text = name;
    if (self.hidden == !name.length) return;
    self.hidden = !name.length;
    [self.superview setNeedsLayout];   // Handheld makes room for it
}

- (void)setCovered:(BOOL)covered {
    _covered = covered;
    [self refresh];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _label.frame = CGRectMake(0, 0, self.bounds.size.width, ceil(_label.font.lineHeight));
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    _label.alpha = highlighted ? 0.5 : 1;
}

// Around the words only: the glyphs beside the device button have their touches down there.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat width = MIN(_label.intrinsicContentSize.width + 2 * kTouchSide, self.bounds.size.width - 2 * _touchInset);
    return CGRectContainsPoint(CGRectInset(self.bounds, (self.bounds.size.width - width) / 2, 0), point);
}

- (void)tapped { SGRPlayerOpenConnect(); }
@end

static char kNameKey;
static __weak UIView *sg_row;

SGRDeviceName *SGRPlayerDeviceNameIn(UIView *row) {
    return objc_getAssociatedObject(row, &kNameKey);
}

void SGRPlayerPlaceDeviceName(UIView *row, UIView *glyph, CGFloat spacing) {
    sg_row = row;
    SGRDeviceName *name = SGRPlayerDeviceNameIn(row);
    if (!glyph || (!name && !SGHidden(SGRKeyPlayerDeviceName))) return;
    if (!name) {
        name = [SGRDeviceName new];
        name.accessibilityIdentifier = @"vitrine-player-device-name";
        objc_setAssociatedObject(row, &kNameKey, name, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (row.subviews.lastObject != name) [row addSubview:name];
    name.font = SGRFont(UIFontTextStyleCaption1, UIFontWeightMedium, UIContentSizeCategoryExtraLarge);
    name.textColor = SGRSecondary();
    CGPoint middle = [glyph convertPoint:CGPointMake(CGRectGetMidX(glyph.bounds), CGRectGetMidY(glyph.bounds)) toView:row];
    CGFloat width = 2 * (spacing - kBesideGlyph);
    CGRect frame = CGRectMake(round(middle.x - width / 2), round(middle.y + kUnderGlyph), width, ceil(name.font.lineHeight) + kTouchBelow);
    if (!CGRectEqualToRect(name.frame, frame)) name.frame = frame;
    name.touchInset = kNeighbourTouch - kBesideGlyph;
    [name setCovered:CGRectGetMaxY(row.bounds) - middle.y > kRowBelowGlyph];
}

void SGRPlayerDeviceNameChanged(void) {
    [NSNotificationCenter.defaultCenter postNotificationName:SGRPlayerRouteDidChangeNotification object:nil];
    [sg_row setNeedsLayout];   // none was made while it was off
}
