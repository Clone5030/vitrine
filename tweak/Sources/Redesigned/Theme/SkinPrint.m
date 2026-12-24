// Two inks on paper: the cover as coarse dots, a heavy blue title, a boxed progress and dots coming up from the foot.
#import "SkinStyles.h"
#import "SkinTextures.h"

#define kPaper [UIColor colorWithRed:0.965 green:0.965 blue:0.937 alpha:1]
#define kCoral [UIColor colorWithRed:1.0 green:0.345 blue:0.251 alpha:1]
#define kBlue [UIColor colorWithRed:0.055 green:0.224 blue:0.647 alpha:1]
#define kDark [UIColor colorWithRed:0.055 green:0.075 blue:0.180 alpha:1]
static const CGFloat kBoxHeight = 29;

static UIFont *heavy(CGFloat size) { return [UIFont systemFontOfSize:size weight:UIFontWeightBlack width:-0.12]; }
static UIFont *boldFont(CGFloat size) { return [UIFont systemFontOfSize:SGRSkinTextSize(size, 1.3) weight:UIFontWeightBold]; }

@implementation SGRSkinPrint {
    UIImageView *_print, *_dots;
    CAShapeLayer *_box;
    CALayer *_offset;   // the blue plate's ring, printed a little off the coral disc
    CGSize _drawn;
}

- (void)build {
    self.backgroundColor = kPaper;
    _print = [UIImageView new];
    _dots = [UIImageView new];
    [self insertSubview:_print atIndex:0];
    [self insertSubview:_dots atIndex:0];
    self.title.textColor = self.artist.textColor = self.elapsed.textColor = self.remaining.textColor = kBlue;
    for (UILabel *line in self.lines) line.textColor = kBlue;
    self.lines[0].isAccessibilityElement = NO;   // no room for the line before

    for (SGRSkinButton *button in @[self.close, self.more]) {
        button.plateColor = kPaper;
        button.borderColor = kBlue;
        button.borderWidth = 2.5;
        button.ink = kBlue;
        button.glyphSize = 17;
        button.glyphWeight = UIImageSymbolWeightHeavy;
    }
    self.like.plateColor = self.play.plateColor = kCoral;
    self.like.ink = self.play.ink = kDark;
    self.play.glyphSize = 32;
    self.play.glyphWeight = UIImageSymbolWeightBlack;
    _offset = [CALayer layer];
    _offset.borderColor = kBlue.CGColor;
    _offset.borderWidth = 2.5;
    [self.play.plate addSublayer:_offset];
    for (SGRSkinButton *button in @[self.previous, self.next, self.lyrics, self.queue]) button.ink = kBlue;
    self.previous.glyphSize = self.next.glyphSize = 29;
    self.lyrics.glyphSize = self.queue.glyphSize = 20;
    self.device.hidden = YES;

    SGRSkinProgress *progress = self.progress;
    progress.cap = kCALineCapButt;
    progress.trackColor = UIColor.clearColor;
    progress.fillColor = kBlue;
    progress.point = ^CGPoint(CGFloat share, CGRect bounds) { return CGPointMake(share * bounds.size.width, CGRectGetMidY(bounds)); };
    progress.markColor = kBlue;
    progress.markAlpha = 0.3;
    progress.markContrastAlpha = 0.5;
    progress.markHard = YES;   // flat ink
    _box = [CAShapeLayer layer];
    _box.fillColor = nil;
    _box.strokeColor = kBlue.CGColor;
    _box.lineWidth = 2.5;
    [progress.layer insertSublayer:_box atIndex:0];
    progress.knob.backgroundColor = kCoral.CGColor;
}

- (void)place {
    CGFloat unit = self.unit, less = self.less, top = self.top;
    _print.frame = [self x:0 y:69 + top w:440 h:440 - less - top];
    _dots.frame = [self x:0 y:858 - less w:440 h:98];
    [self put:self.close x:42 y:105 + top w:46 h:46];
    [self put:self.more x:398 y:105 + top w:46 h:46];

    BOOL lines = self.showsLines;
    CGFloat artist = (lines ? 634 : 702) - less;
    [self titleFont:heavy(66 * unit) kern:-0.045 x:19 bottom:artist - 28 w:402 most:lines ? 88 : 148];
    [self line:self.artist font:boldFont(20 * unit) x:21 y:artist w:330];
    [self put:self.like x:394 y:artist w:48 h:48];
    UIFont *words = [UIFont systemFontOfSize:SGRSkinTextSize(23 * unit, 1.15) weight:UIFontWeightHeavy width:-0.08];
    self.lines[1].alpha = 1;
    self.lines[2].alpha = 0.75;
    [self lines:@[self.lines[1], self.lines[2]] font:words x:21 y:687 - less step:31 w:398];

    [self put:self.progress x:220 y:759 - less w:402 h:kBoxHeight];
    self.progress.lineWidth = kBoxHeight * unit;
    _box.path = [UIBezierPath bezierPathWithRect:CGRectInset(self.progress.bounds, 1.25, 1.25)].CGPath;
    self.progress.knob.bounds = CGRectMake(0, 0, 5.5 * unit, (kBoxHeight + 11) * unit);
    UIFont *times = [UIFont monospacedDigitSystemFontOfSize:SGRSkinTextSize(13.5 * unit, 1.3) weight:UIFontWeightHeavy];
    [self line:self.elapsed font:times x:21 y:791 - less w:90];
    [self line:self.remaining font:times x:421 y:791 - less w:-90];
    [self chorusAt:791 - less above:16 below:16];

    [self put:self.play x:67 y:861 - less w:86 h:86];
    _offset.frame = CGRectOffset(self.play.bounds, 5 * unit, 3 * unit);
    _offset.cornerRadius = 43 * unit;
    [self put:self.previous x:159 y:861 - less w:60 h:56];
    [self put:self.next x:236 y:861 - less w:60 h:56];
    [self put:self.lyrics x:324 y:861 - less w:48 h:48];
    [self put:self.queue x:394 y:861 - less w:48 h:48];

    if (!CGSizeEqualToSize(_drawn, _print.bounds.size)) {
        _drawn = _print.bounds.size;
        static char kBand;
        CGSize band = _dots.bounds.size;
        CGFloat scale = self.traitCollection.displayScale;
        UIColor *coral = kCoral;
        __weak UIImageView *dots = _dots;
        SGRSkinDraw(self, &kBand, [@"print dots " stringByAppendingString:NSStringFromCGSize(band)], ^UIImage *{ return SGRTextureDots(band, scale, coral); },
                    ^(UIImage *image) { dots.image = image; });
        [self printCover:NO];
    }
}

- (void)printCover:(BOOL)animated {
    static char kPrint;
    UIImage *cover = self.cover;
    CGSize size = _drawn;
    if (!cover || size.width <= 0) return;
    CGFloat scale = self.traitCollection.displayScale;
    NSString *key = [NSString stringWithFormat:@"print %@ %@", self.coverKey, NSStringFromCGSize(size)];
    __weak SGRSkinPrint *weakSelf = self;
    SGRSkinDraw(self, &kPrint, key, ^UIImage *{ return SGRTexturePrint(cover, size, scale, kPaper, kCoral, kBlue); }, ^(UIImage *image) {
        SGRSkinPrint *skin = weakSelf;
        if (skin) [skin put:skin->_print image:image animated:animated];
    });
}

- (void)showCover:(BOOL)animated { [self printCover:animated]; }
@end
