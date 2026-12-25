// A light gray music player: a panel with a round dot matrix screen and a ring of progress, and one with real keys, a
// volume slider and three more keys.
#import "SkinStyles.h"
#import "SkinTextures.h"
#import "Redesigned/Player/Player.h"

#define kBody [UIColor colorWithWhite:0.905 alpha:1]
#define kPanel [UIColor colorWithWhite:0.925 alpha:1]
#define kKey [UIColor colorWithWhite:0.965 alpha:1]
#define kInk [UIColor colorWithWhite:0.09 alpha:1]
#define kSoftInk [UIColor colorWithWhite:0.32 alpha:1]
#define kGroove [UIColor colorWithWhite:0.77 alpha:1]
#define kEdge [UIColor colorWithWhite:0.36 alpha:1]
#define kRed [UIColor colorWithRed:0.80 green:0.13 blue:0.12 alpha:1]
static const CGFloat kRing = 354, kScreen = 300;
static const NSInteger kLamps = 54;

static UIFont *mono(CGFloat size, CGFloat most, UIFontWeight weight) { return [UIFont monospacedSystemFontOfSize:SGRSkinTextSize(size, most) weight:weight]; }

@implementation SGRSkinHandheld {
    UIView *_upper, *_lower, *_led, *_bezel;
    UIImageView *_screen;
    NSArray<UIImageView *> *_screws;
    UIControl *_volume;
    CGSize _drawn;
}

static UIView *panel(void) {
    UIView *view = [UIView new];
    view.backgroundColor = kPanel;
    view.layer.borderColor = kEdge.CGColor;
    view.layer.borderWidth = 1;
    view.layer.cornerCurve = kCACornerCurveContinuous;
    // Light from above catches the edge just inside the outline.
    CALayer *lit = [CALayer layer];
    lit.borderColor = UIColor.whiteColor.CGColor;
    lit.borderWidth = 1.5;
    lit.cornerCurve = kCACornerCurveContinuous;
    [view.layer addSublayer:lit];
    return view;
}

- (void)build {
    self.backgroundColor = kBody;
    _upper = panel();
    _lower = panel();
    _bezel = [UIView new];
    _bezel.backgroundColor = [UIColor colorWithWhite:0.86 alpha:1];
    _bezel.layer.borderColor = UIColor.whiteColor.CGColor;
    _bezel.layer.borderWidth = 4;
    _bezel.layer.shadowOpacity = 0.3;
    _bezel.layer.shadowRadius = 2;
    _bezel.layer.shadowOffset = CGSizeMake(0, 1);
    _screen = [UIImageView new];
    _led = [UIView new];
    _led.backgroundColor = kRed;
    _screws = @[[UIImageView new], [UIImageView new]];
    NSInteger at = 0;
    for (UIView *view in @[_upper, _lower, _bezel, _screen, _led, _screws[0], _screws[1]]) [self insertSubview:view atIndex:at++];

    self.title.textColor = self.elapsed.textColor = self.remaining.textColor = kInk;
    self.artist.textColor = kSoftInk;
    for (UILabel *line in self.lines) line.alpha = 0, line.isAccessibilityElement = NO;   // nor has this one

    for (SGRSkinButton *key in @[self.close, self.more, self.like, self.previous, self.play, self.next, self.lyrics, self.device, self.queue]) {
        key.plateColor = kKey;
        key.ink = kInk;
        key.borderColor = [UIColor colorWithWhite:0.72 alpha:1];
        key.borderWidth = 0.5;
        key.shadow = 2.5;
        key.glyphSize = 17;
    }
    for (SGRSkinButton *key in @[self.previous, self.play, self.next, self.lyrics, self.device, self.queue]) key.corner = 11;
    self.like.ink = kRed;
    self.previous.glyphSize = self.next.glyphSize = 22;
    self.play.plateColor = kInk;
    self.play.borderColor = UIColor.blackColor;
    self.play.ink = UIColor.whiteColor;
    self.play.glyphSize = 25;
    self.device.symbol = @"hifispeaker.fill";

    SGRSkinProgress *progress = self.progress;
    progress.trackColor = kGroove;
    progress.fillColor = kInk;
    // From the lower left over the top to the lower right, open at the foot.
    progress.point = ^CGPoint(CGFloat share, CGRect bounds) {
        CGFloat angle = (129.5 + 281 * share) * M_PI / 180, radius = bounds.size.width / 2;
        return CGPointMake(CGRectGetMidX(bounds) + cos(angle) * radius, CGRectGetMidY(bounds) + sin(angle) * radius);
    };
    progress.markColor = UIColor.blackColor;
    progress.markAlpha = 0.3;
    progress.markContrastAlpha = 0.5;
    CALayer *knob = progress.knob;
    knob.backgroundColor = UIColor.whiteColor.CGColor;
    knob.shadowOpacity = 0.4;
    knob.shadowRadius = 2;
    knob.shadowOffset = CGSizeMake(0, 1);
    if (SGRPlayerVolumeOn()) {
        _volume = SGRPlayerVolumeRowInked(kInk, kGroove);
        [self addSubview:_volume];
    }
}

- (void)place {
    CGFloat unit = self.unit, less = self.less, top = self.top;
    CGFloat share = (440 - less - top) / 440, middle = 63 + top + 232 * share;
    _upper.frame = [self x:9 y:63 + top w:422 h:440 - less - top];
    _lower.frame = [self x:9 y:513 - less w:422 h:424];
    for (UIView *view in @[_upper, _lower]) {
        view.layer.cornerRadius = 20 * unit;
        CALayer *lit = view.layer.sublayers.firstObject;
        lit.frame = CGRectInset(view.bounds, 1, 1);
        lit.cornerRadius = 19 * unit;
    }
    [self put:self.close x:46 y:100 + top w:48 h:48];
    [self put:self.more x:394 y:100 + top w:48 h:48];
    [self put:_led x:349 y:100 + top w:8 h:8];
    _led.layer.cornerRadius = _led.bounds.size.width / 2;
    [self put:_bezel x:220 y:middle w:(kScreen + 18) * share h:(kScreen + 18) * share];
    _bezel.layer.cornerRadius = _bezel.bounds.size.width / 2;
    _bezel.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:_bezel.bounds].CGPath;
    [self put:_screen x:220 y:middle w:kScreen * share h:kScreen * share];
    [self put:self.progress x:220 y:middle w:kRing * share h:kRing * share];
    self.progress.lineWidth = 9 * unit;
    CALayer *knob = self.progress.knob;
    knob.bounds = CGRectMake(0, 0, 27 * unit, 27 * unit);
    knob.cornerRadius = 13.5 * unit;
    knob.shadowPath = [UIBezierPath bezierPathWithOvalInRect:knob.bounds].CGPath;
    [self put:_screws[0] x:25 y:488 - less w:15 h:15];
    [self put:_screws[1] x:415 y:488 - less w:15 h:15];
    UIFont *times = mono(15 * unit, 1.3, UIFontWeightSemibold);
    [self line:self.elapsed font:times x:43 y:483 - less w:90];
    [self line:self.remaining font:times x:397 y:483 - less w:-90];
    [self chorusAt:483 - less above:22 below:20];

    [self titleFont:mono(27 * unit, 1.1, UIFontWeightBold) kern:-0.02 x:29 bottom:570 - less w:312 most:48];
    [self line:self.artist font:mono(17 * unit, 1.2, UIFontWeightMedium) x:29 y:586 - less w:312];
    [self put:self.like x:385 y:563 - less w:54 h:54];
    [self put:self.previous x:79 y:690 - less w:110 h:82];
    [self put:self.play x:220 y:690 - less w:150 h:82];
    [self put:self.next x:361 y:690 - less w:110 h:82];
    if (_volume) [self put:_volume x:220 y:800 - less w:378 h:44];
    [self put:self.lyrics x:86 y:894 - less w:124 h:50];
    [self put:self.device x:220 y:894 - less w:124 h:50];
    [self put:self.queue x:354 y:894 - less w:124 h:50];
    // The name stands between the key and the plate's edge, so the plate is a little longer with one.
    if ([self nameDevice:mono(11 * unit, 1.1, UIFontWeightRegular) color:[self.elapsed.textColor colorWithAlphaComponent:0.65] x:220 top:922 - less w:300])
        _lower.frame = [self x:9 y:513 - less w:422 h:428];

    if (!CGSizeEqualToSize(_drawn, _screen.bounds.size)) {
        _drawn = _screen.bounds.size;
        static char kScrew;
        CGFloat side = 15 * unit, scale = self.traitCollection.displayScale;
        __weak SGRSkinHandheld *weakSelf = self;
        SGRSkinDraw(self, &kScrew, [NSString stringWithFormat:@"screw %.1f", side], ^UIImage *{ return SGRTextureScrew(side, scale); }, ^(UIImage *image) {
            SGRSkinHandheld *skin = weakSelf;
            if (skin) skin->_screws[0].image = skin->_screws[1].image = image;
        });
        [self showCover:NO];
    }
}

- (void)showCover:(BOOL)animated {
    static char kLamp;
    UIImage *cover = self.cover;
    CGFloat side = _drawn.width, scale = self.traitCollection.displayScale;
    if (!cover || side <= 0) return;
    __weak SGRSkinHandheld *weakSelf = self;
    SGRSkinDraw(self, &kLamp, [NSString stringWithFormat:@"lamps %@ %.0f", self.coverKey, side], ^UIImage *{ return SGRTextureLamps(cover, side, scale, kLamps); }, ^(UIImage *image) {
        SGRSkinHandheld *skin = weakSelf;
        if (skin) [skin put:skin->_screen image:image animated:animated];
    });
}
@end
