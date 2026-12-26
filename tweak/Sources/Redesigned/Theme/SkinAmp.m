// Classic Amp: a small pixel player of the late nineties, its windows stacked down the page: the player with its green
// display, analyzer and keys, the cover's window and the lyrics as a playlist.
#import "SkinStyles.h"
#import "Core/SGCore.h"
#import "Redesigned/Player/Player.h"
#import "Redesigned/Player/PlayerQuality.h"
#import "Shared/Player/PlayerState.h"

static const uint32_t kGreen = 0x2bef2b, kBrass = 0xd9c27a, kInk = 0x14141f, kText = 0xb9b9d0;

static void bevel(CGContextRef context, CGRect r, uint32_t lit, uint32_t dark, CGFloat k) {
    CGContextSetFillColorWithColor(context, SGRHex(lit, 1).CGColor);
    CGContextFillRect(context, CGRectMake(r.origin.x, r.origin.y, r.size.width, k));
    CGContextFillRect(context, CGRectMake(r.origin.x, r.origin.y, k, r.size.height));
    CGContextSetFillColorWithColor(context, SGRHex(dark, 1).CGColor);
    CGContextFillRect(context, CGRectMake(r.origin.x, CGRectGetMaxY(r) - k, r.size.width, k));
    CGContextFillRect(context, CGRectMake(CGRectGetMaxX(r) - k, r.origin.y, k, r.size.height));
}
static void flat(CGContextRef context, CGRect r, uint32_t color) {
    CGContextSetFillColorWithColor(context, SGRHex(color, 1).CGColor);
    CGContextFillRect(context, r);
}
static void well(CGContextRef context, CGRect r, uint32_t color) {
    flat(context, r, color);
    bevel(context, r, 0x0a0a12, 0x6c6c94, 3);
}
static void key(CGContextRef context, CGRect r) {
    SGRShadeBox(context, r, 0, SGRStops({0, 0xd9dae2, 1}, {1, 0x9a9bac, 1}));
    bevel(context, r, 0xffffff, 0x3a3a4c, 3);
}

// A window with its title between gold stripes. `end` is what the stripes leave free at either end, for keys.
static void window(CGContextRef context, CGRect r, NSString *name, CGFloat end) {
    SGRShadeBox(context, r, 0, SGRStops({0, 0x3a3a5a, 1}, {1, 0x25253c, 1}));
    bevel(context, r, 0x6c6c94, 0x0b0b14, 2);
    flat(context, CGRectMake(r.origin.x + 4, r.origin.y + 4, r.size.width - 8, 24), 0x17172a);
    CGFloat half = SGRPixelWidth(name, 2) / 2 + 12, middle = CGRectGetMidX(r);
    for (int i = 0; i < 3; i++) {
        CGFloat y = r.origin.y + 10 + i * 5;
        for (int side = 0; side < 2; side++) {
            CGFloat from = side ? middle + half : r.origin.x + end, to = side ? CGRectGetMaxX(r) - end : middle - half;
            if (to <= from) continue;
            flat(context, CGRectMake(from, y, to - from, 2), kBrass);
            flat(context, CGRectMake(from, y + 2, to - from, 1), 0x5a4c24);
        }
    }
    SGRPixel(context, name, middle, r.origin.y + 9, 2, SGRHex(0xe8e8f4, 1), 0);
}

static void skip(CGContextRef context, CGFloat x, CGFloat y, int way) {
    UIColor *ink = SGRHex(kInk, 1);
    SGRTriangle(context, x - 7.2 * way, y, 12.8, way, ink);
    SGRTriangle(context, x + 4.8 * way, y, 12.8, way, ink);
    CGContextFillRect(context, CGRectMake(x + 13.1 * way - 1.6, y - 8, 3.2, 16));
}

@implementation SGRSkinAmp {
    SGRPixelLabel *_digits, *_quality;
    UIImageView *_state;
    UIView *_crawl, *_picked;
    CALayer *_words;
    NSString *_crawling;
    SGRSkinButton *_scope;
}

+ (Class)labelClass { return SGRPixelLabel.class; }

- (void)build {
    [super build];
    for (UILabel *label in @[self.elapsed, self.remaining]) label.textColor = SGRHex(kText, 1);
    self.title.textColor = self.artist.textColor = UIColor.clearColor;   // the crawl shows them; VoiceOver reads these
    for (UILabel *line in self.lines) line.textColor = SGRHex(kGreen, 1);
    self.lines[1].textColor = UIColor.whiteColor;

    _digits = [SGRPixelLabel new];
    _digits.textColor = SGRHex(kGreen, 1);
    _digits.isAccessibilityElement = NO;
    [self addSubview:_digits];
    _quality = [SGRPixelLabel new];
    _quality.textColor = SGRHex(kGreen, 1);
    _quality.backgroundColor = SGRHex(0x061206, 1);
    _quality.textAlignment = NSTextAlignmentCenter;
    _quality.accessibilityLabel = SGL(@"Streaming quality");
    [self addSubview:_quality];
    _state = [UIImageView new];
    [self addSubview:_state];
    _crawl = [UIView new];
    _crawl.clipsToBounds = YES;
    _crawl.userInteractionEnabled = NO;
    _words = [CALayer layer];
    _words.anchorPoint = CGPointZero;
    [_crawl.layer addSublayer:_words];
    [self addSubview:_crawl];
    _picked = [UIView new];
    _picked.backgroundColor = SGRHex(0x1414c4, 1);
    [self insertSubview:_picked atIndex:3];

    for (SGRSkinButton *button in @[self.close, self.more, self.previous, self.play, self.next, self.like, self.lyrics, self.device, self.queue]) [self bare:button];
    _scope = [self spot:SGL(@"Visualizer") tap:^(SGRSkinRetro *skin) { [skin pickVisualization:skin.pick + 1]; }];
    _scope.swipeable = YES;
    self.shuffle.alpha = self.repeat.alpha = 0;   // the little player of then had them elsewhere
    [self addVolume:SGRHex(0xd6c61a, 1) empty:SGRHex(0x3a2014, 1)];

    SGRSkinProgress *progress = self.progress;
    progress.lineWidth = 8;
    progress.markColor = SGRHex(kBrass, 1);
    progress.markAlpha = 0.5;
    progress.markContrastAlpha = 0.8;
    progress.markHard = YES;
    [self visualizations:@[@(SGRVisAnalyzer), @(SGRVisScope)] key:@"spotifyglass.redesign.player.visAmp"];
}

- (void (^)(CGContextRef))page {
    CGFloat top = self.top, less = self.less, height = self.bounds.size.height / self.unit;
    BOOL volume = self.volume != nil;
    CGFloat lyricsAlpha = self.lyricsAlpha;
    NSString *artwork = SGL(@"Artwork").uppercaseString, *lyrics = SGL(@"Lyrics").uppercaseString;
    NSString *device = SGL(@"Devices").uppercaseString, *queue = SGL(@"Queue").uppercaseString;
    return ^(CGContextRef context) {
        flat(context, CGRectMake(0, 0, SGRSkinPage, height), 0x12121c);
        window(context, CGRectMake(8, 62 + top, 424, 366), @"VITRINE AMP", 46);
        key(context, CGRectMake(14, 66 + top, 28, 22));
        key(context, CGRectMake(398, 66 + top, 28, 22));
        CGPathRef chevron = SGRPathMake([NSString stringWithFormat:@"M21 %f L28 %f L35 %f", 73 + top, 80 + top, 73 + top]);
        SGRStroke(context, chevron, SGRHex(kInk, 1), 3);
        CGPathRelease(chevron);
        for (int i = -1; i <= 1; i++) SGRDot(context, 412 + i * 6, 77 + top, 2, SGRHex(kInk, 1));
        well(context, CGRectMake(18, 96 + top, 404, 154), 0x000000);
        SGRPixel(context, @"88:88", 54, 108 + top, 6, SGRHex(0x0b260b, 1), -1);
        flat(context, CGRectMake(18, 262 + top, 404, 18), kInk);
        bevel(context, CGRectMake(18, 262 + top, 404, 18), 0x08080e, 0x6c6c94, 2);
        key(context, CGRectMake(18, 310 + top, 92, 62));
        key(context, CGRectMake(114, 310 + top, 116, 62));
        key(context, CGRectMake(234, 310 + top, 92, 62));
        key(context, CGRectMake(342, 310 + top, 80, 62));
        skip(context, 64, 341 + top, -1);
        skip(context, 280, 341 + top, 1);
        if (volume) SGRPixel(context, @"VOL", 20, 392 + top, 2, SGRHex(kText, 1), -1);

        window(context, CGRectMake(8, 434 + top, 424, 308 - less - top), artwork, 10);
        well(context, CGRectMake(18, 466 + top, 404, 268 - less - top), 0x000000);
        window(context, CGRectMake(8, 748 - less, 424, 128), lyrics, 10);
        well(context, CGRectMake(18, 779 - less, 404, 90), 0x000000);
        NSArray<NSString *> *names = @[lyrics, device, queue];
        for (int i = 0; i < 3; i++) {
            CGFloat x = 8 + 144 * i;
            key(context, CGRectMake(x, 882 - less, 136, 40));
            flat(context, CGRectMake(x + 12, 897 - less, 10, 10), 0x31503a);
            CGFloat dot = MIN(2, 96 / MAX(1, SGRPixelWidth(names[(NSUInteger)i], 1)));
            SGRPixel(context, names[(NSUInteger)i], x + 78, 902 - less - 3.5 * dot, dot, SGRHex(kInk, i ? 1 : lyricsAlpha), 0);
        }
    };
}

- (void)place {
    [super place];
    CGFloat unit = self.unit, top = self.top, less = self.less;
    [self put:self.close x:28 y:77 + top w:28 h:22];
    [self put:self.more x:412 y:77 + top w:28 h:22];
    [self put:self.previous x:64 y:341 + top w:92 h:62];
    [self put:self.play x:172 y:341 + top w:116 h:62];
    [self put:self.next x:280 y:341 + top w:92 h:62];
    [self put:self.like x:382 y:341 + top w:80 h:62];
    [self put:self.lyrics x:76 y:902 - less w:136 h:40];
    [self put:self.device x:220 y:902 - less w:136 h:40];
    [self put:self.queue x:364 y:902 - less w:136 h:40];
    self.vis.frame = [self x:232 y:106 + top w:178 h:52];
    _scope.frame = self.vis.frame;
    _digits.font = [UIFont systemFontOfSize:48 * unit];
    _digits.frame = [self x:54 y:106 + top w:176 h:46];
    [self put:_state x:34 y:132 + top w:20 h:20];
    _crawl.frame = [self x:28 y:172 + top w:384 h:30];
    self.title.frame = [self x:28 y:172 + top w:192 h:30];
    self.artist.frame = [self x:220 y:172 + top w:192 h:30];
    [self showCrawl];
    [self showQuality];

    CGFloat room = 262 - less - top;
    self.art.frame = [self x:220 - room / 2 y:469 + top w:room h:room];
    UIFont *small = [UIFont systemFontOfSize:SGRSkinTextSize(16 * unit, 1.2)];
    [self line:self.elapsed font:small x:20 y:296 + top w:90];
    [self line:self.remaining font:small x:420 y:296 + top w:-90];
    [self chorusAt:296 + top above:16 below:14];
    [self progressX:20 y:271 + top w:400 knob:CGSizeMake(58, 22) draw:^(CGContextRef context) {
        SGRShadeBox(context, CGRectMake(0, 0, 58, 22), 0, SGRStops({0, 0xf3e2a4, 1}, {1, 0xa88c3c, 1}));
        bevel(context, CGRectMake(0, 0, 58, 22), 0xfff6d0, 0x4a3c14, 3);
        for (int i = 0; i < 4; i++) flat(context, CGRectMake(20 + i * 6, 6, 2, 10), 0x6a5520);
    }];
    self.progress.lineWidth = 6 * unit;
    [self placeVolume:CGRectMake(66, 377 + top, 356, 44)];
    CGRect bar = CGRectMake(0, 0, 356, 16);
    [self volumeBar:bar.size full:^(CGContextRef context) {
        CGPathRef path = CGPathCreateWithRect(bar, NULL);
        SGRShade(context, path, CGPointZero, CGPointMake(bar.size.width, 0), SGRStops({0, 0x1f8a10, 1}, {0.6, 0xd6c61a, 1}, {1, 0xd0401a, 1}));
        CGPathRelease(path);
        bevel(context, bar, 0x10101a, 0x6a6a88, 2);
    } empty:^(CGContextRef context) {
        CGPathRef path = CGPathCreateWithRect(bar, NULL);
        SGRShade(context, path, CGPointZero, CGPointMake(bar.size.width, 0), SGRStops({0, 0x123a0c, 1}, {0.6, 0x3a3414, 1}, {1, 0x421412, 1}));
        CGPathRelease(path);
        bevel(context, bar, 0x10101a, 0x6a6a88, 2);
    }];
    [self volumeKnob:CGSizeMake(28, 26) draw:^(CGContextRef context) {
        SGRShadeBox(context, CGRectMake(0, 0, 28, 26), 0, SGRStops({0, 0xd9dae2, 1}, {1, 0x9a9bac, 1}));
        bevel(context, CGRectMake(0, 0, 28, 26), 0xffffff, 0x3a3a4c, 3);
    }];
    [self lines:self.lines font:small x:28 y:797 - less step:28 w:384];
    _picked.frame = [self x:22 y:813 - less w:396 h:24];
    _picked.hidden = !self.showsLines;
}

// The quality Spotify reports for the file playing, and nothing while it reports none.
- (void)showQuality {
    NSString *name = SGRPlayerQualityNow(), *text = name ? SGL(name).uppercaseString : nil;
    _quality.hidden = !text;
    if (!text) return;
    _quality.accessibilityValue = SGL(name);
    _quality.font = [UIFont systemFontOfSize:16 * self.unit];
    _quality.frame = [self x:28 y:214 + self.top w:MIN(384, SGRPixelWidth(text, 2) + 14) h:24];
    if (![_quality.text isEqualToString:text]) _quality.text = text;
}

// Every report, not only changes: the level can move within a song.
- (void)playerStateDidReport:(SPTPlayerState *)state {
    [super playerStateDidReport:state];
    if (self.window) [self showQuality];
}

// The song's line goes by, over and over.
- (void)showCrawl {
    double seconds = SGPlayerState().duration;
    NSString *line = [NSString stringWithFormat:@"%@ - %@ (%ld:%02ld)  ***  ", self.artistNames, self.songTitle, (long)seconds / 60, (long)seconds % 60];
    CGFloat dot = SGRSkinTextSize(3, 1.25);
    NSString *what = [NSString stringWithFormat:@"%@ %.3f %.2f", line, self.unit, dot];
    if ([what isEqualToString:_crawling]) return;
    _crawling = what;
    CGFloat wide = SGRPixelWidth(line, dot) + dot, unit = self.unit;
    UIImage *image = [self face:CGSizeMake(wide * 2, 30) draw:^(CGContextRef context) {
        for (int i = 0; i < 2; i++) SGRPixel(context, line, wide * i, (29 - 7 * dot) / 2, dot, SGRHex(kGreen, 1), -1);
    }];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_words removeAllAnimations];
    _words.frame = CGRectMake(0, 0, wide * 2 * unit, 30 * unit);
    _words.contents = (id)image.CGImage;
    [CATransaction commit];
    SGRSkinLoop(_words, @"position.x", @(-wide * unit), wide / 45, NO);
}

- (void)showFaces {
    BOOL playing = [self.play.accessibilityLabel isEqualToString:SGL(@"Pause")], liked = self.liked;
    self.play.face = [self face:CGSizeMake(116, 62) draw:^(CGContextRef context) { SGRPlayGlyph(context, 58, 31, 18, SGRHex(kInk, 1), playing); }];
    self.like.face = [self face:CGSizeMake(80, 62) draw:^(CGContextRef context) { SGRHeartGlyph(context, 40, 30, 14, SGRHex(0xd01f2a, 1), liked); }];
    _state.image = [self face:CGSizeMake(20, 20) draw:^(CGContextRef context) {
        if (playing) SGRTriangle(context, 10, 10, 14, 1, SGRHex(kGreen, 1));
        else for (int i = 0; i < 2; i++) flat(context, CGRectMake(4 + 8 * i, 3, 4, 14), kGreen);
    }];
}

- (void)showTimes:(double)position {
    [super showTimes:position];
    long whole = MAX(0, (long)position);
    NSString *digits = [NSString stringWithFormat:@"%02ld:%02ld", whole / 60 % 100, whole % 60];
    if (![_digits.text isEqualToString:digits]) _digits.text = digits;
}

- (void)setMoving:(BOOL)moving {
    [super setMoving:moving];
    SGRSkinRun(_crawl.layer, moving);
}
@end
