#import "Player.h"
#import "PlayerChorus.h"
#import "PlayerChip.h"
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerState.h"

NSNotificationName const SGRChorusDidChangeNotification = @"spotifyglass.redesign.player.chorusesChanged";

static NSString *sg_track;
static NSArray<NSValue *> *sg_choruses;   // in milliseconds of the song (SGLyricsChoruses)
static NSArray<NSValue *> *sg_shares;
static double sg_duration;
static BOOL sg_ahead;
static NSTimer *sg_clock;
// Where the last jump went. The player says so a moment later, and a second tap before then goes on from here.
static NSString *sg_jumpedIn;
static NSInteger sg_jumpedTo;
static CFTimeInterval sg_jumpedAt;
static const CFTimeInterval kCatchUp = 1.5, kLongestWait = 15;
static const NSInteger kReachedMs = 1000;   // as SGLyricsNextChorus counts a chorus reached

NSArray<NSValue *> *SGRChorusShares(void) { return sg_shares; }
BOOL SGRChorusAhead(void) { return sg_ahead; }

static BOOL justJumped(void) {
    return sg_jumpedIn && CACurrentMediaTime() - sg_jumpedAt < kCatchUp && [sg_jumpedIn isEqualToString:sg_track];
}

// SGKaraokeDelayMs, of the song reported.
static NSInteger delay(void) { return SGLyricsDelayMs() + SGLyricsTrackOffsetMs(sg_track); }

// As SGKaraokePositionMs, of the state reported and in the lyrics' time. The player's own state can still be the last
// song's as a song's first report comes.
static NSInteger position(void) {
    SPTPlayerState *state = SGPlayerState();
    return (NSInteger)((state.isPaused ? state.positionAsOfTimestamp : state.position) * 1000) - delay();
}

static NSInteger nextStart(void) {
    NSInteger at = position();
    if (justJumped()) at = MAX(at, sg_jumpedTo);
    return SGLyricsNextChorus(sg_choruses, at);
}

static void look(void);

// Not in the background, where nothing shows the button: becoming active looks again.
static void lookIn(NSTimeInterval seconds) {
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
    sg_clock = [NSTimer scheduledTimerWithTimeInterval:seconds repeats:NO block:^(NSTimer *timer) { look(); }];
    sg_clock.tolerance = 0.2;
}

// Whether one is ahead, asked again as the last one comes: one timer for a song that has choruses, none for any other.
static void look(void) {
    [sg_clock invalidate];
    sg_clock = nil;
    if (sg_shares && justJumped()) {
        // The button stays for a second quick tap, which would otherwise land on the bar behind it, and until the
        // player says where it is.
        lookIn(MAX(0, kCatchUp - (CACurrentMediaTime() - sg_jumpedAt)) + 0.05);
        return;
    }
    BOOL ahead = sg_shares && nextStart() != NSNotFound;
    if (ahead != sg_ahead) {
        sg_ahead = ahead;
        [NSNotificationCenter.defaultCenter postNotificationName:SGRChorusDidChangeNotification object:nil];
    }
    SPTPlayerState *state = SGPlayerState();
    if (!ahead || state.isPaused) return;
    double speed = state.playbackSpeed > 0 ? state.playbackSpeed : 1;
    NSInteger wait = (NSInteger)sg_choruses.lastObject.rangeValue.location - kReachedMs - position();
    // A speed set by hand is not reported to anyone, so a long wait is looked at again on the way.
    lookIn(MIN(kLongestWait, MAX(0, wait) / 1000.0 / speed + 0.05));
}

void SGRChorusRead(void) {
    if (!SGRedesignedUI()) return;   // switched before the restart that brings the redesign
    SPTPlayerState *state = SGPlayerState();
    sg_duration = state.duration;
    sg_track = SGKaraokeTrackIn(state);
    NSString *track = SGEnabled(SGRKeyPlayerChoruses) && sg_duration > 0 ? sg_track : nil;
    NSArray<NSValue *> *choruses = track ? SGLyricsChoruses(SGKaraokeLinesForTrack(track)) : nil;
    NSInteger later = choruses ? delay() : 0;
    NSMutableArray<NSValue *> *known = [NSMutableArray array], *shares = [NSMutableArray array];
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    for (NSValue *chorus in choruses) {
        NSRange range = chorus.rangeValue;
        double start = ((double)range.location + later) / 1000 / sg_duration, end = ((double)NSMaxRange(range) + later) / 1000 / sg_duration;
        if (start >= 1) continue;   // the lines of a longer recording
        start = MAX(0, start);
        [known addObject:chorus];
        [shares addObject:[NSValue valueWithCGPoint:CGPointMake(start, MIN(1, MAX(start, end)))]];
        [starts addObject:@(start)];
    }
    sg_choruses = known;
    NSArray<NSValue *> *now = shares.count ? shares : nil;
    if (now != sg_shares && ![now isEqualToArray:sg_shares]) {
        sg_shares = now;
        SGScrubSetMarks(now ? starts : nil);
        [NSNotificationCenter.defaultCenter postNotificationName:SGRChorusDidChangeNotification object:nil];
        if (now) SGLog(@"redesign player: %lu choruses marked", (unsigned long)now.count);
    }
    look();
}

void SGRChorusJump(void) {
    NSInteger start = sg_shares ? nextStart() : NSNotFound;
    if (start == NSNotFound) {
        look();
        return;
    }
    sg_jumpedIn = sg_track;
    sg_jumpedTo = start;
    sg_jumpedAt = CACurrentMediaTime();
    SGPlayFeedback(SGFeedbackSkip);
    // The lines show the lyrics' delay later than the song, so its sound is that much past them, as for a line tapped.
    SGRSeekTapForget();
    SGKaraokeSeek(start + delay());
    look();
}

@interface SGRChorusWatcher : NSObject <SGPlayerStateObserver>
@end

@implementation SGRChorusWatcher
- (void)playerStateDidChange:(SPTPlayerState *)state {
    SGRChorusRead();
}
// A seek, another speed, or the length of a song that was not known as it began.
- (void)playerStateDidReport:(SPTPlayerState *)state {
    if (state.duration != sg_duration) SGRChorusRead();
    else if (sg_shares) look();
}
- (void)linesKept:(NSNotification *)note {
    if ([note.object isEqual:sg_track]) SGRChorusRead();
}
- (void)delayMoved {
    if (sg_shares) SGRChorusRead();
}
- (void)cameToFront {
    if (sg_shares) look();
}
@end

void SGRChorusStart(void) {
    static SGRChorusWatcher *watcher;
    watcher = [SGRChorusWatcher new];
    SGAddPlayerStateObserver(watcher);
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:watcher selector:@selector(linesKept:) name:SGKaraokeLinesKeptNotification object:nil];
    [center addObserver:watcher selector:@selector(delayMoved) name:SGLyricsDelayDidChangeNotification object:nil];
    [center addObserver:watcher selector:@selector(cameToFront) name:UIApplicationDidBecomeActiveNotification object:nil];
}

#pragma mark - the marks

const CGFloat SGRChorusSoftEdge = 4;
static const CGFloat kLeastStretch = 10, kLeastApart = 4;

NSArray<NSValue *> *SGRChorusStretches(CGFloat length) {
    NSMutableArray<NSValue *> *stretches = [NSMutableArray array];
    for (NSValue *share in length > 0 ? sg_shares : nil) {
        CGFloat start = share.CGPointValue.x * length, end = MIN(length, MAX(share.CGPointValue.y * length, start + kLeastStretch));
        start = MAX(0, MIN(start, end - kLeastStretch));
        CGPoint before = stretches.lastObject.CGPointValue;
        if (stretches.count && start - before.y < kLeastApart) {
            start = before.x;
            end = MAX(end, before.y);
            [stretches removeLastObject];
        }
        [stretches addObject:[NSValue valueWithCGPoint:CGPointMake(start, end)]];
    }
    return stretches;
}

@interface SGRChorusStretch : UIView
@end
@implementation SGRChorusStretch
+ (Class)layerClass { return CAGradientLayer.class; }
@end

@implementation SGRChorusMarks {
    NSMutableArray<SGRChorusStretch *> *_stretches;
    CGRect _bar;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    self.clipsToBounds = YES;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.hidden = YES;
    _stretches = [NSMutableArray array];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(place) name:SGRChorusDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(place) name:UIAccessibilityDarkerSystemColorsStatusDidChangeNotification object:nil];
    return self;
}

- (void)placeOn:(CGRect)bar {
    if (CGRectEqualToRect(bar, _bar)) return;
    _bar = bar;
    [self place];
}

- (void)place {
    self.bounds = CGRectMake(0, 0, _bar.size.width, _bar.size.height);
    self.center = CGPointMake(CGRectGetMidX(_bar), CGRectGetMidY(_bar));
    self.layer.cornerRadius = _bar.size.height / 2;
    NSArray<NSValue *> *spans = SGRChorusStretches(_bar.size.width);
    self.hidden = !spans.count;
    while (_stretches.count > spans.count) {
        [_stretches.lastObject removeFromSuperview];
        [_stretches removeLastObject];
    }
    UIColor *white = [UIColor colorWithWhite:1 alpha:UIAccessibilityDarkerSystemColorsEnabled() ? 0.6 : 0.37], *clear = [UIColor colorWithWhite:1 alpha:0];
    for (NSUInteger i = 0; i < spans.count; i++) {
        CGPoint span = spans[i].CGPointValue;
        CGRect frame = CGRectMake(span.x, 0, span.y - span.x, _bar.size.height);
        if (i == _stretches.count) {
            [_stretches addObject:[[SGRChorusStretch alloc] initWithFrame:frame]];
            [self addSubview:_stretches[i]];
        }
        _stretches[i].frame = frame;
        CAGradientLayer *layer = (CAGradientLayer *)_stretches[i].layer;
        CGFloat soft = SGRChorusSoftEdge / frame.size.width;
        layer.startPoint = CGPointMake(0, 0.5);
        layer.endPoint = CGPointMake(1, 0.5);
        layer.colors = @[(id)clear.CGColor, (id)white.CGColor, (id)white.CGColor, (id)clear.CGColor];
        layer.locations = @[@0, @(soft), @(1 - soft), @1];
    }
}
@end

#pragma mark - the button

static const CGFloat kLeastTouchWidth = 64;
static const NSTimeInterval kLinger = 0.6;   // how long a button that has gone still takes a tap

@implementation SGRChorusButton {
    UIView *_face;   // what fades: the button itself still takes a tap meant for it as it goes
    UILabel *_word;
    UIImageView *_chevrons;
    BOOL _shown;
    NSUInteger _turn;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _word = [UILabel new];
    _word.text = SGL(@"Chorus");
    _chevrons = [UIImageView new];
    _chevrons.contentMode = UIViewContentModeCenter;
    _face = [UIView new];
    _face.userInteractionEnabled = NO;
    [_face addSubview:_word];
    [_face addSubview:_chevrons];
    [self addSubview:_face];
    SGRChipStyle(_face);
    _reach = UIEdgeInsetsMake(6, 12, 8, 12);
    _fits = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = self.largeContentTitle = SGL(@"Next chorus");
    self.showsLargeContentViewer = YES;
    [self addInteraction:[UILargeContentViewerInteraction new]];
    [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(show) name:SGRChorusDidChangeNotification object:nil];
    _shown = SGRChorusAhead();
    self.hidden = !_shown;
    self.isAccessibilityElement = _shown;
    return self;
}

- (void)tapped { SGRChorusJump(); }

- (BOOL)accessibilityActivate {
    [self sendActionsForControlEvents:UIControlEventTouchUpInside];
    return YES;
}

- (void)setFits:(BOOL)fits {
    if (_fits == fits) return;
    _fits = fits;
    [self show];
}

- (void)show {
    BOOL shown = _fits && SGRChorusAhead();
    if (shown == _shown) return;
    _shown = shown;
    self.isAccessibilityElement = shown;
    if (shown && self.hidden) {
        self.hidden = NO;
        _face.alpha = 0;
    }
    NSUInteger turn = ++_turn;
    [UIView animateWithDuration:self.window ? 0.2 : 0 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self->_face.alpha = shown ? 1 : 0;
    } completion:nil];
    if (shown) return;
    __weak SGRChorusButton *button = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kLinger * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGRChorusButton *gone = button;
        if (gone && gone->_turn == turn) gone.hidden = YES;
    });
}

- (void)setPlain:(BOOL)plain {
    _plain = plain;
    _face.backgroundColor = nil;
    if (!plain) SGRChipStyle(_face);
    [self invalidateIntrinsicContentSize];
    [self setNeedsLayout];
}

- (void)takeLook:(UILabel *)time {
    if (![_word.font isEqual:time.font]) {
        _word.font = time.font;
        _chevrons.image = SGRChipGlyph(@"chevron.forward.2", time.font);
        [self invalidateIntrinsicContentSize];
        [self setNeedsLayout];
    }
    UIColor *ink = _plain ? time.textColor : SGRChipInk(time);
    if (![_word.textColor isEqual:ink]) _word.textColor = _chevrons.tintColor = ink;
}

- (void)placeAt:(CGPoint)middle like:(UILabel *)time {
    [self takeLook:time];
    CGSize size = self.intrinsicContentSize;
    self.bounds = CGRectMake(0, 0, size.width, size.height);
    self.center = middle;
}

- (CGSize)intrinsicContentSize {
    CGSize word = _word.intrinsicContentSize;
    CGFloat x = _plain ? 0 : SGRChipInsetX, y = _plain ? 0 : SGRChipInsetY;
    return CGSizeMake(ceil(word.width) + SGRChipGlyphGap + ceil(_chevrons.image.size.width) + 2 * x, ceil(word.height) + 2 * y);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    _face.frame = self.bounds;
    CGFloat x = _plain ? 0 : SGRChipInsetX;
    CGFloat chevrons = ceil(_chevrons.image.size.width), word = MAX(0, size.width - 2 * x - chevrons - SGRChipGlyphGap);
    BOOL mirrored = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    _word.frame = CGRectMake(mirrored ? x + chevrons + SGRChipGlyphGap : x, 0, word, size.height);
    _chevrons.frame = CGRectMake(mirrored ? x : size.width - x - chevrons, 0, chevrons, size.height);
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGRect touched = UIEdgeInsetsInsetRect(self.bounds, UIEdgeInsetsMake(-_reach.top, -_reach.left, -_reach.bottom, -_reach.right));
    CGFloat missing = kLeastTouchWidth - touched.size.width;
    if (missing > 0) touched = CGRectInset(touched, -missing / 2, 0);
    return CGRectContainsPoint(touched, point);
}

- (void)setHighlighted:(BOOL)highlighted {
    if (highlighted == self.highlighted) return;
    [super setHighlighted:highlighted];
    CGFloat alpha = highlighted ? 0.5 : 1;
    void (^dim)(void) = ^{ self->_word.alpha = self->_chevrons.alpha = alpha; };
    if (highlighted) dim();
    else [UIView animateWithDuration:0.2 animations:dim];
}
@end
