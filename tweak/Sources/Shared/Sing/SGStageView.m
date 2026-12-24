// The Stage page's drawing (Sing.h): the stage from straight above, in the venue chosen, the listener at its front edge and
// each part the voice model tells apart where it is placed (SGStageSpotOf; SGStageArt.h has the drawings). A part dragged is heard as
// it moves; let go near its home it falls into it, where it plays as the song has it, and a double tap puts it there. While
// it is in the hand its home shows it faintly.
//
// Each part stands in its own light, which is as bright as the part is loud and near. The loudness is read ten times a
// second, as often as the engine measures it, and only while the drawing is in a window, Stage is on, the parts are told
// apart and heard (SGStageSounds), Spotify is in front, and neither Reduce Motion nor Low Power Mode is on; the lights
// fade to their rest otherwise. While it shows, the engine separates whatever is on the stage (SGStageShown).
//
// With Head tracking on, the listener's head turns as the user's does, by the angle the sound is turned by
// (SGStageHeadAngle), and the stage stays. It listens to the head only while it is in a window, Spotify is in front
// and Motion & Fitness is allowed (the page never asks; the switch does).
//
// VoiceOver reads each part with its place, moves it left and right as an adjustable, and nearer, farther and back
// by its actions.
//
// Threading: main thread, but for the motion handler, which hands its angle to the main queue.
#import <AVFAudio/AVFAudio.h>
#import <CoreMotion/CoreMotion.h>
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Shared/HeadGestures/HeadGestures.h"
#import "SGSingEngine.h"
#import "SGStageArt.h"
#import "Sing.h"

static NSString *const kListener = @"sing.stage.view";
static const CGFloat kMark = 44;         // a part's touch area
static const CGFloat kWidest = 210;      // the stage's radius on an iPad
static const CGFloat kAround = 30;       // from the farthest place to the drawing's edge
static const CGFloat kOver = 40, kUnder = 54;   // over the farthest place, and under the listener
static const CGFloat kListenerTop = 19;  // from the listener's middle to over the nose
static const CGFloat kHintGap = 10;      // from the drawing to the words under it
static const CGFloat kBack = 44;         // the button that puts every part back
static const CGFloat kHomePull = 12;     // a part this near its home is in it
static const CGFloat kLight = 104;       // a light's width, at the nearest place and full loudness
static const float kDegreeStep = 10, kMeterStep = 0.5f;
static const NSTimeInterval kReading = 0.1;   // as often as the engine measures

static UIColor *ink(CGFloat alpha) {
    return [UIColor colorWithWhite:1 alpha:UIAccessibilityDarkerSystemColorsEnabled() ? MIN(1, alpha * 1.8) : alpha];
}

static BOOL sameSpot(SGStageSpot a, SGStageSpot b) { return a.degrees == b.degrees && a.meters == b.meters; }

static NSString *whereText(SGStageSpot spot) {
    long degrees = lroundf(spot.degrees);
    NSString *where = !degrees ? SGL(@"Straight ahead")
                               : [NSString stringWithFormat:SGL(degrees > 0 ? @"%ld° right" : @"%ld° left"), labs(degrees)];
    return [NSString localizedStringWithFormat:@"%@, %.1f m", where, spot.meters];
}

// Around the microphone, and off the drums' home on a small stage.
static CGFloat boothSide(CGFloat size) { return size < 1 ? 46 : 62; }

@interface SGStageMark : UIView
@property (nonatomic) SGStagePlace place;
@property (nonatomic, copy) void (^moved)(SGStageSpot spot);   // from VoiceOver
@property (nonatomic, readonly) CALayer *light;                // on the floor, under every part
@property (nonatomic, readonly) UIView *ghost, *booth;         // the part's own drawing at its home; the singer's walls
@property (nonatomic, readonly) UILabel *name;
@property (nonatomic) int side;                                // of its part the name is on, an index into placeNames' tries
@property (nonatomic) float loudness;                          // 0 to 1, as its light shows it
@property (nonatomic) CGFloat size;                            // of its drawing, 1 at full size; the touch area keeps its own
@end

@implementation SGStageMark {
    UIImageView *_picture;
}

- (instancetype)initWithPlace:(SGStagePlace)place {
    if (!(self = [super initWithFrame:CGRectMake(0, 0, kMark, kMark)])) return nil;
    _place = place;
    _picture = [[UIImageView alloc] initWithImage:SGStagePartImage(place)];
    _picture.center = CGPointMake(kMark / 2, kMark / 2);
    [self addSubview:_picture];
    _light = [CALayer layer];
    _light.contents = (id)SGStageLightImage().CGImage;
    _light.bounds = CGRectMake(0, 0, kLight, kLight);
    _light.opacity = 0;
    _ghost = [[UIImageView alloc] initWithImage:SGStagePartImage(place)];
    _ghost.alpha = 0;
    if (place == SGStageVoice) _booth = [self drawnBooth];
    _name = [UILabel new];
    _name.text = [self title];
    _name.font = SGCappedFont(SGBoldTitleFont(), 22);
    _name.textColor = UIColor.whiteColor;
    _name.isAccessibilityElement = NO;   // the part says it
    // Over a light the letters keep a dark edge.
    _name.layer.shadowColor = UIColor.blackColor.CGColor;
    _name.layer.shadowOpacity = 0.9;
    _name.layer.shadowRadius = 2;
    _name.layer.shadowOffset = CGSizeZero;
    _name.layer.shouldRasterize = YES;
    _name.layer.rasterizationScale = 3;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = [self title];
    self.accessibilityTraits = UIAccessibilityTraitAdjustable;
    self.accessibilityHint = SGL(@"Swipe up or down to move it right or left.");
    __weak typeof(self) weakSelf = self;
    UIAccessibilityCustomAction *(^action)(NSString *, SGStageSpot (^)(SGStageSpot)) = ^(NSString *name, SGStageSpot (^to)(SGStageSpot)) {
        return [[UIAccessibilityCustomAction alloc] initWithName:SGL(name) actionHandler:^BOOL(UIAccessibilityCustomAction *each) {
            if (!SGStageOn()) return NO;
            [weakSelf moveTo:to(SGStageSpotOf(place))];
            UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, weakSelf.accessibilityValue);
            return YES;
        }];
    };
    self.accessibilityCustomActions = @[
        action(@"Nearer", ^(SGStageSpot spot) { return (SGStageSpot){spot.degrees, spot.meters - kMeterStep}; }),
        action(@"Farther", ^(SGStageSpot spot) { return (SGStageSpot){spot.degrees, spot.meters + kMeterStep}; }),
        action(@"Put back", ^(SGStageSpot spot) { return SGStageHome(place); }),
    ];
    return self;
}

- (void)setSize:(CGFloat)size {
    _size = size;
    _picture.transform = _ghost.transform = CGAffineTransformMakeScale(size, size);
    _booth.bounds = CGRectMake(0, 0, boothSide(size), boothSide(size));
}

- (NSString *)title {
    return SGL(@[@"Voice", @"Drums", @"Bass", @"Other", @"Band"][_place]);
}

// Voice only's room: four walls that go where the singer goes.
- (UIView *)drawnBooth {
    UIView *booth = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 62, 62)];
    booth.layer.borderWidth = 3;
    booth.layer.borderColor = ink(0.5).CGColor;
    booth.layer.cornerRadius = 10;
    booth.layer.cornerCurve = kCACornerCurveContinuous;
    booth.alpha = 0;
    return booth;
}

// By VoiceOver, which reaches a part the stage takes no finger for.
- (void)moveTo:(SGStageSpot)spot {
    if (!SGStageOn()) return;
    self.moved((SGStageSpot){fminf(90, fmaxf(-90, spot.degrees)), fminf(SGStageFarthest, fmaxf(SGStageNearest, spot.meters))});
}

- (void)accessibilityIncrement {
    SGStageSpot spot = SGStageSpotOf(_place);
    [self moveTo:(SGStageSpot){spot.degrees + kDegreeStep, spot.meters}];
}

- (void)accessibilityDecrement {
    SGStageSpot spot = SGStageSpotOf(_place);
    [self moveTo:(SGStageSpot){spot.degrees - kDegreeStep, spot.meters}];
}

- (NSString *)accessibilityValue {
    SGStageSpot spot = SGStageSpotOf(_place);
    return sameSpot(spot, SGStageHome(_place)) ? SGL(@"In its own place, as recorded") : whereText(spot);
}

@end

@implementation SGStageView {
    UIView *_stage;
    CAShapeLayer *_floor, *_boards, *_lines, *_solids, *_walls, *_reach;
    CALayer *_lights;
    CAGradientLayer *_farOff;
    UIView *_listener, *_head;
    UILabel *_you;
    NSArray<SGStageMark *> *_marks;
    UIButton *_back;
    UILabel *_caption;
    UIImpactFeedbackGenerator *_snap;
    CGFloat _radius, _drawnWidth;     // the farthest place's distance in the venue drawn
    CGFloat _size;                    // the parts' and the listener's: smaller on a small stage, or their names would not fit
    SGStageVenue _venue;
    // The part in the hand: from the finger to its middle, and whether it was moved at all.
    SGStageMark *_held;
    CGPoint _grab, _grabbedAt;
    BOOL _dragged;
    BOOL _listening, _shown;
    BOOL _moved, _warns;              // a part is off its home; the words say what keeps the stage from following the head
    NSTimer *_readings;
}

static CAShapeLayer *shapeIn(CALayer *layer, UIColor *fill, UIColor *stroke, CGFloat width) {
    CAShapeLayer *shape = [CAShapeLayer layer];
    shape.fillColor = fill.CGColor;
    shape.strokeColor = stroke.CGColor;
    shape.lineWidth = width;
    shape.lineJoin = kCALineJoinRound;
    [layer addSublayer:shape];
    return shape;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _venue = SGStageVenueNow();
    _stage = [UIView new];
    _stage.clipsToBounds = YES;
    // Left is the left ear in every language.
    _stage.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
    [self addSubview:_stage];
    _solids = shapeIn(_stage.layer, ink(0.3), nil, 0);
    _lines = shapeIn(_stage.layer, nil, ink(0.42), 1.5);
    _walls = shapeIn(_stage.layer, nil, ink(0.45), 3);
    _farOff = [CAGradientLayer layer];
    _farOff.colors = @[(id)[SGPageBackground() colorWithAlphaComponent:0].CGColor, (id)SGPageBackground().CGColor];
    [_stage.layer addSublayer:_farOff];
    _floor = shapeIn(_stage.layer, SGCardBackground(), ink(0.2), 1);
    _lights = [CALayer layer];
    [_stage.layer addSublayer:_lights];
    _boards = shapeIn(_stage.layer, nil, [UIColor colorWithWhite:0 alpha:0.55], 1);
    _reach = shapeIn(_stage.layer, nil, SGAccentMark(), 1.5);
    _reach.opacity = 0;
    _listener = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 48, 48)];
    _listener.userInteractionEnabled = NO;
    _head = SGStageListenerHead();
    UIView *body = SGStageListenerBody();
    for (UIView *view in @[body, _head]) {
        view.center = CGPointMake(24, view == body ? 26 : 24);
        [_listener addSubview:view];
    }
    NSMutableArray<SGStageMark *> *marks = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    for (int place = 0; place < SGStagePlaces; place++) {
        SGStageMark *mark = [[SGStageMark alloc] initWithPlace:place];
        mark.moved = ^(SGStageSpot spot) {
            SGSetStageSpot(place, spot);
            [weakSelf placeMarksAnimated:YES];
        };
        // A press with no wait takes the finger from the table and the page's swipe back, which a pan would share it with.
        UILongPressGestureRecognizer *drag = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(dragged:)];
        drag.minimumPressDuration = 0;
        [mark addGestureRecognizer:drag];
        UITapGestureRecognizer *twice = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tappedTwice:)];
        twice.numberOfTapsRequired = 2;
        twice.delegate = self;
        [mark addGestureRecognizer:twice];
        // One part in the hand at a time.
        mark.exclusiveTouch = YES;
        [_lights addSublayer:mark.light];
        [_stage addSubview:mark.ghost];
        if (mark.booth) [_stage addSubview:mark.booth];
        [marks addObject:mark];
    }
    [_stage addSubview:_listener];
    _you = [UILabel new];
    _you.text = SGL(@"You");
    _you.font = marks.firstObject.name.font;
    _you.textColor = UIColor.whiteColor;
    _you.isAccessibilityElement = NO;
    [_you sizeToFit];
    [_stage addSubview:_you];
    for (SGStageMark *mark in marks) [_stage addSubview:mark];
    for (SGStageMark *mark in marks) [_stage addSubview:mark.name];
    _marks = marks;
    _back = [UIButton buttonWithType:UIButtonTypeSystem];
    [_back setTitle:SGL(@"Put every part back") forState:UIControlStateNormal];
    _back.titleLabel.font = SGTitleFont();
    _back.titleLabel.adjustsFontForContentSizeCategory = YES;
    [_back setTitleColor:SGAccentMark() forState:UIControlStateNormal];
    _back.alpha = 0;
    [_back addTarget:self action:@selector(putBack) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_back];
    _caption = [UILabel new];
    _caption.font = SGSubtitleFont();
    _caption.adjustsFontForContentSizeCategory = YES;
    _caption.textColor = ink(0.75);
    _caption.textAlignment = NSTextAlignmentCenter;
    _caption.numberOfLines = 0;
    [self addSubview:_caption];
    _snap = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleRigid];
    for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification, UIApplicationDidEnterBackgroundNotification, SGSingChangedNotification,
                                      UIAccessibilityReduceMotionStatusDidChangeNotification]) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh) name:name object:nil];
    }
    // Posted on other threads.
    for (NSNotificationName name in @[NSProcessInfoPowerStateDidChangeNotification, AVAudioSessionRouteChangeNotification,
                                      AVAudioSessionSpatialPlaybackCapabilitiesChangedNotification]) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshSoon) name:name object:nil];
    }
    [self refresh];
    return self;
}

- (void)refreshSoon {
    dispatch_async(dispatch_get_main_queue(), ^{ [self refresh]; });
}

- (void)dealloc {
    [_readings invalidate];
    if (_listening) SGHeadMotionListen(kListener, nil);
    if (_shown) SGStageShown(NO);
}

#pragma mark - where things are

// The stage's radius at its largest, in a drawing this wide.
- (CGFloat)radiusFor:(CGFloat)width {
    return fmax(90, fmin(kWidest, width / 2 - kAround));
}

- (CGPoint)front {
    UIEdgeInsets sides = SGPageColumnSides(self);   // over the middle of the rows
    return CGPointMake((_stage.bounds.size.width + sides.left - sides.right) / 2, kOver + _radius);
}

// How far a part reaches from its middle, the singer's walls with it.
- (CGFloat)halfOf:(SGStageMark *)mark {
    return mark.booth && _venue == SGStageVenueVoice ? boothSide(_size) / 2 + 2 : kMark / 2 * _size + 1;
}

// The voice's home, with its name between it and the listener.
- (CGFloat)nearest {
    SGStageMark *voice = _marks[SGStageVoice];
    return fmax(fmin(64, _radius * 0.5), [self halfOf:voice] + voice.name.intrinsicContentSize.height + kListenerTop * _size + 1);
}

- (CGFloat)pointsAt:(float)meters {
    return self.nearest + (_radius - self.nearest) * (meters - SGStageNearest) / (SGStageFarthest - SGStageNearest);
}

- (CGPoint)pointOf:(SGStageSpot)spot {
    CGFloat out = [self pointsAt:spot.meters], angle = spot.degrees * M_PI / 180;
    CGPoint front = [self front];
    return CGPointMake(front.x + out * sin(angle), front.y - out * cos(angle));
}

// The place on the stage nearest to `point`, in whole degrees and tenths of a meter, or its home close to it.
- (SGStageSpot)spotOf:(CGPoint)point place:(SGStagePlace)place {
    SGStageSpot home = SGStageHome(place);
    CGPoint at = [self pointOf:home], front = [self front];
    if (hypot(point.x - at.x, point.y - at.y) <= kHomePull) return home;
    CGFloat x = point.x - front.x, y = fmax(0, front.y - point.y);
    double degrees = x || y ? atan2(x, y) * 180 / M_PI : 0;
    double meters = SGStageNearest + (hypot(x, y) - self.nearest) / (_radius - self.nearest) * (SGStageFarthest - SGStageNearest);
    return (SGStageSpot){(float)round(degrees), (float)(round(fmin(SGStageFarthest, fmax(SGStageNearest, meters)) * 10) / 10)};
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGFloat width = size.width - self.layoutMargins.left - self.layoutMargins.right;
    CGFloat caption = ceil([_caption sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height);
    return CGSizeMake(size.width, kOver + [self radiusFor:width] + kUnder + kHintGap + caption + (self.showsBoth ? kBack : 0) + 12);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat inset = self.layoutMargins.left, width = self.bounds.size.width - inset - self.layoutMargins.right;
    if (width <= 0) return;
    CGFloat height = kOver + [self radiusFor:width] + kUnder;
    if (_drawnWidth != width || _stage.frame.size.width != self.bounds.size.width) {
        _drawnWidth = width;
        // As wide as the page: a hall and a field go on past the rows' cards.
        _stage.frame = CGRectMake(0, 0, self.bounds.size.width, height);
        _lights.frame = _stage.bounds;
        [self drawRoomAnimated:NO];
    }
    CGFloat caption = ceil([_caption sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height);
    _caption.frame = CGRectMake(inset, height + kHintGap, width, caption);
    CGFloat across = fmin(width, [_back sizeThatFits:CGSizeMake(width, kBack)].width + 24);
    CGFloat top = self.showsBoth ? CGRectGetMaxY(_caption.frame) : CGRectGetMidY(_caption.frame) - kBack / 2;
    _back.frame = CGRectMake(inset + (width - across) / 2, top, across, kBack);
}

#pragma mark - the room

static void setPath(CAShapeLayer *shape, UIBezierPath *path, CAMediaTimingFunction *timing) {
    CGPathRef from = shape.presentationLayer ? ((CAShapeLayer *)shape.presentationLayer).path : shape.path;
    if (timing && from) {
        CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"path"];
        move.fromValue = (__bridge id)from;
        move.duration = 0.5;
        move.timingFunction = timing;
        [shape addAnimation:move forKey:@"path"];
    }
    shape.path = path.CGPath;
}

// The venue stored, drawn: its walls move from where the last one's stood, and what stands in it changes over.
- (void)drawRoomAnimated:(BOOL)animated {
    animated = animated && !UIAccessibilityIsReduceMotionEnabled();
    CGSize size = _stage.bounds.size;
    CGFloat large = [self radiusFor:_drawnWidth];
    // A narrow drawing keeps its size, or the parts would not fit beside each other.
    _radius = large * (large < 120 ? 1 : SGStageZoom(_venue));
    _size = _radius < 130 ? 0.85 : 1;
    CGPoint front = [self front];
    SGStagePlan plan = {fmin(_drawnWidth / 2, large + kAround + 20), front.y, size.height - front.y, _radius, fmax(front.x, size.width - front.x)};
    CAMediaTimingFunction *timing = animated ? [CAMediaTimingFunction functionWithControlPoints:0.2 :0.8 :0.2 :1] : nil;
    CGAffineTransform there = CGAffineTransformMakeTranslation(front.x, front.y);
    UIBezierPath *(^placed)(UIBezierPath *) = ^(UIBezierPath *path) {
        [path applyTransform:there];
        return path;
    };
    UIBezierPath *lines = [UIBezierPath bezierPath], *solids = [UIBezierPath bezierPath];
    SGStageFurnish(_venue, plan, lines, solids);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (animated) for (CALayer *layer in @[_lines, _solids, _boards]) {
        CATransition *over = [CATransition animation];
        over.duration = 0.35;
        [layer addAnimation:over forKey:@"over"];
    }
    _lines.path = placed(lines).CGPath;
    _solids.path = placed(solids).CGPath;
    _boards.path = placed(SGStageBoards(plan)).CGPath;
    setPath(_floor, placed(SGStageFloor(plan)), timing);
    setPath(_walls, placed(SGStageWalls(_venue, plan)), timing);
    // The hall and the grass go on past the drawing.
    BOOL goesOn = _venue == SGStageVenueHall || _venue == SGStageVenueOpenAir;
    _farOff.frame = CGRectMake(0, size.height - 34, size.width, 34);
    _farOff.hidden = !goesOn;
    [CATransaction commit];
    [CATransaction begin];
    [CATransaction setDisableActions:!animated];
    [CATransaction setAnimationDuration:0.4];
    _walls.opacity = SGStageHasWalls(_venue) ? 1 : 0;
    [CATransaction commit];
    [self placeMarksAnimated:animated];
}

- (void)placeMarksAnimated:(BOOL)animated {
    if (!_radius) return;
    void (^place)(void) = ^{
        CGPoint front = self.front;
        self->_listener.center = front;
        self->_listener.transform = CGAffineTransformMakeScale(self->_size, self->_size);
        self->_you.center = CGPointMake(front.x, front.y + 9 + self->_you.bounds.size.height / 2);
        for (SGStageMark *mark in self->_marks) {
            mark.size = self->_size;
            if (mark != self->_held) mark.center = [self pointOf:SGStageSpotOf(mark.place)];
            [self settle:mark];
        }
        [self placeNames];
        [self showBack];
    };
    if (!animated || UIAccessibilityIsReduceMotionEnabled()) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        place();
        [CATransaction commit];
        return;
    }
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:place completion:nil];
}

// What goes with `mark`: its light, itself faintly at its home, and the singer's booth.
- (void)settle:(SGStageMark *)mark {
    SGStageSpot spot = SGStageSpotOf(mark.place), home = SGStageHome(mark.place);
    if ([UIView inheritedAnimationDuration] > 0) {
        CABasicAnimation *slide = [CABasicAnimation animationWithKeyPath:@"position"];
        slide.fromValue = [NSValue valueWithCGPoint:(mark.light.presentationLayer ?: mark.light).position];
        slide.duration = 0.35;
        slide.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [mark.light addAnimation:slide forKey:@"slide"];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    mark.light.position = mark.center;
    [CATransaction commit];
    mark.ghost.center = [self pointOf:home];
    mark.ghost.alpha = mark != _held || !_dragged || sameSpot(spot, home) ? 0 : UIAccessibilityDarkerSystemColorsEnabled() ? 0.45 : 0.25;
    mark.booth.center = mark.center;
    mark.booth.alpha = _venue == SGStageVenueVoice ? 1 : 0;
    [self shine:mark];
}

// A name goes under its part, or over it or beside it where another part, name or the listener is in the way; with no
// room at all it is left out, the drawing says enough.
- (void)placeNames {
    CGPoint front = self.front;
    CGRect listener = CGRectMake(front.x - 23 * _size, front.y - kListenerTop * _size, 46 * _size, (kListenerTop + 9) * _size);
    NSMutableArray<NSValue *> *taken = [@[[NSValue valueWithCGRect:listener], [NSValue valueWithCGRect:_you.frame]] mutableCopy];
    for (SGStageMark *mark in _marks) if (!mark.hidden) [taken addObject:[NSValue valueWithCGRect:[self boxAt:mark.center half:[self halfOf:mark] - 1]]];
    if (_held) [taken addObject:[NSValue valueWithCGRect:[self boxAt:_held.ghost.center half:kMark / 2 * _size]]];
    // The one in the hand first.
    NSArray *order = _held ? [@[_held] arrayByAddingObjectsFromArray:[_marks filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id mark, NSDictionary *b) { return mark != self->_held; }]]] : _marks;
    for (SGStageMark *mark in order) {
        BOOL held = mark == _held && _dragged;
        CGSize size = mark.name.intrinsicContentSize;
        CGPoint at = mark.center;
        CGFloat half = [self halfOf:mark];
        CGFloat down = half + size.height / 2, aside = half + 2 + size.width / 2;
        // Over the part in the hand, where the finger does not cover it.
        CGPoint tries[] = {{at.x, at.y + down}, {at.x, at.y - down}, {at.x + aside, at.y}, {at.x - aside, at.y}};
        if (held) { CGPoint over = tries[1]; over.y -= 10; tries[1] = tries[0]; tries[0] = over; }
        BOOL fits = NO;
        for (int k = 0; k < 4 && !fits; k++) {
            CGRect frame = CGRectMake(tries[k].x - size.width / 2, tries[k].y - size.height / 2, size.width, size.height);
            fits = !mark.hidden && CGRectContainsRect(CGRectInset(_stage.bounds, 1, 1), frame);
            // The name in the hand is read over whatever it passes.
            if (!held) for (NSValue *other in taken) if (CGRectIntersectsRect(other.CGRectValue, frame)) { fits = NO; break; }
            if (!fits) continue;
            CGPoint to = tries[k];
            int side = held && k < 2 ? 1 - k : k;
            if (mark.side != side) {
                // It comes up there once the parts are nearly in place, where a slide would cross its own part.
                mark.side = side;
                [UIView performWithoutAnimation:^{ mark.name.center = to; }];
                CAKeyframeAnimation *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
                fade.values = @[@0, @0, @1];
                fade.duration = 0.35;
                [mark.name.layer addAnimation:fade forKey:@"side"];
            }
            mark.name.bounds = (CGRect){CGPointZero, size};
            mark.name.center = to;
            [taken addObject:[NSValue valueWithCGRect:frame]];
        }
        mark.name.alpha = fits ? 1 : 0;
    }
}

- (CGRect)boxAt:(CGPoint)middle half:(CGFloat)half {
    return CGRectMake(middle.x - half, middle.y - half, 2 * half, 2 * half);
}

- (BOOL)showsBoth {
    return _moved && _warns;
}

- (void)showBack {
    BOOL moved = NO, both = self.showsBoth;
    for (SGStageMark *mark in _marks) moved |= !mark.hidden && !sameSpot(SGStageSpotOf(mark.place), SGStageHome(mark.place));
    _moved = moved && SGStageOn();
    // Whoever has moved a part needs no telling how: the way back takes the hint's place. A warning stays, over it.
    _back.alpha = _moved ? 1 : 0;
    _caption.alpha = _moved && !_warns ? 0 : 1;
    if (both != self.showsBoth) [self fitAgain];
}

// The words or the button make the header another height, which the page reads as it lays out.
- (void)fitAgain {
    [self setNeedsLayout];
    UIView *table = self.superview;
    while (table && ![table isKindOfClass:UITableView.class]) table = table.superview;
    [table setNeedsLayout];
}

- (void)putBack {
    [_snap impactOccurred];
    SGStageResetSpots();
    [self placeMarksAnimated:YES];
    UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, _marks.firstObject);
}

#pragma mark - the light

// How bright and how wide a part's light is: its loudness, over a glow that is there in silence too, less the farther off.
- (void)shine:(SGStageMark *)mark {
    BOOL on = SGStageOn() && !mark.hidden;
    float far = (SGStageSpotOf(mark.place).meters - SGStageNearest) / (SGStageFarthest - SGStageNearest);
    float near = 1 - 0.45f * far, loud = mark.loudness;
    CGFloat size = (0.78 + 0.22 * loud) * (1 - 0.34 * far) * (mark == _held ? 1.12 : 1) * fmin(1, _radius / 130);
    mark.light.opacity = on ? near * (0.12f + 0.38f * loud) : 0;
    mark.light.transform = CATransform3DMakeScale(size, size, 1);
}

- (void)readLoudness {
    float loudness[SGStageParts] = {0};
    if (!SGStageReadLoudness(loudness)) memset(loudness, 0, sizeof loudness);
    [CATransaction begin];
    // From one reading to the next, so the light never steps.
    [CATransaction setAnimationDuration:kReading * 1.3];
    [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear]];
    for (SGStageMark *mark in _marks) {
        if (mark.hidden) continue;
        // About -40 dB to -8 dB, as the ear has it; up at once and down over half a second, as a lamp cools.
        float level = loudness[mark.place == SGStageBand ? SGStageOther : mark.place];
        float to = level > 0 ? fminf(1, fmaxf(0, (20 * log10f(level) + 40) / 32)) : 0;
        mark.loudness = to > mark.loudness ? to : fmaxf(to, mark.loudness - 0.16f);
        [self shine:mark];
    }
    [CATransaction commit];
}

- (void)read:(BOOL)read {
    if (read == (_readings != nil)) return;
    if (read) {
        __weak typeof(self) weakSelf = self;
        _readings = [NSTimer timerWithTimeInterval:kReading repeats:YES block:^(NSTimer *timer) { [weakSelf readLoudness]; }];
        _readings.tolerance = kReading * 0.2;
        [NSRunLoop.mainRunLoop addTimer:_readings forMode:NSRunLoopCommonModes];
        return;
    }
    [_readings invalidate];
    _readings = nil;
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.8];
    for (SGStageMark *mark in _marks) {
        mark.loudness = 0;
        [self shine:mark];
    }
    [CATransaction commit];
}

#pragma mark - moving a part

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return gesture.view == other.view;
}

- (void)dragged:(UILongPressGestureRecognizer *)drag {
    SGStageMark *mark = (SGStageMark *)drag.view;
    CGPoint finger = [drag locationInView:_stage];
    if (drag.state == UIGestureRecognizerStateBegan) {
        // From where the part is on screen, which a spring may still be moving.
        CGPoint at = mark.layer.presentationLayer ? mark.layer.presentationLayer.position : mark.center;
        [mark.layer removeAllAnimations];
        [mark.light removeAnimationForKey:@"slide"];
        mark.center = at;
        _grab = CGPointMake(at.x - finger.x, at.y - finger.y);
        _grabbedAt = finger;
        _dragged = NO;
        [self hold:mark];
        [_snap prepare];
        return;
    }
    if (drag.state == UIGestureRecognizerStateChanged) {
        // A tap's own small slip moves nothing.
        if (!_dragged && hypot(finger.x - _grabbedAt.x, finger.y - _grabbedAt.y) < 4) return;
        _dragged = YES;
        [self carry:mark to:CGPointMake(finger.x + _grab.x, finger.y + _grab.y)];
        return;
    }
    [self hold:nil];
    // A tap too: it may have stopped the part on its way back.
    [self placeMarksAnimated:YES];
}

- (void)carry:(SGStageMark *)mark to:(CGPoint)to {
    SGStageSpot was = SGStageSpotOf(mark.place), spot = [self spotOf:to place:mark.place];
    BOOL atHome = sameSpot(spot, SGStageHome(mark.place));
    // Under the finger on the stage, and at its edge past it.
    CGPoint front = [self front], shown = [self pointOf:spot];
    CGFloat out = hypot(to.x - front.x, to.y - front.y);
    if (!atHome && to.y <= front.y && out >= self.nearest && out <= _radius) shown = to;
    if (!sameSpot(spot, was)) {
        if (atHome) [_snap impactOccurred];
        SGSetStageSpot(mark.place, spot);
    }
    mark.center = shown;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self settle:mark];
    [self drawReach];
    [CATransaction commit];
    [self placeNames];
    [self showBack];
}

// From the listener to the part in the hand, and the arc of all places as far off.
- (void)drawReach {
    if (!_held || !_dragged) return;
    CGPoint front = self.front, at = _held.center;
    CGFloat out = hypot(at.x - front.x, at.y - front.y), angle = atan2(at.y - front.y, at.x - front.x);
    UIBezierPath *path = [UIBezierPath bezierPath];
    if (out > 48) {
        [path moveToPoint:CGPointMake(front.x + 20 * cos(angle), front.y + 20 * sin(angle))];
        [path addLineToPoint:CGPointMake(front.x + (out - 26) * cos(angle), front.y + (out - 26) * sin(angle))];
    }
    CGFloat gap = 27 / out, spread = 0.5;
    for (int side = -1; side <= 1; side += 2) {
        CGFloat from = angle + side * gap, to = fmax(-M_PI, fmin(0, angle + side * (gap + spread)));
        if ((to - from) * side <= 0.02) continue;
        [path moveToPoint:CGPointMake(front.x + out * cos(from), front.y + out * sin(from))];
        [path addArcWithCenter:front radius:out startAngle:from endAngle:to clockwise:side > 0];
    }
    _reach.path = path.CGPath;
}

- (void)hold:(SGStageMark *)held {
    SGStageMark *was = _held;
    _held = held;
    if (held) {
        [_stage insertSubview:held belowSubview:_marks.firstObject.name];
        [_stage bringSubviewToFront:held.name];
    }
    _reach.path = nil;
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.2];
    _reach.opacity = held ? 1 : 0;
    for (SGStageMark *mark in _marks) if (mark == held || mark == was) [self shine:mark];
    [CATransaction commit];
    if (UIAccessibilityIsReduceMotionEnabled()) {
        if (!held) [self placeNames];
        return;
    }
    [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        for (SGStageMark *mark in self->_marks) mark.transform = mark == held ? CGAffineTransformMakeScale(1.2, 1.2) : CGAffineTransformIdentity;
        if (!held) [self placeNames];
    } completion:nil];
}

- (void)tappedTwice:(UITapGestureRecognizer *)tap {
    SGStageMark *mark = (SGStageMark *)tap.view;
    [_snap impactOccurred];
    SGSetStageSpot(mark.place, SGStageHome(mark.place));
    [self placeMarksAnimated:YES];
}

#if SG_HARNESS
// harness/stage-page: a part in the hand at a place, held there.
- (void)holdPart:(SGStagePlace)place at:(SGStageSpot)spot {
    [self hold:_marks[place]];
    _dragged = YES;
    [self carry:_marks[place] to:[self pointOf:spot]];
}
#endif

#pragma mark - the head

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self refresh];
}

- (void)listen:(BOOL)listen {
    if (listen == _listening) return;
    _listening = listen;
    if (!listen) {
        SGHeadMotionListen(kListener, nil);
        [self turnHead:0];
        return;
    }
    __weak typeof(self) weakSelf = self;
    // A front of the drawing's own, from the first motion it hears: the sound's has followed the head for as long
    // as the song has played, and the two agree once the head has been still a while.
    __block SGStageFront front = {0};
    SGHeadMotionListen(kListener, ^(CMDeviceMotion *motion) {
        if (!motion) front.hasFront = false;
        double angle = motion ? SGStageHeadAngle(&front, motion.attitude.yaw, motion.timestamp, SGStageNumber(SGKeyStageFront)) : 0;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf turnHead:angle]; });
    });
}

// `angle` is the stage's, to the listener's right: the head is turned as far to the left.
- (void)turnHead:(double)angle {
    if (!_listening) angle = 0;
    // About the time between two of the headphones' motions, so one turn runs into the next.
    [UIView animateWithDuration:0.05 delay:0 options:UIViewAnimationOptionCurveLinear | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self->_head.transform = CGAffineTransformMakeRotation(-angle);
    } completion:nil];
}

- (void)show:(BOOL)shown {
    if (shown == _shown) return;
    _shown = shown;
    SGStageShown(shown);
}

- (void)refresh {
    CMAuthorizationStatus allowed = CMHeadphoneMotionManager.authorizationStatus;
    BOOL on = SGStageOn(), follows = on && SGStageHead(), apart = SGStagePartsApart(), held = follows && SGStageSystemSpatial();
    UIApplicationState state = UIApplication.sharedApplication.applicationState;
    BOOL refused = follows && (allowed == CMAuthorizationStatusDenied || allowed == CMAuthorizationStatusRestricted);
    BOOL seen = self.window && on && state != UIApplicationStateBackground;
    [self show:seen];
    [self listen:seen && follows && !held && allowed == CMAuthorizationStatusAuthorized];
    [self read:seen && SGStageSounds() && !UIAccessibilityIsReduceMotionEnabled() && !NSProcessInfo.processInfo.lowPowerModeEnabled];
    _warns = refused || held;
    for (SGStageMark *mark in _marks) {
        mark.hidden = mark.place != SGStageVoice && (mark.place == SGStageBand) == apart;
        mark.accessibilityTraits = UIAccessibilityTraitAdjustable | (on ? 0 : UIAccessibilityTraitNotEnabled);
    }
    _stage.userInteractionEnabled = on;
    _stage.alpha = on ? 1 : 0.4;
    if (_venue != SGStageVenueNow()) {
        _venue = SGStageVenueNow();
        [self drawRoomAnimated:self.window != nil];
    } else {
        [self placeMarksAnimated:NO];
    }
    NSString *text = !on ? @"Turn Stage on to place the parts of the song around you."
        : refused
            ? @"Motion & Fitness is off for Spotify, so the stage does not follow your head. Settings > Privacy & Security > Motion & Fitness turns it on."
        : held ? @"Spatialize Stereo is on, so the stage does not turn with your head."
        : apart ? @"Drag a part to where you want to hear it."
                : @"Drag a part to where you want to hear it. The Instruments model below tells the drums and the bass apart too.";
    text = SGL(text);
    if ([text isEqualToString:_caption.text]) return;
    _caption.text = text;
    [self fitAgain];
}

@end
