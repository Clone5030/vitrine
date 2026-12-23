// Playlist redesign: the colors picked for Liked Songs' cover, on every cover Spotify shows of it: Home's tiles and
// cards, Your Library, Search, the menus. PlaylistLiked.x draws the one over its own page, where Spotify has none.
//
// Spotify is sent the picture's address (https://misc.scdn.co/liked-songs/liked-songs-300.png, -640.png; its caches,
// 9.2.10, 2026-12-23) and gets it as any cover, through SPTImageLoader. Every image that loader has, downloaded or
// cached, is handed to the view that asked in -dispatchSuccessCallbackWithImage:forURL:startTime:context: (read from the
// 9.2.10 binary; 9.1.90 has the same method). The image is exchanged there, after Spotify's caches, which keep its own.
//
// Covers already loaded when a color is picked are found by how they look: Home draws what the loader gives it once more
// with round corners, into an image that shares nothing with the one given (Simulator, 2026-12-23).
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Playlist.h"

@interface SPTImageLoaderImplementation : NSObject
- (void)dispatchSuccessCallbackWithImage:(UIImage *)image forURL:(NSURL *)url startTime:(id)startTime context:(id)context;
@end

// The navigation stacks, one for each tab opened: only the tab on screen has its stack among the root's children.
static NSHashTable<UIViewController *> *sStacks;

static BOOL isLikedSongsPicture(NSURL *url) {
    return [url isKindOfClass:NSURL.class] && [url.path hasPrefix:@"/liked-songs/"] && [url.host hasSuffix:@"scdn.co"];
}

#pragma mark - covers already on screen

// `image` as kSide x kSide pixels, to tell one cover from another. The outermost pixels are not compared: a cover's
// corners are round in one place and square in another.
enum { kSide = 10, kTolerance = 20 };
typedef struct { uint8_t bytes[kSide * kSide * 4]; } Thumb;

static BOOL thumbOf(UIImage *image, Thumb *thumb) {
    memset(thumb, 0, sizeof *thumb);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(thumb->bytes, kSide, kSide, 8, kSide * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return NO;
    CGContextSetInterpolationQuality(context, kCGInterpolationMedium);
    CGContextDrawImage(context, CGRectMake(0, 0, kSide, kSide), image.CGImage);
    CGContextRelease(context);
    return YES;
}

static BOOL alike(const Thumb *a, const Thumb *b) {
    for (int y = 1; y < kSide - 1; y++) for (int x = 1; x < kSide - 1; x++) for (int c = 0; c < 4; c++) {
        int at = (y * kSide + x) * 4 + c;
        if (abs(a->bytes[at] - b->bytes[at]) > kTolerance) return NO;
    }
    return YES;
}

// `cover` at the size of `shown` and cut to its shape, round corners and all.
static UIImage *shapedLike(UIImage *shown, UIImage *cover) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = shown.scale;
    format.opaque = NO;
    CGRect box = {CGPointZero, shown.size};
    return [[[UIGraphicsImageRenderer alloc] initWithSize:box.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [cover drawInRect:box];
        [shown drawInRect:box blendMode:kCGBlendModeDestinationIn alpha:1];
    }];
}

static NSUInteger exchangeIn(UIView *view, const Thumb *before, UIImage *cover, NSHashTable *seen) {
    // The settings' own cards show every choice's colors, and stay as they are.
    if ([seen containsObject:view] || [view.nextResponder isKindOfClass:SGModPage.class]) return 0;
    [seen addObject:view];
    NSUInteger count = 0;
    if ([view isKindOfClass:UIImageView.class]) {
        UIImageView *imageView = (UIImageView *)view;
        UIImage *shown = imageView.image;
        Thumb thumb;
        if (shown.CGImage && !shown.isSymbolImage && shown.size.width >= 20 && fabs(shown.size.width - shown.size.height) < 1
            && thumbOf(shown, &thumb) && alike(&thumb, before)) {
            imageView.image = shapedLike(shown, cover);
            count++;
        }
    }
    for (UIView *child in view.subviews) count += exchangeIn(child, before, cover, seen);
    return count;
}

// The pages under the one on screen are out of the window, so the controllers are walked and not the window alone.
static NSUInteger exchangeUnder(UIViewController *controller, const Thumb *before, UIImage *cover, NSHashTable *seen) {
    if (!controller) return 0;
    NSUInteger count = controller.viewIfLoaded ? exchangeIn(controller.view, before, cover, seen) : 0;
    for (UIViewController *child in controller.childViewControllers) count += exchangeUnder(child, before, cover, seen);
    return count;
}

void SGRLikedCoversChanged(UIImage *before, UIImage *now) {
    Thumb thumb;
    if (!SGRedesignedUI() || !before.CGImage || !now || before == now || !thumbOf(before, &thumb)) return;
    CFTimeInterval began = CACurrentMediaTime();
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSHashTableObjectPointerPersonality];
    NSUInteger count = 0;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) count += exchangeIn(window, &thumb, now, seen);
    }
    for (UIViewController *stack in sStacks.allObjects) count += exchangeUnder(stack, &thumb, now, seen);
    SGLog(@"redesign playlist: Liked Songs' colors changed, %lu covers exchanged among %lu views in %.0f ms", (unsigned long)count,
          (unsigned long)seen.count, (CACurrentMediaTime() - began) * 1000);
}

%hook SPNavigationController
- (void)viewDidLoad {
    %orig;
    [sStacks addObject:(UIViewController *)self];
}
%end

#pragma mark - covers as they load

%hook SPTImageLoaderImplementation
- (void)dispatchSuccessCallbackWithImage:(UIImage *)image forURL:(NSURL *)url startTime:(id)startTime context:(id)context {
    if (!SGInt(SGRKeyLikedColors, 0) || !isLikedSongsPicture(url) || ![image isKindOfClass:UIImage.class]) {
        %orig;
        return;
    }
    if (!NSThread.isMainThread) {
        // The cover is drawn on the main thread, where Spotify's own method goes to call the view back.
        dispatch_async(dispatch_get_main_queue(), ^{ [self dispatchSuccessCallbackWithImage:image forURL:url startTime:startTime context:context]; });
        return;
    }
    UIImage *cover = SGRLikedSongsCover();
    static dispatch_once_t once;
    dispatch_once(&once, ^{ SGLog(@"redesign playlist: Liked Songs' cover asked for at %@, %@", NSStringFromCGSize(image.size), cover ? @"drawn" : @"no heart, Spotify's given"); });
    %orig(cover ? shapedLike(image, cover) : image, url, startTime, context);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    sStacks = [NSHashTable weakObjectsHashTable];
    %init;
    SGRequireClasses(@[@"SPTImageLoaderImplementation", @"SPNavigationController"]);
}
