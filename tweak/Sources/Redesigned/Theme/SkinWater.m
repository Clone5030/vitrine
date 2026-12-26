// The cover sinking into deep water: light on the surface, beams, specks adrift, three lyrics lines and a wave for the
// progress. White on dark, the one style with a light status bar.
#import "SkinStyles.h"
#import "SkinTextures.h"

#define kShallow [UIColor colorWithRed:0.086 green:0.345 blue:0.400 alpha:1]
#define kMiddle [UIColor colorWithRed:0.031 green:0.196 blue:0.255 alpha:1]
#define kDeep [UIColor colorWithRed:0.004 green:0.063 blue:0.106 alpha:1]
static const CGFloat kCover = 470, kTile = 256, kWaves = 6, kWaveHeight = 8;

static UIFont *rounded(CGFloat size, CGFloat most, UIFontWeight weight) {
    UIFont *font = [UIFont systemFontOfSize:SGRSkinTextSize(size, most) weight:weight];
    // nil for a font the listener chose (Shared/Fonts/Fonts.x), which has no designs and stays as it is.
    UIFontDescriptor *round = [font.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
    return round ? [UIFont fontWithDescriptor:round size:0] : font;
}

@implementation SGRSkinWater {
    UIImageView *_sunk;
    CAGradientLayer *_water, *_depth;
    UIView *_adrift;   // everything that moves, held still through its layer
    CALayer *_surface, *_light, *_rays, *_specks;
    CGSize _drawn;
}

- (void)build {
    self.backgroundColor = kDeep;
    _water = [CAGradientLayer layer];
    _water.colors = @[(id)kShallow.CGColor, (id)kShallow.CGColor, (id)kMiddle.CGColor, (id)kDeep.CGColor];
    _sunk = [UIImageView new];
    _adrift = [UIView new];
    _adrift.userInteractionEnabled = NO;
    _adrift.clipsToBounds = YES;
    [self insertSubview:_sunk atIndex:0];
    [self insertSubview:_adrift atIndex:1];
    [self.layer insertSublayer:_water atIndex:0];
    // The cover and the light on it go under in the water's own color, which needs no mask on what moves. A shade at the
    // top keeps the status bar and the two buttons readable over a white cover.
    _depth = [CAGradientLayer layer];
    _depth.colors = @[(id)[kMiddle colorWithAlphaComponent:0.55].CGColor, (id)[kShallow colorWithAlphaComponent:0].CGColor,
                      (id)[kShallow colorWithAlphaComponent:0].CGColor, (id)[kShallow colorWithAlphaComponent:0.7].CGColor, (id)kShallow.CGColor];
    _depth.locations = @[@0, @0.36, @0.44, @0.78, @1];
    _light = [CALayer layer];
    _surface = [CALayer layer];   // cuts the light off where the cover ends
    _surface.masksToBounds = YES;
    [_surface addSublayer:_light];
    _rays = [CALayer layer];
    _specks = [CALayer layer];
    for (CALayer *layer in @[_surface, _depth, _rays, _specks]) [_adrift.layer addSublayer:layer];

    for (UILabel *label in @[self.title, self.artist, self.elapsed, self.remaining]) label.textColor = UIColor.whiteColor;
    for (UILabel *line in self.lines) line.textColor = UIColor.whiteColor;
    self.lines[0].alpha = self.lines[2].alpha = 0.7;
    self.artist.alpha = 0.88;

    UIColor *rim = [UIColor colorWithWhite:1 alpha:0.42], *pane = [UIColor colorWithWhite:1 alpha:0.2];
    for (SGRSkinButton *button in @[self.close, self.more, self.previous, self.next, self.play]) {
        button.plateColor = pane;
        button.borderColor = rim;
        button.borderWidth = 1;
    }
    self.play.plateColor = [UIColor colorWithWhite:1 alpha:0.32];
    self.close.plateColor = self.more.plateColor = [UIColor colorWithRed:0 green:0.22 blue:0.28 alpha:0.38];
    for (SGRSkinButton *button in @[self.close, self.more, self.previous, self.next, self.play, self.lyrics, self.device, self.queue]) {
        button.ink = UIColor.whiteColor;
        button.glyphSize = 19;
    }
    self.previous.glyphSize = self.next.glyphSize = 23;
    self.play.glyphSize = 34;
    self.like.plateColor = UIColor.whiteColor;
    self.like.ink = kDeep;
    self.device.symbol = @"hifispeaker";

    SGRSkinProgress *progress = self.progress;
    progress.trackColor = [UIColor colorWithWhite:1 alpha:0.38];
    progress.fillColor = UIColor.whiteColor;
    progress.point = ^CGPoint(CGFloat share, CGRect bounds) {
        CGFloat high = kWaveHeight * bounds.size.width / 391;
        return CGPointMake(share * bounds.size.width, CGRectGetMidY(bounds) - high * sin(share * kWaves * 2 * M_PI));
    };
    progress.markColor = UIColor.whiteColor;
    progress.markAlpha = 0.37;
    progress.markContrastAlpha = 0.6;
    progress.knob.backgroundColor = UIColor.whiteColor.CGColor;
}

- (void)place {
    CGFloat unit = self.unit, less = self.less, width = self.bounds.size.width, height = self.bounds.size.height;
    CGFloat cover = kCover - less;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _water.frame = _adrift.frame = self.bounds;
    _sunk.frame = [self x:0 y:0 w:440 h:cover];
    _surface.frame = _sunk.frame;
    _depth.frame = [self x:0 y:0 w:440 h:cover + 1];
    _water.locations = @[@0, @(cover * unit / height), @(cover * unit / height + 0.2), @0.94];
    [CATransaction commit];
    [self put:self.close x:46 y:93 + self.top w:48 h:48];
    [self put:self.more x:394 y:93 + self.top w:48 h:48];

    UIFont *words = rounded(23.5 * unit, 1.2, UIFontWeightBold);
    [self lines:self.lines font:words x:27 y:441 - less step:34 w:386];
    [self titleFont:rounded(32 * unit, 1.1, UIFontWeightHeavy) kern:-0.01 x:27 bottom:610 - less w:318 most:self.showsLines ? 74 : 150];
    [self line:self.artist font:rounded(19 * unit, 1.2, UIFontWeightSemibold) x:27 y:627 - less w:318];
    [self put:self.like x:388 y:606 - less w:54 h:54];

    [self put:self.progress x:220.5 y:683 - less w:391 h:24];
    self.progress.lineWidth = 4.5 * unit;
    self.progress.knob.bounds = CGRectMake(0, 0, 19 * unit, 19 * unit);
    self.progress.knob.cornerRadius = 9.5 * unit;
    UIFont *times = [UIFont monospacedDigitSystemFontOfSize:SGRSkinTextSize(14 * unit, 1.3) weight:UIFontWeightSemibold];
    [self line:self.elapsed font:times x:27 y:711 - less w:90];
    [self line:self.remaining font:times x:415 y:711 - less w:-90];
    [self chorusAt:711 - less above:15 below:18];

    [self put:self.play x:220 y:792 - less w:94 h:94];
    [self put:self.previous x:108 y:792 - less w:66 h:66];
    [self put:self.next x:332 y:792 - less w:66 h:66];
    [self put:self.lyrics x:67 y:897 - less w:52 h:48];
    [self put:self.device x:220 y:897 - less w:52 h:48];
    [self put:self.queue x:373 y:897 - less w:52 h:48];
    [self nameDevice:rounded(12 * unit, 1.2, UIFontWeightSemibold) color:UIColor.whiteColor x:220 top:914 - less w:240];

    if (CGSizeEqualToSize(_drawn, self.bounds.size)) return;
    _drawn = self.bounds.size;
    // Tiles past the edge they drift from, by the one tile they drift.
    CGFloat scale = self.traitCollection.displayScale;
    static char kWeb, kBeams, kSpecks;
    __weak SGRSkinWater *weakSelf = self;
    SGRSkinDraw(self, &kWeb, @"water web", ^UIImage *{ return SGRTextureCaustics(kTile); }, ^(UIImage *image) {
        SGRSkinWater *skin = weakSelf;
        if (skin) skin->_light.backgroundColor = [UIColor colorWithPatternImage:image].CGColor;
    });
    CGSize beams = CGSizeMake(round(width / 2), round(height / 2));
    SGRSkinDraw(self, &kBeams, [@"water rays " stringByAppendingString:NSStringFromCGSize(beams)], ^UIImage *{ return SGRTextureRays(beams); }, ^(UIImage *image) {
        SGRSkinWater *skin = weakSelf;
        if (skin) skin->_rays.contents = (id)image.CGImage;
    });
    CGFloat run = round(height * 0.6);
    CGSize sheet = CGSizeMake(width, run);
    SGRSkinDraw(self, &kSpecks, [@"water specks " stringByAppendingString:NSStringFromCGSize(sheet)], ^UIImage *{ return SGRTextureSpecks(sheet, scale); }, ^(UIImage *image) {
        SGRSkinWater *skin = weakSelf;
        if (skin) skin->_specks.backgroundColor = [UIColor colorWithPatternImage:image].CGColor;
    });
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _light.opacity = 0.42;
    _light.frame = CGRectMake(-kTile, -kTile, width + kTile, cover * unit + kTile);
    _rays.frame = CGRectMake(-24, 0, width + 48, height);
    _specks.frame = CGRectMake(0, height * 0.3, width, height * 0.7 + run);
    [CATransaction commit];
    SGRSkinLoop(_light, @"position", [NSValue valueWithCGPoint:CGPointMake(kTile, kTile)], 38, NO);
    SGRSkinLoop(_rays, @"position.x", @16, 13, YES);
    SGRSkinLoop(_specks, @"position.y", @(-run), 74, NO);
    [self showCover:NO];
}

- (void)showCover:(BOOL)animated {
    static char kSunk;
    UIImage *cover = self.cover;
    CGSize size = _sunk.bounds.size;
    if (!cover || size.width <= 0) return;
    CGFloat scale = MIN(2, self.traitCollection.displayScale);
    __weak SGRSkinWater *weakSelf = self;
    SGRSkinDraw(self, &kSunk, [NSString stringWithFormat:@"sunk %@ %@", self.coverKey, NSStringFromCGSize(size)], ^UIImage *{ return SGRTextureSunk(cover, size, scale); }, ^(UIImage *image) {
        SGRSkinWater *skin = weakSelf;
        if (skin) [skin put:skin->_sunk image:image animated:animated];
    });
}

- (void)setMoving:(BOOL)moving { SGRSkinRun(_adrift.layer, moving); }
- (BOOL)isLight { return NO; }
@end
