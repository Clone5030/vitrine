// Media 11: the glossy black player that came after: a navy title bar and tab strip, the black display, its pale list
// pane under it and the dark control bar with a sweeping curve at either side.
#import "SkinStyles.h"
#import "Core/SGCore.h"
#import "Redesigned/Player/Player.h"

static void flat(CGContextRef context, CGRect r, uint32_t color, CGFloat alpha) {
    CGContextSetFillColorWithColor(context, SGRHex(color, alpha).CGColor);
    CGContextFillRect(context, r);
}

static void edge(CGContextRef context, CGRect r, CGFloat tl, CGFloat tr, CGFloat br, CGFloat bl, UIColor *color) {
    CGPathRef path = SGRCorners(r, tl, tr, br, bl);
    SGRStroke(context, path, color, 1);
    CGPathRelease(path);
}

// One of the three window buttons, which are joined: round only at the block's two ends.
static void captionButton(CGContextRef context, CGFloat x, CGFloat y, CGFloat w, CGFloat left, CGFloat right, BOOL red) {
    CGRect r = CGRectMake(x, y, w, 30);
    CGPathRef shape = SGRCorners(r, 0, 0, right, left);
    CGPoint from = r.origin, to = CGPointMake(x, y + 30);
    if (red) SGRShade(context, shape, from, to, SGRStops({0, 0xf6b0a2, 1}, {0.46, 0xdc5a40, 1}, {0.52, 0xa81e08, 1}, {1, 0xdd5a38, 1}));
    else SGRShade(context, shape, from, to, SGRStops({0, 0xa3b2d2, 1}, {0.46, 0x51628a, 1}, {0.52, 0x141f3c, 1}, {1, 0x34508a, 1}));
    CGPathRelease(shape);
    edge(context, CGRectInset(r, 0.5, 0.5), 0, 0, right, left, SGRHex(red ? 0x3c0a04 : 0x0a0f20, 1));
    edge(context, CGRectInset(r, 1.5, 1.5), 0, 0, MAX(0, right - 1), MAX(0, left - 1), SGRHex(red ? 0xffc8b9 : 0xaabeeb, 0.62));
}

static void silverPill(CGContextRef context, CGRect r, CGFloat left, CGFloat right) {
    CGPathRef shape = SGRCorners(r, left, right, right, left);
    SGRShade(context, shape, r.origin, CGPointMake(r.origin.x, CGRectGetMaxY(r)), SGRStops({0, 0xd5dae4, 1}, {0.46, 0x8d95a6, 1}, {0.54, 0x4a5163, 1}, {1, 0x707a90, 1}));
    CGPathRelease(shape);
    edge(context, CGRectInset(r, 0.5, 0.5), left, right, right, left, SGRHex(0x10131d, 1));
    edge(context, CGRectInset(r, 1.5, 1.5), MAX(0, left - 1), MAX(0, right - 1), MAX(0, right - 1), MAX(0, left - 1), SGRHex(0xffffff, 0.35));
}

@implementation SGRSkinMedia11 {
    SGRSkinButton *_minimize, *_maximize, *_arrow, *_back, *_forward, *_header, *_display;
    UIButton *_chooser, *_playing;
    UIImageView *_large;
    UIView *_picked;
    UILabel *_marker;
}

- (void)build {
    [super build];
    self.title.textColor = SGRHex(0x1d55a6, 1);
    self.artist.textColor = SGRHex(0x2a2a2a, 1);
    self.elapsed.textColor = self.remaining.textColor = SGRHex(0xe8eefc, 1);
    for (UILabel *line in self.lines) line.textColor = SGRHex(0x161616, 1);
    self.lines[1].textColor = SGRHex(0x1760c0, 1);

    _large = [UIImageView new];
    _large.contentMode = UIViewContentModeScaleAspectFit;
    [self insertSubview:_large atIndex:2];
    _picked = [UIView new];
    _picked.backgroundColor = SGRHex(0xdbeafc, 1);
    _picked.layer.borderColor = SGRHex(0xa9cbef, 1).CGColor;
    _picked.layer.borderWidth = 1;
    _picked.layer.cornerRadius = 3;
    [self insertSubview:_picked atIndex:3];
    _marker = [UILabel new];
    _marker.text = @"▸";
    _marker.textColor = SGRHex(0x1760c0, 1);
    _marker.isAccessibilityElement = NO;
    [_picked addSubview:_marker];

    for (SGRSkinButton *button in @[self.close, self.more, self.previous, self.play, self.next, self.like, self.lyrics, self.device, self.queue]) [self bare:button];
    _minimize = [self spot:SGL(@"Minimize") tap:^(SGRSkinRetro *skin) { [skin fire:@"now-playing-minimize-button"]; }];
    _back = [self spot:SGL(@"Back") tap:^(SGRSkinRetro *skin) { [skin fire:@"now-playing-minimize-button"]; }];
    _forward = [self spot:SGL(@"Next visualization") tap:^(SGRSkinRetro *skin) { [skin pickVisualization:skin.pick + 1]; }];
    _playing = [self menu:SGL(@"Visualizer") items:^(SGRSkinRetro *skin) {
        return [skin visItems:@[SGL(@"Starburst"), SGL(@"Bars"), SGL(@"Artwork")]];
    }];
    _maximize = [self spot:SGL(@"Full screen") tap:^(SGRSkinRetro *skin) { [skin toggleMaximized]; }];
    _arrow = [self spot:SGL(@"Full screen") tap:^(SGRSkinRetro *skin) { [skin toggleMaximized]; }];
    _header = [self spot:SGL(@"Lyrics") tap:^(SGRSkinRetro *skin) { SGRPlayerToggleLyrics(); }];
    _display = [self spot:SGL(@"Visualizer") tap:^(SGRSkinRetro *skin) { [skin pickVisualization:skin.pick + 1]; }];
    _display.pressColor = nil;
    _display.swipeable = YES;
    _chooser = [self menu:SGL(@"Player style") items:^(SGRSkinRetro *skin) { return [skin styleItems]; }];
    _back.crowded = _forward.crowded = YES;
    self.fullScreen = _maximize;
    [self unspoken:@[_arrow, _minimize, _back, _header, _display]];
    [self addVolume:SGRHex(0x3c9cf0, 1) empty:SGRHex(0x6d7894, 1)];

    SGRSkinProgress *progress = self.progress;
    progress.fillColor = SGRHex(0x3c9cf0, 1);
    progress.markColor = SGRHex(0x7fc6ff, 1);
    progress.markAlpha = 0.45;
    progress.markContrastAlpha = 0.7;
    [self visualizations:@[@(SGRVisBurst), @(SGRVisBars), @(-1)] key:@"spotifyglass.redesign.player.vis11"];
}

- (void (^)(CGContextRef))page {
    CGFloat t = self.top, l = self.less, height = self.bounds.size.height / self.unit;
    BOOL max = self.maximized, volume = self.volume != nil;
    NSString *nowPlaying = SGL(@"Now Playing"), *lyrics = SGL(@"Lyrics"), *queue = SGL(@"Queue"), *devices = SGL(@"Devices");
    CGFloat lyricsAlpha = self.lyricsAlpha;
    return ^(CGContextRef context) {
        UIColor *white = UIColor.whiteColor;
        flat(context, CGRectMake(0, 0, 440, height), 0x000000, 1);
        // title bar
        SGRShadeBox(context, CGRectMake(0, 0, 440, 100 + t), 0, SGRStops({0, 0x283450, 1}, {0.55, 0x3a4868, 1}, {0.8, 0x1c2742, 1}, {1, 0x0b1124, 1}));
        SGRAppMark(context, 23, 79 + t);
        SGRText(@"Vitrine", 42, 80 + t, SGRNarrowFont(14.5, YES), white, -1, 260);
        captionButton(context, 308, 62 + t, 41, 7, 0, NO);
        captionButton(context, 349, 62 + t, 41, 0, 0, NO);
        captionButton(context, 390, 62 + t, 40, 0, 7, YES);
        SGRWindowGlyphs(context, t, max);
        // the tab strip: back and forward in their pill, Now Playing lit, the other places
        SGRShadeBox(context, CGRectMake(0, 100 + t, 440, 50), 0, SGRStops({0, 0x8e9ab6, 1}, {0.05, 0x66738f, 1}, {0.5, 0x39445f, 1}, {0.53, 0x131a2c, 1}, {1, 0x0a0f1e, 1}));
        SGRBox(context, CGRectMake(5, 105 + t, 73, 40), 20, SGRHex(0x050812, 0.75));
        SGREdge(context, CGRectMake(5.5, 105.5 + t, 72, 39), 19.5, SGRHex(0x909cba, 1), 1);
        SGRGlossOrb(context, 25, 125 + t, 13, 0xa6dcff, 0x0a42a4);
        SGRGlossOrb(context, 58, 125 + t, 13, 0xa6dcff, 0x0a42a4);
        flat(context, CGRectMake(24, 123.5 + t, 10, 3), 0xffffff, 1);
        SGRTriangle(context, 23, 125 + t, 12, -1, white);
        flat(context, CGRectMake(49, 123.5 + t, 10, 3), 0xffffff, 1);
        SGRTriangle(context, 60, 125 + t, 12, 1, white);
        CGPathRef tab = SGRCorners(CGRectMake(88, 104 + t, 112, 46), 5, 5, 0, 0);
        SGRShade(context, tab, CGPointMake(0, 104 + t), CGPointMake(0, 150 + t), SGRStops({0, 0x7b9ade, 1}, {0.44, 0x3a62b8, 1}, {0.5, 0x0e2c74, 1}, {0.88, 0x1757c2, 1}, {1, 0x3fd0ff, 1}));
        SGRStroke(context, tab, SGRHex(0x080f26, 1), 1);
        CGPathRelease(tab);
        SGRText(nowPlaying, 144, 123 + t, SGRNarrowFont(13, NO), white, 0, 104);
        CGPathRef down = SGRPathMake([NSString stringWithFormat:@"M140 %f H148 L144 %f Z", 139 + t, 143.5 + t]);
        SGRFill(context, down, white);
        CGPathRelease(down);
        flat(context, CGRectMake(212, 113 + t, 1, 24), 0x000000, 1);
        flat(context, CGRectMake(213, 113 + t, 1, 24), 0xffffff, 0.22);
        SGRText(lyrics, 249, 125 + t, SGRNarrowFont(13, NO), SGRHex(0xffffff, lyricsAlpha), 0, 58);
        SGRText(queue, 311, 125 + t, SGRNarrowFont(13, NO), white, 0, 60);
        SGRText(devices, 374, 125 + t, SGRNarrowFont(13, NO), white, 0, 62);
        SGRText(@"»", 424, 124 + t, SGRNarrowFont(17, YES), white, 0, 0);
        // the list pane
        CGFloat foot = 792 - l, pane = max ? foot : 566 - l;
        flat(context, CGRectMake(0, 150 + t, 2, pane - 150 - t), 0x4a5a80, 1);
        flat(context, CGRectMake(438, 150 + t, 2, pane - 150 - t), 0x4a5a80, 1);
        if (!max) {
            SGRShadeBox(context, CGRectMake(0, pane, 440, foot - pane), 0, SGRStops({0, 0xeef2f9, 1}, {0.35, 0xe3e9f4, 1}, {1, 0xd9e1ee, 1}));
            flat(context, CGRectMake(0, pane, 440, 1.5), 0xffffff, 1);
            CGContextSaveGState(context);
            CGContextSetShadowWithColor(context, CGSizeMake(0, 6), 14, SGRHex(0x000a28, 0.45).CGColor);
            flat(context, CGRectMake(20, 580 - l, 92, 92), 0xffffff, 1);
            CGContextRestoreGState(context);
            flat(context, CGRectMake(8, 686 - l, 424, 1), 0xb4c0d6, 1);
            flat(context, CGRectMake(8, 687 - l, 424, 1), 0xffffff, 1);
            SGRText(lyrics, 16, 705 - l, SGRNarrowFont(12.5, NO), SGRHex(0x000000, lyricsAlpha), -1, 180);
            CGFloat after = 16 + MIN(180, [lyrics sizeWithAttributes:@{NSFontAttributeName: SGRNarrowFont(12.5, NO)}].width) + 12;
            CGPathRef more = SGRPathMake([NSString stringWithFormat:@"M%f %f H%f L%f %f Z", after - 4, 703 - l, after + 4, after, 707.5 - l]);
            SGRFill(context, more, SGRHex(0x000000, lyricsAlpha));
            CGPathRelease(more);
        }
        // the control bar
        SGRShadeBox(context, CGRectMake(0, foot, 440, height - foot), 0, SGRStops({0, 0x8a96b0, 1}, {0.04, 0x525e7c, 1}, {0.3, 0x2c354e, 1}, {0.52, 0x161b2a, 1}, {0.54, 0x0c0e16, 1}, {1, 0x05060a, 1}));
        SGRShadeBox(context, CGRectMake(6, 796 - l, 428, 17), 6, SGRStops({0, 0x76839f, 1}, {1, 0x3a455f, 1}));
        SGREdge(context, CGRectMake(6.5, 796.5 - l, 427, 16), 6, SGRHex(0x0a0e1c, 0.8), 1);
        SGRBox(context, CGRectMake(14, 802 - l, 412, 5), 2.5, SGRHex(0x0d1222, 1));
        CGContextSaveGState(context);
        CGContextTranslateCTM(context, 0, -l);
        // the two curves, drawn out around the wider bar the volume needs
        NSString *sweep = volume ? @"M-2 840 H20 C40 840 40 922 66 922 H374 C400 922 400 840 420 840 H442"
                                 : @"M-2 840 H38 C68 840 76 922 118 922 H322 C364 922 372 840 402 840 H442";
        CGPathRef under = SGRPathMake([sweep stringByAppendingString:@" V1200 H-2 Z"]), line = SGRPathMake(sweep);
        SGRFill(context, under, SGRHex(0x000000, 0.35));
        SGRStroke(context, line, SGRHex(0x000000, 0.85), 3);
        CGContextSaveGState(context);
        CGContextTranslateCTM(context, 0, 1.8);
        SGRStroke(context, line, SGRHex(0xa5b9e6, 0.4), 1);
        CGContextRestoreGState(context);
        CGPathRelease(under);
        CGPathRelease(line);
        CGRect bar = volume ? CGRectMake(52, 854, 336, 48) : CGRectMake(94, 854, 252, 48);
        SGRShadeBox(context, bar, 24, SGRStops({0, 0x7887aa, 0.28}, {0.5, 0x0a0d18, 0.55}, {1, 0x000000, 0.6}));
        SGREdge(context, CGRectInset(bar, 0.5, 0.5), 24, SGRHex(0x000000, 0.9), 1);
        SGREdge(context, CGRectMake(bar.origin.x + 1.5, 856, bar.size.width - 3, 46), 23, SGRHex(0xa0b4e1, 0.3), 1);
        silverPill(context, CGRectMake(141, 863, 64, 30), 15, 4);
        silverPill(context, CGRectMake(235, 863, 64, 30), 4, 15);
        flat(context, CGRectMake(155, 872, 2.5, 12), 0xffffff, 1);
        SGRTriangle(context, 165, 878, 10, -1, white);
        SGRTriangle(context, 175, 878, 10, -1, white);
        SGRTriangle(context, 265, 878, 10, 1, white);
        SGRTriangle(context, 275, 878, 10, 1, white);
        flat(context, CGRectMake(282.5, 872, 2.5, 12), 0xffffff, 1);
        // the play button's ring and its glow
        CGPathRef ring = CGPathCreateWithEllipseInRect(CGRectMake(185, 843, 70, 70), NULL);
        SGRShade(context, ring, CGPointMake(220, 843), CGPointMake(220, 913), SGRStops({0, 0xaab8d8, 1}, {0.5, 0x2a3450, 1}, {1, 0x6c7ca4, 1}));
        CGPathRelease(ring);
        SGRDot(context, 220, 878, 32, SGRHex(0x070b18, 1));
        CGContextSaveGState(context);
        CGContextSetShadowWithColor(context, CGSizeZero, 24, SGRHex(0x3f9cff, 1).CGColor);
        SGRDot(context, 220, 878, 29, SGRHex(0x0d44a4, 1));
        CGContextRestoreGState(context);
        SGRGlossOrb(context, 220, 878, 29, 0x74d4ff, 0x052a78);
        CGContextRestoreGState(context);
    };
}

- (void)place {
    [super place];
    CGFloat unit = self.unit, t = self.top, l = self.less;
    BOOL max = self.maximized, cover = self.vis.hidden;
    [self put:_minimize x:328 y:77 + t w:41 h:40];
    [self put:_maximize x:369 y:77 + t w:41 h:40];
    [self put:self.close x:410 y:77 + t w:40 h:40];
    _chooser.frame = [self x:8 y:62 + t w:240 h:36];
    [self put:_back x:25 y:125 + t w:33 h:44];
    [self put:_forward x:58 y:125 + t w:33 h:44];
    _playing.frame = [self x:88 y:104 + t w:112 h:46];
    [self put:self.lyrics x:249 y:125 + t w:62 h:44];
    [self put:self.queue x:311 y:125 + t w:62 h:44];
    [self put:self.device x:374 y:125 + t w:62 h:44];
    [self put:self.more x:424 y:125 + t w:30 h:44];

    CGFloat pane = max ? 792 - l : 566 - l, high = pane - 150 - t;
    self.vis.frame = [self x:2 y:150 + t w:436 h:high];
    _display.frame = self.vis.frame;
    CGFloat side = MIN(high - 24, 380);
    _large.frame = [self x:220 - side / 2 y:150 + t + (high - side) / 2 w:side h:side];
    _large.hidden = !cover;
    _large.image = cover ? self.cover : nil;

    for (UIView *view in @[self.art, self.title, self.artist, self.like, _header]) view.hidden = max;
    for (UILabel *line in self.lines) line.alpha = max ? 0 : 1;
    [self put:_arrow x:414 y:max ? 165 + t : 580 - l w:36 h:30];
    [self bringSubviewToFront:_arrow];   // over the display's own tap, or it cannot be left
    self.art.frame = [self x:23 y:583 - l w:86 h:86];
    self.title.text = self.songTitle;
    [self line:self.title font:SGRNarrowFont(SGRSkinTextSize(15 * unit, 1.3), YES) x:130 y:597 - l w:262];
    [self line:self.artist font:SGRNarrowFont(SGRSkinTextSize(12.5 * unit, 1.3), NO) x:130 y:620 - l w:262];
    [self put:self.like x:143 y:649 - l w:44 h:40];
    _header.enabled = self.lyrics.enabled;
    [self put:_header x:80 y:705 - l w:140 h:26];
    [self lines:self.lines font:SGRNarrowFont(SGRSkinTextSize(12 * unit, 1.3), NO) x:32 y:731 - l step:21 w:392];
    _picked.frame = [self x:8 y:741 - l w:424 h:21];
    _picked.hidden = max || !self.showsLines;
    _marker.font = [UIFont systemFontOfSize:13 * unit];
    _marker.frame = CGRectMake(10 * unit, 0, 14 * unit, _picked.bounds.size.height);

    UIFont *times = SGRNarrowFont(SGRSkinTextSize(11.5 * unit, 1.15), NO);
    [self line:self.elapsed font:times x:14 y:830 - l w:90];
    [self line:self.remaining font:times x:426 y:830 - l w:-90];
    [self chorusAt:830 - l above:14 below:12];
    [self progressX:14 y:804.5 - l w:412 knob:CGSizeMake(18, 12) draw:^(CGContextRef context) {
        SGRShadeBox(context, CGRectMake(0, 0, 18, 12), 6, SGRStops({0, 0xe8f6ff, 1}, {0.5, 0x54a8f4, 1}, {1, 0x1452b4, 1}));
        SGREdge(context, CGRectMake(0.5, 0.5, 17, 11), 5.5, SGRHex(0x071a44, 1), 1);
    }];
    self.progress.lineWidth = 5 * unit;

    [self put:self.shuffle x:self.volume ? 79.5 : 118 y:878 - l w:36 h:36];
    [self put:self.repeat x:self.volume ? 116 : 322 y:878 - l w:36 h:36];
    [self put:self.previous x:164 y:878 - l w:44 h:36];
    [self put:self.play x:220 y:878 - l w:66 h:66];
    [self put:self.next x:276 y:878 - l w:44 h:36];
    [self placeVolume:CGRectMake(312, 857 - l, 62, 42)];
    [self volumeKnob:CGSizeMake(22, 22) draw:^(CGContextRef context) {
        SGRGlossOrb(context, 11, 11, 9, 0xe8f6ff, 0x2a78d8);
    }];
}

- (void)showFaces {
    BOOL playing = [self.play.accessibilityLabel isEqualToString:SGL(@"Pause")], liked = self.liked;
    BOOL shuffling = self.shuffling, repeating = self.repeating, one = self.repeatingOne;
    // The blue arrow that folds the pane away, or brings it back; over the display when that has the room.
    BOOL max = self.maximized;
    _arrow.face = [self face:CGSizeMake(36, 30) draw:^(CGContextRef context) {
        flat(context, CGRectMake(max ? 18 : 10, 12, 11, 6), 0x1760c0, 1);
        SGRTriangle(context, max ? 16 : 24, 15, 12, max ? -1 : 1, SGRHex(0x1760c0, 1));
    }];
    self.play.face = [self face:CGSizeMake(66, 66) draw:^(CGContextRef context) { SGRPlayGlyph(context, 33, 33, 17, UIColor.whiteColor, playing); }];
    self.like.face = [self face:CGSizeMake(44, 40) draw:^(CGContextRef context) {
        SGRHeartGlyph(context, 22, 20, liked ? 13 : 12, SGRHex(liked ? 0xe3202c : 0x6f7b94, 1), liked);
    }];
    // On, a button sits in a lit blue disc.
    void (^mode)(SGRSkinButton *, BOOL, BOOL) = ^(SGRSkinButton *button, BOOL on, BOOL repeat) {
        button.face = [self face:CGSizeMake(36, 36) draw:^(CGContextRef context) {
            if (on) {
                SGRBall(context, CGPointMake(18, 18), 16, CGPointMake(18, 26), 26, SGRHex(0x74d4ff, 1), SGRHex(0x0a3f98, 1));
                SGREdge(context, CGRectMake(2.5, 2.5, 31, 31), 15.5, SGRHex(0xbfe6ff, 0.9), 1.2);
            }
            UIColor *ink = SGRHex(on ? 0xffffff : 0xc3cce0, 1);
            if (repeat) SGRRepeatGlyph(context, 18, 18, ink, one);
            else SGRShuffleGlyph(context, 18, 18, ink);
        }];
    };
    mode(self.shuffle, shuffling, NO);
    mode(self.repeat, repeating, YES);
}

- (void)showCover:(BOOL)animated {
    [super showCover:animated];
    if (self.vis.hidden) [self put:_large image:self.cover animated:animated];
}
@end
