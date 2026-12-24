#import <Network/Network.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "SGRBridges.h"
#import "SGRMovingCover.h"
#import "SGRPass.h"
#import "SGRRestingCovers.h"
#import "SGRRestyle.h"

static const NSTimeInterval kRest = 1;
static const NSUInteger kPerRest = 2;
static const NSTimeInterval kScrolled = 0.2;
// Cut off before this much of it was seen, a cover may move again.
static const NSTimeInterval kSeen = 3;

static char kFollowKey, kOffsetKey, kPictureKey;

@interface SGRRestingCover ()
@property (nonatomic, strong) UIView *view;
@property (nonatomic, strong) UIImageView *picture;
@property (nonatomic) CGRect frame;   // in the window
@end
@implementation SGRRestingCover
@end

@interface SGRRestingReader : NSObject
@property (nonatomic, copy) SGRRestingPicture picture;
@property (nonatomic, copy) SGRRestingAlbum album;
@end
@implementation SGRRestingReader
@end

@interface SGRRest : NSObject
@end

@implementation SGRRest {
    NSMapTable<UIView *, SGRRestingReader *> *_views;   // each view a cover may be in, and what reads it
    BOOL _wifi, _waiting, _asking;
    CFTimeInterval _moved;             // when the page last moved
    NSUInteger _rest;                  // counts the rests
    NSUInteger _shown;                 // covers moved in this one
    BOOL _lost;                        // an album had no answer in this one
    NSMutableSet<NSString *> *_done;   // albums that have moved, or have no clip
    NSMutableOrderedSet<NSString *> *_unanswered;   // albums the catalog gave no answer for, the last asked last
    NSString *_link;                   // the album that moves
    BOOL _movesOnNextPage;             // and what its page says of it
    __weak SGRMovingCover *_cover;
    __weak UIView *_view;              // and what it is in
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _views = [NSMapTable weakToStrongObjectsMapTable];
    _done = [NSMutableSet set];
    _unanswered = [NSMutableOrderedSet orderedSet];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(leftApp) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(rested) name:UIApplicationDidBecomeActiveNotification object:nil];
    [center addObserver:self selector:@selector(ended) name:SGRMovingCoverDidEndNotification object:nil];
    [center addObserver:self selector:@selector(moved) name:UITextViewTextDidChangeNotification object:nil];
    SGRObservePlayerTransition(self, ^(id owner) {}, ^(id owner) { [owner rested]; });

    nw_path_monitor_t monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor, dispatch_get_main_queue());
    __weak SGRRest *weakSelf = self;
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
    _lost = NO;
    if (wifi) [self rested];
}

- (void)leftApp {
    [_done removeAllObjects];
    [_unanswered removeAllObjects];
    _shown = 0;
    _lost = NO;
    _rest++;   // an answer still out is of the rest before
}

- (void)noteView:(UIView *)view reader:(SGRRestingReader *)reader entered:(BOOL)entered {
    [_views setObject:reader forKey:view];
    if (view == _view) [self checkAlbum];
    if (entered) {
        _shown = 0;
        _lost = NO;
    }
    [self rested];
}

- (SGRRestingCover *)coverIn:(UIView *)view {
    SGRRestingReader *reader = view.window ? [_views objectForKey:view] : nil;
    UIImageView *picture = reader ? reader.picture(view) : nil;
    // Asked first: a list with no album in it scrolls the page too.
    if (!picture || ![self isWhole:picture]) return nil;
    SGRRestingCover *cover = reader.album(view);
    cover.view = view;
    cover.picture = picture;
    cover.frame = [picture convertRect:picture.bounds toView:picture.window];
    return cover;
}

// The page was loaded again and what moves is in a view that shows another album.
- (void)checkAlbum {
    SGRMovingCover *cover = _cover;
    if (cover && cover == SGRMovingCover.playing && ![[self coverIn:_view].link isEqualToString:_link]) [cover leaveOver:0];
}

- (void)ended {
    SGRMovingCover *cover = _cover;
    // Cut short before it was seen, by the player or a leave of the app with its page still there, or with its page for
    // one that moves on the next.
    if (cover && !cover.ranOut && (cover.window || _movesOnNextPage) && cover.played > 0 && cover.played < kSeen) {
        [_done removeObject:_link];
        if (_shown) _shown--;   // nor is it one of this rest's
    }
    [self rested];
}

// There may be something to move. The page is looked at once it has been still for kRest from now.
- (void)rested {
    if (_waiting || !_wifi || _shown >= kPerRest || !SGFlag(SGRKeyRestingCovers, NO)) return;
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
    [self moved];
}

// The page scrolled, someone typed, or it shows something else.
- (void)moved {
    _moved = CACurrentMediaTime();
    _shown = 0;
    _lost = NO;
    _rest++;
    SGRMovingCover *cover = _cover;
    if (cover && cover == SGRMovingCover.playing) {
        if (cover.played < kSeen) [_done removeObject:_link];
        [cover leaveOver:kScrolled];
    }
    [self rested];
}

// Wholly on screen, and in no list that a finger is on.
- (BOOL)isWhole:(UIImageView *)picture {
    UIWindow *window = picture.window;
    CGRect page = window.bounds;
    CGRect frame = [picture convertRect:picture.bounds toView:window];
    BOOL whole = YES;
    for (UIView *v = picture; v; v = v.superview) {
        if (v.hidden || v.alpha < 0.01) whole = NO;
        if (![v isKindOfClass:UIScrollView.class]) continue;
        UIScrollView *list = (UIScrollView *)v;
        if (list.tracking || list.decelerating) _moved = CACurrentMediaTime();
        page = CGRectIntersection(page, [list convertRect:UIEdgeInsetsInsetRect(list.bounds, list.adjustedContentInset) toView:window]);
        if (objc_getAssociatedObject(list, &kFollowKey)) continue;
        objc_setAssociatedObject(list, &kOffsetKey, [NSValue valueWithCGPoint:list.contentOffset], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGRFollowOffset(list, &kFollowKey, ^(UIScrollView *scroll) { [self scrolled:scroll]; });
    }
    return whole && CGRectContainsRect(CGRectInset(page, -0.5, -0.5), frame);
}

- (void)look {
    if (_asking || SGRMovingCover.playing || !_wifi || !SGFlag(SGRKeyRestingCovers, NO) || !SGMotionAppleMusicOn()) return;
    NSMutableArray<SGRRestingCover *> *covers = [NSMutableArray array];
    for (UIView *view in _views.keyEnumerator.allObjects) {
        if (![SGRMovingCover mayPlayIn:view]) continue;
        SGRRestingCover *cover = [self coverIn:view];
        if (cover && ![_done containsObject:cover.link]) [covers addObject:cover];
    }
    if (CACurrentMediaTime() - _moved < kRest) {
        [self rested];
        return;
    }
    NSOrderedSet<NSString *> *unanswered = _unanswered;
    [covers sortUsingComparator:^NSComparisonResult(SGRRestingCover *a, SGRRestingCover *b) {
        // One without an answer has its turn behind the others, or it would be asked about first in every rest.
        NSInteger turnOfA = [unanswered containsObject:a.link] ? [unanswered indexOfObject:a.link] : -1;
        NSInteger turnOfB = [unanswered containsObject:b.link] ? [unanswered indexOfObject:b.link] : -1;
        if (turnOfA != turnOfB) return turnOfA < turnOfB ? NSOrderedAscending : NSOrderedDescending;
        if (fabs(a.frame.size.width - b.frame.size.width) > 1) return a.frame.size.width > b.frame.size.width ? NSOrderedAscending : NSOrderedDescending;
        if (fabs(a.frame.origin.y - b.frame.origin.y) > 1) return a.frame.origin.y < b.frame.origin.y ? NSOrderedAscending : NSOrderedDescending;
        BOOL first = a.frame.origin.x < b.frame.origin.x;
        if (a.picture.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) first = !first;
        return first ? NSOrderedAscending : NSOrderedDescending;
    }];
    SGRRestingCover *next = covers.firstObject;
    // Those left had no answer before: one of them in a rest, as the catalog may be out of reach.
    if (!next || (_lost && [_unanswered containsObject:next.link])) return;
    [self ask:next];
}

- (void)ask:(SGRRestingCover *)cover {
    _asking = YES;
    NSUInteger rest = _rest;
    NSString *link = cover.link;
    __weak UIView *view = cover.view;
    SGMotionSmallCover(cover.artist, cover.title, ^(NSURL *file, BOOL answered) {
        self->_asking = NO;
        [self->_unanswered removeObject:link];
        if (!file && answered) [self->_done addObject:link];
        else if (!file) [self->_unanswered addObject:link];
        // The page has moved meanwhile, and may have come to rest before this was here.
        if (rest != self->_rest) {
            [self rested];
            return;
        }
        if (!file) {
            // The next one on screen, at once.
            if (!answered) self->_lost = YES;
            [self look];
            return;
        }
        // Given another album, or taken over by the mini player: this one's turn comes again.
        SGRRestingCover *now = view && !SGRMovingCover.playing && [SGRMovingCover mayPlayIn:view] ? [self coverIn:view] : nil;
        if (![now.link isEqualToString:link]) {
            [self rested];
            return;
        }
        [self->_done addObject:link];
        self->_shown++;
        self->_link = link;
        self->_movesOnNextPage = now.movesOnNextPage;
        self->_view = view;
        // Spotify can show another album in it without a layout pass.
        SGRObserveImage(now.picture, &kPictureKey, ^(UIImageView *changed) { [self checkAlbum]; });
        self->_cover = [SGRMovingCover play:file over:now.picture];
        SGLog(@"resting: an album's animated cover plays once, %.0f pt wide", now.frame.size.width);
    });
}

@end

static SGRRest *sg_rest;

void SGRRestingCoverNote(UIView *view, BOOL entered, SGRRestingPicture picture, SGRRestingAlbum album) {
    if (!SGFlag(SGRKeyRestingCovers, NO)) return;
    if (!sg_rest) sg_rest = [SGRRest new];
    SGRRestingReader *reader = [SGRRestingReader new];
    reader.picture = picture;
    reader.album = album;
    [sg_rest noteView:view reader:reader entered:entered];
}

void SGRRestingCoversMoved(void) {
    [sg_rest moved];
}
