// The landscape player's progress bar (PlayerLandscape.h). Spotify's own slider stays with the portrait player, and
// this one looks and feels as that does: the bar grows under the finger, and the taps are the ones ControlHaptics.x
// plays for it.
#import "PlayerChip.h"
#import "Core/SGLanguage.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Haptics/Haptics.h"
#import "PlayerChorus.h"
#import "PlayerLandscape.h"

static const CGFloat kTrackRest = 7, kTrackHeld = 12, kStretch = 5;
static const CGFloat kTrackMiddle = 14, kTimesTop = 25 + SGRChipRowDrop;   // from the control's top
// Where the player says it is this far from where the finger let go, it has not caught up yet, for so long at most.
static const double kCaughtUp = 1.5;
static const CFTimeInterval kCatchUp = 1.5;
static const double kStep = 15;   // seconds a VoiceOver swipe moves by

NSString *SGRPlayerTimeText(double seconds) {
    NSInteger whole = (NSInteger)seconds;
    NSInteger h = whole / 3600, m = whole / 60 % 60, s = whole % 60;
    return h ? [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)h, (long)m, (long)s]
             : [NSString stringWithFormat:@"%ld:%02ld", (long)m, (long)s];
}

@implementation SGRPlayerScrubber {
    UIView *_track, *_fill;
    SGRChorusMarks *_marks;
    UILabel *_played, *_left;
    double _seconds, _duration;
    double _grabbedAt;        // the position as the finger landed
    CGFloat _grabX;
    BOOL _held;
    double _seekedTo;
    CFTimeInterval _seekedAt;
    SGScrub _scrub;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _track = [UIView new];
    _track.userInteractionEnabled = NO;
    _track.clipsToBounds = YES;
    _track.layer.cornerCurve = kCACornerCurveContinuous;
    _fill = [UIView new];
    _fill.backgroundColor = UIColor.whiteColor;
    [_track addSubview:_fill];
    [self addSubview:_track];
    _marks = [SGRChorusMarks new];
    [_track insertSubview:_marks belowSubview:_fill];
    _played = [UILabel new];
    _left = [UILabel new];
    // The bar runs from left to right in every language.
    _played.textAlignment = NSTextAlignmentLeft;
    _left.textAlignment = NSTextAlignmentRight;
    [self addSubview:_played];
    [self addSubview:_left];
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = SGL(@"Track position");
    self.accessibilityTraits = UIAccessibilityTraitAdjustable;
    [self applyStyle];
    return self;
}

- (void)applyStyle {
    UIFont *font = SGRMonospacedDigitsFont(SGRFont(UIFontTextStyleFootnote, UIFontWeightMedium, UIContentSizeCategoryExtraExtraLarge));
    _played.font = _left.font = font;
    _played.textColor = _left.textColor = _held ? SGRPrimary() : SGRSecondary();
    _track.backgroundColor = [UIColor colorWithWhite:1 alpha:0.24];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self applyStyle];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, height = _held ? kTrackHeld : kTrackRest, out = _held ? kStretch : 0;
    _track.frame = CGRectMake(-out, kTrackMiddle - height / 2, width + 2 * out, height);
    _track.layer.cornerRadius = height / 2;
    [_marks placeOn:_track.bounds];
    CGFloat line = ceil(_played.font.lineHeight);
    _played.frame = CGRectMake(0, kTimesTop, width / 2, line);
    _left.frame = CGRectMake(width / 2, kTimesTop, width / 2, line);
    [self showSeconds];
}

- (void)showSeconds {
    CGSize size = _track.bounds.size;
    CGFloat scale = self.traitCollection.displayScale ?: 3;
    CGRect frame = CGRectMake(0, 0, _duration > 0 ? round(size.width * _seconds / _duration * scale) / scale : 0, size.height);
    if (!CGRectEqualToRect(_fill.frame, frame)) _fill.frame = frame;
    NSString *played = SGRPlayerTimeText(_seconds), *left = [@"-" stringByAppendingString:SGRPlayerTimeText(_duration - floor(_seconds))];
    if (![_played.text isEqualToString:played]) _played.text = played;
    if (![_left.text isEqualToString:left]) _left.text = left;
}

- (void)showPosition:(double)position duration:(double)duration {
    duration = isfinite(duration) ? MAX(0, duration) : 0;
    if (duration != _duration) {
        // Another track: the finger's hold on the last one's place, or its seek, says nothing about this one's.
        if (_held) [self setHeld:NO];
        _seekedAt = 0;
        _duration = duration;
        self.enabled = duration > 0;
    }
    if (_held) return;
    if (_seekedAt > 0 && CACurrentMediaTime() - _seekedAt < kCatchUp && fabs(position - _seekedTo) > kCaughtUp) return;
    _seconds = isfinite(position) ? MIN(MAX(0, position), duration) : 0;
    [self showSeconds];
}

#pragma mark - the finger

- (void)setHeld:(BOOL)held {
    _held = held;
    SGRAnimate(SGRMotionLayout, ^{
        [self applyStyle];
        [self setNeedsLayout];
        [self layoutIfNeeded];
    }, nil);
}

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    if (_duration <= 0) return NO;
    _grabX = [touch locationInView:self].x;
    _grabbedAt = _seconds;
    SGScrubBegan(&_scrub, _seconds / _duration, YES);
    [self setHeld:YES];
    return YES;
}

- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    if (!_held) return NO;
    CGFloat width = MAX(1, self.bounds.size.width);
    _seconds = MIN(MAX(0, _grabbedAt + ([touch locationInView:self].x - _grabX) / width * _duration), _duration);
    SGScrubMoved(&_scrub, _seconds / _duration);
    [self showSeconds];
    return YES;
}

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    if (!_held) return;
    [self setHeld:NO];
    SGPlayFeedback(SGFeedbackRelease);
    [self seekTo:_seconds];
}

- (void)cancelTrackingWithEvent:(UIEvent *)event {
    if (!_held) return;
    _seconds = _grabbedAt;
    [self setHeld:NO];
}

- (void)seekTo:(double)seconds {
    if (_duration <= 0) return;
    _seconds = _seekedTo = MIN(MAX(0, seconds), _duration);
    _seekedAt = CACurrentMediaTime();
    [self showSeconds];
    if (self.seeked) self.seeked(_seconds);
}

- (void)forgetSeek { _seekedAt = 0; }

#pragma mark - VoiceOver

- (NSString *)accessibilityValue {
    static NSDateComponentsFormatter *spoken;
    if (!spoken) {
        spoken = [NSDateComponentsFormatter new];
        spoken.unitsStyle = NSDateComponentsFormatterUnitsStyleFull;
        spoken.allowedUnits = NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond;
    }
    return [NSString stringWithFormat:@"%@, %@", [spoken stringFromTimeInterval:_seconds], [spoken stringFromTimeInterval:_duration]];
}
- (void)accessibilityIncrement { [self seekTo:_seconds + kStep]; }
- (void)accessibilityDecrement { [self seekTo:_seconds - kStep]; }

@end
