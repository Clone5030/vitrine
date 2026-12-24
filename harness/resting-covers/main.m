// Which album SGRRestingCovers.m asks the catalog about, when one gives no answer, and the artist HomeMovingCovers.m reads
// off a card of Home. The two files are built into this one, with the catalog, the clip and the page standing in.
#import "Redesigned/Home/HomeMovingCovers.m"
#import "Redesigned/Kit/SGRRestingCovers.m"

#define CHECK(c, what) do { if (!(c)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, what); exit(1); } printf("  ok  %s\n", what); } while (0)

NSNotificationName const SGRMovingCoverDidEndNotification = @"ended";
static SGRMovingCover *sg_playing;
static NSTimeInterval sg_played = kSeen;
static BOOL sg_ranOut, sg_onScreen;
@implementation SGRMovingCover
+ (instancetype)play:(NSURL *)file over:(UIView *)still { return sg_playing = [self new]; }
+ (instancetype)playing { return sg_playing; }
+ (BOOL)mayPlayIn:(UIView *)view { return YES; }
- (void)leaveOver:(NSTimeInterval)duration { sg_playing = nil; }
- (NSTimeInterval)played { return sg_played; }
- (BOOL)ranOut { return sg_ranOut; }
- (UIWindow *)window { return sg_onScreen ? (UIWindow *)self : nil; }
@end

BOOL SGFlag(NSString *key, BOOL fallback) { return YES; }
BOOL SGMotionAppleMusicOn(void) { return YES; }
void SGLogRemember(NSString *line) {}
BOOL SGRObserveImage(UIImageView *view, const void *key, void (^changed)(UIImageView *view)) { return YES; }
void SGRFollowOffset(UIScrollView *scroll, const void *key, void (^follow)(UIScrollView *scroll)) {}
void SGRObservePlayerTransition(id owner, void (^began)(id owner), void (^ended)(id owner)) {}
UIImageView *SGRHomeLargeCardCover(UIView *card) { return nil; }
UIView *SGRFindByIdentifier(UIView *root, NSString *identifier, const void *key) { return nil; }
BOOL SGClassNamed(Class cls, NSString *part) { return NO; }
void SGForEachView(UIView *root, void (^visit)(UIView *view)) {
    visit(root);
    for (UIView *sub in root.subviews) SGForEachView(sub, visit);
}
@implementation SGRHomeCardAlbum
+ (NSArray<NSString *> *)albumIn:(UIView *)element { return nil; }
@end

// The albums on the page, from the top, those asked about in turn, and what the catalog says of each: a file, NSNull for no
// clip, nothing for no answer.
static NSMutableArray<UIView *> *sg_page;
static NSMutableArray<NSString *> *sg_asked;
static NSMutableDictionary<NSString *, id> *sg_catalog;
void SGMotionSmallCover(NSString *artist, NSString *album, void (^done)(NSURL *file, BOOL answered)) {
    [sg_asked addObject:album];
    id says = sg_catalog[album];
    dispatch_async(dispatch_get_main_queue(), ^{ done([says isKindOfClass:NSURL.class] ? says : nil, says != nil); });
}

@interface SGPageAtRest : SGRRest
@end
@implementation SGPageAtRest
- (SGRRestingCover *)coverIn:(UIView *)view {
    SGRRestingCover *cover = [SGRRestingCover new];
    cover.link = cover.title = view.accessibilityLabel;
    cover.view = view;
    cover.frame = CGRectMake(0, 100 * [sg_page indexOfObject:view], 100, 100);
    return cover;
}
@end

// Runs one rest of the page to its end, and gives the albums asked about in it.
static NSString *rest(SGRRest *page) {
    [sg_asked removeAllObjects];
    [page moved];
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:kRest + 0.4]];
    return [sg_asked componentsJoinedByString:@" "];
}

static UIView *card(NSArray<NSString *> *lines) {
    UIView *card = [UIView new];
    for (NSString *line in lines) {
        UIView *label = [UIView new];
        label.accessibilityIdentifier = @"Encore.Label";
        UILabel *text = [UILabel new];
        text.text = line;
        [label addSubview:text];
        [card addSubview:label];
    }
    return card;
}

int main(void) {
    @autoreleasepool {
        CHECK([artistOf(card(@[@"Discovery", @"Daft Punk"]), @"Discovery") isEqualToString:@"Daft Punk"], "the artist is the last line of a card");
        CHECK([artistOf(card(@[@"Discovery", @"Album • Daft Punk"]), @"Discovery") isEqualToString:@"Daft Punk"], "after the kind");
        CHECK([artistOf(card(@[@"Weezer", @"Weezer"]), @"Weezer") isEqualToString:@"Weezer"], "and of the album's own name too");
        CHECK([artistOf(card(@[@"Album", @"Weezer", @"Weezer"]), @"Weezer") isEqualToString:@"Weezer"], "also with the kind above them, as in Jump back in");
        CHECK([artistOf(card(@[@"Album", @"Discovery", @"Daft Punk"]), @"Discovery") isEqualToString:@"Daft Punk"], "where another artist is read as well");
        CHECK(!artistOf(card(@[@"Weezer"]), @"Weezer"), "a title alone names no artist");

        sg_page = [NSMutableArray array];
        sg_asked = [NSMutableArray array];
        sg_catalog = [@{@"C": NSNull.null, @"D": [NSURL URLWithString:@"file:///d.mp4"]} mutableCopy];
        SGPageAtRest *page = [SGPageAtRest new];
        SGRRestingReader *reader = [SGRRestingReader new];
        [page setValue:@YES forKey:@"wifi"];
        for (NSString *name in @[@"A", @"B", @"C", @"D"]) {
            UIView *view = [UIView new];
            view.accessibilityLabel = name;
            [sg_page addObject:view];
            [page noteView:view reader:reader entered:NO];
        }
        CHECK([rest(page) isEqualToString:@"A B C D"] && sg_playing, "two albums without an answer do not hold up the ones below them");
        CHECK([rest(page) isEqualToString:@"A"], "at the next rest one of them is asked about again");
        CHECK([rest(page) isEqualToString:@"B"], "and at the one after it the other");
        sg_catalog[@"A"] = [NSURL URLWithString:@"file:///a.mp4"];
        CHECK([rest(page) isEqualToString:@"A"] && sg_playing, "one that has an answer by then moves");

        // One that the player, or a leave of the app, cut short with its page still there.
        NSString *(^cut)(NSTimeInterval, BOOL) = ^(NSTimeInterval played, BOOL ranOut) {
            [page leftApp];
            sg_catalog = [@{@"A": [NSURL URLWithString:@"file:///a.mp4"]} mutableCopy];
            rest(page);
            [sg_asked removeAllObjects];
            sg_played = played;
            sg_ranOut = ranOut;
            sg_onScreen = YES;
            __attribute__((objc_precise_lifetime)) SGRMovingCover *cover = sg_playing;   // fades out over the still one
            sg_playing = nil;
            [page ended];
            sg_onScreen = NO;
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:kRest + 0.4]];
            return [sg_asked.firstObject ?: @"" copy];
        };
        // The same with the rest as it is.
        NSString *(^cutAgain)(void) = ^{
            [page setValue:[NSMutableSet set] forKey:@"done"];
            [page look];
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
            [sg_asked removeAllObjects];
            sg_played = 1;
            sg_ranOut = NO;
            sg_onScreen = YES;
            __attribute__((objc_precise_lifetime)) SGRMovingCover *cover = sg_playing;
            sg_playing = nil;
            [page ended];
            sg_onScreen = NO;
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:kRest + 0.4]];
            return [sg_asked.firstObject ?: @"" copy];
        };
        CHECK([cut(1, NO) isEqualToString:@"A"], "a cover cut short before it was seen moves again");
        CHECK(![cut(1, YES) isEqualToString:@"A"], "one whose short clip came to its end does not");
        CHECK(![cut(kSeen, NO) isEqualToString:@"A"], "and neither does one that was seen");
        [page setValue:@(kPerRest - 1) forKey:@"shown"];
        CHECK([cutAgain() isEqualToString:@"A"], "also the last one a rest has room for");
        sg_playing = nil;

        // With no answer for any, and the page still from then on.
        NSString *(^still)(void (^)(void)) = ^(void (^comes)(void)) {
            sg_catalog = [NSMutableDictionary dictionary];
            rest(page);
            [sg_asked removeAllObjects];
            comes();
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:kRest + 0.4]];
            return [sg_asked componentsJoinedByString:@" "];
        };
        [page leftApp];
        CHECK([still(^{ [page noteView:sg_page[0] reader:reader entered:YES]; }) length], "a page come back to is looked at again");
        CHECK([still(^{ [page setWifi:NO]; [page setWifi:YES]; }) length], "and one still open when Wi-Fi is back");
        CHECK([still(^{ [page leftApp]; [page rested]; }) length], "and when the app is");
    }
    return 0;
}
