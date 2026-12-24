// Albums on Home whose cover Apple Music has animated move, one at a time, once Home has been still for a second (Mod
// Settings > Albums, "Animated covers on Home", off until switched on). Each plays through once, at most two in a rest,
// the largest first and then from the top; the next scroll ends it at once. A cover that has moved holds still until the
// app has been in the background. Only covers wholly on screen count.
//
// The catalog is asked one album at a time, while Home rests, over Wi-Fi only, and its answers are kept a week
// (SGMotionCatalog.m). An album without a clip, about three in four, is passed over for the next one on screen.
//
// Nothing runs while Home scrolls but one comparison for each new offset, and nothing at all while it rests with nothing
// left to play. Threading: main thread only.
#import <Network/Network.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRMovingCover.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Home.h"

@interface SGRHomeCardAlbum : NSObject
+ (NSArray<NSString *> *)albumIn:(UIView *)element;
@end

static const NSTimeInterval kRest = 1;
static const NSUInteger kPerRest = 2;
static const NSTimeInterval kScrolled = 0.2;
// Cut off by a scroll before this much of it was seen, a cover may move again.
static const NSTimeInterval kSeen = 3;

static char kFollowKey, kOffsetKey, kImageKey, kPictureKey;

// A card with an album on it, wholly on screen.
@interface SGRHomeCover : NSObject
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) UIImageView *picture;
@property (nonatomic, copy) NSString *link, *title, *artist;
@property (nonatomic) CGRect frame;   // in the window
@end
@implementation SGRHomeCover
@end

static UIImageView *pictureOf(UIView *card) {
    UIImageView *large = SGRHomeLargeCardCover(card);
    if (large) return large;
    for (UIView *sub in SGRFindByIdentifier(card, @"Encore.ImageView", &kImageKey).subviews) {
        if ([sub isKindOfClass:UIImageView.class]) return (UIImageView *)sub;
    }
    return nil;
}

// The last line under the cover: the artist alone, or after the kind ("Album • Daft Punk", among Recents). The catalog's
// answer is matched against it, so a line that is no artist finds nothing. A badge no one sees ("Limited ads",
// SponsoredLabel.label) comes after it.
static NSString *artistOf(UIView *card, NSString *title) {
    __block NSString *last = nil;
    SGForEachView(card, ^(UIView *v) {
        if (![v isKindOfClass:UILabel.class] || ![v.superview.accessibilityIdentifier isEqualToString:@"Encore.Label"]) return;
        NSString *text = ((UILabel *)v).text;
        if (text.length && ![text isEqualToString:title]) last = text;
    });
    return [last componentsSeparatedByString:@" • "].lastObject;
}

@interface SGRHomeMotion : NSObject
@end

@implementation SGRHomeMotion {
    NSHashTable<UIView *> *_cards;
    BOOL _wifi, _waiting, _asking;
    CFTimeInterval _moved;             // when Home last moved
    NSUInteger _rest;                  // counts the rests
    NSUInteger _shown;                 // covers moved in this one
    NSMutableSet<NSString *> *_done;   // albums that have moved, or have no clip
    NSString *_link;                   // the album that moves
    __weak SGRMovingCover *_cover;
    __weak UIView *_card;              // and the card it moves on
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _cards = [NSHashTable weakObjectsHashTable];
    _done = [NSMutableSet set];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(leftApp) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(rested) name:UIApplicationDidBecomeActiveNotification object:nil];
    [center addObserver:self selector:@selector(rested) name:SGRMovingCoverDidEndNotification object:nil];
    SGRObservePlayerTransition(self, ^(id owner) {}, ^(id owner) { [owner rested]; });

    nw_path_monitor_t monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor, dispatch_get_main_queue());
    __weak SGRHomeMotion *weakSelf = self;
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
        // 5G is not always said to be expensive.
        [weakSelf setWifi:nw_path_get_status(path) == nw_path_status_satisfied && !nw_path_is_expensive(path)
                          && !nw_path_uses_interface_type(path, nw_interface_type_cellular)];
    });
    nw_path_monitor_start(monitor);
    return self;
}

- (void)setWifi:(BOOL)wifi {
    _wifi = wifi;
    if (wifi) [self rested];
}

- (void)leftApp {
    [_done removeAllObjects];
    _shown = 0;
}

- (void)noteCard:(UIView *)card entered:(BOOL)entered {
    [_cards addObject:card];
    if (card == _card) [self checkAlbum];
    // Home is back on screen, or has a new card.
    if (entered) _shown = 0;
    [self rested];
}

// Home was loaded again and the card that moves shows another album.
- (void)checkAlbum {
    SGRMovingCover *cover = _cover;
    if (cover && cover == SGRMovingCover.playing && ![[self coverOn:_card].link isEqualToString:_link]) [cover leaveOver:0];
}

// Home may have something to move. It is looked at once it has been still for kRest from now.
- (void)rested {
    if (_waiting || !_wifi || _shown >= kPerRest || !SGFlag(SGRKeyHomeMotion, NO)) return;
    _waiting = YES;
    [self lookAfter:kRest];
}

- (void)lookAfter:(NSTimeInterval)delay {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSTimeInterval left = self->_moved + kRest - CACurrentMediaTime();
        if (left > 0.05) {
            [self lookAfter:left];
            return;
        }
        self->_waiting = NO;
        [self look];
    });
}

- (void)scrolled:(UIScrollView *)list {
    CGPoint was = [objc_getAssociatedObject(list, &kOffsetKey) CGPointValue], now = list.contentOffset;
    // A layout pass sets the offset the list has.
    if (fabs(was.x - now.x) < 0.5 && fabs(was.y - now.y) < 0.5) return;
    objc_setAssociatedObject(list, &kOffsetKey, [NSValue valueWithCGPoint:now], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    _moved = CACurrentMediaTime();
    _shown = 0;
    _rest++;
    SGRMovingCover *cover = _cover;
    if (cover && cover == SGRMovingCover.playing) {
        if (cover.played < kSeen) [_done removeObject:_link];
        [cover leaveOver:kScrolled];
    }
    [self rested];
}

- (SGRHomeCover *)coverOn:(UIView *)card {
    UIImageView *picture = card.window ? pictureOf(card) : nil;
    if (!picture) return nil;
    UIWindow *window = card.window;
    CGRect frame = [picture convertRect:picture.bounds toView:window], page = window.bounds;
    UIView *element = nil;
    BOOL home = NO;
    for (UIView *v = card; v; v = v.superview) {
        if (v.hidden || v.alpha < 0.01) return nil;
        if (!element && SGClassNamed(v.class, @"SimpleCard")) element = v;
        if ([v isKindOfClass:UIScrollView.class]) {
            UIScrollView *list = (UIScrollView *)v;
            if (list.tracking || list.decelerating) _moved = CACurrentMediaTime();
            page = CGRectIntersection(page, [list convertRect:UIEdgeInsetsInsetRect(list.bounds, list.adjustedContentInset) toView:window]);
            if (!objc_getAssociatedObject(list, &kFollowKey)) {
                objc_setAssociatedObject(list, &kOffsetKey, [NSValue valueWithCGPoint:list.contentOffset], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                __weak SGRHomeMotion *weakSelf = self;
                SGRFollowOffset(list, &kFollowKey, ^(UIScrollView *scroll) { [weakSelf scrolled:scroll]; });
            }
        }
        // The same card stands on other pages too.
        if (!home && [v.nextResponder isKindOfClass:UIViewController.class]) home = SGClassNamed(v.nextResponder.class, @"FunkisViewController");
    }
    if (!home || !element || !CGRectContainsRect(CGRectInset(page, -0.5, -0.5), frame)) return nil;
    NSArray<NSString *> *album = [SGRHomeCardAlbum albumIn:element];
    if (!album) return nil;
    SGRHomeCover *cover = [SGRHomeCover new];
    cover.card = card;
    cover.picture = picture;
    cover.frame = frame;
    cover.link = album[0];
    cover.title = album[1];
    return cover;
}

- (void)look {
    if (_asking || SGRMovingCover.playing || !_wifi || !SGFlag(SGRKeyHomeMotion, NO) || !SGMotionAppleMusicOn()) return;
    NSMutableArray<SGRHomeCover *> *covers = [NSMutableArray array];
    for (UIView *card in _cards.allObjects) {
        if (![SGRMovingCover mayPlayIn:card]) continue;
        SGRHomeCover *cover = [self coverOn:card];
        if (cover && ![_done containsObject:cover.link]) [covers addObject:cover];
    }
    if (CACurrentMediaTime() - _moved < kRest) {
        [self rested];
        return;
    }
    [covers sortUsingComparator:^NSComparisonResult(SGRHomeCover *a, SGRHomeCover *b) {
        if (fabs(a.frame.size.width - b.frame.size.width) > 1) return a.frame.size.width > b.frame.size.width ? NSOrderedAscending : NSOrderedDescending;
        if (fabs(a.frame.origin.y - b.frame.origin.y) > 1) return a.frame.origin.y < b.frame.origin.y ? NSOrderedAscending : NSOrderedDescending;
        BOOL first = a.frame.origin.x < b.frame.origin.x;
        if (a.card.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) first = !first;
        return first ? NSOrderedAscending : NSOrderedDescending;
    }];
    SGRHomeCover *next = covers.firstObject;
    if (next) [self ask:next];
}

- (void)ask:(SGRHomeCover *)cover {
    _asking = YES;
    NSUInteger rest = _rest;
    NSString *link = cover.link;
    __weak UIView *card = cover.card;
    SGMotionSmallCover(artistOf(cover.card, cover.title), cover.title, ^(NSURL *file, BOOL answered) {
        self->_asking = NO;
        if (!file && answered) [self->_done addObject:link];
        // Home has moved meanwhile, and may have come to rest before this was here.
        if (rest != self->_rest) {
            [self rested];
            return;
        }
        if (!file) {
            // The next one on screen, at once. With the catalog out of reach the others wait for the next rest too.
            if (answered) [self look];
            return;
        }
        // Given another album, or taken over by the mini player: this one's turn comes again.
        SGRHomeCover *now = card && !SGRMovingCover.playing && [SGRMovingCover mayPlayIn:card] ? [self coverOn:card] : nil;
        if (![now.link isEqualToString:link]) return;
        [self->_done addObject:link];
        self->_shown++;
        self->_link = link;
        self->_card = card;
        // Spotify can give a card another album without laying it out.
        SGRObserveImage(now.picture, &kPictureKey, ^(UIImageView *view) { [self checkAlbum]; });
        self->_cover = [SGRMovingCover play:file over:now.picture];
        SGLog(@"home: an album's animated cover plays once, %.0f pt wide", now.frame.size.width);
    });
}

@end

void SGRHomeNoteMovingCard(UIView *card, BOOL entered) {
    if (!SGFlag(SGRKeyHomeMotion, NO)) return;
    static SGRHomeMotion *motion;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ motion = [SGRHomeMotion new]; });
    [motion noteCard:card entered:entered];
}
