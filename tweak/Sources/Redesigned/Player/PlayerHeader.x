// Player redesign: the grabber at the top, and the ⋯ at the end of the title row.
//
// The grabber takes the place of Spotify's down arrow and the ⋯ moves from the corner to the title row, after the add
// button, as the Music app has them. Both are the mod's own views over Spotify's buttons, which stay where they were at
// alpha 0 and still do the work: their stacks keep their arrangement (hidden would crash an Encore stack), and the
// player styles, the landscape player and the menu find them by the same names (now-playing-minimize-button, Context menu).
//
// Tree: HeaderElementsUnit's view is a 402x48 row at the foot of the status bar: the close controls 48x48 at x 12, the
// name of what is playing from (a button) in the middle, the ⋯ 48x48 at the end. The close controls hold a second
// button, now-playing-toggle-button, on an iPad and an open iPhone Duo; it is left as Spotify's. The information unit's
// row is a stack of the title element, buttons Spotify keeps hidden, and the add button 48x48 at the end.
//
// The room for the ⋯ is a margin at the end of that row's stack, so Spotify's own layout narrows the title, with its
// marquee and fade, and moves the add button in. Nothing of the mod's is arranged in the stack.
//
// The ⋯ opens the menu Spotify's opened (PlayerMenu.m), through the same watch, and grows it from the new place. A mode
// of the player without a title row of the mod's keeps Spotify's ⋯ in the corner, with the same menu.
//
// While Vitrine DJ plays a song it chose, an X before the add button refuses it (SGVitrineDJRefuse). It is where the ordinary row has
// Spotify's own "Don't play this" and looks like that one. The two are never there together: the X is only in the DJ's unit
// (DJMInformationUnitViewController), which holds a title element and an add button and has no other (9.1.90 and 9.2.10). Its room is a
// spacing before the add button.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/ContextMenu/ContextMenu.h"
#import "Player.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/VitrineDJ/VitrineDJ.h"

static char kHeadingKey, kHeadingTouchKey, kCloseKey, kMoreKey, kNameKey, kGrabberKey, kTouchKey, kRowMoreKey, kPressKey, kRefuseKey;

static const CGFloat kBarWidth = 60, kBarHeight = 4;
static const CGFloat kBarMiddle = 9;      // below the header row's top
static const CGFloat kNameDrop = 6;       // the name moved down, clear of the bar
static const CGFloat kTouchWidth = 160, kTouchHeight = 44;
static const CGFloat kTouchFoot = 18;     // how far into the header row the touch reaches: to the name's text
static const CGFloat kHeadingDrop = 14;   // the DJ's button moved down, so that 44 pt of it are clear of the bar's touch,
static const CGFloat kHeadingFoot = 2 * (kHeadingDrop - kNameDrop);   // with this room under its text, which is then level with the name
static const CGFloat kMoreTouch = 44, kMoreGlyph = 24;
static const CGFloat kMoreInset = 21;    // from the row's end to the middle of the ⋯: its dots end where Spotify's add glyph did
static const CGFloat kMoreRoom = 45;     // up to the add button's touch, which ends 2 pt before the ⋯'s begins; 48 pt between their middles
static const CGFloat kRefuseRoom = 48;   // before the add button, with the X in its middle: as far from that one as the ⋯ is
static const CGFloat kRefusePlain = 24, kRefuseThin = 23.5;   // as SGRPlainCheck.x draws Spotify's X, and 18 pt wide as Spotify's own

static __weak UIView *sg_header;
static __weak UIView *sg_info;
static BOOL sg_infoOfDJ;
static void (*sg_watchMenu)(UIView *);

static BOOL shownIn(UIView *view, UIView *host) {
    for (UIView *v = view; v && v != host; v = v.superview) if (v.hidden) return NO;
    return view != nil;
}

// Spotify's player view, which both units' views are in.
static UIView *playerOf(UIView *view) {
    UIView *player = view;
    while (player && ![player.accessibilityIdentifier isEqualToString:@"SPTNowPlayingView"]) player = player.superview;
    return player;
}

// One of Spotify's two buttons faded, by the view around it where that holds nothing else: Spotify hides and shows an Encore
// button by its own alpha, with no layout of the unit to follow (Shared/Player/VideoSwitch.x).
static void fade(UIView *button, UIView *header, BOOL faded) {
    UIView *holder = button.superview != header && button.superview.subviews.count == 1 ? button.superview : button;
    CGFloat alpha = faded ? 0 : 1;
    if (holder && holder.alpha != alpha) holder.alpha = alpha;
}

// Spotify 9.1.78 also has the second name.
static UIView *closeButton(UIView *header) {
    return SGRFindByIdentifier(header, @"now-playing-minimize-button", &kCloseKey)
        ?: SGRFindByIdentifier(header, @"mobile-nowplaying-close-button", &kCloseKey);
}

static BOOL closePlayer(UIView *header) {
    UIView *close = closeButton(header);
    if (!shownIn(close, header)) return NO;
    SGRActivate(close);
    return YES;
}

#pragma mark - the grabber

// The bar as drawn and as VoiceOver finds it. In the header's view, so it fades and moves with it.
@interface SGRPlayerGrabber : UIView
@property (nonatomic, weak) UIView *touch;
@end

@implementation SGRPlayerGrabber

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.layer.cornerRadius = kBarHeight / 2;
    self.isAccessibilityElement = YES;
    self.accessibilityIdentifier = @"vitrine-player-grabber";
    self.accessibilityLabel = SGL(@"Close");
    self.accessibilityTraits = UIAccessibilityTraitButton;
    return self;
}

- (CGRect)accessibilityFrame {
    UIView *touch = self.touch;
    return touch.window ? UIAccessibilityConvertFrameToScreenCoordinates(touch.bounds, touch) : [super accessibilityFrame];
}

- (BOOL)accessibilityActivate {
    return closePlayer(self.superview);
}

@end

// Where the bar takes a tap. A plain view and no control, so that a pull that starts on it is still the player's list's,
// which closes the player with the finger. In Spotify's player view, since it reaches above the header's row.
@interface SGRPlayerGrabberTouch : UIView
@property (nonatomic, weak) UIView *bar;
@end

@implementation SGRPlayerGrabberTouch

- (void)tapped {
    closePlayer(self.bar.superview);
}

// Nothing to touch while the header has faded for the lyrics.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *bar = self.bar, *header = bar.superview;
    return header.window && !bar.hidden && !header.hidden && header.alpha > 0.01 && [super pointInside:point withEvent:event];
}

@end

// The part of the DJ's button below the header's row, where the row itself passes no touch on.
@interface SGRPlayerHeadingTouch : UIView
@property (nonatomic, weak) UIView *heading;
@end

@implementation SGRPlayerHeadingTouch

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *heading = self.heading, *header = heading.superview;
    BOOL takes = header.window && !header.hidden && header.alpha > 0.01 && heading.userInteractionEnabled && [self pointInside:point withEvent:event];
    return takes ? heading : nil;
}

@end

// `touch` in Spotify's player view, just over the branch of it that the header is in and so under the open lyrics. Spotify
// takes the header's row out and puts it back on top as a video comes and goes.
static void putOver(UIView *branch, UIView *touch) {
    NSArray<UIView *> *siblings = branch.superview.subviews;
    if (touch.superview != branch.superview || [siblings indexOfObjectIdenticalTo:touch] < [siblings indexOfObjectIdenticalTo:branch]) {
        [branch.superview insertSubview:touch aboveSubview:branch];
    }
}

// The DJ's name, a button of Shared/VitrineDJ/DJLabels.x, where the ordinary one is.
static void placeHeading(UIView *header, UIView *branch, BOOL closes) {
    UIButton *heading = (UIButton *)SGRFindByIdentifier(header, @"vitrine-dj-heading", &kHeadingKey);
    if (!heading) return;
    CGAffineTransform drop = closes ? CGAffineTransformMakeTranslation(0, kHeadingDrop) : CGAffineTransformIdentity;
    if (!CGAffineTransformEqualToTransform(heading.transform, drop)) {
        heading.transform = drop;
        UIButtonConfiguration *look = heading.configuration;
        look.contentInsets = NSDirectionalEdgeInsetsMake(0, 0, closes ? kHeadingFoot : 0, 0);
        heading.configuration = look;
    }
    if (!branch.superview) return;
    SGRPlayerHeadingTouch *touch = objc_getAssociatedObject(header, &kHeadingTouchKey);
    if (!touch) {
        touch = [SGRPlayerHeadingTouch new];
        objc_setAssociatedObject(header, &kHeadingTouchKey, touch, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        touch.heading = heading;
    }
    putOver(branch, touch);
    CGRect row = [header convertRect:header.bounds toView:branch.superview];
    CGFloat width = heading.bounds.size.width;
    touch.frame = CGRectMake(CGRectGetMidX(row) - width / 2, CGRectGetMaxY(row), width, closes ? kHeadingDrop : 0);
}

static void placeGrabber(UIView *header) {
    UIView *close = closeButton(header);
    BOOL closes = shownIn(close, header);
    fade(close, header, YES);

    SGRPlayerGrabber *bar = objc_getAssociatedObject(header, &kGrabberKey);
    if (!bar) {
        bar = [SGRPlayerGrabber new];
        objc_setAssociatedObject(header, &kGrabberKey, bar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [header addSubview:bar];
        SGLog(@"redesign player: the grabber in %@, the down arrow %@", NSStringFromClass(header.class), close ? @"under it" : @"not found");
    }
    bar.hidden = !closes;
    bar.backgroundColor = SGRSecondary();
    CGFloat width = header.bounds.size.width;
    bar.frame = CGRectMake(round((width - kBarWidth) / 2), kBarMiddle - kBarHeight / 2, kBarWidth, kBarHeight);

    UIView *name = SGRFindByIdentifier(header, @"now-playing-navigation-unit-title-label", &kNameKey);
    CGAffineTransform drop = closes ? CGAffineTransformMakeTranslation(0, kNameDrop) : CGAffineTransformIdentity;
    if (name && !CGAffineTransformEqualToTransform(name.transform, drop)) name.transform = drop;
    // At the accessibility text sizes the name is taller than the room under the bar.
    if (name && !name.maximumContentSizeCategory) {
        name.maximumContentSizeCategory = UIContentSizeCategoryExtraExtraExtraLarge;
        // Spotify measured it before, and does not again: the smaller text goes in the middle of that room.
        SGForEachView(name, ^(UIView *v) { if ([v isKindOfClass:UILabel.class]) ((UILabel *)v).textAlignment = NSTextAlignmentCenter; });
    }

    // The branch of Spotify's player view that the header is in.
    UIView *player = playerOf(header), *branch = header;
    while (player && branch.superview != player) branch = branch.superview;
    placeHeading(header, player ? branch : nil, closes);
    if (!player) return;
    SGRPlayerGrabberTouch *touch = objc_getAssociatedObject(header, &kTouchKey);
    if (!touch) {
        touch = [SGRPlayerGrabberTouch new];
        [touch addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:touch action:@selector(tapped)]];
        objc_setAssociatedObject(header, &kTouchKey, touch, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        touch.accessibilityIdentifier = @"vitrine-player-grabber-touch";
        touch.bar = bar;
        bar.touch = touch;
    }
    putOver(branch, touch);
    CGRect row = [header convertRect:header.bounds toView:player];
    CGFloat foot = CGRectGetMinY(row) + kTouchFoot, top = MAX(0, foot - kTouchHeight);
    touch.frame = CGRectMake(CGRectGetMidX(row) - kTouchWidth / 2, top, kTouchWidth, foot - top);
}

#pragma mark - the ⋯

// The glyph dims under the finger, which is on the menu's button over it. UIKit cancels the touch as the menu comes up
// and the button reports a touch up outside when the menu ends, so the cancel is not listened to.
@interface SGRHeaderPress : NSObject
@end
@implementation SGRHeaderPress
- (void)down:(UIControl *)front { ((UIControl *)front.superview).highlighted = YES; }
- (void)up:(UIControl *)front { ((UIControl *)front.superview).highlighted = NO; }
@end

static void pressFrom(UIControl *front) {
    if (!front || objc_getAssociatedObject(front, &kPressKey)) return;
    static SGRHeaderPress *press;
    if (!press) press = [SGRHeaderPress new];
    objc_setAssociatedObject(front, &kPressKey, press, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [front addTarget:press action:@selector(down:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [front addTarget:press action:@selector(up:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchDragExit];
}

// `row` ends in the add button.
static void placeRefuse(UIStackView *row, UIView *info, BOOL mirrored) {
    SGRGlyphButton *refuse = objc_getAssociatedObject(info, &kRefuseKey);
    UIView *add = row.arrangedSubviews.lastObject, *before;
    for (UIView *view in row.arrangedSubviews) if (view != add && !view.hidden) before = view;
    BOOL shown = sg_infoOfDJ && before && SGVitrineDJCanRefuse();
    if (!shown && !refuse) return;
    if (!refuse) {
        BOOL plain = SGRPlainCheckOn();
        refuse = [SGRGlyphButton buttonWithSymbol:@"xmark" pointSize:plain ? kRefusePlain : kRefuseThin title:SGL(@"Not this song")];
        if (plain) refuse.glyph.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:kRefusePlain weight:UIImageSymbolWeightBold];
        refuse.accessibilityIdentifier = @"vitrine-player-refuse";
        refuse.onTap = ^{ SGVitrineDJRefuse(); };
        objc_setAssociatedObject(info, &kRefuseKey, refuse, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    refuse.hidden = !shown;
    CGFloat room = shown ? kRefuseRoom : UIStackViewSpacingUseDefault;
    if (before && [row customSpacingAfterView:before] != room) {
        [row setCustomSpacing:room afterView:before];
        [row layoutIfNeeded];
    }
    if (refuse.superview != info) [info addSubview:refuse];
    CGRect at = [add convertRect:add.bounds toView:info];
    CGFloat middle = mirrored ? CGRectGetMaxX(at) + kRefuseRoom / 2 : CGRectGetMinX(at) - kRefuseRoom / 2;
    refuse.frame = CGRectMake(middle - kMoreTouch / 2, CGRectGetMidY(at) - kMoreTouch / 2, kMoreTouch, kMoreTouch);
}

// From the passes of both units, whichever comes last: the ⋯ needs Spotify's from the one and the row from the other.
static void placeMore(void) {
    UIView *header = sg_header, *info = sg_info;
    if (!header) return;
    UIView *spotify = SGRFindByIdentifier(header, @"Context menu", &kMoreKey);
    if (spotify) sg_watchMenu(spotify);

    // The row is a stack in a stack, laid out only after the unit's own pass.
    [info.subviews.firstObject layoutIfNeeded];
    UIStackView *row = info ? SGRowIn(info) : nil;
    UIView *player = playerOf(header);
    if (!row || !player || ![info isDescendantOfView:player]) {
        fade(spotify, header, NO);
        return;
    }
    fade(spotify, header, YES);
    BOOL shown = shownIn(spotify, header);
    NSDirectionalEdgeInsets margins = NSDirectionalEdgeInsetsMake(0, 0, 0, shown ? kMoreRoom : 0);
    if (!row.layoutMarginsRelativeArrangement || !NSDirectionalEdgeInsetsEqualToDirectionalEdgeInsets(row.directionalLayoutMargins, margins)) {
        row.insetsLayoutMarginsFromSafeArea = NO;
        row.directionalLayoutMargins = margins;
        row.layoutMarginsRelativeArrangement = YES;
    }

    SGRGlyphButton *more = objc_getAssociatedObject(info, &kRowMoreKey);
    if (!more) {
        more = [SGRGlyphButton buttonWithSymbol:@"ellipsis" pointSize:kMoreGlyph title:SGL(@"More")];
        more.accessibilityIdentifier = @"vitrine-player-more";
        more.onTap = ^{ SGRActivate(SGRFindByIdentifier(sg_header, @"Context menu", &kMoreKey)); };
        objc_setAssociatedObject(info, &kRowMoreKey, more, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGLog(@"redesign player: the ⋯ at the end of the title row in %@", NSStringFromClass(info.class));
    }
    more.hidden = !shown;
    if (info.subviews.lastObject != more) [info addSubview:more];
    CGRect at = [row convertRect:row.bounds toView:info];
    BOOL mirrored = row.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    [row layoutIfNeeded];
    placeRefuse(row, info, mirrored);
    CGFloat middle = mirrored ? CGRectGetMinX(at) + kMoreInset : CGRectGetMaxX(at) - kMoreInset;
    more.frame = CGRectMake(middle - kMoreTouch / 2, CGRectGetMidY(at) - kMoreTouch / 2, kMoreTouch, kMoreTouch);
    sg_watchMenu(more);
    pressFrom(SGRSystemMenuFront(more));
}

void SGRPlayerTitleRowLaidOut(UIViewController *unit) {
    sg_info = unit.viewIfLoaded;
    static Class dj;
    if (!dj) dj = SGRDJClass(@"DJMInformationUnitViewController");
    sg_infoOfDJ = dj && [unit isKindOfClass:dj];
    placeMore();
}

// The next song can be one that the listener asked for or queued, or the DJ's again.
@interface SGRRefuseWatch : NSObject <SGPlayerStateObserver>
@end
@implementation SGRRefuseWatch
- (void)playerStateDidChange:(SPTPlayerState *)state { if (sg_infoOfDJ) [sg_info setNeedsLayout]; }
@end

static void headerLaidOut(UIViewController *unit, void (*watchMenu)(UIView *)) {
    UIView *header = unit.viewIfLoaded;
    if (!header) return;
    placeGrabber(header);
    // The AI DJ's header and the ordinary one are both alive after a change of mode: the one on screen counts.
    if (!header.window && sg_header.window) return;
    sg_header = header;
    sg_watchMenu = watchMenu;
    placeMore();
}

%hook _TtC20NowPlaying_ModesImpl18HeaderElementsUnit
- (void)viewDidLayoutSubviews {
    %orig;
    headerLaidOut((UIViewController *)self, SGRPlayerMenuWatch);
}
%end

// VoiceOver's two-finger scrub closes the player.
%hook _TtC19NowPlaying_ViewImpl24NowPlayingViewController
- (BOOL)accessibilityPerformEscape {
    return %orig || closePlayer(sg_header);
}
%end

// The AI DJ's player has a header unit of its own with the same two buttons.
%group SGRDJHeaderHooks
%hook SGRDJHeaderUnit
- (void)viewDidLayoutSubviews {
    %orig;
    headerLaidOut((UIViewController *)self, SGRDJPlayerMenuWatch);
}
%end
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    Class djHeader = SGRDJClass(@"DJMHeaderElementsUnitViewController");
    if (djHeader) { %init(SGRDJHeaderHooks, SGRDJHeaderUnit = djHeader); }
    if (SGVitrineDJOn()) {
        static SGRRefuseWatch *watch;
        watch = [SGRRefuseWatch new];
        SGAddPlayerStateObserver(watch);
    }
    SGRequireClasses(@[@"_TtC20NowPlaying_ModesImpl18HeaderElementsUnit", @"_TtC19NowPlaying_ViewImpl24NowPlayingViewController"]);
}
