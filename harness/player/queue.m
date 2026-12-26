// The queue in the player over a made-up player, for the `queue` scenario (README.md).
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Shared/AlbumQueue/AlbumQueue.h"
#import "Shared/AutoMix/AutoMix.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/SpotifyMetadata/SGExtendedMetadata.h"
#import "Player.h"
#import "PlayerQueue.h"

extern NSURL *sgr_harnessOpened;
extern void SGHarnessTap(UIWindow *window, CGPoint point);
extern void SGHarnessHold(UIWindow *window, CGPoint point, NSTimeInterval seconds);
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
    [made setValue:@{@"image_url": [NSString stringWithFormat:@"https://queue.harness/%lu", (unsigned long)number],
                     @"album_uri": [NSString stringWithFormat:@"spotify:album:of%lu", (unsigned long)number],
                     @"artist_uri": [NSString stringWithFormat:@"spotify:artist:of%lu", (unsigned long)number]} forKey:@"metadata"];
    return made;
}
// As Spotify gives a song far down the queue, or a file on the phone: an address alone.
static SPTPlayerTrack *bare(NSString *address, NSString *title) {
    SPTPlayerTrack *made = track(title, nil, @"context", 90);
    [made setValue:address forKey:@"URI"];
    [made setValue:[@"uid " stringByAppendingString:address] forKey:@"UID"];
    [made setValue:@{} forKey:@"metadata"];
    return made;
}
// An episode, whose show is where a song has its album. It has no artist.
static SPTPlayerTrack *episode(NSString *title, NSString *show, NSString *provider, NSUInteger number) {
    SPTPlayerTrack *made = track(title, nil, provider, number);
    [made setValue:[NSString stringWithFormat:@"spotify:episode:queue%lu", (unsigned long)number] forKey:@"URI"];
    [made setValue:@{@"image_url": [NSString stringWithFormat:@"https://queue.harness/%lu", (unsigned long)number], @"album_title": show,
                     @"album_uri": [NSString stringWithFormat:@"spotify:show:of%lu", (unsigned long)number]} forKey:@"metadata"];
    return made;
}
@implementation SPTPlayerTrack (SGRHarnessQueue)
+ (instancetype)trackWithURI:(NSURL *)uri andUID:(NSString *)uid {
    SPTPlayerTrack *made = bare(uri.absoluteString, @"Added");
    [made setValue:@"queue" forKey:@"provider"];
    return made;
}
@end

static NSString *sg_notice;
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation SGAlbumQueueNotice   // all the queue asks of it
+ (void)showIn:(UIWindow *)window title:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol { sg_notice = title; }
@end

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
- (SPTask *)addToQueue:(SPTPlayerTrack *)added {
    NSMutableArray<SPTPlayerTrack *> *next = [self.held.nextTracks mutableCopy];
    NSUInteger at = 0;
    while (at < next.count && [next[at].provider isEqualToString:@"queue"]) at++;
    [next insertObject:added atIndex:at];
    self.held.nextTracks = next;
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
// Knows one song and one episode: the name, and the ids of the album and the artist, or of the show. Each is given to who asks
// for its own kind.
static NSString *const kShow = @"spotify:show:46hPigVh6eyAF7BtI3knwF";
void SGSpotifyMetadata(NSData *body, void (^done)(NSData *, NSInteger, NSError *)) {
    NSData *(^one)(uint32_t, NSData *) = ^(uint32_t number, NSData *payload) { return SGPBSerialize(@[SGPBBytes(number, payload)]); };
    uint8_t artist[16] = {0x86, 0xc2, 0x6e, 0x81, 0x6d, 0x60, 0x44, 0xf4, 0xb1, 0x4e, 0x28, 0x1b, 0x02, 0x67, 0xf9, 0x15}, album[16] = {0}, picture[20] = {0xab};
    NSArray *band = @[SGPBBytes(1, [NSData dataWithBytes:artist length:16]), SGPBString(2, @"Far Away Band")];
    NSArray *show = @[SGPBBytes(1, [NSData dataWithBytes:artist length:16]), SGPBString(2, @"Far Away Radio")];
    NSData *song = SGPBSerialize(@[SGPBString(2, @"Far Away Song"), SGPBBytes(3, one(1, [NSData dataWithBytes:album length:16])), SGPBBytes(4, SGPBSerialize(band))]);
    NSData *episode = SGPBSerialize(@[SGPBString(2, @"Far Away Talk"), SGPBBytes(68, one(1, one(1, [NSData dataWithBytes:picture length:20]))), SGPBBytes(71, SGPBSerialize(show))]);
    NSMutableArray<SGPBField *> *answers = [NSMutableArray array];
    for (SGPBField *asked in SGPBParse(body)) {
        if (asked.number != 2) continue;
        NSArray<SGPBField *> *fields = SGPBParse(asked.payload);
        NSString *uri = SGPBText(SGPBFirst(fields, 1));
        uint64_t kind = SGPBFirst(SGPBParse(SGPBFirst(fields, 2).payload), 1).varint;
        NSData *known = kind == 10 && [uri isEqualToString:@"spotify:track:faraway"] ? song : kind == 12 && [uri isEqualToString:@"spotify:episode:faraway"] ? episode : nil;
        if (!known) continue;
        NSData *data = SGPBSerialize(@[SGPBBytes(1, SGPBSerialize(@[SGPBVarint(1, 200)])), SGPBString(2, uri), SGPBBytes(3, one(2, known))]);
        [answers addObject:SGPBBytes(2, SGPBSerialize(@[SGPBVarint(2, kind), SGPBBytes(3, data)]))];
    }
    done(SGPBSerialize(answers), 200, nil);
}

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

// Spotify's product state: a write changes its own value at once and tells the observers, and the account's answer comes later.
@implementation SPTCoreProductState {
    @public
    NSMutableDictionary<NSString *, NSString *> *_values;
    NSHashTable *_observers;
    NSMutableArray<NSString *> *_written;
    NSUInteger _left;      // observers that said goodbye
    BOOL _deaf;            // a write changes nothing
    BOOL _slow;            // the account has not answered yet: _said is to be called
    void (^_said)(NSInteger error);
}
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _values = [NSMutableDictionary dictionary];
    _observers = [NSHashTable weakObjectsHashTable];
    _written = [NSMutableArray array];
    return self;
}
- (NSString *)stringForKey:(NSString *)key { return _values[key]; }
- (void)addObserver:(id)observer on:(dispatch_queue_t)queue { [_observers addObject:observer]; }
- (void)removeObserver:(id)observer { _left++; [_observers removeObject:observer]; }
- (void)set:(NSString *)value for:(NSString *)key {
    _values[key] = value;
    for (id observer in _observers.allObjects)
        dispatch_async(dispatch_get_main_queue(), ^{ [observer performSelector:@selector(productState:stateDidChange:) withObject:self withObject:@{}]; });
}
- (void)productState:(id)state stateDidChange:(id)change {}
- (void)writeStringToBackend:(NSString *)value forKey:(NSString *)key completion:(void (^)(NSInteger))completion on:(dispatch_queue_t)queue {
    [_written addObject:[NSString stringWithFormat:@"%@=%@", key, value]];
    if (!_deaf) [self set:value for:key];
    if (_slow) _said = [completion copy];
    else dispatch_async(queue, ^{ completion(0); });
}
@end
static SPTCoreProductState *sg_account;
SPTCoreProductState *SGProductState(void) { return sg_account; }
NSString *SGAccountAttribute(NSString *key) { return [sg_account stringForKey:key]; }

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

static UICollectionView *listIn(UIWindow *window) {
    return (UICollectionView *)SGFirstView(find(window, SGRQueueView.class), ^BOOL(UIView *view) { return [view isKindOfClass:UICollectionView.class]; });
}
// The menu a row would open, as UIKit asks for it.
static UIMenu *menuOf(UIWindow *window, NSString *title) {
    UICollectionView *list = listIn(window);
    NSIndexPath *path = [list indexPathForCell:rowNamed(window, title)];
    UIContextMenuConfiguration *made = path ? [list.delegate collectionView:list contextMenuConfigurationForItemsAtIndexPaths:@[path] point:CGPointZero] : nil;
    UIMenu *(^make)(NSArray *) = [made valueForKey:@"actionProvider"];
    return make ? make(@[]) : nil;
}
// Its rows, a line between two groups.
static NSString *offers(UIWindow *window, NSString *title) {
    NSMutableArray *groups = [NSMutableArray array];
    for (UIMenu *group in menuOf(window, title).children) [groups addObject:[[group.children valueForKey:@"title"] componentsJoinedByString:@", "]];
    return [groups componentsJoinedByString:@" | "];
}
static UIAction *choice(UIWindow *window, NSString *title, NSString *name) {
    for (UIMenu *group in menuOf(window, title).children) for (UIAction *action in group.children) if ([action.title isEqualToString:name]) return action;
    return nil;
}
static NSString *spoken(UIWindow *window, NSString *title) {
    return [[rowNamed(window, title).accessibilityCustomActions valueForKey:@"name"] componentsJoinedByString:@", "];
}
// A label on screen, in whatever window the system draws its menu in.
static UILabel *label(NSString *text) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) for (UIWindow *window in ((UIWindowScene *)scene).windows) {
        UIView *found = SGFirstView(window, ^BOOL(UIView *view) { return [view isKindOfClass:UILabel.class] && [((UILabel *)view).text isEqualToString:text]; });
        if (found.window) return (UILabel *)found;
    }
    return nil;
}
static CGPoint middle(UIView *view) { return [view convertPoint:CGPointMake(CGRectGetMidX(view.bounds), CGRectGetMidY(view.bounds)) toView:nil]; }

// The menu of a held row. HARNESS_HOLD names a row whose menu stays open for a picture, in place of the checks.
static void checkMenu(UIWindow *window, void (^then)(double, dispatch_block_t)) {
    then(0.5, ^{
        SPTPlayerQueueImplementation *queue = [SPTPlayerQueueImplementation new];
        queue.track = track(@"Paper Boats", @"The Lanterns", @"context", 1);
        [SGPlayerState().track setValue:@"uid1" forKey:@"UID"];
        queue.prevTracks = @[track(@"Slow Harbor", @"The Lanterns", @"context", 2), bare(@"spotify:local:a:b:Tape:60", @"Old Tape"), track(@"Tin Roof", @"The Lanterns", @"context", 3)];
        queue.nextTracks = @[track(@"Glass Orchard", @"Mira Vale", @"queue", 4), track(@"Sundial", @"Oskar Lind", @"queue", 6), track(@"Low Tide", @"The Lanterns", @"context", 10),
                             track(@"Night Ferry", @"The Lanterns", @"context", 12), bare(@"spotify:local:a:b:Tape:61", @"Kitchen Tape"), bare(@"spotify:track:faraway", nil),
                             track(@"Like It", @"Tall Pines", @"autoplay", 30), track(@"Like It Too", @"Tall Pines", @"autoplay", 31)];
        sg_player.held = queue;
        [sg_player report];
    });
    if (getenv("HARNESS_LIGHT")) then(0.1, ^{ window.overrideUserInterfaceStyle = UIUserInterfaceStyleLight; });
    if (getenv("HARNESS_HOLD")) {
        then(1, ^{
            NSString *name = @(getenv("HARNESS_HOLD"));
            UICollectionView *list = listIn(window);
            if (!rowNamed(window, name)) { list.contentOffset = CGPointMake(0, MAX(0, list.contentOffset.y - 200)); [list layoutIfNeeded]; }
            SGHarnessHold(window, middle(rowNamed(window, name)), 1);
        });
        return;
    }
    then(1, ^{
        check([offers(window, @"Sundial") isEqualToString:@"Move to Top | Go to Album, Go to Artist, Share | Remove"], @"a song to come has its menu");
        check(choice(window, @"Sundial", @"Remove").attributes == UIMenuElementAttributesDestructive, @"with Remove in red");
        check([offers(window, @"Glass Orchard") isEqualToString:@"Go to Album, Go to Artist, Share | Remove"] && [offers(window, @"Low Tide") hasPrefix:@"Go to Album"],
              @"the first of a part has no Move to Top");
        check([offers(window, @"Kitchen Tape") isEqualToString:@"Move to Top | Remove"], @"a file on the phone has no page and no link");
        check([offers(window, @"Far Away Song") isEqualToString:@"Move to Top | Go to Album, Go to Artist, Share | Remove"], @"a song Spotify gives without a name has all of it once named");
        [choice(window, @"Far Away Song", @"Go to Artist") performWithSender:nil target:nil];
        check([sgr_harnessOpened.absoluteString hasPrefix:@"spotify:artist:"] && sgr_harnessOpened.absoluteString.length == 37, @"and goes to its artist");
        [choice(window, @"Sundial", @"Go to Album") performWithSender:nil target:nil];
        check([sgr_harnessOpened.absoluteString isEqualToString:@"spotify:album:of6"], @"Go to Album opens the song's own");
        [choice(window, @"Sundial", @"Go to Artist") performWithSender:nil target:nil];
        check([sgr_harnessOpened.absoluteString isEqualToString:@"spotify:artist:of6"], @"and Go to Artist");
        check([spoken(window, @"Sundial") isEqualToString:@"Move up, Move down, Move to Top, Go to Album, Go to Artist, Share, Remove"], @"VoiceOver has the same");
        sg_player.skipped = nil;
        SGHarnessHold(window, middle(rowNamed(window, @"Night Ferry")), 1);
    });
    then(1.6, ^{
        check(label(@"Move to Top") && label(@"Go to Artist") && !sg_player.skipped, @"a held row opens it, and plays nothing");
        // Another song plays while the menu is up, so every row under it is another one's.
        sg_player.held.nextTracks = [sg_player.held.nextTracks subarrayWithRange:NSMakeRange(1, sg_player.held.nextTracks.count - 1)];
        [sg_player report];
    });
    then(0.8, ^{
        UILabel *top = label(@"Move to Top");
        check(top != nil, @"it stays when the queue moves on");
        SGHarnessTap(top.window, middle(top));
    });
    then(1.2, ^{
        check([names() hasPrefix:@"Sundial, Night Ferry, Low Tide"], @"and moves the song it was opened on to the top of the album");
        check(!label(@"Move to Top"), @"then it is gone");
        check(CGColorGetAlpha(rowNamed(window, @"Night Ferry").backgroundConfiguration.backgroundColor.CGColor) == 0, @"and its row looks pressed no longer");
        check([offers(window, @"Night Ferry") hasPrefix:@"Go to Album"] && ![spoken(window, @"Night Ferry") containsString:@"Move to Top"] && [spoken(window, @"Low Tide") containsString:@"Move to Top"],
              @"and what is first now has no Move to Top");
        BOOL back = YES;
        for (UIView *view = listIn(window); view; view = view.superview) for (UIGestureRecognizer *recognizer in view.gestureRecognizers)
            if ([recognizer isKindOfClass:UIPanGestureRecognizer.class] && recognizer.view != listIn(window)) back = back && recognizer.enabled;
        check(back, @"the player's pull works again");
        // The menu's choice of a song that has begun to play meanwhile.
        UIAction *remove = choice(window, @"Sundial", @"Remove"), *up = choice(window, @"Low Tide", @"Move to Top");
        sg_player.held.nextTracks = [sg_player.held.nextTracks subarrayWithRange:NSMakeRange(1, sg_player.held.nextTracks.count - 1)];
        [sg_player report];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{
            NSUInteger writes = sg_player.writes;
            [remove performWithSender:nil target:nil];
            check(sg_player.writes == writes && [names() hasPrefix:@"Night Ferry, Low Tide"], @"Remove of a song that plays by now removes no other");
            [up performWithSender:nil target:nil];
        });
    });
    then(1.2, ^{
        check([names() hasPrefix:@"Low Tide, Night Ferry"], @"and Move to Top still finds its own");
        [choice(window, @"Low Tide", @"Remove") performWithSender:nil target:nil];
    });
    then(1, ^{
        check([names() hasPrefix:@"Night Ferry, Kitchen Tape"] && ![names() containsString:@"Low Tide"], @"Remove takes the one song");
        UICollectionView *list = listIn(window);
        list.contentOffset = CGPointMake(0, 0);
        [list layoutIfNeeded];
        check([offers(window, @"Tin Roof") isEqualToString:@"Add to Queue | Go to Album, Go to Artist, Share"], @"a played song has its own menu");
        check([spoken(window, @"Tin Roof") isEqualToString:@"Add to Queue, Go to Album, Go to Artist, Share"], @"for VoiceOver too");
        check(menuOf(window, @"Old Tape") == nil && rowNamed(window, @"Old Tape"), @"a played file has none");
        [choice(window, @"Tin Roof", @"Add to Queue") performWithSender:nil target:nil];
    });
    then(1, ^{
        check([SGURIString(sg_player.held.nextTracks[0].URI) isEqualToString:@"spotify:track:queue3"] && [sg_notice isEqualToString:@"Added to Queue"], @"Add to Queue queues it and says so");
        SGHarnessHold(window, middle(rowNamed(window, @"Tin Roof")), 1);
    });
    then(2, ^{
        UILabel *share = label(@"Share");
        check(label(@"Add to Queue") && share, @"a held row that played opens its menu");
        if (getenv("HARNESS_LIGHT")) check(share.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark, @"dark on a phone in light mode");
        SGHarnessTap(share.window, middle(share));
    });
    then(1.5, ^{
        UIViewController *top = SGTopController();
        check([top isKindOfClass:UIActivityViewController.class], @"Share opens the share sheet");
        check(top.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark, @"a dark one");
        NSArray *items = [top isKindOfClass:UIActivityViewController.class] ? [top valueForKey:@"activityItems"] : nil;
        check([items isEqual:@[[NSURL URLWithString:@"https://open.spotify.com/track/queue3"]]], @"with the song's link");
        [top.presentingViewController dismissViewControllerAnimated:NO completion:nil];
    });
    then(1, ^{
        // By the handle, held as long as a menu takes.
        UICollectionView *list = listIn(window);
        list.contentOffset = CGPointMake(0, list.contentSize.height - list.bounds.size.height);
        [list layoutIfNeeded];
        UICollectionViewCell *row = rowNamed(window, @"Night Ferry");
        sg_player.skipped = nil;
        CGPoint handle = [row convertPoint:CGPointMake(CGRectGetMaxX(row.bounds) - 24, CGRectGetMidY(row.bounds)) toView:nil];
        SGHarnessDrag(window, handle, CGPointMake(handle.x, handle.y + row.bounds.size.height), 3);   // a quicker one is over before UIKit lifts the row
    });
    then(2, ^{ check(!label(@"Go to Artist") && !label(@"Remove"), @"the handle opens no menu"); });
    then(3, ^{
        check([names() containsString:@"Kitchen Tape, Night Ferry"], @"and still moves the row");
        check(CGColorGetAlpha(rowNamed(window, @"Night Ferry").backgroundConfiguration.backgroundColor.CGColor) == 0 && !sg_player.skipped, @"which lies flat again, and nothing plays");
    });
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
    });
    checkMenu(window, then);
    then(1, ^{
        NSLog(@"[harness] queue checks: %lu of %lu right -- %@", (unsigned long)sg_right, (unsigned long)sg_all, sg_right == sg_all ? @"PASS" : @"FAIL");
    });
}

// The queue over an episode whose transcript is in the cover's place, with episodes in it.
void SGRHarnessRunPodcast(UIWindow *window, UIView *list, UIView *title) {
    [NSURLProtocol registerClass:SGRHarnessCovers.class];
    sg_player = [SGRHarnessQueuePlayer new];
    SPTPlayerQueueImplementation *queue = [SPTPlayerQueueImplementation new];
    queue.track = episode(@"The Tide Tables", @"Harbor Talk", @"context", 1);
    queue.prevTracks = @[episode(@"Rope and Tar", @"Harbor Talk", @"context", 2)];
    queue.nextTracks = @[episode(@"Two Lighthouses", @"Night Watch", @"queue", 4), track(@"Sundial", @"Oskar Lind", @"queue", 6), episode(@"Salt", @"Harbor Talk", @"context", 10),
                         bare(@"spotify:episode:faraway", nil), bare(@"spotify:track:faraway", nil)];
    sg_player.held = queue;
    __block double at = 2;
    void (^then)(double, dispatch_block_t) = ^(double wait, dispatch_block_t block) {
        at += wait;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(at * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
    };
    NSString *(^under)(NSString *) = ^(NSString *name) { return ((UIListContentConfiguration *)rowNamed(window, name).contentConfiguration).secondaryText; };
    CGFloat (^titleAt)(void) = ^{ return CGRectGetMinX([title convertRect:title.bounds toView:nil]); };
    __block CGFloat rest = 0;
    then(0, ^{
        [SGPlayerState().track setValue:@"uid1" forKey:@"UID"];
        [SGPlayerState().track setValue:@"spotify:episode:queue1" forKey:@"URI"];
        SGReportPlayerStateAgain();
        rest = titleAt();
        tapIdentifier(window, @"QueueButtonNowPlaying");
    });
    then(1.5, ^{
        check(SGRPlayerQueueOpen() && find(window, SGRQueueView.class), @"it opens over an episode's transcript");
        UIView *stage = find(window, SGRQueueView.class).superview, *thumb = [stage.superview valueForKey:@"thumb"];
        CGRect small = [thumb convertRect:thumb.bounds toView:nil];
        check(list.alpha == 0, @"which goes");
        check(fabs(small.size.width - 72) < 0.1 && thumb.alpha == 1 && fabs(small.origin.x - rest) < 0.6, [NSString stringWithFormat:@"the cover is the thumbnail (%@)", NSStringFromCGRect(small)]);
        check(titleAt() > CGRectGetMaxX(small), @"with the title beside it");
        // As it is drawn, under the thumbnail's scale: a song's is about 5 points wide.
        UIView *plate = SGFirstView(thumb, ^BOOL(UIView *view) { return view.layer.shadowOpacity > 0; });
        CGFloat shadow = plate.layer.shadowRadius * small.size.width / thumb.bounds.size.width;
        check(plate && shadow > 3 && shadow < 7, [NSString stringWithFormat:@"and a song's shadow, %.1f wide", shadow]);
        check([under(@"Two Lighthouses") isEqualToString:@"Night Watch"], @"an episode has its show's name under it");
        check([under(@"Far Away Talk") isEqualToString:@"Far Away Radio"], @"also one Spotify gives as an address alone");
        check([under(@"Far Away Song") isEqualToString:@"Far Away Band"], @"and a song beside it its artist");
        check([offers(window, @"Salt") isEqualToString:@"Go to Show, Share | Remove"] && [offers(window, @"Far Away Talk") isEqualToString:@"Move to Top | Go to Show, Share | Remove"],
              @"an episode's menu has its show");
        check([spoken(window, @"Salt") isEqualToString:@"Move up, Move down, Go to Show, Share, Remove"], @"VoiceOver has the same");
        [choice(window, @"Two Lighthouses", @"Go to Show") performWithSender:nil target:nil];
        check([sgr_harnessOpened.absoluteString isEqualToString:@"spotify:show:of4"], @"Go to Show opens it");
        [choice(window, @"Far Away Talk", @"Go to Show") performWithSender:nil target:nil];
        check([sgr_harnessOpened.absoluteString isEqualToString:kShow], @"also the one with an address alone");
        UICollectionView *rows = listIn(window);
        rows.contentOffset = CGPointZero;
        [rows layoutIfNeeded];
        check([offers(window, @"Rope and Tar") isEqualToString:@"Add to Queue | Go to Show, Share"], @"a played episode can be queued again");
        [choice(window, @"Rope and Tar", @"Add to Queue") performWithSender:nil target:nil];
    });
    then(1, ^{
        check([SGURIString(sg_player.held.nextTracks[2].URI) isEqualToString:@"spotify:episode:queue2"], @"and is");
        [choice(window, @"Rope and Tar", @"Share") performWithSender:nil target:nil];
    });
    then(1.5, ^{
        UIViewController *top = SGTopController();
        NSArray *items = [top isKindOfClass:UIActivityViewController.class] ? [top valueForKey:@"activityItems"] : nil;
        check([items isEqual:@[[NSURL URLWithString:@"https://open.spotify.com/episode/queue2"]]], @"Share has the episode's link");
        [top.presentingViewController dismissViewControllerAnimated:NO completion:nil];
    });
    then(1, ^{ tapIdentifier(window, @"QueueButtonNowPlaying"); });
    then(1.5, ^{
        check(!SGRPlayerStageOpen() && list.alpha == 1 && fabs(titleAt() - rest) < 0.6, @"the button brings the transcript back");
        tapIdentifier(window, @"QueueButtonNowPlaying");
    });
    then(1.5, ^{
        // A song comes on, whose cover takes the transcript's place in the list, and then an episode again.
        check(SGRPlayerQueueOpen(), @"open as the song changes");
        for (UIView *cell in list.subviews) cell.hidden = [cell.accessibilityIdentifier hasSuffix:@"-5000"];
        [window setNeedsLayout];
        [list.superview.superview setNeedsLayout];
    });
    void (^same)(NSString *) = ^(NSString *what) {
        UIView *thumb = [find(window, SGRQueueView.class).superview.superview valueForKey:@"thumb"];
        CGRect small = [thumb convertRect:thumb.bounds toView:nil];
        check(SGRPlayerQueueOpen() && list.alpha == 0 && fabs(small.size.width - 72) < 0.1 && fabs(small.origin.x - rest) < 0.6 && titleAt() > CGRectGetMaxX(small), what);
    };
    then(1, ^{
        same(@"a song after the episode leaves the queue as it stands");
        for (UIView *cell in list.subviews) cell.hidden = ![cell.accessibilityIdentifier hasSuffix:@"-5000"];
        [list.superview.superview setNeedsLayout];
    });
    then(1, ^{
        same(@"and an episode after the song");
        NSLog(@"[harness] queue checks: %lu of %lu right -- %@", (unsigned long)sg_right, (unsigned long)sg_all, sg_right == sg_all ? @"PASS" : @"FAIL");
    });
}

// The list keeps a header it no longer needs as a hidden subview.
static BOOL seen(UIView *view) {
    for (UIView *at = view; at; at = at.superview) if (at.hidden || at.alpha < 0.01) return NO;
    return YES;
}
static UISwitch *autoplaySwitch(UIWindow *window) {
    return (UISwitch *)SGFirstView(listIn(window), ^BOOL(UIView *view) { return [view isKindOfClass:UISwitch.class] && [view.accessibilityLabel isEqualToString:@"Autoplay"] && seen(view); });
}
static BOOL autoplayHeading(UIWindow *window) {
    return SGFirstView(listIn(window), ^BOOL(UIView *view) { return [view isKindOfClass:UILabel.class] && [((UILabel *)view).text isEqualToString:@"Autoplay"] && seen(view); }) != nil;
}

// The switch at the end of the Autoplay heading, over a made-up product state. HARNESS_AUTOPLAY=on, off, empty (off, with nothing to
// come) or full (off, with its songs still there) leaves that for a picture, in place of the checks.
void SGRHarnessRunAutoplay(UIWindow *window) {
    [NSURLProtocol registerClass:SGRHarnessCovers.class];
    sg_player = [SGRHarnessQueuePlayer new];
    sg_account = [SPTCoreProductState new];
    NSArray *album = @[track(@"Low Tide", @"The Lanterns", @"context", 10), track(@"Night Ferry", @"The Lanterns", @"context", 12)];
    NSArray *like = @[track(@"Like It", @"Tall Pines", @"autoplay", 30), track(@"Like It Too", @"Tall Pines", @"autoplay", 31)];
    SPTPlayerQueueImplementation *queue = [SPTPlayerQueueImplementation new];
    queue.track = track(@"Paper Boats", @"The Lanterns", @"context", 1);
    queue.prevTracks = @[];
    queue.nextTracks = [album arrayByAddingObjectsFromArray:like];
    sg_player.held = queue;
    NSString *picture = getenv("HARNESS_AUTOPLAY") ? @(getenv("HARNESS_AUTOPLAY")) : nil;
    if (picture) {
        if (![picture isEqualToString:@"on"]) sg_account->_values[@"autoplay"] = @"0";
        if ([picture isEqualToString:@"off"]) queue.nextTracks = album;
        if ([picture isEqualToString:@"empty"]) queue.nextTracks = @[];
    }
    __block double at = 2;
    void (^then)(double, dispatch_block_t) = ^(double wait, dispatch_block_t block) {
        at += wait;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(at * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
    };
    __block __weak UISwitch *kept;
    // Beside the switch, where its heading is taller.
    void (^flip)(void) = ^{ UIView *end = autoplaySwitch(window); SGHarnessTap(window, [end convertPoint:CGPointMake(CGRectGetMidX(end.bounds), -6) toView:nil]); };
    void (^opened)(void) = ^{ tapIdentifier(window, @"QueueButtonNowPlaying"); };
    then(0, ^{
        [SGPlayerState().track setValue:@"uid1" forKey:@"UID"];
        opened();
    });
    if (picture) return;
    then(1.5, ^{
        UISwitch *end = autoplaySwitch(window);
        check(end.on && !sg_account->_written.count, @"on where the account says nothing of it, and nothing is written");
        check(end.superview.bounds.size.height >= 42 && end.superview.bounds.size.width >= 44, @"the height of its heading for a finger");
        CGFloat edge = CGRectGetMaxX([end convertRect:end.bounds toView:nil]);
        check(edge < window.bounds.size.width - 8, [NSString stringWithFormat:@"%.0f from the edge", window.bounds.size.width - edge]);
        kept = end;
        flip();
    });
    then(1, ^{
        check([sg_account->_written isEqualToArray:@[@"autoplay=0"]], @"a tap writes it off, once");
        check(kept && !kept.on && autoplaySwitch(window) == kept, @"the same switch is off");
        check(rowNamed(window, @"Like It") && rowNamed(window, @"Like It Too"), @"songs Spotify still has are still shown");
        check(!sg_notice, @"with no word when it went well");
        queue.nextTracks = album;
        sg_player.held = queue;
        [sg_player report];
    });
    then(1, ^{
        check(!rowNamed(window, @"Like It") && autoplayHeading(window) && !autoplaySwitch(window).on, @"without songs the heading stays while it is off");
        check(sg_player.writes == 0, @"and the queue was not written");
        flip();
    });
    then(1, ^{
        check([sg_account->_written.lastObject isEqualToString:@"autoplay=1"] && autoplaySwitch(window).on && autoplayHeading(window), @"and turns it on again, with the heading still there");
        [sg_player report];   // the list is made with the new value before the word of it comes
        [sg_account set:@"0" for:@"autoplay"];
    });
    then(1, ^{
        check(!autoplaySwitch(window).on && sg_account->_written.count == 2, @"a change from elsewhere is followed and not written");
        sg_account->_deaf = YES;
        flip();
    });
    then(1, ^{
        check(!autoplaySwitch(window).on && [sg_notice isEqualToString:@"Could not change Autoplay"], @"a write that changes nothing puts it back and says so");
        sg_account->_deaf = NO;
        sg_account->_slow = YES;
        sg_notice = nil;
        flip();
    });
    then(1, ^{
        check(autoplaySwitch(window).on && !sg_notice, @"one the account has not answered holds here already");
        sg_account->_said(8);
        check(autoplaySwitch(window).on && [sg_notice isEqualToString:@"Autoplay was not saved"], @"one it did not take shows what holds here, and says so");
        sg_notice = nil;
        flip();
    });
    then(1, ^{
        void (^first)(NSInteger) = sg_account->_said;
        sg_account->_slow = NO;
        flip();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ first(8); });
    });
    then(1.5, ^{
        check(sg_account->_written.count == 6 && autoplaySwitch(window).on && !sg_notice, @"a second tap before the first is refused: no word, since the last one was taken");
        [sg_account set:@"0" for:@"autoplay"];
        [sg_account set:@"0" for:@"user_access_personalized_recs"];
    });
    then(1, ^{
        check(!autoplaySwitch(window) && !autoplayHeading(window), @"without personalized recommendations there is none");
        [sg_account set:@"1" for:@"user_access_personalized_recs"];
    });
    then(1, ^{
        check(autoplaySwitch(window) && !autoplaySwitch(window).on, @"and it comes back with them");
        [SGPlayerState().track setValue:@"spotify:episode:one" forKey:@"URI"];
        SGReportPlayerStateAgain();
    });
    then(1, ^{
        check(!autoplaySwitch(window), @"not for an episode");
        [SGPlayerState().track setValue:@"spotify:track:queue1" forKey:@"URI"];
        SGReportPlayerStateAgain();
        queue.nextTracks = @[];
        sg_player.held = queue;
        [sg_player report];
    });
    then(1, ^{
        check(autoplaySwitch(window) && label(@"Nothing plays after this") && !label(@"Nothing plays after this").hidden, @"alone in the list, over the word that nothing plays after this");
        opened();
    });
    then(1.5, ^{
        check(!find(window, SGRQueueView.class) && sg_account->_left == 1, @"closed, it listens no longer");
        [sg_account set:@"1" for:@"autoplay"];
        opened();
    });
    then(1.5, ^{
        check(!autoplayHeading(window), @"on with no songs, no heading");
        opened();
    });
    then(1.5, ^{
        sg_account = nil;
        queue.nextTracks = [album arrayByAddingObjectsFromArray:like];
        sg_player.held = queue;
        opened();
    });
    then(1.5, ^{
        check(autoplayHeading(window) && !autoplaySwitch(window), @"no switch before the account is known");
        NSLog(@"[harness] queue checks: %lu of %lu right -- %@", (unsigned long)sg_right, (unsigned long)sg_all, sg_right == sg_all ? @"PASS" : @"FAIL");
    });
}
