#import "SGRLyricLine.h"
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Lyrics/KaraokeLines.h"
#import "Shared/Player/PlayerState.h"
#import "Player.h"

static const CGFloat kDim = 0.45, kDimContrast = 0.65;   // the part not sung yet
static const CGFloat kFeather = 12;                      // the soft edge of the sweep
static const CGFloat kFadeIn = 12, kFadeOut = 24;        // a long line's two ends
static const CGFloat kChevronGap = 8, kChevronSize = 11;
static const CGFloat kTapReach = 12;   // not under the row, where the progress bar's own touches begin
// One line, or the dots, for another: out first, then in. Both begin at the row's start, so seen at once they ran through
// each other, and a longer line stood faint beside the end of a short one.
static const NSTimeInterval kOut = 0.1, kIn = 0.15;
// A clock this far from the song's is set again; closer, it is left to run.
static const double kSlack = 0.05;
// An animation's begin time on the clock layer: past zero, which Core Animation reads as now.
static const CFTimeInterval kEpoch = 1000;

static void fadeOut(UIView *view) {
    [UIView animateWithDuration:kOut delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{ view.alpha = 0; } completion:^(BOOL finished) { [view removeFromSuperview]; }];
}

static void fadeIn(UIView *view) {
    view.alpha = 0;
    [UIView animateWithDuration:kIn delay:kOut options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ view.alpha = 1; } completion:nil];
}

#pragma mark - one line

@interface SGRLyricRun : UIView
@property (nonatomic, readonly) SGKaraokeLine *line;
// Where the words end, chevron and all, from the row's leading edge.
@property (nonatomic, readonly) CGFloat reach;
- (instancetype)initWithLine:(SGKaraokeLine *)line text:(SGKaraokeLine *)text font:(UIFont *)font size:(CGSize)size leftward:(BOOL)leftward;
- (void)showMs:(double)ms speed:(double)speed;   // speed 0 for a song that stands still
- (void)stop;                                    // where it is
@end

@implementation SGRLyricRun {
    CALayer *_clock;
}

static UILabel *label(SGKaraokeLine *line, UIFont *font, CGFloat width, CGFloat height, CGFloat white, BOOL rightToLeft) {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, width, height)];
    label.font = font;
    label.textColor = [UIColor colorWithWhite:1 alpha:white];
    label.lineBreakMode = NSLineBreakByClipping;
    label.textAlignment = rightToLeft ? NSTextAlignmentRight : NSTextAlignmentLeft;
    label.text = SGKaraokeLineText(line);
    return label;
}

// White, clear at one end over `soft` points.
static CAGradientLayer *fade(CGRect frame, CGFloat soft, BOOL atRight) {
    CAGradientLayer *mask = [CAGradientLayer layer];
    mask.frame = frame;
    mask.colors = @[(id)UIColor.clearColor.CGColor, (id)UIColor.whiteColor.CGColor];
    mask.startPoint = CGPointMake(atRight ? 1 : 0, 0.5);
    mask.endPoint = CGPointMake(atRight ? 1 - soft / frame.size.width : soft / frame.size.width, 0.5);
    return mask;
}

// Where each word starts and ends, from where the line's reading starts.
static NSArray<NSNumber *> *wordEnds(SGKaraokeLine *line, UIFont *font, CGFloat *width) {
    NSMutableArray<NSNumber *> *ends = [NSMutableArray array];
    NSMutableString *text = [NSMutableString string];
    NSDictionary *attributes = @{NSFontAttributeName: font};
    for (SGKaraokeWord *word in line.words) {
        if (text.length && !word.joined) [text appendString:@" "];
        [ends addObject:@([text sizeWithAttributes:attributes].width)];
        [text appendString:word.text];
        [ends addObject:@([text sizeWithAttributes:attributes].width)];
    }
    *width = ceil(ends.lastObject.doubleValue);
    return ends;
}

static CAKeyframeAnimation *timeline(NSString *path, NSArray<NSValue *> *points, CGFloat (^value)(CGFloat x)) {
    double length = MAX(points.lastObject.CGPointValue.x, 0.01);
    NSMutableArray *times = [NSMutableArray arrayWithObject:@0], *values = [NSMutableArray arrayWithObject:@(value(points.firstObject.CGPointValue.y))];
    for (NSValue *point in points) {
        [times addObject:@(MIN(1, point.CGPointValue.x / length))];
        [values addObject:@(value(point.CGPointValue.y))];
    }
    [times addObject:@1];
    [values addObject:values.lastObject];
    CAKeyframeAnimation *run = [CAKeyframeAnimation animationWithKeyPath:path];
    run.keyTimes = times;
    run.values = values;
    run.duration = length;
    run.beginTime = kEpoch;
    run.fillMode = kCAFillModeBoth;
    run.removedOnCompletion = NO;
    return run;
}

// The steps of a line shown in parts: it goes and comes back at each, and is never seen to move.
static CAKeyframeAnimation *steps(NSArray<NSValue *> *parts, CGFloat (^value)(CGFloat x)) {
    double length = parts.lastObject.CGPointValue.x + 1;
    NSMutableArray *times = [NSMutableArray array], *values = [NSMutableArray array];
    for (NSValue *part in parts) {
        [times addObject:@(part.CGPointValue.x / length)];
        [values addObject:@(value(part.CGPointValue.y))];
    }
    [times addObject:@1];
    CAKeyframeAnimation *run = [CAKeyframeAnimation animationWithKeyPath:@"position.x"];
    run.calculationMode = kCAAnimationDiscrete;
    run.keyTimes = times;
    run.values = values;
    run.duration = length;
    run.beginTime = kEpoch;
    run.fillMode = kCAFillModeBoth;
    run.removedOnCompletion = NO;
    return run;
}

static CAKeyframeAnimation *blinks(NSArray<NSValue *> *parts) {
    double length = parts.lastObject.CGPointValue.x + 1, last = 0;
    NSMutableArray *times = [NSMutableArray arrayWithObject:@0], *values = [NSMutableArray arrayWithObject:@1];
    for (NSUInteger i = 1; i < parts.count; i++) {
        double t = parts[i].CGPointValue.x, out = MAX(last, t - 0.12), in = t + 0.15;
        for (NSArray *key in @[@[@(out), @1], @[@(MAX(out, t)), @0], @[@(in), @1]]) {
            [times addObject:@(MIN(1, [key[0] doubleValue] / length))];
            [values addObject:key[1]];
        }
        last = in;
    }
    [times addObject:@1];
    [values addObject:@1];
    CAKeyframeAnimation *run = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    run.keyTimes = times;
    run.values = values;
    run.duration = length;
    run.beginTime = kEpoch;
    run.fillMode = kCAFillModeBoth;
    run.removedOnCompletion = NO;
    return run;
}

// `text` is the line as it is shown, in Latin letters where the listener reads those instead. `leftward` is an app laid
// out right to left; the line can read the other way from it.
- (instancetype)initWithLine:(SGKaraokeLine *)line text:(SGKaraokeLine *)text font:(UIFont *)font size:(CGSize)size leftward:(BOOL)leftward {
    if (!(self = [super initWithFrame:(CGRect){CGPointZero, size}])) return nil;
    _line = line;
    self.userInteractionEnabled = NO;
    UIImageView *chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.forward" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:kChevronSize weight:UIImageSymbolWeightSemibold]]];
    chevron.tintColor = [UIColor colorWithWhite:1 alpha:SGRIncreaseContrast() ? kDimContrast : kDim];
    CGFloat arrow = ceil(chevron.bounds.size.width);

    CGFloat width = 0;
    NSArray<NSNumber *> *ends = wordEnds(text, font, &width);
    CGFloat most = size.width - arrow - kChevronGap, shown = MIN(width, most);
    BOOL longer = width > most, reversed = SGKaraokeReadsRightToLeft(SGKaraokeLineText(text));
    _reach = shown + kChevronGap + arrow;
    // The words' part of the row, against its leading edge, and the chevron after it.
    CGRect row = CGRectMake(leftward ? size.width - shown : 0, 0, shown, size.height);
    chevron.center = CGPointMake(leftward ? CGRectGetMinX(row) - kChevronGap - arrow / 2 : CGRectGetMaxX(row) + kChevronGap + arrow / 2, size.height / 2);
    [self addSubview:chevron];

    UIView *window = [[UIView alloc] initWithFrame:row];
    [self addSubview:window];
    // Only the clock layer's time follows the song's; the fades of the views around it keep their own.
    UIView *clock = [[UIView alloc] initWithFrame:window.bounds];
    [window addSubview:clock];
    _clock = clock.layer;
    UIView *words = [[UIView alloc] initWithFrame:CGRectMake(reversed ? shown - width : 0, 0, width, size.height)];
    [clock addSubview:words];

    BOOL swept = text.timing == SGKaraokeTimingWords || (text.timing == SGKaraokeTimingLine && SGFlag(SGKeyLyricsSimulateWords, NO));
    NSArray<NSValue *> *sweep = SGRLyricSweep(text, ends);
    UILabel *bright = label(text, font, width, size.height, 1, reversed);
    if (swept) {
        [words addSubview:label(text, font, width, size.height, SGRIncreaseContrast() ? kDimContrast : kDim, reversed)];
        CAGradientLayer *lit = [CAGradientLayer layer];
        CGFloat wide = width + kFeather;
        lit.colors = @[(id)UIColor.whiteColor.CGColor, (id)UIColor.whiteColor.CGColor, (id)UIColor.clearColor.CGColor];
        lit.locations = @[@0, @(width / wide), @1];
        lit.startPoint = CGPointMake(reversed ? 1 : 0, 0.5);
        lit.endPoint = CGPointMake(reversed ? 0 : 1, 0.5);
        lit.bounds = CGRectMake(0, 0, wide, size.height + 8);
        // At 0 all of the mask is before the line, at its width the soft edge is past the end.
        CGFloat (^place)(CGFloat) = ^CGFloat(CGFloat x) {
            CGFloat edge = width > 0 ? x * wide / width : 0;
            return reversed ? width - edge + wide / 2 : edge - wide / 2;
        };
        lit.position = CGPointMake(place(0), size.height / 2);
        [lit addAnimation:timeline(@"position.x", sweep, place) forKey:@"sung"];
        bright.layer.mask = lit;
    }
    [words addSubview:bright];

    if (longer) {
        // Its end fades out inside the row. What has gone by fades at the row's start, by a mask that comes in from beside
        // the row over the first points the line moves: a line at its start is whole.
        window.layer.mask = fade(CGRectMake(0, -4, shown, size.height + 8), kFadeOut, !reversed);
        CAGradientLayer *gone = fade(CGRectMake(reversed ? 0 : -kFadeIn, -4, shown + kFadeIn, size.height + 8), kFadeIn, reversed);
        clock.layer.mask = gone;
        CGFloat beside = gone.position.x;
        CGFloat (^cover)(CGFloat) = ^CGFloat(CGFloat x) { return reversed ? beside - MIN(x, kFadeIn) : beside + MIN(x, kFadeIn); };
        CGFloat start = words.center.x, room = shown - kFadeOut;
        CGFloat (^place)(CGFloat) = ^CGFloat(CGFloat x) { return reversed ? start + x : start - x; };
        if (SGRReduceMotion()) {
            NSArray<NSValue *> *parts = SGRLyricParts(text, ends, width, room);
            [words.layer addAnimation:steps(parts, place) forKey:@"part"];
            [gone addAnimation:steps(parts, cover) forKey:@"part"];
            [words.layer addAnimation:blinks(parts) forKey:@"blink"];
        } else {
            NSArray<NSValue *> *glide = SGRLyricGlide(sweep, width, room);
            [words.layer addAnimation:timeline(@"position.x", glide, place) forKey:@"glide"];
            [gone addAnimation:timeline(@"position.x", glide, cover) forKey:@"glide"];
        }
    }
    return self;
}

- (void)showMs:(double)ms speed:(double)speed {
    CFTimeInterval parent = [_clock.superlayer convertTime:CACurrentMediaTime() fromLayer:nil];
    double local = kEpoch + (ms - _line.start) / 1000.0, now = (parent - _clock.beginTime) * _clock.speed + _clock.timeOffset;
    if (fabs(_clock.speed - speed) < 0.001 && fabs(now - local) < kSlack) return;
    [self setClock:local speed:speed at:parent];
}

- (void)stop {
    if (_clock.speed == 0) return;
    CFTimeInterval parent = [_clock.superlayer convertTime:CACurrentMediaTime() fromLayer:nil];
    [self setClock:(parent - _clock.beginTime) * _clock.speed + _clock.timeOffset speed:0 at:parent];
}

- (void)setClock:(double)local speed:(double)speed at:(CFTimeInterval)parent {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _clock.speed = (float)speed;
    _clock.timeOffset = local;
    _clock.beginTime = parent;
    [CATransaction commit];
}

@end

#pragma mark - the row

@interface SGRLyricLineView () <SGPlayerStateObserver>
@end

@implementation SGRLyricLineView {
    NSString *_track;
    NSArray<SGKaraokeLine *> *_kept, *_lines;   // as the store has them, and of them the ones shown
    BOOL _japanese;
    SGRLyricRun *_run;
    SGKaraokeBreakView *_dots;   // the lyrics page's, through a break; in a view of their own, which fades
    NSInteger _dotsTo;           // when the singing goes on after them
    CGFloat _builtWidth;
    NSTimer *_wake;
    BOOL _away;                // not seen since the last line it showed
}

+ (UIFont *)font {
    return SGRFont(UIFontTextStyleCallout, UIFontWeightSemibold, UIContentSizeCategoryExtraExtraExtraLarge);
}

+ (CGFloat)rowHeight {
    return ceil([self font].lineHeight);
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)]];
    SGAddPlayerStateObserver(self);
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(linesKept:) name:SGKaraokeLinesKeptNotification object:nil];
    [center addObserver:self selector:@selector(follow) name:SGLyricsDelayDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(redraw) name:SGLyricsDisplayDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(redraw) name:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(follow) name:SGRCoveringWindowDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(follow) name:UIApplicationWillResignActiveNotification object:nil];
    // Core Animation drops the timelines in the background.
    [center addObserver:self selector:@selector(redraw) name:UIApplicationDidBecomeActiveNotification object:nil];
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_wake invalidate];
}

- (void)setHeld:(BOOL)held {
    if (_held == held) return;
    _held = held;
    [self follow];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self redraw];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self redraw];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.bounds.size.width != _builtWidth) [self redraw];
}

- (void)playerStateDidChange:(SPTPlayerState *)state { [self follow]; }
- (void)playerStateDidReport:(SPTPlayerState *)state { [self follow]; }

// The song just reported and where it is: the player itself still names the one before as a song begins, and says where
// that one was.
static NSString *songTrack(void) {
    return SGKaraokeTrackIn(SGPlayerState());
}

static NSInteger songMs(void) {
    SPTPlayerState *state = SGPlayerState();
    if (!state) return NSIntegerMin;
    return (NSInteger)((state.isPaused ? state.positionAsOfTimestamp : state.position) * 1000) - SGLyricsDelayMs() - SGLyricsTrackOffsetMs(songTrack());
}

- (void)linesKept:(NSNotification *)note {
    if ([note.object isEqual:songTrack()]) [self follow];
}

- (BOOL)isSeen {
    return !_held && self.window && self.bounds.size.width > 0 && !SGRCoveredByWindow(self)
        && UIApplication.sharedApplication.applicationState != UIApplicationStateBackground;
}

// The same line drawn afresh, in place.
- (void)redraw {
    _builtWidth = self.bounds.size.width;
    [_run removeFromSuperview];
    _run = nil;
    [self dropDots];
    // A turn of the device lays the row out inside its own animation, which would move the new words into place.
    [UIView performWithoutAnimation:^{ [self follow]; }];
}

- (void)dropDots {
    [_dots.superview removeFromSuperview];
    _dots = nil;
}

- (void)readLines {
    NSString *track = songTrack();
    NSArray<SGKaraokeLine *> *kept = track ? SGKaraokeLinesForTrack(track) : nil;
    if (kept == _kept && (track == _track || [track isEqualToString:_track])) return;
    _track = track;
    _kept = kept;
    _lines = SGRLyricRowLines(kept);
    _japanese = _lines && SGLyricsLooksJapanese(_lines);
}

- (void)follow {
    [_wake invalidate];
    _wake = nil;
    if (!self.isSeen) {
        [_run stop];
        [_dots showTime:songMs() running:NO at:CACurrentMediaTime()];
        _away = YES;
        return;
    }
    [self readLines];
    NSInteger position = songMs();
    if (!_lines || position == NSIntegerMin) {
        [self show:nil];
        [self showDots:(SGRLyricMoment){0} at:0 speed:0];
        return;
    }
    SPTPlayerState *state = SGPlayerState();
    double speed = state.isPaused ? 0 : state.playbackSpeed;   // 0 as well while the song waits for the network
    SGRLyricMoment moment = SGRLyricMomentAt(_lines, position);
    SGKaraokeLine *line = moment.line < 0 ? nil : _lines[(NSUInteger)moment.line];
    if (_away && _run.line != line) {
        [_run removeFromSuperview];   // the song has moved on: no fade from a line of before
        _run = nil;
    }
    if (_away && (line || _dotsTo != moment.restTo)) [self dropDots];
    _away = NO;
    [self show:line];
    [_run showMs:position speed:speed];
    [self showDots:moment at:position speed:speed];
    if (speed <= 0 || moment.change < 0) return;
    __weak SGRLyricLineView *weakSelf = self;
    _wake = [NSTimer timerWithTimeInterval:MAX(0.02, (moment.change - position) / 1000.0 / speed) repeats:NO block:^(NSTimer *timer) { [weakSelf follow]; }];
    _wake.tolerance = 0.02;
    [NSRunLoop.mainRunLoop addTimer:_wake forMode:NSRunLoopCommonModes];
}

- (void)show:(SGKaraokeLine *)line {
    if (line == _run.line && (line != nil) == (_run != nil)) return;
    SGRLyricRun *old = _run, *run = nil;
    if (line) {
        SGKaraokeLine *text = line;
        if (SGFlag(SGKeyLyricsRomanised, NO) && SGFlag(SGKeyLyricsRomanisedReplace, NO)) text = SGLyricsRomanisedLine(line, _japanese) ?: line;
        run = [[SGRLyricRun alloc] initWithLine:line text:text font:[SGRLyricLineView font] size:self.bounds.size
                                       leftward:self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft];
        [self addSubview:run];
    }
    _run = run;
    // Better lines of the song came, and the one sung says the same in them: nothing to see but its timing.
    if (old && run && [_lines indexOfObjectIdenticalTo:old.line] == NSNotFound && [SGKaraokeLineText(old.line) isEqualToString:SGKaraokeLineText(line)]) {
        [old removeFromSuperview];
        return;
    }
    if (run) fadeIn(run);
    if (old) fadeOut(old);
}

// Only before a line, and in a break as long as the lyrics page asks for.
- (void)showDots:(SGRLyricMoment)moment at:(NSInteger)ms speed:(double)speed {
    BOOL rests = moment.line < 0 && moment.restTo - moment.restFrom >= SGKaraokeBreakMinMs;
    if (_dots && (!rests || _dotsTo != moment.restTo)) {
        UIView *old = _dots.superview;
        _dots = nil;
        fadeOut(old);
    }
    if (!rests) return;
    if (!_dots) {
        UIView *holder = [[UIView alloc] initWithFrame:self.bounds];
        holder.userInteractionEnabled = NO;
        _dots = [[SGKaraokeBreakView alloc] initWithFont:[SGRLyricLineView font]];
        _dots.frame = holder.bounds;
        _dots.right = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        for (SGKaraokeLine *line in _lines) {
            if (line.start != moment.restTo) continue;
            _dots.rightToLeft = SGKaraokeReadsRightToLeft(SGKaraokeLineText(line));   // they fill the way it reads
            break;
        }
        [_dots playFrom:moment.restFrom to:moment.restTo];
        _dotsTo = moment.restTo;
        [holder addSubview:_dots];
        [self addSubview:holder];
        [_dots layoutIfNeeded];
        fadeIn(holder);   // their own coming in is over by the time the line before them goes
    }
    // They count in their view's own time, which goes at the song's speed.
    if (speed > 0 && _dots.layer.speed != (float)speed) _dots.layer.speed = (float)speed;
    [_dots showTime:ms running:speed > 0 at:CACurrentMediaTime()];
}

#pragma mark - touches and VoiceOver

- (void)tapped {
    if (SGRPlayerLyricsOpen()) return;
    SGRPlayerToggleLyrics();
}

// The words and the chevron, or the dots, and a finger's reach around them. An empty row takes nothing.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (!_run && !_dots) return NO;
    CGFloat width = self.bounds.size.width, reach = MAX(44, _run.reach);
    BOOL leftward = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGRect touch = CGRectMake(leftward ? width - reach : 0, 0, reach, self.bounds.size.height);
    return CGRectContainsPoint(UIEdgeInsetsInsetRect(touch, UIEdgeInsetsMake(-kTapReach, -kTapReach, 0, -kTapReach)), point);
}

// One element, read as the line there is when it is asked; the dots are none. Its words change under it with no announcement.
- (BOOL)isAccessibilityElement { return _run != nil && !_held; }
- (NSString *)accessibilityLabel { return _run ? SGKaraokeLineText(_run.line) : nil; }
- (NSString *)accessibilityHint { return SGL(@"Opens the lyrics"); }
- (UIAccessibilityTraits)accessibilityTraits { return UIAccessibilityTraitButton; }
- (BOOL)accessibilityActivate {
    if (!_run) return NO;
    [self tapped];
    return YES;
}

@end
