// A record nearly as wide as the screen on a ground of the cover's color, the cover its label, the progress an arc round
// its foot, a wide heavy title.
#import "SkinStyles.h"
#import "SkinTextures.h"

#define kBlack [UIColor colorWithWhite:0.045 alpha:1]
#define kShade [UIColor colorWithWhite:0 alpha:0.18]
static const CGFloat kDisc = 418, kLabelShare = 0.4, kArcGap = 20;
static const CFTimeInterval kTurn = 5.4;   // a third of the speed of a record: the real one is hard to look past

static UIFont *wideFont(CGFloat size) { return [UIFont systemFontOfSize:size weight:UIFontWeightBlack width:UIFontWidthExpanded]; }
static UIFont *plain(CGFloat size) { return [UIFont systemFontOfSize:SGRSkinTextSize(size, 1.3) weight:UIFontWeightSemibold]; }

@implementation SGRSkinRecord {
    UIImageView *_record, *_label, *_arm;
    CGSize _drawn;
}

- (void)build {
    self.backgroundColor = SGRTextureGround(nil);
    _record = [UIImageView new];
    _label = [UIImageView new];
    _arm = [UIImageView new];
    [self insertSubview:_arm atIndex:0];
    [self insertSubview:_label atIndex:0];
    [self insertSubview:_record atIndex:0];
    _record.layer.shadowOpacity = 0.32;
    _record.layer.shadowRadius = 14;
    _record.layer.shadowOffset = CGSizeMake(0, 10);
    SGRSkinLoop(_label.layer, @"transform.rotation.z", @(2 * M_PI), kTurn, NO);

    self.title.textColor = self.artist.textColor = self.elapsed.textColor = self.remaining.textColor = kBlack;
    for (UILabel *line in self.lines) line.alpha = 0, line.isAccessibilityElement = NO;   // this one has no lyrics lines
    for (SGRSkinButton *button in @[self.close, self.more, self.previous, self.next, self.lyrics, self.queue]) {
        button.plateColor = kShade;
        button.ink = kBlack;
        button.glyphSize = 18;
    }
    self.previous.glyphSize = self.next.glyphSize = 21;
    self.play.plateColor = self.like.plateColor = kBlack;
    self.play.glyphSize = 32;
    self.device.hidden = YES;

    SGRSkinProgress *progress = self.progress;
    progress.trackColor = kShade;
    progress.fillColor = kBlack;
    // From lower left round the foot to lower right, a circle about the record's own middle.
    progress.point = ^CGPoint(CGFloat share, CGRect bounds) {
        CGFloat angle = (129.2 - 78.4 * share) * M_PI / 180, radius = bounds.size.width / 2;
        return CGPointMake(CGRectGetMidX(bounds) + cos(angle) * radius, CGRectGetMidY(bounds) + sin(angle) * radius);
    };
    progress.markColor = UIColor.blackColor;
    progress.markAlpha = 0.3;
    progress.markContrastAlpha = 0.5;
    progress.knob.backgroundColor = kBlack.CGColor;
}

- (void)place {
    CGFloat unit = self.unit, less = self.less, top = self.top;
    CGFloat disc = kDisc - less - top, middle = 68 + top + disc / 2;
    [self put:_record x:220 y:middle w:disc h:disc];
    _record.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:_record.bounds].CGPath;
    [self put:_label x:220 y:middle w:disc * kLabelShare h:disc * kLabelShare];
    CGFloat share = disc / kDisc;
    [self put:_arm x:440 - 65 * share y:middle + 33 * share w:130 * share h:190 * share];
    [self put:self.close x:42 y:94 + top w:48 h:48];
    [self put:self.more x:398 y:94 + top w:48 h:48];

    CGFloat arc = disc + 2 * kArcGap;
    [self put:self.progress x:220 y:middle w:arc h:arc];
    self.progress.lineWidth = 8.5 * unit;
    self.progress.knob.bounds = CGRectMake(0, 0, 22 * unit, 22 * unit);
    self.progress.knob.cornerRadius = 11 * unit;
    UIFont *times = [UIFont monospacedDigitSystemFontOfSize:SGRSkinTextSize(15 * unit, 1.3) weight:UIFontWeightSemibold];
    [self line:self.elapsed font:times x:27 y:512 - less w:90];
    [self line:self.remaining font:times x:415 y:512 - less w:-90];
    // Under the arc, whose foot reaches down between the times.
    [self chorusAt:middle + arc / 2 + 26 above:16 below:24];

    [self titleFont:wideFont(50 * unit) kern:-0.02 x:22 bottom:702 - less w:396 most:158];
    [self line:self.artist font:plain(18 * unit) x:23 y:731 - less w:330];
    [self put:self.like x:392 y:731 - less w:52 h:52];
    [self put:self.play x:66 y:870 - less w:88 h:88];
    [self put:self.previous x:154 y:870 - less w:58 h:58];
    [self put:self.next x:229 y:870 - less w:58 h:58];
    [self put:self.lyrics x:332 y:870 - less w:48 h:48];
    [self put:self.queue x:395 y:870 - less w:48 h:48];

    if (!CGSizeEqualToSize(_drawn, _record.bounds.size)) {
        static char kRecord, kArm;
        _drawn = _record.bounds.size;
        CGFloat side = _drawn.width, scale = self.traitCollection.displayScale;
        CGSize reach = _arm.bounds.size;
        __weak UIImageView *record = _record;
        __weak UIImageView *arm = _arm;
        SGRSkinDraw(self, &kArm, [@"record arm " stringByAppendingString:NSStringFromCGSize(reach)], ^UIImage *{ return SGRTextureArm(reach, scale); },
                    ^(UIImage *image) { arm.image = image; });
        SGRSkinDraw(self, &kRecord, [NSString stringWithFormat:@"record %.0f", side], ^UIImage *{ return SGRTextureRecord(side, scale); },
                    ^(UIImage *image) { record.image = image; });
        [self showCover:NO];
    }
}

- (void)showCover:(BOOL)animated {
    static char kLabel;
    UIImage *cover = self.cover;
    CGFloat side = _label.bounds.size.width, scale = self.traitCollection.displayScale;
    if (!cover || side <= 0) return;
    __weak SGRSkinRecord *weakSelf = self;
    SGRSkinDraw(self, &kLabel, [NSString stringWithFormat:@"label %@ %.0f", self.coverKey, side], ^UIImage *{ return SGRTextureDisc(cover, side, scale); }, ^(UIImage *image) {
        SGRSkinRecord *skin = weakSelf;
        // No fade: a layer held still would hold it still too.
        if (skin) skin->_label.image = image;
    });
    UIColor *ground = SGRTextureGround(cover);
    self.play.ink = self.like.ink = ground;
    if (animated) [UIView animateWithDuration:0.4 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ self.backgroundColor = ground; } completion:nil];
    else self.backgroundColor = ground;
}

- (void)setMoving:(BOOL)moving { SGRSkinRun(_label.layer, moving); }
@end
