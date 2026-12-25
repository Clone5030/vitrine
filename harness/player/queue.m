// The queue in the player over a made-up player, for the `queue` scenario (README.md).
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "Player.h"
#import "PlayerQueue.h"

extern void SGHarnessTap(UIWindow *window, CGPoint point);
extern void SGHarnessDrag(UIWindow *window, CGPoint from, CGPoint to, NSTimeInterval seconds);

@interface SPTPlayerQueueImplementation : NSObject <NSCopying>
@property (nonatomic, strong) SPTPlayerTrack *track;
@property (nonatomic, copy) NSArray<SPTPlayerTrack *> *prevTracks, *nextTracks;
@end
@implementation SPTPlayerQueueImplementation
- (id)copyWithZone:(NSZone *)zone {
    SPTPlayerQueueImplementation *copy = [SPTPlayerQueueImplementation new];
    copy.track = self.track;
    copy.prevTracks = self.prevTracks;
    copy.nextTracks = self.nextTracks;
    return copy;
}
@end

@interface SPTask : NSObject
@end
@implementation SPTask
- (id)addCallback:(void (^)(id))callback {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 20), dispatch_get_global_queue(0, 0), ^{ callback(nil); });
    return self;
}
- (id)addErrorCallback:(void (^)(NSError *))callback { return self; }
@end

static SPTPlayerTrack *track(NSString *title, NSString *artist, NSString *provider, NSUInteger number) {
    SPTPlayerTrack *made = [SPTPlayerTrack new];
    [made setValue:[NSString stringWithFormat:@"spotify:track:queue%lu", (unsigned long)number] forKey:@"URI"];
    [made setValue:[NSString stringWithFormat:@"uid%lu", (unsigned long)number] forKey:@"UID"];
    [made setValue:title forKey:@"trackTitle"];
    [made setValue:artist forKey:@"artistName"];
    [made setValue:provider forKey:@"provider"];
    [made setValue:@{@"image_url": [NSString stringWithFormat:@"https://queue.harness/%lu", (unsigned long)number]} forKey:@"metadata"];
    return made;
}

@interface SGRHarnessQueuePlayer : NSObject
@property (nonatomic, strong) SPTPlayerQueueImplementation *held;
@property (nonatomic, weak) id observer;
@property (nonatomic, copy) NSString *skipped;
@property (nonatomic) NSUInteger writes;
@end
@implementation SGRHarnessQueuePlayer
- (void)getQueueWithCallback:(void (^)(id))callback {
    SPTPlayerQueueImplementation *queue = [self.held copy];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ callback(queue); });
}
- (SPTask *)setQueue:(SPTPlayerQueueImplementation *)queue {
    self.held = [queue copy];
    self.writes++;
    [self report];
    return [SPTask new];
}
- (void)report { [(id)self.observer performSelector:@selector(player:queueDidChange:) withObject:self withObject:[self.held copy]]; }
- (void)player:(id)player queueDidChange:(id)queue {}
- (void)addPlayerQueueObserver:(id)observer { self.observer = observer; }
- (void)removePlayerQueueObserver:(id)observer { self.observer = nil; }
- (id)skipToNextTrackWithOptions:(id)options track:(SPTPlayerTrack *)track { self.skipped = track.trackTitle; return nil; }
- (id)skipToPreviousTrackWithOptions:(id)options track:(SPTPlayerTrack *)track { self.skipped = track.trackTitle; return nil; }
// The next song plays.
- (void)playOn {
    NSMutableArray *next = [self.held.nextTracks mutableCopy];
    self.held.prevTracks = [self.held.prevTracks arrayByAddingObject:self.held.track];
    self.held.track = next.firstObject;
    [next removeObjectAtIndex:0];
    self.held.nextTracks = next;
    [SGPlayerState().track setValue:self.held.track.UID forKey:@"UID"];
    [self report];
}
@end

static SGRHarnessQueuePlayer *sg_player;
id SGPlayer(void) { return sg_player; }
void SGSpotifyMetadata(NSData *body, void (^done)(NSData *, NSInteger, NSError *)) { done(nil, 0, nil); }

@interface SGRHarnessCovers : NSURLProtocol
@end
@implementation SGRHarnessCovers
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return [request.URL.host isEqualToString:@"queue.harness"]; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    CGFloat hue = fmod(self.request.URL.lastPathComponent.integerValue * 0.13, 1);
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(100, 100)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor colorWithHue:hue saturation:0.6 brightness:0.8 alpha:1] setFill];
        [context fillRect:CGRectMake(0, 0, 100, 100)];
        [[UIColor colorWithHue:fmod(hue + 0.3, 1) saturation:0.5 brightness:0.4 alpha:1] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(25, 25, 50, 50)] fill];
    }];
    [self.client URLProtocol:self didReceiveResponse:[[NSURLResponse alloc] initWithURL:self.request.URL MIMEType:@"image/png" expectedContentLength:0 textEncodingName:nil]
          cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:UIImagePNGRepresentation(image)];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {}
@end

static NSUInteger sg_right, sg_all;
static void check(BOOL ok, NSString *what) {
    sg_all++;
    sg_right += ok;
    NSLog(@"[harness] queue: %@ -- %@", what, ok ? @"ok" : @"WRONG");
}
static NSString *names(void) { return [[sg_player.held.nextTracks valueForKey:@"trackTitle"] componentsJoinedByString:@", "]; }

static UIView *find(UIWindow *window, Class kind) { return SGFirstView(window, ^BOOL(UIView *view) { return [view isKindOfClass:kind]; }); }
static void tapIdentifier(UIWindow *window, NSString *identifier) {
    UIView *view = SGFirstView(window, ^BOOL(UIView *v) { return [v.accessibilityIdentifier isEqualToString:identifier]; });
    SGHarnessTap(window, [view convertPoint:CGPointMake(CGRectGetMidX(view.bounds), CGRectGetMidY(view.bounds)) toView:window]);
}
static UICollectionViewCell *rowNamed(UIWindow *window, NSString *title) {
    UICollectionView *list;
    UIView *queue = find(window, SGRQueueView.class);
    list = (UICollectionView *)SGFirstView(queue, ^BOOL(UIView *view) { return [view isKindOfClass:UICollectionView.class]; });
    for (UICollectionViewCell *cell in list.visibleCells)
        if ([((UIListContentConfiguration *)cell.contentConfiguration).text isEqualToString:title]) return cell;
    return nil;
}
static CGFloat onScreen(UIView *row) { return row ? [row convertRect:row.bounds toView:nil].origin.y : NAN; }
static BOOL act(UICollectionViewCell *cell, NSString *name) {
    for (UIAccessibilityCustomAction *action in cell.accessibilityCustomActions) if ([action.name isEqualToString:name]) return action.actionHandler(action);
    return NO;
}

void SGRHarnessRunQueue(UIWindow *window) {
    [NSURLProtocol registerClass:SGRHarnessCovers.class];
    sg_player = [SGRHarnessQueuePlayer new];
    SPTPlayerQueueImplementation *queue = [SPTPlayerQueueImplementation new];
    queue.track = track(@"Paper Boats", @"The Lanterns", @"context", 1);
    queue.prevTracks = @[track(@"Slow Harbor", @"The Lanterns", @"context", 2), track(@"Tin Roof", @"The Lanterns", @"context", 3)];
    NSMutableArray *next = [NSMutableArray array];
    if (strcmp(getenv("HARNESS_QUEUE") ?: "", "empty")) {
        [next addObject:track(@"Glass Orchard", @"Mira Vale", @"queue", 4)];
        [next addObject:track(@"A Very Long Name for a Song About the Weather in the North", @"Mira Vale, Oskar Lind and the Tall Pines Orchestra", @"queue", 5)];
        [next addObject:track(@"Sundial", @"Oskar Lind", @"queue", 6)];
        NSArray *album = @[@"Low Tide", @"Copper Wire", @"Night Ferry", @"Foxglove", @"Station Clock", @"Winter Coat", @"Small Hours", @"Open Window"];
        for (NSUInteger i = 0; i < album.count; i++) [next addObject:track(album[i], @"The Lanterns", @"context", 10 + i)];
        for (NSUInteger i = 0; i < 4; i++) [next addObject:track([NSString stringWithFormat:@"Something Like It %lu", (unsigned long)i + 1], @"Tall Pines", @"autoplay", 30 + i)];
    }
    queue.nextTracks = next;
    sg_player.held = queue;
    __block double at = 2;
    __block CGFloat scrolledTo = 0, rowAt = 0;
    void (^then)(double, dispatch_block_t) = ^(double wait, dispatch_block_t block) {
        at += wait;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(at * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
    };
    then(0, ^{
        [SGPlayerState().track setValue:@"uid1" forKey:@"UID"];
        [SGPlayerState() setValue:@{@"context_description": @"Harbor Lights"} forKey:@"contextMetadata"];
        check(!find(window, SGRQueueView.class), @"nothing of it is there before it is asked for");
        tapIdentifier(window, @"QueueButtonNowPlaying");
    });
    if (!next.count) return;
    then(1.5, ^{
        check(SGRPlayerQueueOpen() && !SGRPlayerLyricsOpen() && SGRPlayerStageOpen(), @"the queue button opens it");
        check(rowNamed(window, @"Glass Orchard") && !rowNamed(window, @"Tin Roof"), @"what comes is at the top, what played out of sight");
        UICollectionViewCell *row = rowNamed(window, @"Glass Orchard");
        UIView *shown = find(window, SGRQueueView.class);
        UIView *heading = SGFirstView(shown, ^BOOL(UIView *view) { return [view isKindOfClass:UILabel.class] && [((UILabel *)view).text isEqualToString:@"Queued"]; });
        CGFloat under = [heading convertRect:heading.bounds toView:shown].origin.y;
        check(heading && under > 4 && under < 20, [NSString stringWithFormat:@"its heading %.0f under the edge", under]);
        check(((UIListContentConfiguration *)row.contentConfiguration).image.size.width > 0, @"with a cover");
        NSLog(@"[harness] queue: a row is %.0f high; VoiceOver has %@", row.bounds.size.height, [[row.accessibilityCustomActions valueForKey:@"name"] componentsJoinedByString:@", "]);
        check(act(row, @"Move down"), @"a song moves down");
    });
    then(1, ^{
        check([names() hasPrefix:@"A Very Long Name for a Song About the Weather in the North, Glass Orchard, Sundial, Low Tide"], @"in Spotify's queue too");
        check(act(rowNamed(window, @"Low Tide"), @"Move up") == NO, @"the first of the album does not go among the queued ones");
        // By a finger, all the way to the left.
        UICollectionViewCell *row = rowNamed(window, @"Copper Wire");
        CGPoint from = [row convertPoint:CGPointMake(CGRectGetMidX(row.bounds) + 60, CGRectGetMidY(row.bounds)) toView:window];
        // Spotify's player has a pan that is quicker than the row's.
        UIPanGestureRecognizer *pull = [UIPanGestureRecognizer new];
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(pull, NSSelectorFromString(@"_setHysteresis:"), 2);
        [window addGestureRecognizer:pull];
        SGHarnessDrag(window, from, CGPointMake(10, from.y), 0.4);
    });
    then(1, ^{
        BOOL back = YES;
        for (UIGestureRecognizer *recognizer in window.gestureRecognizers) back = back && recognizer.enabled;
        check(back, @"the player's pull works again once the finger is up");
        check(![names() containsString:@"Copper Wire"] && sg_player.held.nextTracks.count == 14 && !rowNamed(window, @"Copper Wire"), @"a removed song is gone, the others stay");
        [sg_player playOn];
    });
    then(1, ^{
        check(rowNamed(window, @"Glass Orchard") && !rowNamed(window, @"Paper Boats"), @"the next song plays and what comes is still at the top");
        UICollectionViewCell *row = rowNamed(window, @"Night Ferry");
        SGHarnessTap(window, [row convertPoint:CGPointMake(CGRectGetMidX(row.bounds), CGRectGetMidY(row.bounds)) toView:window]);
    });
    then(1, ^{
        check([sg_player.skipped isEqualToString:@"Night Ferry"], @"a tap on a song plays it");
        SGRPlayerToggleLyrics();
    });
    then(1, ^{
        check(SGRPlayerLyricsOpen() && !SGRPlayerQueueOpen() && !find(window, SGRQueueView.class) && !sg_player.observer, @"the lyrics take its place and nothing of it is left");
        tapIdentifier(window, @"QueueButtonNowPlaying");
    });
    then(1, ^{
        check(SGRPlayerQueueOpen() && find(window, SGRQueueView.class), @"and it takes theirs");
        tapIdentifier(window, @"QueueButtonNowPlaying");
    });
    then(1.5, ^{
        check(!SGRPlayerStageOpen() && !find(window, SGRQueueView.class) && !sg_player.observer, @"the button puts the cover back and nothing of it is left");
        [SGPlayerState() setValue:@"spotify:internal:vitrine-dj:1" forKey:@"contextURI"];
        check(!SGRPlayerToggleQueue(), @"with Vitrine DJ Spotify's page opens");
        [SGPlayerState() setValue:nil forKey:@"contextURI"];
        tapIdentifier(window, @"QueueButtonNowPlaying");
    });
    then(1.5, ^{
        check(SGRPlayerQueueOpen(), @"open again");
        UICollectionView *list = (UICollectionView *)SGFirstView(find(window, SGRQueueView.class), ^BOOL(UIView *view) { return [view isKindOfClass:UICollectionView.class]; });
        list.contentOffset = CGPointMake(0, list.contentOffset.y + 160);   // as VoiceOver scrolls, with no finger
        [list layoutIfNeeded];
        scrolledTo = list.contentOffset.y;
        act(rowNamed(window, @"Foxglove"), @"Move down");
        [SGPlayerState() setValue:@{@"context_description": @"Other Shores"} forKey:@"contextMetadata"];
        SGReportPlayerStateAgain();
    });
    then(1, ^{
        UICollectionView *list = (UICollectionView *)SGFirstView(find(window, SGRQueueView.class), ^BOOL(UIView *view) { return [view isKindOfClass:UICollectionView.class]; });
        check([names() containsString:@"Station Clock, Foxglove"] && fabs(list.contentOffset.y - scrolledTo) < 1, @"an edit further down leaves the list where it is");
        list.contentOffset = CGPointMake(0, scrolledTo - 160);
        [list layoutIfNeeded];
        check(SGFirstView(list, ^BOOL(UIView *view) { return [view isKindOfClass:UILabel.class] && [((UILabel *)view).text containsString:@"Other Shores"]; }) != nil,
              @"the header names the playlist that came on");
        list.contentOffset = CGPointMake(0, scrolledTo);
        [list layoutIfNeeded];
        rowAt = onScreen(rowNamed(window, @"Foxglove"));
        [sg_player playOn];
    });
    then(1, ^{
        check(fabs(onScreen(rowNamed(window, @"Foxglove")) - rowAt) < 1, @"a song ends and the rows further down stay under the eye");
        sg_player.held.prevTracks = [sg_player.held.prevTracks subarrayWithRange:NSMakeRange(1, sg_player.held.prevTracks.count - 1)];
        [sg_player playOn];
    });
    then(1, ^{
        check(fabs(onScreen(rowNamed(window, @"Foxglove")) - rowAt) < 1, @"also where Spotify forgets the oldest one");
        // Two edits, and the player goes at once.
        act(rowNamed(window, @"Foxglove"), @"Remove");
        act(rowNamed(window, @"Station Clock"), @"Remove");
        SGRPlayerToggleQueue();
    });
    then(1.5, ^{
        check(![names() containsString:@"Foxglove"] && ![names() containsString:@"Station Clock"] && !sg_player.observer, @"both edits are written after the list closed, then it stops listening");
        tapIdentifier(window, @"QueueButtonNowPlaying");
    });
    then(1.5, ^{
        check(SGRPlayerQueueOpen(), @"open before the DJ");
        [SGPlayerState() setValue:@"spotify:internal:vitrine-dj:1" forKey:@"contextURI"];
        NSUInteger writes = sg_player.writes;
        act(rowNamed(window, @"Night Ferry"), @"Remove");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
            check(sg_player.writes == writes && [names() containsString:@"Night Ferry"], @"an edit once the DJ took over is not written");
            SGReportPlayerStateAgain();
        });
    });
    then(1.8, ^{
        check(!SGRPlayerStageOpen(), @"and the list closes on the same song");
        [SGPlayerState() setValue:nil forKey:@"contextURI"];
        tapIdentifier(window, @"QueueButtonNowPlaying");
    });
    then(1.5, ^{
        check(SGRPlayerQueueOpen(), @"open for a picture");
        NSLog(@"[harness] queue checks: %lu of %lu right -- %@", (unsigned long)sg_right, (unsigned long)sg_all, sg_right == sg_all ? @"PASS" : @"FAIL");
    });
}
