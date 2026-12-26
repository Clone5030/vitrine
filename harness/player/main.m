// A mock of Spotify's full screen player under its own class names and accessibility identifiers, built
// from trees/clean/player/01.txt, so Redesigned/Player's lyrics state can be laid out, animated and
// looked at on the Mac. Tapping the lyrics glyph in the footer works exactly as it does on the phone;
// the harness also toggles it once by itself so a screenshot catches each state.
//
// HARNESS_SCENARIO (simctl launch passes it as SIMCTL_CHILD_HARNESS_SCENARIO) picks what it does:
//     lyrics   (default) the lyrics opened at 2 s, closed at 6, opened again at 10
//     look     one track playing, a second one from another album at 8 s, nothing opened; the log says whether the
//              footer's glyphs take their touches, at 3 s and again after a switch to video and back at 5
//     scroll   the list moved up and down in code; the log says whether it stayed at its top, then a scrub of
//              the progress bar begun and ended in code; the log says whether it held the list's pan
//     podcast  the queue over an episode's transcript, with episodes in it (queue.m); the log says PASS or FAIL
//     autoplay the switch on that queue's Autoplay heading, over a made-up account (queue.m); the log says PASS or FAIL
//     cover    the lyric preview given room under a smaller cover, as Spotify lays a track with lyrics out;
//              the log says whether the cover took that room back, PASS or FAIL
//     immersive the lyrics left alone: what fades, where the lines go, the tap that brings the controls
//              back, a scroll and the thumbnail; the log says PASS or FAIL
//     artwork  issue #58: tracks change while the covers on screen and the picture server lag behind,
//              checked by color at the end of each step; the log says PASS or FAIL
//     landscape the landscape lyrics at 3 s, a line's meanings over them, a pause and a resume; each
//              step logs whether the controls are up and what a touch on the lines lands on
//     motion   Animated artwork: a clip (HARNESS_CANVAS_FILE, an mp4) that comes in before the player has
//              laid out, then the field, the lyrics, a field built again, the menu's switch and the player
//              closed, each step checked; the log ends with motion checks n of m right -- PASS or FAIL
//     catalog  Apple Music's catalog behind a stub: the search term without the edition, the album of the same
//              name first, and the pause after a 429; the log says PASS or FAIL
//     settings the redesign's Player page (PlayerSettings.m) over the player with the clip of `motion`: the
//              card over Animated, then Fluid, Colors, Still and Visualizer as the segmented control picks
//              them, and Animated again, the note under it changing and the rows under the header holding
//              still; each step checked, the log ends with settings checks n of m right -- PASS or FAIL
//     preview  the Player page's card picking Animated while the player has no clip (the background Still at
//              launch): the card looks the track's clip up itself, shows Fluid until it comes in 2 s late, then
//              the clip; the clip is in the store for the player, and asked for only while the page shows;
//              the log ends with preview checks n of m right -- PASS or FAIL
//     visualiser the Visualizer background (PlayerVisualiser.m) fed a song of the harness's own (stubs.m):
//              the hills moving, blurred behind the lyrics, settling and stopping on a pause, back on play,
//              and the ⋯ menu's switch to Fluid and back; the log ends with visualizer checks n of m right
//              -- PASS or FAIL
// HARNESS_VOLUME=0 leaves out the volume row the phone has (trees/clean/player/01.txt has none).
#import "Settings/SGModPage.h"
#import <stdatomic.h>
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "Core/SGViewTree.h"
#import "Core/SGPrefs.h"
#import "Core/SGUIMode.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerVoice.h"
#import "Redesigned/Player/Player.h"
#import "Redesigned/Player/PlayerLandscape.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Redesigned/Kit/SGRBridges.h"
#import "Redesigned/Kit/SGRField.h"
#import "Redesigned/Kit/SGRTokens.h"
#import "Redesigned/Lyrics/MeaningSheet.h"
#import "Redesigned/Lyrics/SGRKaraokeView.h"
#import "Shared/Player/PlayerEvents.h"
#import "Settings/SGMotion.h"
#import "Redesigned/Kit/SGRFlow.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Redesigned/Theme/SkinView.h"
#import "Settings/SGMarquee.h"
#import "Redesigned/Player/SGRLyricLine.h"
#import "Core/SGLanguage.h"
#import "Redesigned/Kit/SGRGlyph.h"
#import "Shared/Haptics/Haptics.h"

void SGRHarnessPlayFrom(NSInteger ms);
extern BOOL sgr_harnessStyled;   // stubs.m
extern NSString *sgr_harnessQuality;
extern _Atomic(BOOL) sgr_harnessNoSound;
extern void (^sgr_harnessPhotoPicked)(void);
void SGRHarnessSetTrack(NSString *uri, NSString *imageURI, BOOL paused);
void SGRHarnessNames(NSString *track, NSDictionary<NSString *, NSArray<SGKaraokeLine *> *> *linesOf);
// ../tabbar/touch.m: a finger's touches, through UIKit's own recognizers.
extern void SGHarnessTap(UIWindow *window, CGPoint point);
extern void SGHarnessDrag(UIWindow *window, CGPoint from, CGPoint to, NSTimeInterval seconds);
extern id sg_harnessPlayer;   // stubs.m
void SGRHarnessLooking(BOOL looking);
extern NSUInteger SGRHarnessDJMenus(void);
NSUInteger SGRHarnessDJRefused(void);
void SGRHarnessDJAsked(BOOL asked);

void SGRHarnessRunQueue(UIWindow *window);   // queue.m
extern NSMutableArray<NSNumber *> *sg_harnessTaps;   // stubs.m
void SGRHarnessRunPodcast(UIWindow *window, UIView *list, UIView *title);
void SGRHarnessRunAutoplay(UIWindow *window);

static NSString *scenario(void) {
    const char *value = getenv("HARNESS_SCENARIO");
    return value ? @(value) : @"lyrics";
}

#pragma mark - the picture server

// i.scdn.co as the harness wants it: each picture by the last 24 digits of its id, served after a delay
// of its own, or failed as if the phone were offline.
@interface SGRHarnessPicture : NSObject
@property (nonatomic, strong) UIImage *image;
@property (nonatomic) NSTimeInterval delay;
@property (nonatomic) BOOL fails;
@end
@implementation SGRHarnessPicture
@end

static NSMutableDictionary<NSString *, SGRHarnessPicture *> *sg_pictures;
static NSUInteger sg_served;
// How many times the clip itself was served.
static NSUInteger sg_canvasServed;
// The catalog scenario's Apple Music: the addresses asked, in order, what it answers, and the clips' playlists
// asked for after it.
static NSMutableArray<NSURL *> *sg_catalogAsked, *sg_canvasAsked;
static NSInteger sg_catalogStatus = 200;
static NSData *sg_catalogBody;

static void serve(NSString *imageURI, UIImage *image, NSTimeInterval delay, BOOL fails) {
    if (!sg_pictures) sg_pictures = [NSMutableDictionary dictionary];
    SGRHarnessPicture *picture = [SGRHarnessPicture new];
    picture.image = image;
    picture.delay = delay;
    picture.fails = fails;
    sg_pictures[[imageURI substringFromIndex:imageURI.length - 24]] = picture;
}

@interface SGRHarnessPictureServer : NSURLProtocol
@end

@implementation SGRHarnessPictureServer {
    BOOL _stopped;
}

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    if ([request.URL.host isEqualToString:@"amp-api.music.apple.com"]) return sg_catalogAsked != nil;
    return [request.URL.host isEqualToString:@"i.scdn.co"] || [request.URL.host isEqualToString:@"canvas.harness"];
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}

- (void)startLoading {
    if ([self.request.URL.host isEqualToString:@"amp-api.music.apple.com"]) {
        @synchronized (sg_catalogAsked) { [sg_catalogAsked addObject:self.request.URL]; }
        NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:sg_catalogStatus HTTPVersion:@"HTTP/1.1"
                                                                headerFields:@{@"Content-Type": @"application/json"}];
        [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
        [self.client URLProtocol:self didLoadData:sg_catalogBody ?: [NSData data]];
        [self.client URLProtocolDidFinishLoading:self];
        return;
    }
    if (sg_canvasAsked && [self.request.URL.path hasSuffix:@".m3u8"]) {
        @synchronized (sg_canvasAsked) { [sg_canvasAsked addObject:self.request.URL]; }
        [self answer:nil];
        return;
    }
    // The motion scenario's clip, at once, or HARNESS_CANVAS_DELAY seconds late.
    if ([self.request.URL.host isEqualToString:@"canvas.harness"]) {
        const char *file = getenv("HARNESS_CANVAS_FILE"), *delay = getenv("HARNESS_CANVAS_DELAY");
        NSData *data = file ? [NSData dataWithContentsOfFile:@(file)] : nil;
        // HARNESS_CANVAS_FAILS=n: the first n requests for it fail on the way, as a download iOS canceled.
        static int failing = -1;
        if (failing < 0) failing = getenv("HARNESS_CANVAS_FAILS") ? atoi(getenv("HARNESS_CANVAS_FAILS")) : 0;
        if (failing > 0) {
            failing--;
            data = nil;
            NSLog(@"[harness] canvas server: this request fails");
        }
        NSThread *thread = NSThread.currentThread;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((delay ? atof(delay) : 0) * NSEC_PER_SEC)), dispatch_get_global_queue(0, 0), ^{
            sg_canvasServed++;
            [self performSelector:@selector(answer:) onThread:thread withObject:data waitUntilDone:NO];
        });
        return;
    }
    NSString *name = self.request.URL.lastPathComponent;
    SGRHarnessPicture *picture = name.length >= 24 ? sg_pictures[[name substringFromIndex:name.length - 24]] : nil;
    NSThread *thread = NSThread.currentThread;
    NSLog(@"[harness] picture server: %@ asked for, %@", name, picture ? (picture.fails ? @"will fail" : [NSString stringWithFormat:@"answers in %.1f s", picture.delay]) : @"unknown");
    NSData *data = picture.fails ? nil : UIImagePNGRepresentation(picture.image);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(picture.delay * NSEC_PER_SEC)), dispatch_get_global_queue(0, 0), ^{
        [self performSelector:@selector(answer:) onThread:thread withObject:data waitUntilDone:NO];
    });
}

- (void)answer:(NSData *)data {
    if (_stopped) return;
    if (!data) {
        [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]];
        return;
    }
    sg_served++;
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:200 HTTPVersion:@"HTTP/1.1"
                                                            headerFields:@{@"Content-Type": @"image/png"}];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:data];
    [self.client URLProtocolDidFinishLoading:self];
}

- (void)stopLoading {
    _stopped = YES;
}

@end

// Every session the mod makes is handed the server first.
@implementation NSURLSessionConfiguration (SGRHarness)
+ (NSURLSessionConfiguration *)sgr_harnessDefault {
    NSURLSessionConfiguration *configuration = [self sgr_harnessDefault];
    configuration.protocolClasses = [@[SGRHarnessPictureServer.class] arrayByAddingObjectsFromArray:configuration.protocolClasses ?: @[]];
    return configuration;
}
@end

#pragma mark - pictures

static UIImage *solid(UIColor *color) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = 1;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(300, 300) format:format] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [color setFill];
        UIRectFill(CGRectMake(0, 0, 300, 300));
    }];
}

// The color a picture is, by the pixel in its middle, named the way the checks name them.
static NSString *colorName(UIImage *image) {
    if (!image.CGImage) return @"none";
    uint8_t px[4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(px, 1, 1, 8, 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGFloat w = CGImageGetWidth(image.CGImage), h = CGImageGetHeight(image.CGImage);
    CGContextDrawImage(context, CGRectMake(-w / 2, -h / 2, w, h), image.CGImage);
    CGContextRelease(context);
    int r = px[0] > 128, g = px[1] > 128, b = px[2] > 128;
    NSArray *names = @[@"black", @"blue", @"green", @"cyan", @"red", @"magenta", @"yellow", @"white"];
    return names[r << 2 | g << 1 | b];
}

#pragma mark - Spotify's classes, by name

// The player is the header of the list, and its cards are the cells (PlayerCards.x).
@interface _TtC12Element_List21SupplementaryItemView : UIView @end
@implementation _TtC12Element_List21SupplementaryItemView @end
@interface _TtC12Element_List18CollectionViewCell : UICollectionViewCell @end
@implementation _TtC12Element_List18CollectionViewCell @end
@interface _TtC19NowPlaying_ViewImpl24NowPlayingViewController : UIViewController @end
@implementation _TtC19NowPlaying_ViewImpl24NowPlayingViewController @end

@interface _TtC20NowPlaying_ModesImpl23InformationElementsUnit : UIViewController @end
@implementation _TtC20NowPlaying_ModesImpl23InformationElementsUnit @end

@interface _TtC20NowPlaying_ModesImpl19DurationElementUnit : UIViewController @end
@implementation _TtC20NowPlaying_ModesImpl19DurationElementUnit @end

@interface _TtC20NowPlaying_ModesImpl20FloatingElementsUnit : UIViewController @end
@implementation _TtC20NowPlaying_ModesImpl20FloatingElementsUnit @end

@interface _TtC20NowPlaying_ModesImpl28PlaybackControlsElementsUnit : UIViewController @end
@implementation _TtC20NowPlaying_ModesImpl28PlaybackControlsElementsUnit @end

@interface _TtC20NowPlaying_ModesImpl18HeaderElementsUnit : UIViewController @end
@implementation _TtC20NowPlaying_ModesImpl18HeaderElementsUnit @end

// The AI DJ's player has a header unit of its own, with the same row in it.
@interface _TtC19Endless_DJMusicImpl35DJMHeaderElementsUnitViewController : UIViewController @end
@implementation _TtC19Endless_DJMusicImpl35DJMHeaderElementsUnitViewController @end
@interface _TtC19Endless_DJMusicImpl32DJMInformationUnitViewController : UIViewController @end
@implementation _TtC19Endless_DJMusicImpl32DJMInformationUnitViewController @end

@interface _TtC20NowPlaying_ModesImpl18FooterElementsUnit : UIViewController @end
@implementation _TtC20NowPlaying_ModesImpl18FooterElementsUnit @end

@interface _TtC21NowPlaying_ScrollImpl23NPVScrollViewController : UIViewController <UIScrollViewDelegate> @end
@implementation _TtC21NowPlaying_ScrollImpl23NPVScrollViewController
- (void)scrollViewDidScroll:(UIScrollView *)list {}
@end

@interface _TtC35NowPlaying_ContentLayerPlatformImpl24AccessibleCollectionView : UICollectionView @end
@implementation _TtC35NowPlaying_ContentLayerPlatformImpl24AccessibleCollectionView @end

@interface _TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl : UICollectionViewCell @end
@implementation _TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl @end
@interface _TtC24Transcript_ReadAlongImpl25ReadAlongContentLayerCell : UICollectionViewCell @end
@implementation _TtC24Transcript_ReadAlongImpl25ReadAlongContentLayerCell @end

@interface _TtC21NowPlaying_ScrollImpl27NPVBackgroundViewController : UIViewController @end
@implementation _TtC21NowPlaying_ScrollImpl27NPVBackgroundViewController @end

// One of the units Spotify shows its music video in (Switch to video); PlayerMotion.x hooks its video surface.
@interface _TtC22NowPlaying_ElementsKit14VideoElementUI : NSObject @end
@implementation _TtC22NowPlaying_ElementsKit14VideoElementUI
- (void)videoSurfaceDidAttachVideo:(id)surface {}
- (void)videoSurfaceDidDetachVideo:(id)surface {}
@end

@interface _TtC18NowPlaying_BarImpl27NowPlayingBarViewController : UIViewController @end
@implementation _TtC18NowPlaying_BarImpl27NowPlayingBarViewController @end

@interface _TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView : UIView
- (void)handleTap;
@end
@implementation _TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView
- (void)handleTap {}
@end

// What holds the cover's picture, and tells PlayerArtwork.x which view is the cover.
@interface _TtC22NowPlaying_ElementsKitP33_1D6A1393FEB35D7207F503DA17E7748E14ImageViewProxy : UIView @end
@implementation _TtC22NowPlaying_ElementsKitP33_1D6A1393FEB35D7207F503DA17E7748E14ImageViewProxy @end

@interface _TtC22Lyrics_NPVContainerKit19LyricsContainerView : UIView @end
@implementation _TtC22Lyrics_NPVContainerKit19LyricsContainerView @end

// The progress bar's slider (01.txt:224), tracking without a touch so the harness can scrub it in code.
@interface _TtCO17NowPlaying_ECMKit11ProgressBar6Slider : UISlider @end
@implementation _TtCO17NowPlaying_ECMKit11ProgressBar6Slider
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event { return YES; }
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {}
- (void)cancelTrackingWithEvent:(UIEvent *)event {}
@end

// The play button's view, which PlayerControls.x hooks for its tap.
@interface _TtC28EncoreConsumerMobile_BaseKit14PlayButtonView : UIView @end
@implementation _TtC28EncoreConsumerMobile_BaseKit14PlayButtonView
- (void)uiButtonTapped {}
@end

@interface MockEncoreButton : UIControl @end
@implementation MockEncoreButton @end

#pragma mark - building the tree

static UIView *box(UIView *parent, Class cls, CGRect frame, NSString *identifier) {
    UIView *view = [[cls alloc] initWithFrame:frame];
    view.accessibilityIdentifier = identifier;
    [parent addSubview:view];
    return view;
}

// Encore's marquee label: a new text is written on its label, in Spotify's type, only when it is asked for its height or
// laid out, and the label's frame is measured from what is on it then.
@interface _TtCE14Encore_TextKitO16EncoreFoundation6Encore12MarqueeLabel : UIView
@property (nonatomic, copy) NSString *text;
@property (nonatomic) CGFloat size;
@property (nonatomic) UIColor *color;
@property (nonatomic) UILabel *label;
@end
@implementation _TtCE14Encore_TextKitO16EncoreFoundation6Encore12MarqueeLabel {
    BOOL _dirty;
}
- (void)setText:(NSString *)text {
    _text = [text copy];
    _dirty = YES;
    [self setNeedsLayout];
}
- (void)write {
    if (!_dirty) return;
    _dirty = NO;
    NSMutableParagraphStyle *lines = [NSMutableParagraphStyle new];
    lines.minimumLineHeight = lines.maximumLineHeight = self.size * 1.4;
    self.label.attributedText = [[NSAttributedString alloc] initWithString:self.text attributes:@{
        NSFontAttributeName: [UIFont fontWithName:@"Georgia-Bold" size:self.size], NSForegroundColorAttributeName: self.color,
        NSKernAttributeName: @1, NSParagraphStyleAttributeName: lines }];
}
- (CGSize)intrinsicContentSize {
    [self write];
    return CGSizeMake(UIViewNoIntrinsicMetric, self.label.intrinsicContentSize.height);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [self write];
    self.label.frame = CGRectMake(0, 0, self.label.intrinsicContentSize.width, self.bounds.size.height);
}
@end

// Spotify's TrackInfoContainerView: the title over the badges and the artist, each as high as it asks to be.
@interface MockTrackInfo : UIView @end
@implementation MockTrackInfo
- (void)layoutSubviews {
    [super layoutSubviews];
    UIView *title = self.subviews[0], *badges = self.subviews[1], *artist = self.subviews[2];
    CGFloat first = title.intrinsicContentSize.height, second = artist.intrinsicContentSize.height, width = self.bounds.size.width;
    CGFloat top = (self.bounds.size.height - first - second) / 2, left = badges.hidden ? 0 : 18;
    void (^put)(UIView *, CGRect) = ^(UIView *view, CGRect frame) {
        view.bounds = (CGRect){CGPointZero, frame.size};
        view.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    };
    put(title, CGRectMake(0, top, width, first));
    put(badges, CGRectMake(0, top + first + (second - 12) / 2, 12, 12));
    put(artist, CGRectMake(left, top + first, width - left, second));
}
@end

static void marquee(UIView *parent, NSString *text, CGFloat size, UIColor *color, NSString *identifier) {
    _TtCE14Encore_TextKitO16EncoreFoundation6Encore12MarqueeLabel *clip = (id)box(parent,
        _TtCE14Encore_TextKitO16EncoreFoundation6Encore12MarqueeLabel.class, CGRectZero, identifier);
    clip.clipsToBounds = YES;
    clip.label = [UILabel new];
    [clip addSubview:clip.label];
    clip.size = size;
    clip.color = color;
    clip.text = text;
}

static UIView *glyphButton(UIView *parent, CGRect frame, NSString *symbol, NSString *identifier) {
    UIView *button = box(parent, MockEncoreButton.class, frame, identifier);
    UIImageView *glyph = [[UIImageView alloc] initWithFrame:CGRectInset(button.bounds, 10, 10)];
    glyph.image = [UIImage systemImageNamed:symbol];
    glyph.contentMode = UIViewContentModeScaleAspectFit;
    glyph.tintColor = UIColor.whiteColor;
    [button addSubview:glyph];
    return button;
}

static UIFont *nameFont(UITraitCollection *traits) {
    return [[UIFontMetrics metricsForTextStyle:UIFontTextStyleFootnote] scaledFontForFont:[UIFont boldSystemFontOfSize:13] compatibleWithTraitCollection:traits];
}

// The name of what plays, in the middle of the header's row (01.txt): Spotify's own 13 pt bold, which grows with the text size.
static void headerName(UIView *header, NSString *text) {
    UILabel *label = [UILabel new];
    label.accessibilityIdentifier = @"Encore.Label-internal";
    label.text = text;
    label.textColor = UIColor.whiteColor;
    if (text.length) label.font = nameFont(nil);   // an empty one of Spotify's was never given its font (17 pt, a tree of the DJ's player)
    label.adjustsFontForContentSizeCategory = YES;
    CGFloat width = MIN(ceil(label.intrinsicContentSize.width), header.bounds.size.width - 144);
    UIView *name = box(header, UIView.class, CGRectMake(round((header.bounds.size.width - width) / 2), 0, width, header.bounds.size.height), @"now-playing-navigation-unit-title-label");
    label.frame = name.bounds;
    [name addSubview:label];
}

static UIImage *artwork(void) {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(354, 354)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGFloat components[] = {0.11, 0.06, 0.35, 1, 0.83, 0.15, 0.62, 1};
        CGGradientRef gradient = CGGradientCreateWithColorComponents(space, components, NULL, 2);
        CGContextDrawLinearGradient(ctx.CGContext, gradient, CGPointZero, CGPointMake(354, 354), 0);
        CGGradientRelease(gradient);
        CGColorSpaceRelease(space);
        [[UIColor colorWithWhite:1 alpha:0.9] set];
        [@"LOOSE\nCANON" drawAtPoint:CGPointMake(28, 28) withAttributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:44 weight:UIFontWeightHeavy],
            NSForegroundColorAttributeName: [UIColor colorWithRed:1 green:0.92 blue:0.2 alpha:1],
        }];
    }];
}

// A cover as light as they come, for what is written near it.
static UIImage *lightArtwork(void) {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(354, 354)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIColor colorWithRed:0.95 green:0.93 blue:0.88 alpha:1] setFill];
        [ctx fillRect:CGRectMake(0, 0, 354, 354)];
        [[UIColor colorWithRed:0.98 green:0.72 blue:0.62 alpha:1] setFill];
        CGContextFillEllipseInRect(ctx.CGContext, CGRectMake(70, 60, 214, 214));
        [@"PAPER\nMOON" drawAtPoint:CGPointMake(26, 240) withAttributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:38 weight:UIFontWeightHeavy],
            NSForegroundColorAttributeName: [UIColor colorWithRed:0.25 green:0.22 blue:0.3 alpha:1],
        }];
    }];
}

// Made-up record covers, 640 pixels as Spotify's are, with words near the edges: busy, white or dark.
static UIImage *poster(NSString *kind) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = 1;
    BOOL white = [kind isEqualToString:@"white"], dark = [kind isEqualToString:@"dark"];
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(640, 640) format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [(white ? UIColor.whiteColor : dark ? [UIColor colorWithRed:0.03 green:0.04 blue:0.08 alpha:1] : [UIColor colorWithRed:0.95 green:0.75 blue:0.2 alpha:1]) setFill];
        UIRectFill(CGRectMake(0, 0, 640, 640));
        srand48(7);
        for (int i = 0; i < (white ? 5 : dark ? 7 : 70); i++) {
            CGFloat side = white || dark ? 60 + drand48() * 120 : 30 + drand48() * 160;
            CGRect spot = CGRectMake(drand48() * 640 - side / 2, drand48() * 640 - side / 2, side, side);
            if (white) [[UIColor colorWithWhite:0.75 + drand48() * 0.15 alpha:1] setFill];
            else [[UIColor colorWithHue:drand48() saturation:0.8 brightness:dark ? 0.35 : 0.95 alpha:0.9] setFill];
            [(i % 3 ? [UIBezierPath bezierPathWithOvalInRect:spot] : [UIBezierPath bezierPathWithRect:spot]) fill];
        }
        NSDictionary *type = @{NSFontAttributeName: [UIFont systemFontOfSize:92 weight:UIFontWeightHeavy],
                               NSForegroundColorAttributeName: dark ? [UIColor colorWithWhite:0.85 alpha:1] : UIColor.blackColor};
        [@"MADE UP" drawAtPoint:CGPointMake(110, 90) withAttributes:type];
        [@"RECORD" drawAtPoint:CGPointMake(140, 470) withAttributes:type];
    }];
}

// A second album, busier: a warm sky over teal water with a sun in it, for the track change.
static UIImage *secondArtwork(void) {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(354, 354)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef c = ctx.CGContext;
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGFloat sky[] = {0.98, 0.55, 0.20, 1, 0.85, 0.22, 0.30, 1};
        CGGradientRef gradient = CGGradientCreateWithColorComponents(space, sky, NULL, 2);
        CGContextDrawLinearGradient(c, gradient, CGPointZero, CGPointMake(0, 200), 0);
        CGGradientRelease(gradient);
        CGFloat sea[] = {0.05, 0.45, 0.50, 1, 0.02, 0.12, 0.22, 1};
        gradient = CGGradientCreateWithColorComponents(space, sea, NULL, 2);
        CGContextSaveGState(c);
        CGContextClipToRect(c, CGRectMake(0, 200, 354, 154));
        CGContextDrawLinearGradient(c, gradient, CGPointMake(0, 200), CGPointMake(0, 354), 0);
        CGContextRestoreGState(c);
        CGGradientRelease(gradient);
        CGColorSpaceRelease(space);
        [[UIColor colorWithRed:1 green:0.9 blue:0.55 alpha:1] setFill];
        CGContextFillEllipseInRect(c, CGRectMake(210, 110, 90, 90));
        [@"LOW\nTIDE" drawAtPoint:CGPointMake(26, 230) withAttributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:40 weight:UIFontWeightHeavy],
            NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.9],
        }];
    }];
}

// A song with words timed inside each line, the shape SGRKaraokeView draws.
static void loadLyrics(void) {
    if ([NSProcessInfo.processInfo.environment[@"HARNESS_LYRICS"] isEqualToString:@"0"]) return;   // a song without any
    NSArray<NSString *> *texts = @[
        @"Who got the 808 under the 809",
        @"Making everybody jump?",
        @"Easy, I'm motivated",
        @"I got the feeling this is overrated",
        @"Give me the respect or give me nothing",
        @"Running up the hill with a heavy load",
        @"Tell them that the kid never folded",
        @"Every single verse was a promise kept",
        @"Nobody was there when it started",
        @"Now everybody wanna say they knew",
    ];
    NSMutableArray<SGKaraokeLine *> *lines = [NSMutableArray array];
    NSInteger at = 0;
    for (NSString *text in texts) {
        NSArray<NSString *> *words = [text componentsSeparatedByString:@" "];
        NSMutableArray<SGKaraokeWord *> *built = [NSMutableArray array];
        NSInteger cursor = at;
        for (NSString *word in words) {
            SGKaraokeWord *w = [SGKaraokeWord new];
            w.text = word;
            w.start = cursor;
            cursor += 260 + word.length * 40;
            // Each line's last word is held, as sung lines often end, so the held-word glow shows.
            if (word == words.lastObject) cursor += 1600;
            w.end = cursor;
            [built addObject:w];
        }
        SGKaraokeLine *line = [SGKaraokeLine new];
        line.words = built;
        line.start = at;
        line.end = cursor;
        [lines addObject:line];
        at = cursor + 400;
    }
    SGKaraokeKeepLines(@"harness", lines);
}

#pragma mark - the harness

// PlayerArtwork.x's hold on the cover, whose badge the badge scenario shows and hides by hand.
@interface NSObject (SGRHarnessHold)
- (void)showBadge:(BOOL)shown on:(UIView *)cover;
@end

// PlayerLyrics.x's tap that brings the controls back and the thumbnail's, fired by hand.
@interface NSObject (SGRHarnessLyrics)
- (void)sgr_woke;
- (void)sgr_thumbTapped;
@end

// What the landscape player asks of Spotify's player, and the taps of the upright title and artist it fires.
@interface SGRHarnessAsked : NSObject
@property (nonatomic, readonly) NSMutableArray<NSString *> *asked;
@end
@implementation SGRHarnessAsked
- (instancetype)init {
    if ((self = [super init])) _asked = [NSMutableArray array];
    return self;
}
- (void)pause:(id)options { [_asked addObject:@"pause"]; }
- (void)resume:(id)options { [_asked addObject:@"resume"]; }
- (void)skipToNextTrackWithOptions:(id)options { [_asked addObject:@"next"]; }
- (void)skipToPreviousTrackWithOptions:(id)options { [_asked addObject:@"previous"]; }
- (void)titleTapped { [_asked addObject:@"title"]; }
- (void)artistTapped { [_asked addObject:@"artist"]; }
@end

@interface SGRHarnessTouch : UITouch
@property (nonatomic) CGPoint at;
@end
@implementation SGRHarnessTouch
- (CGPoint)locationInView:(UIView *)view { return self.at; }
@end

// A drag moves the bar by as much as the finger moves, seeks once at the end, and is left alone by the player's old
// position until the player has caught up.
static void checkScrubber(SGRPlayerScrubber *bar) {
    __block double sought = -1;
    __block int seeks = 0;
    void (^real)(double) = bar.seeked;
    bar.seeked = ^(double seconds) { sought = seconds; seeks++; };
    SGRHarnessTouch *touch = [SGRHarnessTouch new];
    CGFloat width = bar.bounds.size.width;
    [bar showPosition:0 duration:0];
    [bar showPosition:50 duration:200];
    touch.at = CGPointMake(width * 0.8, 10);
    [bar beginTrackingWithTouch:touch withEvent:nil];
    touch.at = CGPointMake(width * 0.9, 10);
    [bar continueTrackingWithTouch:touch withEvent:nil];
    [bar showPosition:51 duration:200];
    [bar endTrackingWithTouch:touch withEvent:nil];
    [bar showPosition:51 duration:200];
    double held = [[bar valueForKey:@"seconds"] doubleValue];
    [bar showPosition:71 duration:200];
    double followed = [[bar valueForKey:@"seconds"] doubleValue];
    bar.seeked = real;
    BOOL ok = seeks == 1 && fabs(sought - 70) < 0.01 && fabs(held - 70) < 0.01 && followed == 71
        && [SGRPlayerTimeText(187) isEqualToString:@"3:07"] && [SGRPlayerTimeText(3723) isEqualToString:@"1:02:03"];
    NSLog(@"[harness] landscape progress bar: %d seek to %.1f, held at %.1f, then %.1f -- want 1, 70, 70, 71: %@", seeks, sought, held, followed, ok ? @"ok" : @"WRONG");
}

// What the sound goes to, as the audio session says it: HARNESS_ROUTE is the name of Bluetooth headphones, in every
// scenario, and nil the phone's speaker.
static NSString *sg_route;
@interface SGRHarnessPort : NSObject
@end
@implementation SGRHarnessPort
- (NSString *)portType { return sg_route ? AVAudioSessionPortBluetoothA2DP : AVAudioSessionPortBuiltInSpeaker; }
- (NSString *)portName { return sg_route ?: @"Speaker"; }
- (NSString *)UID { return self.portName; }
@end
@interface SGRHarnessRoute : NSObject
@end
@implementation SGRHarnessRoute
- (NSArray *)outputs { return @[[SGRHarnessPort new]]; }
@end

static void routeTo(NSString *name) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        method_setImplementation(class_getInstanceMethod(AVAudioSession.class, @selector(currentRoute)),
                                 imp_implementationWithBlock(^id(id session) { return [SGRHarnessRoute new]; }));
    });
    sg_route = [name copy];
    [NSNotificationCenter.defaultCenter postNotificationName:AVAudioSessionRouteChangeNotification object:AVAudioSession.sharedInstance];
}

@interface SGRHarnessDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

// The Player page as App/Pages.m builds it, with one row in the section that one hands it.
static UIViewController *playerPage(void) {
    return SGRPlayerSettingsPage(@[], SGSection(@"On the player", @[SGOptionRow(@"A row of App's", nil, @"harness.row")]), @[]);
}

@implementation SGRHarnessDelegate {
    NSArray<UIViewController *> *_units;
    NSUInteger _closes, _mores;
    UIImageView *_cover, *_barCover;
    UIViewController *_bar;
    UICollectionView *_covers;
    UIScrollView *_list;
    UIView *_plane, *_host;
    UIViewController *_background;
    UIView *_tilt;
    NSUInteger _failures, _checks, _connectTaps;
    float _dimAlone;   // the motion scenario's dim before the lyrics
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    loadLyrics();
    SGRHarnessPlayFrom(2400);
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = [UIColor colorWithRed:0.09 green:0.07 blue:0.17 alpha:1];
    self.window.rootViewController = root;

    CGFloat W = root.view.bounds.size.width, H = root.view.bounds.size.height;
    // The player's own numbers are the tree's 402x874; the simulator's screen is whatever it is, so the
    // rows are placed as shares of it, the way Spotify's layout puts them.
    NSDictionary<NSString *, NSString *> *env = NSProcessInfo.processInfo.environment;
    CGFloat headerTop = env[@"HARNESS_TOP"] ? env[@"HARNESS_TOP"].doubleValue : 62, headerHeight = 48;   // under the safe area: 62 on the tree's phone
    CGFloat bandTop = headerTop + headerHeight;
    const char *volumeEnv = getenv("HARNESS_VOLUME");
    BOOL hasVolume = !(volumeEnv && volumeEnv[0] == '0');
    CGFloat bottomHeight = 236 + (hasVolume ? 44 : 0);   // the tree's rows plus a volume row, as the phone has it
    CGFloat bottomTop = H - bottomHeight - 61.33;
    CGFloat bandHeight = bottomTop - bandTop;
    CGFloat coverSide = MIN(354, W - 48);
    if (bandHeight < coverSide) NSLog(@"[harness] a window of %.0fx%.0f has no room for this player: the `cover` and `title` checks need a phone's", W, H);

    // NPVScrollViewController: the list the player is the header of.
    UIView *page = box(root.view, UIView.class, root.view.bounds, nil);
    UIScrollView *list = [[UIScrollView alloc] initWithFrame:page.bounds];
    list.accessibilityIdentifier = @"scrolling_npv_collection_view_accessibility_identifier";
    list.contentSize = CGSizeMake(W, H + 326);       // the player and a card's worth of cards under it
    [page addSubview:list];
    UIViewController *scrollUnit = [_TtC21NowPlaying_ScrollImpl23NPVScrollViewController new];
    scrollUnit.view = page;
    list.delegate = (id<UIScrollViewDelegate>)scrollUnit;
    _list = list;

    // NPVBackgroundViewController's plane, the field's home (trees/clean/player/01.txt:449), under the player.
    UIView *plane = box(list, UIView.class, CGRectMake(0, 0, W, H), nil);
    plane.backgroundColor = [UIColor colorWithRed:0.3 green:0.1 blue:0.3 alpha:1];
    UIViewController *background = [_TtC21NowPlaying_ScrollImpl27NPVBackgroundViewController new];
    background.view = plane;

    UIView *host = box(list, UIView.class, CGRectMake(0, 0, W, H), @"SPTNowPlayingView");

    // the content layers: the sideways list of covers
    UIView *layers = box(host, UIView.class, host.bounds, nil);
    UICollectionViewFlowLayout *flow = [UICollectionViewFlowLayout new];
    UICollectionView *covers = [[_TtC35NowPlaying_ContentLayerPlatformImpl24AccessibleCollectionView alloc]
                                initWithFrame:layers.bounds collectionViewLayout:flow];
    covers.accessibilityIdentifier = @"nowplaying-contentlayer-collectionview";
    covers.backgroundColor = UIColor.clearColor;
    [layers addSubview:covers];
    UIView *cell = box(covers, _TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl.class, covers.bounds, @"nowplaying-contentlayer-cell-0");
    UIView *band = box(cell, UIView.class, CGRectMake(0, bandTop, W, bandHeight), nil);
    UIView *inner = box(band, UIView.class, CGRectMake(24, 8, W - 48, bandHeight - 16), nil);
    UIView *tilt = box(inner, _TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView.class,
                       CGRectMake(0, round((inner.bounds.size.height - coverSide) / 2), coverSide, coverSide), nil);
    tilt.accessibilityLabel = @"Inspect cover art";
    _tilt = tilt;
    // The Encore.ImageView holding the picture (01.txt:40), which PlayerField.x reads the cover from.
    UIView *coverElement = box(tilt, UIView.class, tilt.bounds, @"Encore.ImageView");
    coverElement.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    UIImage *picture = [env[@"HARNESS_COVER"] isEqualToString:@"light"] ? lightArtwork() : env[@"HARNESS_COVER"] ? poster(env[@"HARNESS_COVER"]) : artwork();
    UIImageView *cover = [[UIImageView alloc] initWithFrame:coverElement.bounds];
    cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    cover.image = picture;
    _cover = cover;
    cover.contentMode = UIViewContentModeScaleAspectFill;
    [coverElement addSubview:cover];
    box(inner, _TtC22Lyrics_NPVContainerKit19LyricsContainerView.class, CGRectMake(0, inner.bounds.size.height, coverSide, 0), nil);

    UIView *header = box(host, UIStackView.class, CGRectMake(0, headerTop, W, headerHeight), nil);
    glyphButton(header, CGRectMake(12, 0, 48, 48), @"chevron.down", @"now-playing-minimize-button");
    glyphButton(header, CGRectMake(W - 60, 0, 48, 48), @"ellipsis", @"Context menu");
    headerName(header, env[@"HARNESS_NAME"] ?: (env[@"HARNESS_DJ"] ? @"" : @"Discovery"));

    // the bottom stack: information, duration, controls, volume, footer
    UIView *bottom = box(host, UIStackView.class, CGRectMake(0, bottomTop, W, bottomHeight), @"npv.bottomStackView");

    UIView *floatingView = box(bottom, UIView.class, CGRectMake(0, -32, W, 32), nil);
    UIView *chip = box(floatingView, UIView.class, CGRectMake(24, 0, 148, 32), nil);
    chip.backgroundColor = [UIColor colorWithWhite:1 alpha:0.16];
    chip.layer.cornerRadius = 16;
    UILabel *chipLabel = [[UILabel alloc] initWithFrame:chip.bounds];
    chipLabel.text = @"  \u25B6  Switch to video";
    chipLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    chipLabel.textColor = UIColor.whiteColor;
    [chip addSubview:chipLabel];

    UIView *infoView = box(bottom, UIView.class, CGRectMake(0, 0, W, 64), nil);
    UIView *infoRow = box(infoView, UIStackView.class, CGRectMake(12, 8, W - 24, 48), nil);
    // Spotify's row: arranged, so a margin at its end moves the add button and narrows the title.
    UIStackView *infoInner = (UIStackView *)box(infoRow, UIStackView.class, infoRow.bounds, nil);
    infoInner.alignment = UIStackViewAlignmentCenter;
    CGFloat titleWidth = infoInner.bounds.size.width - 12 - 60;
    // Spotify's own small cover, which only a music video's player shows. The video has the band there and no cover does.
    BOOL video = [scenario() isEqualToString:@"video"];
    UIView *miniCover = box(infoInner, UIView.class, CGRectZero, nil);
    if (video) {
        UIView *smallTilt = box(miniCover, _TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView.class, CGRectMake(0, 0, 48, 48), nil);
        UIImageView *smallCover = [[UIImageView alloc] initWithFrame:smallTilt.bounds];
        smallCover.image = picture;
        [smallTilt addSubview:smallCover];
        layers.frame = band.frame;
        covers.frame = layers.bounds;
        covers.backgroundColor = UIColor.brownColor;
        cell.hidden = YES;
        chipLabel.text = @"  \u266B  Switch to audio";
    }
    // An episode's transcript: a cell of its own in front of the hidden cover's, and no size for the small cover (recorded on
    // Spotify 9.1.90).
    if ([scenario() isEqualToString:@"podcast"]) {
        cell.hidden = YES;
        UIView *words = box(covers, _TtC24Transcript_ReadAlongImpl25ReadAlongContentLayerCell.class, covers.bounds, @"nowplaying-contentlayer-cell-5000");
        UIView *card = box(words, UIView.class, CGRectMake(16, bandTop, W - 32, bandHeight), @"readalong-card-view");
        card.backgroundColor = [UIColor colorWithRed:0.34 green:0.49 blue:0.51 alpha:1];
        card.layer.cornerRadius = 12;
        box(miniCover, _TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView.class, CGRectZero, nil);
        miniCover.hidden = YES;
    }
    UIView *spacer = box(infoInner, UIView.class, CGRectZero, nil);
    UIView *titleElement = box(infoInner, UIView.class, CGRectMake(12, 0, titleWidth, 48), nil);
    UIView *titleContainer = box(titleElement, MockTrackInfo.class, titleElement.bounds, nil);
    titleContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    marquee(titleContainer, env[@"HARNESS_SONG"] ?: @"We Are The People - southstar Remix (Extended)", 24, UIColor.whiteColor, @"now-playing-title-label");
    UIView *badges = box(titleContainer, UIView.class, CGRectZero, @"harness-badges");
    badges.backgroundColor = [UIColor colorWithWhite:0.7 alpha:1];
    badges.hidden = YES;
    marquee(titleContainer, env[@"HARNESS_BY"] ?: @"Canon", 16, [UIColor colorWithWhite:1 alpha:0.7], @"now-playing-subtitle-label");
    UIView *add = glyphButton(infoInner, CGRectMake(0, 0, 48, 48), @"star", @"Components.UI.AddToButton");
    NSArray<NSArray *> *sizes = @[@[miniCover, video ? @48 : @0, video ? @48 : @0], @[spacer, @12, @0], @[titleElement, @-1, @48], @[add, @48, @48]];
    for (NSArray *size in sizes) {
        [infoInner addArrangedSubview:size[0]];
        if ([size[1] doubleValue] >= 0) [[size[0] widthAnchor] constraintEqualToConstant:[size[1] doubleValue]].active = YES;
        [[size[0] heightAnchor] constraintEqualToConstant:[size[2] doubleValue]].active = YES;
    }

    UIView *durationView = box(bottom, UIView.class, CGRectMake(0, 64, W, 40), nil);
    UIView *track = box(durationView, UIView.class, CGRectMake(24, 8, W - 48, 6), nil);
    track.backgroundColor = [UIColor colorWithWhite:1 alpha:0.3];
    track.layer.cornerRadius = 3;
    UIView *played = box(track, UIView.class, CGRectMake(0, 0, (W - 48) * 0.22, 6), nil);
    played.backgroundColor = [UIColor colorWithWhite:1 alpha:0.85];
    played.layer.cornerRadius = 3;

    UIView *controls = box(bottom, UIView.class, CGRectMake(0, 104, W, 88), nil);
    glyphButton(controls, CGRectMake(W / 2 - 130, 20, 48, 48), @"backward.fill", nil);
    glyphButton(controls, CGRectMake(W / 2 - 24, 14, 48, 60), @"pause.fill", nil);
    glyphButton(controls, CGRectMake(W / 2 + 82, 20, 48, 48), @"forward.fill", nil);

    if (hasVolume) {
        UIView *volume = box(bottom, UIView.class, CGRectMake(0, 192, W, 44), nil);
        UIView *volumeTrack = box(volume, UIView.class, CGRectMake(44, 19, W - 88, 6), nil);
        volumeTrack.backgroundColor = [UIColor colorWithWhite:1 alpha:0.3];
        volumeTrack.layer.cornerRadius = 3;
    }

    UIView *footerView = box(bottom, UIView.class, CGRectMake(0, hasVolume ? 236 : 192, W, 44), nil);
    UIView *footerRow = box(footerView, UIStackView.class, CGRectMake(12, 0, W - 24, 44), nil);
    UIView *connect = box(footerRow, UIView.class, CGRectMake(0, 4, 153.67, 36), nil);
    UIView *connectHolder = box(connect, UIView.class, connect.bounds, @"Components.ConnectButtonOutputSwitcher");
    UIImageView *connectGlyph = [[UIImageView alloc] initWithFrame:CGRectMake(0, 8, 19, 19)];
    connectGlyph.image = [UIImage systemImageNamed:@"airpods.pro"];
    connectGlyph.tintColor = UIColor.whiteColor;
    [connectHolder addSubview:connectGlyph];
    glyphButton(footerRow, CGRectMake(279, 0, 44, 44), @"square.and.arrow.up", @"ShareButtonNowPlayingView");
    glyphButton(footerRow, CGRectMake(323, 6, 47, 32), @"list.bullet", @"QueueButtonNowPlaying");

    // The now playing bar, off screen: the Kit reads its 40pt cover (SPTNowPlayingBar > Encore.ImageView >
    // UIImageView, trees/clean/artist/01.txt).
    UIView *barView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, 64)];
    UIView *barCard = box(barView, UIView.class, CGRectMake(8, 8, W - 16, 48), @"SPTNowPlayingBar");
    UIView *barHolder = box(barCard, UIView.class, CGRectMake(8, 4, 40, 40), @"Encore.ImageView");
    UIImageView *barCover = [[UIImageView alloc] initWithFrame:barHolder.bounds];
    barCover.image = picture;
    [barHolder addSubview:barCover];
    _barCover = barCover;
    _bar = [_TtC18NowPlaying_BarImpl27NowPlayingBarViewController new];
    _bar.view = barView;

    [self.window makeKeyAndVisible];

    UIViewController *info = env[@"HARNESS_DJ"] ? [_TtC19Endless_DJMusicImpl32DJMInformationUnitViewController new] : [_TtC20NowPlaying_ModesImpl23InformationElementsUnit new];
    info.view = infoView;
    UIViewController *duration = [_TtC20NowPlaying_ModesImpl19DurationElementUnit new];
    duration.view = durationView;
    UIViewController *floating = [_TtC20NowPlaying_ModesImpl20FloatingElementsUnit new];
    floating.view = floatingView;
    UIViewController *footer = [_TtC20NowPlaying_ModesImpl18FooterElementsUnit new];
    footer.view = footerView;
    UIViewController *playback = [_TtC20NowPlaying_ModesImpl28PlaybackControlsElementsUnit new];
    playback.view = controls;
    UIViewController *headerUnit = env[@"HARNESS_DJ"] ? [_TtC19Endless_DJMusicImpl35DJMHeaderElementsUnitViewController new] : [_TtC20NowPlaying_ModesImpl18HeaderElementsUnit new];
    headerUnit.view = header;
    UIViewController *player = [_TtC19NowPlaying_ViewImpl24NowPlayingViewController new];
    player.view = host;
    _units = @[headerUnit, info, duration, floating, playback, footer, scrollUnit, background, player];
    _covers = covers;
    _plane = plane;
    _host = host;
    _background = background;
    // The player has not been opened yet: its background plane is laid out only when it is.
    if ([scenario() isEqualToString:@"motion"]) {
        [plane removeFromSuperview];
        _units = @[headerUnit, info, duration, floating, playback, footer, scrollUnit, player];
    }
    [self start];
    [self layOut];
    // Spotify lays its units out again as a track's elements arrive, which is what the redesign's
    // transforms and narrowed labels have to survive.
    [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) { [self layOut]; }];

    NSLog(@"[harness] lyrics available: %d", SGRPlayerLyricsAvailable());
    // With the lines up, the row that rose into them must still be Spotify's to touch, and the lines
    // themselves must take the tap that seeks.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *star = nil;
        for (UIView *v in infoInner.subviews) if ([v.accessibilityIdentifier isEqualToString:@"Components.UI.AddToButton"]) star = v;
        CGPoint onStar = [self.window convertPoint:CGPointMake(CGRectGetMidX(star.bounds), CGRectGetMidY(star.bounds)) fromView:star];
        CGPoint onTitle = [self.window convertPoint:CGPointMake(40, 12) fromView:titleElement];
        CGPoint onLines = CGPointMake(W / 2, H * 0.45);
        NSLog(@"[harness] hit on the star: %@", NSStringFromClass([self.window hitTest:onStar withEvent:nil].class));
        NSLog(@"[harness] hit on the title: %@", NSStringFromClass([self.window hitTest:onTitle withEvent:nil].class));
        NSLog(@"[harness] hit on the lines: %@", NSStringFromClass([self.window hitTest:onLines withEvent:nil].class));
    });
    if (env[@"HARNESS_ROUTE"]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        SGSetEnabled(SGRKeyPlayerDeviceName, YES);
        SGRPlayerDeviceNameChanged();
        routeTo(env[@"HARNESS_ROUTE"]);
    });
    if (env[@"HARNESS_STYLE"]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        SGRSkinView *skin = [[NSClassFromString(env[@"HARNESS_STYLE"]) alloc] initWithFrame:self.window.bounds];
        [self.window addSubview:skin];
        skin.showing = YES;
    });
    if ([scenario() isEqualToString:@"artwork"]) [self runArtworkChecks];
    else if ([scenario() isEqualToString:@"look"]) [self runLook];
    else if ([scenario() isEqualToString:@"title"]) [self runTitleChecks];
    else if ([scenario() isEqualToString:@"rows"]) [self runRowsChecks];
    else if ([scenario() isEqualToString:@"scroll"]) [self runScrollChecks];
    else if ([scenario() isEqualToString:@"landscape"]) [self runLandscape];
    else if ([scenario() isEqualToString:@"indicator"]) [self runIndicatorChecks];
    else if ([scenario() isEqualToString:@"turnedtitle"]) [self runTurnedTitleChecks];
    else if ([scenario() isEqualToString:@"motion"]) [self runMotionChecks];
    else if ([scenario() isEqualToString:@"catalog"]) [self runCatalogChecks];
    else if ([scenario() isEqualToString:@"badge"]) [self runBadgeChecks];
    else if ([scenario() isEqualToString:@"cover"]) [self runCoverChecks];
    else if ([scenario() isEqualToString:@"fill"]) [self runFillChecks];
    else if ([scenario() isEqualToString:@"immersive"]) [self runImmersiveChecks];
    else if ([scenario() isEqualToString:@"settings"]) [self runSettingsChecks];
    else if ([scenario() isEqualToString:@"customize"]) [self runCustomizeChecks];
    else if ([scenario() isEqualToString:@"styles"]) [self runStyleRowChecks];
    else if ([scenario() isEqualToString:@"taps"]) [self runTapChecks];
    else if ([scenario() isEqualToString:@"preview"]) [self runPreviewChecks];
    else if ([scenario() isEqualToString:@"seek"]) [self runSeekChecks];
    else if ([scenario() isEqualToString:@"styled"]) [self runStyledChecks];
    else if ([scenario() isEqualToString:@"next"]) [self runNextChecks];
    else if ([scenario() isEqualToString:@"volume"]) [self runVolumeChecks];
    else if ([scenario() isEqualToString:@"retro"]) [self runRetroChecks];
    else if ([scenario() isEqualToString:@"late"]) [self runLateChecks];
    else if ([scenario() isEqualToString:@"switch"]) [self runSwitchChecks:(UIStackView *)bottom chips:floatingView progress:track];
    else if ([scenario() isEqualToString:@"visualiser"]) [self runVisualiserChecks];
    else if ([scenario() isEqualToString:@"header"]) [self runHeaderChecks];
    else if ([scenario() isEqualToString:@"dj"]) [self runDJChecks];
    else if ([scenario() isEqualToString:@"voice"]) [self runVoiceChecks:player];
    else if ([scenario() isEqualToString:@"refuse"]) [self runRefuseChecks];
    else if ([scenario() isEqualToString:@"device"]) [self runDeviceChecks];
    else if ([scenario() isEqualToString:@"video"]) [self runVideoChecksWithCover:miniCover title:titleElement];
    else if ([scenario() isEqualToString:@"height"]) [self runHeightChecks];
    else if ([scenario() isEqualToString:@"queue"]) SGRHarnessRunQueue(self.window);
    else if ([scenario() isEqualToString:@"autoplay"]) SGRHarnessRunAutoplay(self.window);
    else if ([scenario() isEqualToString:@"podcast"]) SGRHarnessRunPodcast(self.window, covers, titleElement);
    else if ([scenario() isEqualToString:@"still"]) { chip.hidden = YES; }   // for a picture of the player as it is
    // Opened, closed and opened again, so a screenshot can be taken of each state and of the move itself.
    else for (NSNumber *at in @[@2, @6, @10]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(at.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSLog(@"[harness] %@ the lyrics", SGRPlayerLyricsOpen() ? @"closing" : @"opening");
            SGRPlayerToggleLyrics();
        });
    }
    return YES;
}

- (void)layOut {
    for (UIViewController *unit in _units) [unit viewDidLayoutSubviews];
}

#pragma mark - tracks

static NSString *imageURI(NSString *digits) {
    // 16 digits of size, then the picture's own 24 (padded here from a short name).
    NSString *hash = [[digits stringByPaddingToLength:24 withString:@"0" startingAtIndex:0] substringToIndex:24];
    return [@"spotify:image:ab67616d0000b273" stringByAppendingString:hash];
}

static UIViewController *unitOf(UIView *view) {
    UIResponder *next = view.nextResponder;
    return [next isKindOfClass:UIViewController.class] ? (UIViewController *)next : nil;
}

static UIView *firstOfClass(UIView *root, NSString *name);
static UIView *lyricsOverlay(UIView *host);

static CGFloat stopAlpha(CAGradientLayer *gradient, NSUInteger index) {
    return CGColorGetAlpha((__bridge CGColorRef)gradient.colors[index]);
}

static void after(NSTimeInterval seconds, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

// What Spotify's screens do when a track changes: the list of covers moves to the new cell and lays out,
// still showing whatever picture that cell had, and the bar's cover stays what it was, until the
// pictures load and are set on the image views -- which lays nothing out.
- (void)playTrack:(NSString *)uri image:(NSString *)image {
    NSLog(@"[harness] track %@ (picture %@)", uri, [image substringFromIndex:image.length - 24]);
    SGRHarnessSetTrack(uri, image, NO);
    [_covers setNeedsLayout];
    [_covers layoutIfNeeded];
}

- (void)showOnScreen:(UIImage *)picture {
    _cover.image = picture;
    _barCover.image = picture;
}

- (void)start {
    BOOL checks = [scenario() isEqualToString:@"artwork"];
    UIImage *first = checks ? solid(UIColor.redColor) : _cover.image;
    [self showOnScreen:first];
    serve(imageURI(@"aaaa"), first, 0.2, NO);
    // card: nothing plays; the Player page's card shows the last track played, or none.
    if ([scenario() isEqualToString:@"card"]) {
        after(1, ^{
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:playerPage()];
            nav.modalPresentationStyle = UIModalPresentationFullScreen;
            [self.window.rootViewController presentViewController:nav animated:NO completion:nil];
            after(2, ^{
                UIView *card = firstOfClass(((UITableViewController *)nav.topViewController).tableView.tableHeaderView, @"SGRPlayerShowcase");
                UIImageView *cover = [card valueForKey:@"_cover"];
                NSLog(@"[harness] card: \"%@\", \"%@\", cover %.0fx%.0f", [[card valueForKey:@"_title"] text], [[card valueForKey:@"_artist"] text],
                      cover.image.size.width, cover.image.size.height);
            });
        });
        return;
    }
    [self playTrack:@"spotify:track:harnessA" image:imageURI(@"aaaa")];
    // The bar lays out once as the app comes up.
    [_bar viewDidLayoutSubviews];
}

#pragma mark - landscape

static UIViewController *landscapeScreen(void) {
    for (UIWindow *window in UIApplication.sharedApplication.connectedScenes.anyObject ? ((UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject).windows : @[]) {
        if (!window.hidden && [NSStringFromClass(window.rootViewController.class) isEqualToString:@"SGRLandscapeLyricsController"]) return window.rootViewController;
    }
    return nil;
}

// Whether the buttons are up or the lines are on their own, and that the sung line rests where it did.
static void logLandscape(NSString *step, BOOL wantAlone) {
    static CGFloat rested;
    UIViewController *screen = landscapeScreen();
    BOOL alone = [[screen valueForKey:@"alone"] boolValue];
    UIView *stage = [screen valueForKey:@"stage"];
    CGFloat buttons = [[screen valueForKey:@"queue"] alpha], sung = stage.frame.origin.y + [[[screen valueForKey:@"lyrics"] valueForKey:@"anchor"] doubleValue];
    if (!rested) rested = sung;
    BOOL ok = alone == wantAlone && buttons == (wantAlone ? 0 : 1) && fabs(sung - rested) < 0.5;
    NSLog(@"[harness] landscape %@: alone %d, buttons %.0f, the sung line at %.1f -- want alone %d, at %.1f: %@", step, alone, buttons, sung, wantAlone, rested,
          ok ? @"ok" : @"WRONG");
}

// The landscape player as a turned phone shows it, the lyrics opened on it: a line's meanings over them as a card on
// the bottom edge, the buttons staying up behind the sheet and fading once it is gone, and a pause and a resume from
// elsewhere starting the clock again; then the lyrics closed and the progress bar dragged.
- (void)runLandscape {
    after(3, ^{ SGRPlayerShowLandscape(YES); });
    // The window comes up clear and fades in with the turn; it and what it presents are dark; the
    // controls say what they do and are 44pt.
    after(3.05, ^{
        UIWindow *window = landscapeScreen().view.window;
        NSLog(@"[harness] landscape window as it comes up: alpha %.2f -- want under 1: %@", window.alpha, window.alpha < 1 ? @"ok" : @"WRONG");
    });
    after(3.9, ^{
        UIViewController *screen = landscapeScreen();
        UIWindow *window = screen.view.window;
        NSLog(@"[harness] landscape window: alpha %.2f, %@ -- want 1, dark: %@", window.alpha,
              window.overrideUserInterfaceStyle == UIUserInterfaceStyleDark ? @"dark" : @"not dark",
              window.alpha == 1 && window.overrideUserInterfaceStyle == UIUserInterfaceStyleDark ? @"ok" : @"WRONG");
        for (NSString *key in @[@"add", @"more", @"shuffle", @"previous", @"play", @"next", @"repeat", @"lyricsButton", @"route", @"queue"]) {
            UIView *button = [screen valueForKey:key];
            BOOL ok = button.accessibilityLabel.length && button.bounds.size.width >= 44 && button.bounds.size.height >= 44;
            NSLog(@"[harness] landscape button \"%@\" %@ -- want a label, 44pt: %@", button.accessibilityLabel,
                  NSStringFromCGSize(button.bounds.size), ok ? @"ok" : @"WRONG");
        }
        UILabel *title = [screen valueForKey:@"_title"], *artist = [screen valueForKey:@"_artist"];
        NSLog(@"[harness] landscape text: title %.0fpt in %@, artist %.0fpt in %@", title.font.pointSize,
              NSStringFromCGRect(title.frame), artist.font.pointSize, NSStringFromCGRect(artist.frame));
        SGRPlayerToggleLyrics();
    });
    after(4, ^{
        SGLyricsMeaning *meaning = [SGLyricsMeaning new];
        meaning.author = SGLyricsMeaningByArtist;
        meaning.body = @"A line of the harness's song, explained at the length Genius explains one, so the card has a body to show and to wrap.";
        meaning.url = @"https://genius.com";
        SGRShowMeanings(@"Harness line", @[meaning]);
    });
    after(6, ^{
        UIViewController *sheet = landscapeScreen().presentedViewController;
        UIView *window = sheet.view.window;
        NSLog(@"[harness] landscape meanings: %@ %@ in a window %@, height class %ld, edge attached %d",
              NSStringFromClass(sheet.class), NSStringFromCGRect([sheet.view convertRect:sheet.view.bounds toView:window]),
              NSStringFromCGSize(window.bounds.size), (long)sheet.traitCollection.verticalSizeClass,
              sheet.sheetPresentationController.prefersEdgeAttachedInCompactHeight);
    });
    after(8.5, ^{ logLandscape(@"with the sheet up past the rest", NO); });
    after(9, ^{ [landscapeScreen() dismissViewControllerAnimated:YES completion:nil]; });
    after(14, ^{ logLandscape(@"rested after the sheet went", YES); });
    after(14.5, ^{ SGRHarnessSetTrack(@"spotify:track:harnessA", imageURI(@"aaaa"), YES); });
    after(15, ^{ logLandscape(@"paused", NO); });
    after(15.5, ^{ SGRHarnessSetTrack(@"spotify:track:harnessA", imageURI(@"aaaa"), NO); });
    after(17, ^{ logLandscape(@"just resumed", NO); });
    after(21, ^{ logLandscape(@"rested after the resume", YES); });
    after(21.5, ^{ SGRPlayerToggleLyrics(); });
    after(22.2, ^{ checkScrubber([landscapeScreen() valueForKey:@"scrubber"]); });
    // VoiceOver's escape turns the screen back, and the player is key once it has faded.
    after(22.5, ^{ NSLog(@"[harness] landscape escape answered %d", [landscapeScreen() accessibilityPerformEscape]); });
    after(23.5, ^{
        BOOL gone = !landscapeScreen(), key = self.window.isKeyWindow;
        NSLog(@"[harness] landscape after the escape: gone %d, the player key %d -- %@", gone, key, gone && key ? @"ok" : @"WRONG");
    });
}

// The landscape player's title and artist under a finger: a tap fires the upright one's, a swipe skips, and neither takes a
// touch meant for something else.
// iOS shows its volume indicator unless a volume view is in sight, and looks again only as one is hidden, shown or moved to a
// window: the row's own is shown while the row can be seen, and hidden while it cannot.
- (void)runIndicatorChecks {
    __weak typeof(self) weakSelf = self;
    void (^expect)(NSString *, NSInteger, NSInteger) = ^(NSString *step, NSInteger upright, NSInteger turned) {
        NSInteger (^views)(UIWindow *) = ^NSInteger(UIWindow *window) {
            __block NSInteger shown = 0;
            if (window) SGForEachView(window, ^(UIView *view) {
                if ([view isKindOfClass:NSClassFromString(@"SGRVolumeView")] && !view.hidden) shown++;
            });
            return shown;
        };
        NSInteger up = views(weakSelf.window), side = views(landscapeScreen().viewIfLoaded.window);
        [weakSelf expect:up == upright && side == turned step:step detail:[NSString stringWithFormat:@"upright %ld, landscape %ld (wanted %ld, %ld)", (long)up, (long)side, (long)upright, (long)turned]];
    };
    [NSUserDefaults.standardUserDefaults setInteger:SGRLyricsHideAll forKey:SGRKeyLyricsAutoHide];
    // The mock's volume is Spotify's: the mod's row stands in the same stack, as the footer puts it on the phone.
    UIView *stack = SGFirstView(_host, ^BOOL(UIView *view) { return [view.accessibilityIdentifier isEqualToString:@"npv.bottomStackView"]; });
    UIControl *row = SGRPlayerMakeVolumeRow();
    row.frame = CGRectMake(24, 100, 340, 32);
    [stack addSubview:row];
    after(2, ^{ expect(@"the player", 1, 0); SGRPlayerToggleLyrics(); });
    after(3.5, ^{ expect(@"the lyrics with the controls", 1, 0); });
    after(10, ^{ expect(@"the lyrics alone", 0, 0); SGRPlayerToggleLyrics(); });
    after(12, ^{ expect(@"the lyrics closed", 1, 0); SGRPlayerShowLandscape(YES); });
    after(14, ^{ expect(@"the landscape player", 0, 1); SGRPlayerToggleLyrics(); });
    after(16, ^{ expect(@"its lyrics", 0, 0); SGRPlayerToggleLyrics(); });
    after(18, ^{ expect(@"its lyrics closed", 0, 1); SGRPlayerShowLandscape(NO); });
    after(20, ^{
        expect(@"upright again", 1, 0);
        sgr_harnessStyled = YES;
        [NSNotificationCenter.defaultCenter postNotificationName:SGRCoveringWindowDidChangeNotification object:nil];
        expect(@"under a style without the row", 0, 0);
        sgr_harnessStyled = NO;
        [NSNotificationCenter.defaultCenter postNotificationName:SGRCoveringWindowDidChangeNotification object:nil];
        expect(@"the style gone", 1, 0);
        NSLog(@"[harness] indicator checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks, self->_failures ? @"FAIL" : @"PASS");
    });
}

- (void)runTurnedTitleChecks {
    SGRHarnessAsked *asked = [SGRHarnessAsked new];
    sg_harnessPlayer = asked;
    UIView *(^upright)(NSString *) = ^UIView *(NSString *name) {
        return SGFirstView(self->_host, ^BOOL(UIView *view) { return [view.accessibilityIdentifier isEqualToString:name]; });
    };
    UIView *title = upright(@"now-playing-title-label"), *artist = upright(@"now-playing-subtitle-label");
    [title addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:asked action:@selector(titleTapped)]];
    UITapGestureRecognizer *artistTap = [[UITapGestureRecognizer alloc] initWithTarget:asked action:@selector(artistTapped)];
    [artist addGestureRecognizer:artistTap];
    CGRect (^place)(NSString *) = ^CGRect(NSString *key) {
        UIView *view = [landscapeScreen() valueForKey:key];
        return [view convertRect:view.bounds toView:nil];
    };
    CGPoint (^at)(NSString *) = ^CGPoint(NSString *key) { return CGPointMake(CGRectGetMinX(place(key)) + 60, CGRectGetMidY(place(key))); };
    // Just past the line itself: above the title and under the artist.
    void (^tap)(NSString *) = ^(NSString *key) {
        CGPoint point = at(key);
        point.y = [key isEqualToString:@"_title"] ? CGRectGetMinY(place(key)) - 10 : CGRectGetMaxY(place(key)) + 3;
        SGHarnessTap(landscapeScreen().view.window, point);
    };
    void (^drag)(NSString *, CGFloat, CGFloat) = ^(NSString *key, CGFloat dx, CGFloat dy) {
        CGPoint from = at(key);
        if (dx < 0) from.x += 100;
        SGHarnessDrag(landscapeScreen().view.window, from, CGPointMake(from.x + dx, from.y + dy), 0.4);
    };
    void (^expect)(NSString *, NSString *) = ^(NSString *step, NSString *wanted) {
        NSString *said = [asked.asked componentsJoinedByString:@" "];
        [asked.asked removeAllObjects];
        [self expect:[said isEqualToString:wanted] step:step detail:[NSString stringWithFormat:@"\"%@\" (wanted \"%@\")", said, wanted]];
    };
    BOOL (^settled)(void) = ^BOOL {
        UIView *label = [landscapeScreen() valueForKey:@"_title"], *row = label.superview;
        return CGAffineTransformIsIdentity(row.transform) && row.alpha == 1;
    };
    [NSUserDefaults.standardUserDefaults setInteger:SGRLyricsHideControls forKey:SGRKeyLyricsAutoHide];
    setenv("HARNESS_ARTIST", "Canon", 1);
    after(1, ^{ SGRHarnessSetTrack(@"spotify:track:harnessA", imageURI(@"aaaa"), NO); });
    after(2, ^{ SGRPlayerShowLandscape(YES); });
    after(4, ^{ tap(@"_title"); });
    after(4.6, ^{ expect(@"a tap on the title is the upright title's", @"title"); tap(@"_artist"); });
    after(5.2, ^{
        expect(@"one on the artist is the upright artist's", @"artist");
        [artist removeGestureRecognizer:artistTap];
        tap(@"_artist");
    });
    after(5.8, ^{ expect(@"an artist with no tap opens what the title does", @"title"); drag(@"_title", -110, 0); });
    after(7.2, ^{ expect(@"a swipe to the left", @"next"); [self expect:settled() step:@"the text is back in its place" detail:@"after the skip"]; drag(@"_artist", 110, 0); });
    after(8.6, ^{ expect(@"a swipe to the right", @"previous"); drag(@"_title", -18, 0); });
    after(9.8, ^{ expect(@"a short one", @""); [self expect:settled() step:@"the text goes back" detail:@"after a short swipe"]; drag(@"_title", 4, 90); });
    after(11, ^{ expect(@"a finger going down from the title", @""); drag(@"_scrubber", 110, 0); });
    after(12.2, ^{ expect(@"a drag on the progress bar", @""); drag(@"_volume", 60, 0); });
    after(13.4, ^{ expect(@"a drag on the volume", @""); SGRPlayerToggleLyrics(); });
    after(14.6, ^{ tap(@"_title"); });
    after(15.2, ^{ expect(@"over the lyrics", @"title"); });
    after(21, ^{
        [self expect:[[landscapeScreen() valueForKey:@"alone"] boolValue] step:@"the lines alone" detail:@"after the rest"];
        tap(@"_title");
    });
    after(22, ^{
        expect(@"a tap on the kept title brings the buttons back only", @"");
        [self expect:![[landscapeScreen() valueForKey:@"alone"] boolValue] step:@"the buttons" detail:@"are back"];
        for (NSString *key in @[@"_title", @"_artist"]) {
            UIView *label = [landscapeScreen() valueForKey:key];
            NSArray<NSString *> *names = [label.accessibilityCustomActions valueForKey:@"name"];
            [self expect:label.isAccessibilityElement && (label.accessibilityTraits & UIAccessibilityTraitButton) && names.count == 2 step:@"VoiceOver" detail:[NSString stringWithFormat:@"%@ is a button with %@", key, [names componentsJoinedByString:@", "]]];
        }
        // Two quick ones, the second while the first's text is still on its way.
        SGRPlayerToggleLyrics();
    });
    after(23, ^{ drag(@"_artist", -110, 0); });
    after(23.7, ^{ drag(@"_artist", -110, 0); });
    after(24.2, ^{ unsetenv("HARNESS_ARTIST"); });
    after(24.3, ^{ SGRHarnessSetTrack(@"spotify:track:harnessB", imageURI(@"bbbb"), NO); });
    after(25.4, ^{
        expect(@"two quick swipes", @"next next");
        [self expect:settled() step:@"the new song's text is in its place" detail:@"after two skips"];
        [self expect:![[landscapeScreen() valueForKey:@"_artist"] isAccessibilityElement] step:@"VoiceOver" detail:@"passes over an artist with no name"];
        NSLog(@"[harness] turnedtitle checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks, self->_failures ? @"FAIL" : @"PASS");
    });
}

#pragma mark - badge

// The hold's 2x badge: the Kit's glass capsule first in it with its effect on, the label over it, the
// glyph an attachment; a hold again while it fades out keeps it; let go, it goes.
- (void)runBadgeChecks {
    __block NSObject *hold = nil;
    for (UIGestureRecognizer *recognizer in _tilt.gestureRecognizers) {
        if ([NSStringFromClass(recognizer.class) isEqualToString:@"SGRCoverHold"]) hold = recognizer;
    }
    __block NSUInteger right = 0, checks = 0;
    void (^check)(NSString *, BOOL) = ^(NSString *step, BOOL ok) {
        checks++;
        if (ok) right++;
        NSLog(@"[harness] badge %@: %@", step, ok ? @"ok" : @"WRONG");
    };
    UIView *tilt = _tilt;
    UIView *(^badge)(void) = ^UIView *{ return [hold valueForKey:@"badge"]; };
    after(2, ^{ [hold showBadge:YES on:tilt]; });
    after(2.8, ^{
        UIView *shape = badge().subviews.firstObject;
        UILabel *label = [hold valueForKey:@"badgeLabel"];
        __block BOOL glyph = NO;
        [label.attributedText enumerateAttribute:NSAttachmentAttributeName inRange:NSMakeRange(0, label.attributedText.length) options:0
                                      usingBlock:^(id value, NSRange range, BOOL *stop) { if (value) glyph = YES; }];
        check(@"up", badge().superview == tilt && [shape isKindOfClass:UIVisualEffectView.class]
              && ((UIVisualEffectView *)shape).effect && label.superview == badge() && label.alpha == 1
              && CGAffineTransformIsIdentity(badge().transform) && glyph);
        NSLog(@"[harness] badge %@ with %@ (%@), label %@ fits %d", NSStringFromCGRect(badge().frame), NSStringFromClass(shape.class),
              NSStringFromClass([(UIVisualEffectView *)shape effect].class), label.attributedText.string,
              label.intrinsicContentSize.width <= badge().bounds.size.width);
        [hold showBadge:NO on:tilt];
    });
    after(2.85, ^{ [hold showBadge:YES on:tilt]; });
    after(3.5, ^{
        check(@"held again while it faded", badge().superview == tilt && [(UIVisualEffectView *)badge().subviews.firstObject effect]);
        [hold showBadge:NO on:tilt];
    });
    after(4, ^{
        check(@"let go", !badge().superview);
        NSLog(@"[harness] badge checks: %lu of %lu right -- %@", (unsigned long)right, (unsigned long)checks, right == checks ? @"PASS" : @"FAIL");
    });
}

- (void)check:(NSString *)step want:(NSString *)want {
    NSString *uri = nil;
    UIImage *artwork = SGRNowPlayingArtwork(&uri, NULL);
    UIImage *drawn = [SGRPlayerField() valueForKey:@"image"];
    NSString *kit = colorName(artwork), *field = colorName(drawn);
    BOOL ok = [kit isEqualToString:want] && [field isEqualToString:want];
    _checks++;
    if (!ok) _failures++;
    NSLog(@"[harness] check %@: want %@, the Kit has %@ (for %@), the field draws %@ -- %@", step, want, kit, uri, field, ok ? @"ok" : @"WRONG");
}

// Issue #58: after a switch to another album the field kept the last one's picture until the next track.
- (void)runArtworkChecks {
    UIImage *green = solid(UIColor.greenColor), *blue = solid(UIColor.blueColor), *yellow = solid(UIColor.yellowColor),
            *magenta = solid(UIColor.magentaColor);
    after(1.5, ^{ [self check:@"1 first track" want:@"red"]; });

    // Another album: the screens go on showing the last picture for 3.5 s, well past the Kit's last look
    // at them, and the picture server answers in 1 s.
    after(2, ^{
        serve(imageURI(@"bbbb"), green, 1.0, NO);
        [self playTrack:@"spotify:track:harnessB" image:imageURI(@"bbbb")];
    });
    after(5.5, ^{ [self showOnScreen:green]; });
    after(7, ^{ [self check:@"2 album switch, the screens late" want:@"green"]; });

    // Two tracks in quick succession, the first one's picture answering last.
    after(7.5, ^{
        serve(imageURI(@"cccc"), blue, 2.0, NO);
        [self playTrack:@"spotify:track:harnessC" image:imageURI(@"cccc")];
    });
    after(7.7, ^{ [self showOnScreen:blue]; });
    after(7.8, ^{
        serve(imageURI(@"dddd"), yellow, 0.3, NO);
        [self playTrack:@"spotify:track:harnessD" image:imageURI(@"dddd")];
    });
    after(8.1, ^{ [self showOnScreen:yellow]; });
    after(11, ^{ [self check:@"3 skip twice, the older answer last" want:@"yellow"]; });

    // Offline: the server fails, and the screens show the new picture 0.8 s after the change.
    after(11.5, ^{
        serve(imageURI(@"eeee"), magenta, 0.1, YES);
        [self playTrack:@"spotify:track:harnessE" image:imageURI(@"eeee")];
    });
    after(12.3, ^{ [self showOnScreen:magenta]; });
    after(14.5, ^{ [self check:@"4 offline, the screens only" want:@"magenta"]; });

    after(15, ^{
        NSLog(@"[harness] artwork checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks,
              self->_failures ? @"FAIL" : @"PASS");
    });
}

#pragma mark - Animated artwork

BOOL SGPlayerMenuAnimatedArtwork(void);
void SGPlayerMenuSetAnimatedArtwork(BOOL on);

static UIView *motionView(void) {
    for (UIView *view in SGRPlayerField().subviews) {
        if ([NSStringFromClass(view.class) isEqualToString:@"SGRPlayerMotionView"]) return view;
    }
    return nil;
}

- (void)expect:(BOOL)ok step:(NSString *)step detail:(NSString *)detail {
    _checks++;
    if (!ok) _failures++;
    NSLog(@"[harness] %@ check %@: %@ -- %@", scenario(), step, detail, ok ? @"ok" : @"WRONG");
}

// The field covered by the clip, and its Fluid copies hidden for it.
static BOOL fieldCovered(void) {
    SGRArtworkField *field = SGRPlayerField();
    CALayer *fluid = [field valueForKey:@"_fluidLayer"];
    return field.covered && fluid && fluid.hidden;
}

// The middle color of a picture's last rows, a twentieth of its height.
static UIColor *bottomOf(CGImageRef picture) {
    size_t width = CGImageGetWidth(picture), height = CGImageGetHeight(picture), rows = MAX((size_t)1, height / 20);
    CGImageRef strip = CGImageCreateWithImageInRect(picture, CGRectMake(0, height - rows, width, rows));
    NSMutableData *pixels = [NSMutableData dataWithLength:width * rows * 4];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, width, rows, 8, width * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(context, CGRectMake(0, 0, width, rows), strip);
    const uint8_t *bytes = pixels.bytes;
    double sum[3] = {0};
    for (size_t i = 0; i < width * rows; i++) for (int c = 0; c < 3; c++) sum[c] += bytes[i * 4 + c];
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    CGImageRelease(strip);
    double all = 255.0 * width * rows;
    return [UIColor colorWithRed:sum[0] / all green:sum[1] / all blue:sum[2] / all alpha:1];
}

static BOOL near(CGColorRef color, UIColor *other) {
    CGFloat a[4], b[4];
    if (![[UIColor colorWithCGColor:color] getRed:a green:a + 1 blue:a + 2 alpha:a + 3] || ![other getRed:b green:b + 1 blue:b + 2 alpha:b + 3]) return NO;
    return fabs(a[0] - b[0]) < 0.06 && fabs(a[1] - b[1]) < 0.06 && fabs(a[2] - b[2]) < 0.06 && a[3] > 0.99;
}

- (void)runMotionChecks {
    // The clip comes in before the player has laid out, as for the track restored at launch.
    after(3, ^{
        [self expect:SGRPlayerMotionShowing() && !SGRPlayerField() step:@"before the player opened"
              detail:[NSString stringWithFormat:@"clip %@, field %@", SGRPlayerMotionShowing() ? @"in" : @"missing", SGRPlayerField() ? @"made" : @"not made"]];
    });
    after(4, ^{
        [self->_list insertSubview:self->_plane atIndex:0];
        self->_units = [self->_units arrayByAddingObject:self->_background];
        [self layOut];
    });
    after(5, ^{
        UIView *motion = motionView();
        CALayer *foot = [motion valueForKey:@"_foot"], *clip = [motion valueForKey:@"_clip"];
        UIVisualEffectView *seam = [motion valueForKey:@"_seamBlur"];
        // The lyrics' blur is a filter on the clip, there only while the lyrics are up.
        BOOL lyricsBlurred = ((UIView *)[motion valueForKey:@"_picture"]).layer.filters.count > 0;
        [self expect:motion != nil && self->_covers.layer.mask != nil step:@"the player opened"
              detail:[NSString stringWithFormat:@"clip %@ the field, cover %@", motion ? @"on" : @"not on", self->_covers.layer.mask ? @"hidden" : @"shown"]];
        CGFloat seamAt = round(clip.frame.size.height * 0.9);
        BOOL footDown = foot && fabs(foot.frame.origin.y - seamAt) < 1 && CGRectGetMaxY(foot.frame) >= self.window.bounds.size.height
            && foot.backgroundColor && near(foot.backgroundColor, bottomOf((__bridge CGImageRef)((CALayer *)[motion valueForKey:@"_still"]).contents));
        [self expect:footDown step:@"the foot"
              detail:[NSString stringWithFormat:@"clip %@, foot %@ in %@, the poster's bottom %@", NSStringFromCGRect(clip.frame), NSStringFromCGRect(foot.frame),
                      [UIColor colorWithCGColor:foot.backgroundColor], bottomOf((__bridge CGImageRef)((CALayer *)[motion valueForKey:@"_still"]).contents)]];
        // The poster under the video, so the clip has a picture before its first frame is decoded; and the
        // Fluid field under it held still and, the clip being opaque, hidden.
        CALayer *still = clip.superlayer;
        [self expect:still.contents && CGRectEqualToRect(still.bounds, clip.frame) && still.mask && SGRPlayerField().motionHeld
                     && fieldCovered()
                step:@"the poster and the held field"
              detail:[NSString stringWithFormat:@"poster %@ at %@, video %@, fade %@, field %@, %@", still.contents ? @"in" : @"missing",
                      NSStringFromCGRect(still.frame), NSStringFromCGRect(clip.frame), still.mask ? @"on the poster" : @"missing",
                      SGRPlayerField().motionHeld ? @"held" : @"moving", fieldCovered() ? @"its Fluid copies hidden" : @"its Fluid copies drawn"]];
        [self expect:seam.effect && !lyricsBlurred step:@"the blur from the seam"
              detail:[NSString stringWithFormat:@"seam blur %@, from %@ of the height, lyrics blur %@", seam.effect ? @"on" : @"off",
                      [[seam.maskView.layer.sublayers.firstObject valueForKey:@"locations"] componentsJoinedByString:@" to "], lyricsBlurred ? @"on" : @"off"]];
        // Dimmed by its brightness: HARNESS_DIM is what the clip in HARNESS_CANVAS_FILE should get (0.54 for white,
        // 0.10 for black); the rule itself is checked at its ends.
        CAGradientLayer *dim = [motion valueForKey:@"_dim"];
        // Only where text is: whole at the top and from the seam's blur down, clear between (issue #101).
        BOOL banded = dim && stopAlpha(dim, 1) == 1 && stopAlpha(dim, 2) == 0 && stopAlpha(dim, 4) == 1;
        const char *expected = getenv("HARNESS_DIM");
        BOOL rule = fabs(SGRPlayerClipDim(1, NO, NO) - 0.54) < 0.01 && fabs(SGRPlayerClipDim(1, YES, NO) - 0.65) < 0.01
                    && SGRPlayerClipDim(0, NO, NO) == 0.10 && fabs(SGRPlayerClipDim(0, NO, YES) - 0.25) < 1e-6
                    && fabs(SGRPlayerClipDim(0.5, NO, NO) - 0.37) < 0.01;
        self->_dimAlone = dim.opacity;
        [self expect:rule && banded && dim && dim.superlayer == clip.superlayer.superlayer && (!expected || fabs(dim.opacity - atof(expected)) < 0.02)
                step:@"the dim" detail:[NSString stringWithFormat:@"rule %@, dim %.2f %@%@", rule ? @"right" : @"wrong", dim.opacity,
                                        banded ? [NSString stringWithFormat:@"whole to %@ and from %@", dim.locations[1], dim.locations[4]] : @"not banded",
                                        expected ? [NSString stringWithFormat:@", %s expected", expected] : @""]];
        NSLog(@"[harness] motion: screenshot the clip now");
    });
    after(7, ^{ SGRPlayerToggleLyrics(); });
    after(8.5, ^{
        BOOL lyricsBlurred = ((UIView *)[motionView() valueForKey:@"_picture"]).layer.filters.count > 0;
        UIView *thumb = nil;
        for (UIView *view in self->_host.subviews) {
            if ([NSStringFromClass(view.class) isEqualToString:@"SGRPlayerLyricsOverlay"]) thumb = [view valueForKey:@"thumb"];
        }
        BOOL away = thumb && !CGAffineTransformIsIdentity(thumb.transform) && thumb.alpha > 0.99;
        CAGradientLayer *shade = [motionView() valueForKey:@"_dim"];
        float dim = shade.opacity;
        // The lyrics run down the whole screen, so the dim covers all of it.
        BOOL whole = shade && stopAlpha(shade, 2) == 1;
        [self expect:whole && fabsf(dim - self->_dimAlone - 0.15f) < 0.01f step:@"the dim under the lyrics"
              detail:[NSString stringWithFormat:@"%.2f, %.2f without them", dim, self->_dimAlone]];
        [self expect:SGRPlayerLyricsOpen() && lyricsBlurred && away step:@"the lyrics"
              detail:[NSString stringWithFormat:@"lyrics %@, clip blurred %@, thumbnail %@ at alpha %.2f", SGRPlayerLyricsOpen() ? @"up" : @"down",
                      lyricsBlurred ? @"yes" : @"no", thumb && !CGAffineTransformIsIdentity(thumb.transform) ? @"in its corner" : @"at the cover", thumb.alpha]];
        NSLog(@"[harness] motion: screenshot the lyrics now");
    });
    after(10, ^{ SGRPlayerToggleLyrics(); });
    // Spotify builds the player's background again: the clip goes onto the new field.
    after(11.5, ^{
        UIView *old = SGRPlayerField();
        UIView *plane = [[UIView alloc] initWithFrame:self->_plane.frame];
        UIViewController *background = [_TtC21NowPlaying_ScrollImpl27NPVBackgroundViewController new];
        background.view = plane;
        [self->_plane removeFromSuperview];
        [self->_list insertSubview:plane atIndex:0];
        self->_plane = plane;
        NSMutableArray *units = [self->_units mutableCopy];
        [units replaceObjectAtIndex:[units indexOfObject:self->_background] withObject:background];
        self->_units = units;
        self->_background = background;
        [self layOut];
        [self expect:SGRPlayerField() != old && motionView() != nil && fieldCovered() step:@"a field built again"
              detail:[NSString stringWithFormat:@"%@, its Fluid copies %@", motionView() ? @"the clip moved onto it" : @"the clip left behind",
                      fieldCovered() ? @"hidden" : @"drawn"]];
    });
    // Switched off, the clip and the cover cross over: the clip's fade out and the cover's fade in start
    // together, over the same time.
    after(12.5, ^{
        SGPlayerMenuSetAnimatedArtwork(NO);
        UIView *fading = motionView();
        CALayer *picture = ((UIView *)[fading valueForKey:@"_picture"]).layer, *mask = self->_covers.layer.mask;
        CAAnimation *out = [picture animationForKey:@"opacity"], *in = [mask animationForKey:@"opacity"];
        [self expect:!SGRPlayerMotionShowing() && fading && out && in && fabs(out.duration - in.duration) < 0.01 && picture.opacity == 0
                     && mask.opacity == 1 && !SGRPlayerField().motionHeld && !fieldCovered()
                step:@"switched off, crossing over"
              detail:[NSString stringWithFormat:@"clip %@ to %.0f over %.2f s, cover to %.0f over %.2f s, field %@, its Fluid copies %@", fading ? @"fading" : @"gone",
                      picture.opacity, out.duration, mask.opacity, in.duration, SGRPlayerField().motionHeld ? @"held" : @"moving",
                      fieldCovered() ? @"hidden" : @"drawn"]];
    });
    after(13.2, ^{
        [self expect:!SGRPlayerMotionShowing() && !motionView() && !self->_covers.layer.mask && !SGPlayerMenuAnimatedArtwork()
                step:@"switched off from the menu" detail:[NSString stringWithFormat:@"clip %@, cover %@", motionView() ? @"still there" : @"gone",
                                                                 self->_covers.layer.mask ? @"hidden" : @"back"]];
        SGPlayerMenuSetAnimatedArtwork(YES);
    });
    after(14.7, ^{
        // Faded in on screen this time, so the field is covered once the fade has finished.
        [self expect:motionView() && self->_covers.layer.mask && fieldCovered() step:@"switched on again"
              detail:[NSString stringWithFormat:@"clip %@, cover %@, its Fluid copies %@", motionView() ? @"back" : @"missing",
                      self->_covers.layer.mask ? @"hidden" : @"shown", fieldCovered() ? @"hidden" : @"drawn"]];
        // The player closed: the cover list cannot be found, and switching off must still bring its cover back.
        [self->_host removeFromSuperview];
        SGPlayerMenuSetAnimatedArtwork(NO);
        [self expect:!self->_covers.layer.mask step:@"switched off with the player closed" detail:self->_covers.layer.mask ? @"cover still hidden" : @"cover back"];
        [self->_list addSubview:self->_host];
    });
    after(15.7, ^{ SGPlayerMenuSetAnimatedArtwork(YES); });
    // The song paused and played again: the clip holds its frame, then moves on.
    after(17.2, ^{
        AVPlayer *player = [motionView() valueForKey:@"_player"];
        AVPlayerLayer *clip = [motionView() valueForKey:@"_clip"];
        [self expect:player.rate > 0 && clip.readyForDisplay step:@"playing" detail:[NSString stringWithFormat:@"clip at rate %.1f, %@", player.rate,
              clip.readyForDisplay ? @"drawn" : @"not drawn"]];
        SGRHarnessSetTrack(@"spotify:track:harnessA", imageURI(@"aaaa"), YES);
        AVPlayer *paused = [motionView() valueForKey:@"_player"];
        [self expect:motionView() && paused.rate == 0 step:@"paused" detail:[NSString stringWithFormat:@"clip %@ at rate %.1f",
              motionView() ? @"there" : @"gone", paused.rate]];
        SGRHarnessSetTrack(@"spotify:track:harnessA", imageURI(@"aaaa"), NO);
        [self expect:paused.rate > 0 step:@"played again" detail:[NSString stringWithFormat:@"rate %.1f", paused.rate]];
    });
    // Spotify's music video comes and goes: the clip goes for it, and comes back after.
    __block id video = nil;
    UIView *surface = [UIView new];   // the video is a layer of its own in it (SGVideoSurface.m)
    after(17.5, ^{
        video = [NSClassFromString(@"_TtC22NowPlaying_ElementsKit14VideoElementUI") new];
        [surface.layer addSublayer:[CALayer layer]];
        [video videoSurfaceDidAttachVideo:surface];
    });
    after(18.5, ^{
        [self expect:!SGRPlayerMotionShowing() step:@"Spotify's video showing" detail:SGRPlayerMotionShowing() ? @"the clip stayed" : @"the clip went"];
        [video videoSurfaceDidDetachVideo:surface];
    });
    after(19.5, ^{
        [self expect:SGRPlayerMotionShowing() && self->_covers.layer.mask step:@"Spotify's video gone"
              detail:SGRPlayerMotionShowing() ? @"the clip back" : @"no clip"];
        // A track whose first state names no Canvas, as on a skip before Spotify's extended metadata.
        unsetenv("HARNESS_CANVAS");
        SGRHarnessSetTrack(@"spotify:track:harnessB", imageURI(@"bbbb"), NO);
    });
    after(20.5, ^{
        [self expect:!SGRPlayerMotionShowing() step:@"a track with no Canvas yet" detail:SGRPlayerMotionShowing() ? @"a clip left" : @"no clip"];
        setenv("HARNESS_CANVAS", "https://canvas.harness/clip.mp4", 1);
        SGRHarnessSetTrack(@"spotify:track:harnessB", imageURI(@"bbbb"), NO);
    });
    // A skip to a track whose clip is in the store: the clip stays for the next one to cross over it.
    __block UIView *before = nil;
    after(21.5, ^{
        [self expect:SGRPlayerMotionShowing() step:@"its Canvas came late" detail:SGRPlayerMotionShowing() ? @"the clip in" : @"no clip"];
        before = motionView();
        SGRHarnessSetTrack(@"spotify:track:harnessC", imageURI(@"cccc"), NO);
    });
    after(21.6, ^{
        [self expect:SGRPlayerMotionShowing() && self->_covers.layer.mask step:@"skipped, the clip kept a moment"
              detail:SGRPlayerMotionShowing() ? @"a clip in" : @"the cover back"];
    });
    after(22.3, ^{
        CALayer *mask = self->_covers.layer.mask;
        [self expect:SGRPlayerMotionShowing() && motionView() != before && mask && mask.opacity == 0 step:@"the next clip over the last"
              detail:[NSString stringWithFormat:@"%@, cover %@", motionView() != before ? @"a new clip" : @"the same clip", mask && mask.opacity == 0 ? @"still hidden" : @"back"]];
    });
    // Low Power Mode (Reduce Motion takes the same path): the clip goes for Fluid and the cover, and comes back
    // once it is off. The simulator has no Low Power Mode, so the process says it is on.
    __block BOOL lowPower = NO;
    after(22.5, ^{
        Class info = object_getClass(NSProcessInfo.processInfo);
        for (NSString *name in @[@"isLowPowerModeEnabled", @"lowPowerModeEnabled"]) {
            Method method = class_getInstanceMethod(info, NSSelectorFromString(name));
            if (method) method_setImplementation(method, imp_implementationWithBlock(^BOOL(id process) { return lowPower; }));
        }
        lowPower = YES;
        [NSNotificationCenter.defaultCenter postNotificationName:NSProcessInfoPowerStateDidChangeNotification object:nil];    });
    after(23.5, ^{
        [self expect:!SGRPlayerMotionShowing() && !motionView() && !self->_covers.layer.mask step:@"Low Power Mode"
              detail:[NSString stringWithFormat:@"clip %@, cover %@", motionView() ? @"still there" : @"gone", self->_covers.layer.mask ? @"hidden" : @"back"]];
        lowPower = NO;
        [NSNotificationCenter.defaultCenter postNotificationName:NSProcessInfoPowerStateDidChangeNotification object:nil];
    });
    // A track change with the app in the background: the last clip goes at once, with no fade to come back to.
    __block UIApplicationState state = UIApplicationStateActive;
    after(24.5, ^{
        [self expect:SGRPlayerMotionShowing() && self->_covers.layer.mask step:@"Low Power Mode off"
              detail:SGRPlayerMotionShowing() ? @"the clip back" : @"no clip"];
        Method method = class_getInstanceMethod(UIApplication.class, @selector(applicationState));
        method_setImplementation(method, imp_implementationWithBlock(^UIApplicationState(id app) { return state; }));
        state = UIApplicationStateBackground;
        unsetenv("HARNESS_CANVAS");
        SGRHarnessSetTrack(@"spotify:track:harnessD", imageURI(@"dddd"), NO);
    });
    after(24.6, ^{
        CALayer *mask = self->_covers.layer.mask;
        [self expect:!SGRPlayerMotionShowing() && !motionView() && !mask step:@"a track change in the background"
              detail:[NSString stringWithFormat:@"clip %@, cover %@", motionView() ? @"still there" : @"gone at once",
                      mask ? [NSString stringWithFormat:@"hidden, at %.2f", mask.opacity] : @"back at once"]];
        state = UIApplicationStateActive;
    });
    after(25, ^{
        NSLog(@"[harness] motion checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks,
              self->_failures ? @"FAIL" : @"PASS");
    });
}

#pragma mark - Apple Music's catalog

static NSData *catalogAlbums(NSArray<NSArray<NSString *> *> *albums) {
    NSMutableArray *data = [NSMutableArray array];
    for (NSArray<NSString *> *album in albums) {
        [data addObject:@{@"attributes": @{@"name": album[0], @"artistName": album[1],
                                           @"editorialVideo": @{@"motionTallVideo3x4": @{@"video": album[2]}}}}];
    }
    return [NSJSONSerialization dataWithJSONObject:@{@"results": @{@"albums": @{@"data": data}}} options:0 error:nil];
}

static NSString *termOf(NSURL *url) {
    for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) {
        if ([item.name isEqualToString:@"term"]) return item.value;
    }
    return nil;
}

// The album search's term without the edition, the album of the same name before another edition, and the pause
// after a 429: nothing asked of the catalog for the next album, which finds nothing at once.
- (void)runCatalogChecks {
    sg_catalogAsked = [NSMutableArray array];
    sg_canvasAsked = [NSMutableArray array];
    // A web player token that has not run out, so no browse page is read.
    NSString *(^part)(NSString *) = ^NSString *(NSString *json) {
        NSString *base = [[json dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
        return [[[base stringByReplacingOccurrencesOfString:@"+" withString:@"-"] stringByReplacingOccurrencesOfString:@"/" withString:@"_"]
                stringByReplacingOccurrencesOfString:@"=" withString:@""];
    };
    NSString *token = [NSString stringWithFormat:@"%@.%@.c2ln", part(@"{\"alg\":\"none\"}"), part(@"{\"iss\":\"AMPWebPlay\",\"exp\":4102444800}")];
    [NSUserDefaults.standardUserDefaults setObject:token forKey:@"spotifyglass.motion.token"];

    NSDictionary<NSString *, NSString *> *names = @{
        @"Abbey Road (Remastered)": @"Abbey Road", @"Rumours - 2004 Remaster": @"Rumours", @"[Deluxe]": @"[Deluxe]",
        @"Thriller 25 [Super Deluxe Edition] (Remastered)": @"Thriller 25", @"Midnights": @"Midnights",
    };
    __block BOOL namesRight = YES;
    [names enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *searched, BOOL *stop) {
        if (![SGMotionSearchName(name) isEqualToString:searched]) {
            namesRight = NO;
            NSLog(@"[harness] catalog: %@ searched as \"%@\", not \"%@\"", name, SGMotionSearchName(name), searched);
        }
    }];
    [self expect:namesRight step:@"search names" detail:namesRight ? @"editions taken off" : @"see above"];

    sg_catalogBody = catalogAlbums(@[@[@"Midnights", @"Taylor Swift", @"https://canvas.harness/standard.m3u8"],
                                     @[@"Midnights (3am Edition)", @"Taylor Swift", @"https://canvas.harness/3am.m3u8"]]);
    after(1, ^{ SGMotionAlbumCover(nil, @"Taylor Swift", @"Midnights (3am Edition)", SGMotionTall, 600, NO, ^(NSURL *file) {}); });
    after(2.5, ^{
        NSString *term = termOf(sg_catalogAsked.firstObject), *master = sg_canvasAsked.firstObject.lastPathComponent;
        [self expect:sg_catalogAsked.count == 1 && [term isEqualToString:@"Taylor Swift Midnights"] step:@"the term"
              detail:[NSString stringWithFormat:@"%lu asked, \"%@\"", (unsigned long)sg_catalogAsked.count, term]];
        [self expect:[master isEqualToString:@"3am.m3u8"] step:@"the album of the same name first" detail:master ?: @"none asked"];
        sg_catalogStatus = 429;
        SGMotionAlbumCover(nil, @"Artist X", @"Album One", SGMotionTall, 600, NO, ^(NSURL *file) {});
    });
    __block BOOL answered = NO;
    after(4, ^{
        [self expect:sg_catalogAsked.count == 2 step:@"a 429" detail:[NSString stringWithFormat:@"%lu asked", (unsigned long)sg_catalogAsked.count]];
        sg_catalogStatus = 200;
        SGMotionAlbumCover(nil, @"Artist X", @"Album Two", SGMotionTall, 600, NO, ^(NSURL *file) { answered = !file; });
    });
    after(5, ^{
        [self expect:sg_catalogAsked.count == 2 && answered step:@"paused after it"
              detail:[NSString stringWithFormat:@"%lu asked, the next album %@", (unsigned long)sg_catalogAsked.count, answered ? @"found nothing at once" : @"waits"]];
        NSLog(@"[harness] catalog checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks,
              self->_failures ? @"FAIL" : @"PASS");
    });
}

static UIView *firstOfClass(UIView *root, NSString *name) {
    if ([NSStringFromClass(root.class) isEqualToString:name]) return root;
    for (UIView *sub in root.subviews) {
        UIView *found = firstOfClass(sub, name);
        if (found) return found;
    }
    return nil;
}

// The cards of the page's first row, Background; the Player style row has a strip of its own.
static UIScrollView *backgroundStrip(UITableView *table) {
    return (UIScrollView *)firstOfClass([table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]], @"SGPictureStrip");
}

// A background picked as a tap on its card does.
static void pickBackground(UITableView *table, NSInteger index) {
    for (UIControl *card in backgroundStrip(table).subviews) {
        if ([card isKindOfClass:UIControl.class] && card.tag == index) return [card sendActionsForControlEvents:UIControlEventTouchUpInside];
    }
    NSLog(@"[harness] settings: no card for background %ld", (long)index);
}

// A finger's tap on one background after another, the green ring followed on every frame: it dips about its picture's
// middle with the card and comes back, and goes nowhere else. It is measured against its strip, since the page scrolls to
// show the rows a pick brings.
- (void)runTapChecks {
    __block UINavigationController *nav;
    __block UIView *followed = nil;
    __block CGFloat rest = 0, least = 0, most = 0, apart = 0;
    UITableView *(^table)(void) = ^{ return ((UITableViewController *)nav.topViewController).tableView; };
    after(1, ^{
        nav = [[UINavigationController alloc] initWithRootViewController:playerPage()];
        nav.modalPresentationStyle = UIModalPresentationFullScreen;
        [self.window.rootViewController presentViewController:nav animated:NO completion:nil];
    });
    CGRect (^shown)(UIView *) = ^(UIView *view) {
        CALayer *layer = view.layer.presentationLayer;
        return [layer convertRect:layer.bounds toLayer:view.window.layer.presentationLayer];
    };
    [NSTimer scheduledTimerWithTimeInterval:1 / 60.0 repeats:YES block:^(NSTimer *timer) {
        if (!followed.window) return;
        CGRect ring = shown([followed valueForKey:@"ring"]), picture = shown([followed valueForKey:@"picture"]);
        CGFloat off = CGRectGetMidY(ring) - CGRectGetMidY(shown(followed.superview)) - rest;
        least = MIN(least, off);
        most = MAX(most, off);
        apart = MAX(apart, fabs(CGRectGetMidY(ring) - CGRectGetMidY(picture)));
    }];
    NSArray<NSNumber *> *picks = @[@2, @1, @3, @2, @0];
    [picks enumerateObjectsUsingBlock:^(NSNumber *pick, NSUInteger i, BOOL *stop) {
        after(2.5 + 1.5 * i, ^{
            for (UIView *card in backgroundStrip(table()).subviews) {
                if ([card isKindOfClass:UIControl.class] && card.tag == pick.integerValue) followed = card;
            }
            CGRect picture = shown([followed valueForKey:@"picture"]);
            rest = CGRectGetMidY(shown([followed valueForKey:@"ring"])) - CGRectGetMidY(shown(followed.superview));
            least = most = apart = 0;
            SGHarnessTap(followed.window, CGPointMake(CGRectGetMidX(picture), CGRectGetMidY(picture)));
        });
        after(2.5 + 1.5 * i + 1.3, ^{
            [self expect:SGRPlayerBackground() == pick.integerValue && most < 1 && least > -1 && apart < 0.5 step:SGRPlayerBackgroundNames()[pick.unsignedIntegerValue]
                  detail:[NSString stringWithFormat:@"the ring's middle went %.1f to %.1f pt, %.1f from its picture's", least, most, apart]];
            followed = nil;
        });
    }];
    after(2.5 + 1.5 * picks.count, ^{
        NSLog(@"[harness] taps checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks, self->_failures ? @"FAIL" : @"PASS");
    });
}

// The Player page over the player, its card checked for each background the Background row picks.
// A player style stored (Record), as settings imported from an iPhone leave it on an iPad, which has no styles. There the
// Player page has no style row and no word on a style, and the cover's own rows stay.
- (void)runStyleRowChecks {
    NSString *key = @"spotifyglass.redesign.player.style";
    BOOL pad = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
    after(3, ^{
        [NSUserDefaults.standardUserDefaults setInteger:0 forKey:@"spotifyglass.redesign.player.background"];
        for (NSNumber *stored in @[@0, @2]) {
            [NSUserDefaults.standardUserDefaults setInteger:stored.integerValue forKey:key];
            UITableView *table = ((UITableViewController *)playerPage()).tableView;
            BOOL styled = !pad && stored.integerValue;
            NSInteger background = [table numberOfRowsInSection:0], style = [table numberOfRowsInSection:2], cover = [table numberOfRowsInSection:3];
            [self expect:background == (styled ? 2 : 1) && style == (pad ? 1 : 2) && cover == (styled ? 0 : 2)
                    step:[NSString stringWithFormat:@"style %@ stored on an %@", stored, pad ? @"iPad" : @"iPhone"]
                  detail:[NSString stringWithFormat:@"%ld rows with the background, %ld with the style, %ld for the cover", (long)background, (long)style, (long)cover]];
        }
        [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
        NSLog(@"[harness] styles checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks, self->_failures ? @"FAIL" : @"PASS");
    });
}

- (void)runSettingsChecks {
    __block UINavigationController *nav;
    __block CGFloat headerHeight = 0;
    __block UIImage *standard = nil;   // on the Standard card of the Player style row, drawn over the background picked
    UITableView *(^table)(void) = ^{ return ((UITableViewController *)nav.topViewController).tableView; };
    UIView *(^showcase)(void) = ^{ return firstOfClass(table().tableHeaderView, @"SGRPlayerShowcase"); };
    void (^pick)(NSUInteger) = ^(NSUInteger index) { pickBackground(table(), (NSInteger)index); };
    void (^expectBackground)(NSString *, BOOL, BOOL, BOOL, BOOL) = ^(NSString *step, BOOL fluid, BOOL flows, BOOL clip, BOOL hills) {
        UIView *view = showcase();
        SGRArtworkField *field = (SGRArtworkField *)firstOfClass(view, @"SGRArtworkField");
        UIView *motion = firstOfClass(view, @"SGRPlayerMotionView"), *visualiser = firstOfClass(view, @"SGRVisualiserView");
        UIView *cover = [view valueForKey:@"_cover"];
        UILabel *note = [[table() cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]] valueForKey:@"_note"];
        NSInteger rows = [table() numberOfRowsInSection:0];
        NSInteger sliders = [table() numberOfRowsInSection:1];   // Fluid's, and Reset: Speed is not the Visualizer's
        CGFloat height = table().tableHeaderView.bounds.size.height;
        // The rows a pick brings in never scroll the swatches under the card.
        UIView *picker = [table() cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
        BOOL stays = picker && CGRectGetMinY([picker convertRect:picker.bounds toView:nil]) >= CGRectGetMaxY([view convertRect:view.bounds toView:nil]) - 0.5;
        UIImage *before = standard;
        UITableViewCell *styles = [table() cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:2]];
        BOOL styleShown = styles != nil;
        for (UIView *card in firstOfClass(styles, @"SGPictureStrip").subviews) {
            if ([card isKindOfClass:UIControl.class] && card.tag == 0) standard = ((UIImageView *)[card valueForKey:@"picture"]).image;
        }
        BOOL ok = field && field.fluid == fluid && field.flows == flows && (motion != nil) == clip && (visualiser != nil) == hills
                  && field.motionHeld == (clip || hills) && !cover.hidden && rows == (clip ? 3 : 1) && sliders == (hills ? 5 : fluid ? 6 : 0)
                  && stays && (standard != before || !styleShown) && note.text.length && (headerHeight == 0 || fabs(height - headerHeight) < 0.5);
        headerHeight = height;
        [self expect:ok step:step detail:[NSString stringWithFormat:@"field %@ fluid %d flows %d held %d, clip %@, hills %@, cover %@, %ld rows in the Background section and %ld in Fluid's (%@), header %.0f, the swatches %@, the Standard card %@, note \"%@\"",
                                          field ? @"in" : @"missing", field.fluid, field.flows, field.motionHeld, motion ? @"on" : @"off", visualiser ? @"on" : @"off", cover.hidden ? @"hidden" : @"shown",
                                          (long)rows, (long)sliders, view.accessibilityValue, height, stays ? @"in view" : @"scrolled away", !styleShown ? @"off screen" : standard != before ? @"drawn again" : @"as it was", note.text]];
    };
    // The clip is in by 3 s (the motion scenario's first step), and the page opens over the player then.
    after(3, ^{
        nav = [[UINavigationController alloc] initWithRootViewController:playerPage()];
        nav.modalPresentationStyle = UIModalPresentationFullScreen;
        [self.window.rootViewController presentViewController:nav animated:NO completion:nil];
    });
    after(4, ^{
        UIView *view = showcase();
        UIScrollView *strip = backgroundStrip(table());
        CGRect card = view.frame, header = table().tableHeaderView.frame;
        BOOL shaped = view.window && card.size.width > card.size.height && card.size.width > header.size.width - 48;
        // Every name whole: each fits the label it is drawn in.
        NSArray<UILabel *> *names = [self labelsIn:strip];
        BOOL whole = YES;
        for (UILabel *label in names) {
            CGSize needed = [label sizeThatFits:CGSizeMake(label.bounds.size.width, CGFLOAT_MAX)];
            whole = whole && needed.width <= label.bounds.size.width + 0.5 && needed.height <= label.bounds.size.height + 0.5;
        }
        [self expect:shaped && names.count == SGRPlayerBackgroundNames().count && whole && strip.contentSize.width > strip.bounds.size.width
                step:@"the card leads the page, a card for each background under it, their names whole"
              detail:[NSString stringWithFormat:@"card %@ in a header of %@, a strip of %@ with %@ in it, %lu names", NSStringFromCGRect(card),
                      NSStringFromCGRect(header), NSStringFromCGSize(strip.bounds.size), NSStringFromCGSize(strip.contentSize), (unsigned long)names.count]];
        expectBackground(@"Animated", YES, NO, YES, NO);
        pick(2);
    });
    after(5, ^{ expectBackground(@"Fluid", YES, NO, NO, NO); pick(1); });
    after(6, ^{ expectBackground(@"Colors", NO, YES, NO, NO); pick(0); });
    after(7, ^{ expectBackground(@"Still", NO, NO, NO, NO); pick(4); });
    after(8, ^{
        expectBackground(@"Visualizer", YES, NO, NO, YES);
        NSLog(@"[harness] settings: screenshot the Visualizer card now");
    });
    // Held a little longer, so the screenshot catches it.
    after(10, ^{ pick(3); });
    after(11, ^{
        expectBackground(@"Animated again", YES, NO, YES, NO);
        NSLog(@"[harness] settings checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks,
              self->_failures ? @"FAIL" : @"PASS");
    });
}

static UIView *withIdentifier(UIView *root, NSString *identifier) {
    if ([root.accessibilityIdentifier isEqualToString:identifier]) return root;
    for (UIView *sub in root.subviews) {
        UIView *found = withIdentifier(sub, identifier);
        if (found) return found;
    }
    return nil;
}

// The lyrics opened and closed under a player style, looked at 60 times a second: the thumbnail and the lines fade at one
// size and the title is never on its way between its two places. HARNESS_STYLED=0 runs it under Standard, where it fails.
- (void)runStyledChecks {
    const char *styled = getenv("HARNESS_STYLED");
    sgr_harnessStyled = !styled || atoi(styled);
    NSMutableArray<NSNumber *> *titles = [NSMutableArray array];
    NSMutableSet<NSNumber *> *sizes = [NSMutableSet set], *lines = [NSMutableSet set], *alphas = [NSMutableSet set];
    __block BOOL looking = NO;
    CGFloat (^rounded)(CGFloat) = ^CGFloat(CGFloat value) { return round(value * 2) / 2; };
    [NSTimer scheduledTimerWithTimeInterval:1 / 60.0 repeats:YES block:^(NSTimer *timer) {
        if (!looking) return;
        CALayer *title = withIdentifier(self.window, @"now-playing-title-label").layer.presentationLayer;
        if (title) [titles addObject:@(rounded([title convertPoint:CGPointZero toLayer:self.window.layer.presentationLayer].y))];
        UIView *overlay = firstOfClass(self.window, @"SGRPlayerLyricsOverlay");
        UIView *thumb = [overlay valueForKey:@"thumb"], *stage = [overlay valueForKey:@"stage"];
        CALayer *shown = thumb.layer.presentationLayer;
        if (!shown) return;
        [sizes addObject:@(rounded(shown.frame.size.width))];
        [lines addObject:@(round([[stage.layer.presentationLayer valueForKeyPath:@"transform.scale.x"] doubleValue] * 100))];
        [alphas addObject:@(round(shown.opacity * 20))];
    }];
    void (^look)(void) = ^{
        [titles removeAllObjects];
        for (NSMutableSet *set in @[sizes, lines, alphas]) [set removeAllObjects];
        SGRPlayerToggleLyrics();
        [CATransaction flush];   // or a look before Core Animation has the change still finds the title where it was
        looking = YES;
    };
    void (^judge)(NSString *, NSUInteger) = ^(NSString *step, NSUInteger places) {
        looking = NO;
        NSUInteger found = [NSSet setWithArray:titles].count;
        [self expect:titles.count > 20 && found == places && sizes.count == 1 && lines.count == 1 && alphas.count > 4 step:step
              detail:[NSString stringWithFormat:@"%lu looks, the title at %lu places %@, the thumbnail %lu wide, the lines at %lu scales, %lu opacities",
                      (unsigned long)titles.count, (unsigned long)found, [[NSCountedSet setWithArray:titles] description], (unsigned long)sizes.count, (unsigned long)lines.count, (unsigned long)alphas.count]];
    };
    after(3, look);
    after(4.5, ^{ judge(@"the lyrics fading in", 1); });
    after(5, look);
    after(6.5, ^{
        judge(@"the lyrics fading out", 2);   // where it was, then its own place once the style is over it
        NSLog(@"[harness] styled checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks, self->_failures ? @"FAIL" : @"PASS");
    });
}

// A song begins whose lines are kept already, so no notification of them follows, while the player itself still names the
// song before and stands at its end: a player style and the lyrics button go by the song reported.
// The volume row's taps under a finger: the progress bar's (Shared/Haptics/ControlHaptics.x), without the song's marks.
- (void)runVolumeChecks {
    UIControl *row = SGRPlayerMakeVolumeRow();
    row.frame = CGRectMake(24, 500, 340, 32);
    [row layoutIfNeeded];
    [row setValue:nil forKey:@"_system"];   // nothing here may move the simulator's volume
    CGFloat span = [[row valueForKey:@"_trackMax"] doubleValue] - [[row valueForKey:@"_trackMin"] doubleValue];
    SGRHarnessTouch *touch = [SGRHarnessTouch new];
    sg_harnessTaps = [NSMutableArray array];
    NSDictionary *names = @{@(SGFeedbackGrab): @"grab", @(SGFeedbackDetent): @"tick", @(SGFeedbackEdge): @"edge", @(SGFeedbackRelease): @"release", @(SGFeedbackMark): @"mark", @(SGFeedbackFull): @"full"};
    NSString *(^taps)(void) = ^NSString *{
        NSMutableArray *said = [NSMutableArray array];
        for (NSNumber *tap in sg_harnessTaps) [said addObject:names[tap] ?: tap.description];
        [sg_harnessTaps removeAllObjects];
        return [said componentsJoinedByString:@" "];
    };
    // A finger through these volumes, a move for each hundredth between them.
    NSString *(^drag)(NSArray<NSNumber *> *) = ^NSString *(NSArray<NSNumber *> *places) {
        double at = places[0].doubleValue;
        [row setValue:@(at) forKey:@"_value"];
        touch.at = CGPointMake(100, 10);
        [row beginTrackingWithTouch:touch withEvent:nil];
        for (NSNumber *place in places) {
            double from = at, to = place.doubleValue;
            NSInteger steps = MAX(1, lround(fabs(to - from) * 100));
            for (NSInteger i = 1; i <= steps; i++) {
                at = from + (to - from) * i / steps;
                touch.at = CGPointMake(100 + (at - places[0].doubleValue) * span, 10);
                [row continueTrackingWithTouch:touch withEvent:nil];
            }
        }
        [row endTrackingWithTouch:touch withEvent:nil];
        return taps();
    };
    void (^expect)(NSString *, NSString *, NSString *) = ^(NSString *step, NSString *said, NSString *wanted) {
        [self expect:[said isEqualToString:wanted] step:step detail:[NSString stringWithFormat:@"%@ (wanted %@)", said, wanted]];
    };
    SGScrubSetMarks(@[@0.47f, @0.655f]);
    expect(@"a tick at each tenth, none at the song's chorus", drag(@[@0.45, @0.75]), @"grab tick tick tick release");
    expect(@"full, once for a finger resting on it", drag(@[@0.95, @1.2, @0.999, @1.2]), @"grab full release");
    expect(@"empty, another tap", drag(@[@0.05, @(-0.1)]), @"grab edge release");
    expect(@"again after it has left the end", drag(@[@0.05, @(-0.1), @0.05, @(-0.1)]), @"grab edge edge release");
    expect(@"held at the end and let go", drag(@[@1, @1.1]), @"grab release");
    expect(@"resting where the end begins", drag(@[@0.95, @0.996, @0.994, @0.996, @0.994]), @"grab full release");
    expect(@"resting on a tenth", drag(@[@0.49, @0.51, @0.499, @0.501, @0.499]), @"grab tick release");
    // The hardware buttons, another device and VoiceOver move the row with no finger on it.
    for (NSNumber *volume in @[@0.2, @0.65, @1, @0]) {
        ((void (*)(id, SEL, CGFloat, BOOL))objc_msgSend)(row, NSSelectorFromString(@"setValue:fromUser:"), volume.doubleValue, NO);
    }
    [row accessibilityIncrement];
    expect(@"moved without a finger", taps(), @"");
    // A finger on the volume and another on the song: each bar's taps are its own.
    SGScrub volume = {}, song = {};
    SGScrubBegan(&volume, 0.31f, NO);
    SGScrubBegan(&song, 0.45f, YES);
    for (int i = 46; i <= 52; i++) {
        SGScrubMoved(&song, i / 100.0f);
        SGScrubMoved(&volume, (i - 14) / 100.0f);
    }
    expect(@"two bars held at once, the song's with its marks", taps(), @"grab grab mark tick");
    SGScrubMoved(&song, 1);
    expect(@"the song's end is as it was", taps(), @"edge");
    [row setValue:@0.5 forKey:@"_value"];
    [row beginTrackingWithTouch:touch withEvent:nil];
    [row cancelTrackingWithEvent:nil];
    expect(@"cancelled", taps(), @"grab");
    NSLog(@"[harness] volume checks: %lu of %lu right -- %@", (unsigned long)(_checks - _failures), (unsigned long)_checks, _failures ? @"FAIL" : @"PASS");
}

- (void)runNextChecks {
    SGKaraokeLine *(^line)(NSString *, NSInteger) = ^(NSString *text, NSInteger start) {
        SGKaraokeWord *word = [SGKaraokeWord new];
        word.text = text;
        word.start = start;
        word.end = start + 60000;
        SGKaraokeLine *made = [SGKaraokeLine new];
        made.words = @[word];
        made.start = start;
        made.end = word.end;
        return made;
    };
    NSDictionary *lines = @{@"one": @[line(@"one", 0), line(@"one more", 60000)], @"two": @[line(@"two", 0), line(@"two more", 60000)]};
    SGRSkinView *skin = [[SGRSkinView alloc] initWithFrame:self.window.bounds];
    [self.window addSubview:skin];
    skin.showing = YES;
    SGRLyricLineView *row = [[SGRLyricLineView alloc] initWithFrame:CGRectMake(24, 500, 340, 20)];
    [self.window addSubview:row];
    void (^play)(NSString *, NSString *, NSString *, BOOL) = ^(NSString *track, NSString *named, NSString *text, BOOL available) {
        SGRHarnessNames(named, lines);
        SGRHarnessPlayFrom(90000);
        SGRHarnessSetTrack([@"spotify:track:" stringByAppendingString:track], nil, NO);
        NSString *shown = skin.showsLines ? [[skin.lines valueForKey:@"text"] componentsJoinedByString:@"|"] : @"";
        SGKaraokeLine *sung = [row valueForKeyPath:@"run.line"];
        NSString *first = [NSString stringWithFormat:@"|%@|", sung ? SGKaraokeLineText(sung) : @""];
        [self expect:[shown isEqualToString:text] && (sung ? [text hasPrefix:first] : !text.length) && SGRPlayerLyricsAvailable() == available step:[NSString stringWithFormat:@"%@ after %@", track, named]
              detail:[NSString stringWithFormat:@"the lines \"%@\", the player's line \"%@\", lyrics %@", shown, first, SGRPlayerLyricsAvailable() ? @"there" : @"not there"]];
    };
    after(1, ^{   // in front by then
        play(@"one", @"one", @"|one|one more", YES);
        play(@"two", @"one", @"|two|two more", YES);
        play(@"none", @"two", @"", NO);
        play(@"one", @"none", @"|one|one more", YES);
        NSLog(@"[harness] next checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks, self->_failures ? @"FAIL" : @"PASS");
    });
}

// Classic Amp, Media 9 and Media 11 with made up lines: a long line scrolls, a short one does not, and a song without any
// has none and a dim Lyrics button. HARNESS_STYLE (SGRSkinMedia9 by default) stays on screen for a picture.
- (void)runRetroChecks {
    SGKaraokeLine *(^line)(NSString *, NSInteger) = ^(NSString *text, NSInteger start) {
        SGKaraokeWord *word = [SGKaraokeWord new];
        word.text = text;
        word.start = start;
        word.end = start + 60000;
        SGKaraokeLine *made = [SGKaraokeLine new];
        made.words = @[word];
        made.start = start;
        made.end = word.end;
        return made;
    };
    NSString *longest = @"blue kettles hum beside the seven paper lanterns while a patient tortoise counts the spoons again";
    NSDictionary *lines = @{@"sung": @[line(@"the first of three", 0), line(longest, 60000), line(@"and the last of them", 120000)]};   // the player here stands at the start
    SGRHarnessNames(@"sung", lines);
    NSUInteger (^scrolls)(UIView *) = ^(UIView *label) {
        NSUInteger found = 0;
        for (UIView *view in label.subviews) found += [view isKindOfClass:SGMarqueeLabel.class];
        return found;
    };
    NSMutableArray<SGRSkinView *> *skins = [NSMutableArray array];
    NSString *kept = NSProcessInfo.processInfo.environment[@"HARNESS_STYLE"] ?: @"SGRSkinMedia9";
    for (NSString *name in @[@"SGRSkinAmp", @"SGRSkinMedia9", @"SGRSkinMedia11"]) {
        SGRSkinView *skin = [[NSClassFromString(name) alloc] initWithFrame:self.window.bounds];
        [self.window.rootViewController.view addSubview:skin];
        skin.showing = YES;
        [skins addObject:skin];
    }
    for (SGRSkinView *skin in skins) if ([NSStringFromClass(skin.class) isEqualToString:kept]) [skin.superview bringSubviewToFront:skin];
    void (^play)(NSString *, NSInteger) = ^(NSString *track, NSInteger from) {
        SGRHarnessPlayFrom(from);
        SGRHarnessSetTrack([@"spotify:track:" stringByAppendingString:track], nil, NO);
        for (SGRSkinView *skin in skins) {
            [skin refresh];
            [skin layoutIfNeeded];
        }
    };
    after(1, ^{
        sgr_harnessQuality = @"Very High";
        play(@"sung", 0);
        for (SGRSkinView *skin in skins) {
            NSArray<NSString *> *shown = [skin.lines valueForKey:@"text"];
            CGFloat size = skin.lines[1].font.pointSize;
            [self expect:skin.showsLines && [shown isEqualToArray:@[@"", @"the first of three", longest]] && !skin.lines[1].hidden
                    step:[NSStringFromClass(skin.class) stringByAppendingString:@" shows the lines"] detail:[NSString stringWithFormat:@"%lu lines", (unsigned long)shown.count]];
            [self expect:!scrolls(skin.lines[1]) && scrolls(skin.lines[2]) == 1 && size == skin.lines[0].font.pointSize
                    step:@"  only the long one scrolls, at the others' size" detail:[NSString stringWithFormat:@"%lu %lu at %.1f", (unsigned long)scrolls(skin.lines[1]), (unsigned long)scrolls(skin.lines[2]), size]];
            BOOL apart = CGRectGetMaxY(skin.lines[0].frame) <= CGRectGetMidY(skin.lines[1].frame) && CGRectGetMaxY(skin.lines[1].frame) <= CGRectGetMidY(skin.lines[2].frame);
            [self expect:skin.lyrics.enabled && apart step:@"  the lines are apart and Lyrics can be pressed" detail:skin.lyrics.enabled ? @"enabled" : @"disabled"];
        }
        // The song goes on with no sound of this phone's, from the second second, so the visualizations draw for two more and then rest.
        Method render = class_getInstanceMethod(NSClassFromString(@"SGRSkinVis"), NSSelectorFromString(@"render:"));
        void (*draw)(id, SEL, int) = (void (*)(id, SEL, int))method_getImplementation(render);
        __block NSUInteger drawn = 0;
        method_setImplementation(render, imp_implementationWithBlock(^(id view, int warm) {
            drawn++;
            draw(view, NSSelectorFromString(@"render:"), warm);
        }));
        for (SGRSkinView *skin in skins) skin.showing = NO;
        for (SGRSkinView *skin in skins) skin.showing = YES;
        after(2, ^{ atomic_store(&sgr_harnessNoSound, YES); });
        after(5, ^{
            NSUInteger before = drawn;
            after(3, ^{ [self expect:before > 0 && drawn == before step:@"no visualization draws without sound" detail:[NSString stringWithFormat:@"%lu frames before, %lu in the 3 seconds after", (unsigned long)before, (unsigned long)(drawn - before)]]; });
        });
        after(12, ^{
            atomic_store(&sgr_harnessNoSound, NO);
            sgr_harnessQuality = nil;
            play(@"bare", 1000);
            for (SGRSkinView *skin in skins) {
                [self expect:!skin.showsLines && skin.lines[1].hidden && !skin.lyrics.enabled
                        step:[NSStringFromClass(skin.class) stringByAppendingString:@" has no lines for a song without"] detail:skin.lyrics.enabled ? @"Lyrics enabled" : @"Lyrics dim"];
            }
            NSLog(@"[harness] retro checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks, self->_failures ? @"FAIL" : @"PASS");
        });
    });
}

// The page opened before there are lines: it says that they are looked for until they come, and closes when none do.
- (void)runLateChecks {
    NSArray<SGKaraokeLine *> *lines = SGKaraokeLinesForTrack(@"harness");
    void (^tell)(void) = ^{ [NSNotificationCenter.defaultCenter postNotificationName:SGKaraokeLinesKeptNotification object:SGKaraokePlayingTrack()]; };
    // The words on the page, as they are seen: the label's alpha times its box's.
    CGFloat (^seen)(void) = ^CGFloat {
        SGRKaraokeView *view = (SGRKaraokeView *)firstOfClass(self.window, @"SGRKaraokeView");
        for (UIView *box in view.superview.subviews) {
            UILabel *label = box == view ? nil : box.subviews.firstObject;
            if ([label isKindOfClass:UILabel.class]) return (label.layer.presentationLayer ?: label.layer).opacity * box.alpha;
        }
        return 0;
    };
    SGKaraokeKeepLines(@"harness", nil);
    after(1, ^{
        SGRHarnessSetTrack(@"spotify:track:one", nil, NO);
        [self expect:!SGRPlayerLyricsGlyph().enabled step:@"no lines and no look for any" detail:@"the button is off"];
        SGRPlayerToggleLyrics();
        [self expect:!SGRPlayerLyricsOpen() step:@"no lines and no look for any" detail:@"the page stays closed"];
        SGRHarnessLooking(YES);
        SGRHarnessSetTrack(@"spotify:track:two", nil, NO);
        after(0.1, ^{
            [self expect:SGRPlayerLyricsGlyph().enabled step:@"a look begun" detail:@"the button works"];
            SGRPlayerToggleLyrics();
            [self expect:SGRPlayerLyricsOpen() step:@"a look begun" detail:@"the page opens"];
        });
        after(0.3, ^{ [self expect:seen() < 0.05 step:@"at first" detail:[NSString stringWithFormat:@"nothing is said yet (%.2f)", seen()]]; });
        after(1.5, ^{ [self expect:seen() > 0.95 step:@"a moment later" detail:[NSString stringWithFormat:@"the page says that it looks (%.2f)", seen()]]; });
        after(6.5, ^{
            [self expect:SGRPlayerLyricsOpen() && ![[firstOfClass(self.window, @"SGRKaraokeView") valueForKey:@"extrasHidden"] boolValue] step:@"past the rest" detail:@"the page waits with its controls"];
            SGRHarnessLooking(NO);
            SGRHarnessPlayFrom(5000);
            SGKaraokeKeepLines(@"harness", lines);
            tell();
        });
        after(7.5, ^{
            SGRKaraokeView *view = (SGRKaraokeView *)firstOfClass(self.window, @"SGRKaraokeView");
            [self expect:seen() < 0.05 && !view.hidden && [[view valueForKey:@"shown"] count] step:@"the lines came"
                  detail:[NSString stringWithFormat:@"they are up, the words gone (%.2f)", seen()]];
            SGRHarnessNames(@"three", @{});
            SGRHarnessLooking(YES);
            SGRHarnessSetTrack(@"spotify:track:three", nil, NO);
        });
        after(12, ^{
            [self expect:SGRPlayerLyricsOpen() && seen() > 0.95 step:@"a next song without lines yet" detail:[NSString stringWithFormat:@"the page says so again (%.2f)", seen()]];
            SGRHarnessLooking(NO);
            tell();
        });
        after(13, ^{
            [self expect:!SGRPlayerLyricsOpen() && !SGRPlayerLyricsGlyph().enabled step:@"none found" detail:@"the page is closed, the button off"];
            NSLog(@"[harness] late checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks, self->_failures ? @"FAIL" : @"PASS");
        });
    });
}

// Spotify's switch for lyrics in the player and the line that obeys it (PlayerLyricLine.x). The bottom stack arranges its
// units here, as Spotify's does, with two chips over the title. HARNESS_SWITCH=off is a launch with the switch off.
- (void)runSwitchChecks:(UIStackView *)stack chips:(UIView *)chips progress:(UIView *)bar {
    CGFloat foot = self.window.bounds.size.height - CGRectGetMaxY(stack.frame);
    bar.accessibilityIdentifier = @"Components.UI.ProgressBarUnitNowPlaying";
    UIView *hide = box(chips, UIView.class, CGRectMake(180, 0, 112, 32), nil);
    hide.backgroundColor = [UIColor colorWithWhite:1 alpha:0.16];
    hide.layer.cornerRadius = 16;
    UILabel *words = [[UILabel alloc] initWithFrame:hide.bounds];
    words.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    words.textColor = UIColor.whiteColor;
    words.textAlignment = NSTextAlignmentCenter;
    [hide addSubview:words];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *title = nil;
    for (UIView *unit in stack.subviews.copy) {
        for (UIView *row in unit.subviews) if (unit != chips) row.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [unit.heightAnchor constraintEqualToConstant:unit.bounds.size.height].active = YES;
        [stack addArrangedSubview:unit];
        if (stack.arrangedSubviews.count == 2) title = unit;
    }
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:stack.superview.leadingAnchor], [stack.trailingAnchor constraintEqualToAnchor:stack.superview.trailingAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:stack.superview.bottomAnchor constant:-foot],
    ]];

    NSString *const key = @"lyricsButtonNPVEnabled";
    BOOL offAtLaunch = [NSProcessInfo.processInfo.environment[@"HARNESS_SWITCH"] isEqualToString:@"off"];
    // As Spotify's setter does it; not always on the main thread.
    void (^spotifySets)(BOOL) = ^(BOOL on) {
        words.text = on ? @"Hide lyrics" : @"Show lyrics";
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ [NSUserDefaults.standardUserDefaults setBool:on forKey:key]; });
    };
    words.text = offAtLaunch ? @"Show lyrics" : @"Hide lyrics";
    SGKaraokeLine *(^line)(NSString *, NSInteger, NSInteger) = ^(NSString *text, NSInteger start, NSInteger each) {
        NSMutableArray *built = [NSMutableArray array];
        NSInteger at = start;
        for (NSString *part in [text componentsSeparatedByString:@" "]) {
            SGKaraokeWord *word = [SGKaraokeWord new];
            word.text = part;
            word.start = at;
            word.end = at += each;
            [built addObject:word];
        }
        SGKaraokeLine *made = [SGKaraokeLine new];
        made.words = built;
        made.start = start;
        made.end = at;
        made.timing = SGKaraokeTimingWords;
        return made;
    };
    NSArray *song = @[line(@"Lanterns", 0, 1800), line(@"paper boats on quiet water drift", 2000, 4000), line(@"and nobody rows them home", 30000, 400)];
    SGKaraokeKeepLines(@"harness", song);
    SGRHarnessPlayFrom(-3000);
    SGRHarnessSetTrack(@"spotify:track:one", nil, NO);

    SGRLyricLineView *(^row)(void) = ^{ return (SGRLyricLineView *)firstOfClass(stack, @"SGRLyricLineView"); };
    CGFloat (^seen)(UIView *) = ^CGFloat(UIView *view) { return view ? (view.layer.presentationLayer ?: view.layer).opacity : 0; };
    NSString *(^sung)(void) = ^NSString *{
        SGKaraokeLine *now = [row() valueForKeyPath:@"run.line"];
        return now ? SGKaraokeLineText(now) : @"";
    };
    CGFloat (^at)(void) = ^CGFloat { return CGRectGetMinY([title convertRect:title.bounds toView:nil]); };
    void (^done)(void) = ^{
        [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
        NSLog(@"[harness] switch checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks, self->_failures ? @"FAIL" : @"PASS");
    };
    // How bright the row and its two brightest lines are, on every frame.
    __block CGFloat brightest = 0;
    __block NSUInteger both = 0, between = 0, frames = 0;
    NSTimer *watch = [NSTimer scheduledTimerWithTimeInterval:1 / 60.0 repeats:YES block:^(NSTimer *t) {
        brightest = MAX(brightest, seen(row()));
        NSUInteger lines = 0;
        for (UIView *run in row().subviews) if ([NSStringFromClass(run.class) isEqualToString:@"SGRLyricRun"] && seen(run) > 0.01) lines++;
        if (lines > 1) both++;
        if (seen(row()) > 0.01 && seen(row()) < 0.99) between++;
        frames++;
    }];

    if (offAtLaunch) {
        after(3, ^{
            [self expect:row() && brightest == 0 && row().held step:@"launched off" detail:[NSString stringWithFormat:@"the line at %.2f at the most", brightest]];
            [self expect:SGRPlayerLyricsAvailable() step:@"launched off" detail:@"the lyrics button has lyrics to open"];
            spotifySets(YES);
        });
        after(4, ^{
            [self expect:seen(row()) == 1 && !row().held && sung().length step:@"turned on" detail:[NSString stringWithFormat:@"the line at %.2f with \"%@\"", seen(row()), sung()]];
            [watch invalidate];
            done();
        });
        return;
    }
    __block CGFloat place = 0;
    after(4, ^{
        [self expect:both == 0 && [sung() isEqualToString:@"Lanterns"] step:@"on" detail:[NSString stringWithFormat:@"\"%@\" alone", sung()]];
    });
    after(6.5, ^{
        // One goes before the other comes: the two are never seen together.
        [self expect:both <= 1 && [sung() hasPrefix:@"paper"] && row().subviews.count == 1 step:@"the next line"
              detail:[NSString stringWithFormat:@"two lines seen on %lu frames of %lu, %lu left", (unsigned long)both, (unsigned long)frames, (unsigned long)row().subviews.count]];
        place = at();
        [self expect:seen(row()) == 1 && SGRPlayerLyricLineWanted() step:@"on" detail:[NSString stringWithFormat:@"the line at %.2f, the title at %.1f", seen(row()), place]];
        NSLog(@"[harness] switch: screenshot it on now");
    });
    after(8, ^{
        between = 0;
        spotifySets(NO);
    });
    after(9, ^{
        [self expect:between > 3 step:@"turned off" detail:[NSString stringWithFormat:@"seen fading on %lu frames", (unsigned long)between]];
        [self expect:seen(row()) == 0 && row().held && !row().isAccessibilityElement && at() == place step:@"turned off"
              detail:[NSString stringWithFormat:@"the line at %.2f, the title at %.1f", seen(row()), at()]];
        [self expect:SGRPlayerLyricsAvailable() step:@"turned off" detail:@"the lyrics button has lyrics to open"];
        NSLog(@"[harness] switch: screenshot it off now");
    });
    after(10.5, ^{
        brightest = 0;
        SGRHarnessPlayFrom(3000);
        SGRHarnessSetTrack(@"spotify:track:two", nil, NO);
        [NSNotificationCenter.defaultCenter postNotificationName:SGKaraokeLinesKeptNotification object:@"harness"];
    });
    after(14.5, ^{   // past the wait for a new song's lyrics
        [self expect:brightest == 0 && at() == place step:@"the next song" detail:[NSString stringWithFormat:@"the line at %.2f at the most, the title at %.1f", brightest, at()]];
        SGRPlayerShowLandscape(YES);
    });
    UIView *(^sideways)(void) = ^UIView *{ return [landscapeScreen() valueForKey:@"line"]; };
    after(15.5, ^{
        [self expect:sideways() && seen(sideways()) == 0 step:@"sideways" detail:[NSString stringWithFormat:@"the line at %.2f", seen(sideways())]];
        spotifySets(YES);
    });
    after(16.5, ^{
        [self expect:seen(sideways()) == 1 step:@"sideways, turned on" detail:[NSString stringWithFormat:@"the line at %.2f", seen(sideways())]];
        SGRPlayerShowLandscape(NO);
    });
    after(18, ^{
        [self expect:seen(row()) == 1 && [sung() hasPrefix:@"paper"] && at() == place step:@"turned on"
              detail:[NSString stringWithFormat:@"the line at %.2f with \"%@\", the title at %.1f", seen(row()), sung(), at()]];
        [watch invalidate];
        done();
    });
}

// The Player page opened with the player showing no clip, Animated picked on it: the card looks the clip up.
- (void)runPreviewChecks {
    __block UINavigationController *nav;
    UIView *(^showcase)(void) = ^{
        return firstOfClass(((UITableViewController *)nav.topViewController).tableView.tableHeaderView, @"SGRPlayerShowcase");
    };
    void (^pick)(NSUInteger) = ^(NSUInteger index) { pickBackground(((UITableViewController *)nav.topViewController).tableView, (NSInteger)index); };
    NSString *(^card)(void) = ^{
        UIView *view = showcase();
        SGRArtworkField *field = (SGRArtworkField *)firstOfClass(view, @"SGRArtworkField");
        UIView *motion = firstOfClass(view, @"SGRPlayerMotionView");
        CALayer *still = [motion valueForKey:@"_still"];
        return [NSString stringWithFormat:@"card: clip %@ (poster %@), field fluid %d held %d; the player's clip %@; the clip served %lu times",
                motion ? @"in" : @"out", still.contents ? @"drawn" : @"none", field.fluid, field.motionHeld, SGRPlayerMotionShowing() ? @"in" : @"none",
                (unsigned long)sg_canvasServed];
    };
    BOOL (^clipIn)(void) = ^{ return (BOOL)(firstOfClass(showcase(), @"SGRPlayerMotionView") != nil); };
    after(1, ^{
        [self expect:sg_canvasServed == 0 && !SGRPlayerMotionShowing() step:@"before the page, nothing asked for"
              detail:[NSString stringWithFormat:@"the clip served %lu times, the player's clip %@", (unsigned long)sg_canvasServed, SGRPlayerMotionShowing() ? @"in" : @"none"]];
        nav = [[UINavigationController alloc] initWithRootViewController:playerPage()];
        nav.modalPresentationStyle = UIModalPresentationFullScreen;
        [self.window.rootViewController presentViewController:nav animated:NO completion:nil];
    });
    after(2, ^{
        [self expect:!clipIn() && sg_canvasServed == 0 step:@"Still on the page, nothing asked for" detail:card()];
        pick(3);
    });
    after(2.5, ^{
        SGRArtworkField *field = (SGRArtworkField *)firstOfClass(showcase(), @"SGRArtworkField");
        [self expect:!clipIn() && field.fluid step:@"Animated picked, Fluid while the clip comes" detail:card()];
    });
    after(6, ^{
        SGRArtworkField *field = (SGRArtworkField *)firstOfClass(showcase(), @"SGRArtworkField");
        CALayer *still = [firstOfClass(showcase(), @"SGRPlayerMotionView") valueForKey:@"_still"];
        [self expect:clipIn() && still.contents && field.motionHeld && sg_canvasServed == 1 && SGRPlayerMotionShowing()
                step:@"the clip in the card and in the player behind it, asked for once" detail:card()];
        NSLog(@"[harness] preview: screenshot the card now");
        // The player's walk asks the store the same way: it finds the file without asking the server again.
        SGMotionFile([NSURL URLWithString:@(getenv("HARNESS_CANVAS"))], NO, ^(NSURL *file) {
            [self expect:file && sg_canvasServed == 1 step:@"the clip in the store for the player"
                  detail:[NSString stringWithFormat:@"%@, served %lu times", file.lastPathComponent ?: @"no file", (unsigned long)sg_canvasServed]];
        });
    });
    after(8, ^{ pick(2); });
    after(8.5, ^{
        [self expect:!clipIn() step:@"Fluid picked, the clip out" detail:card()];
        pick(3);
        [self expect:clipIn() && sg_canvasServed == 1 step:@"Animated again, the clip at once" detail:card()];
    });
    after(9.5, ^{
        NSLog(@"[harness] preview checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks,
              self->_failures ? @"FAIL" : @"PASS");
    });
}

- (NSArray<UILabel *> *)labelsIn:(UIView *)view {
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:UILabel.class]) [labels addObject:(UILabel *)sub];
        [labels addObjectsFromArray:[self labelsIn:sub]];
    }
    return labels;
}

#pragma mark - the Visualizer

BOOL SGRHarnessReading(void);

static UIView *visualiserView(void) {
    for (UIView *view in SGRPlayerField().subviews) {
        if ([NSStringFromClass(view.class) isEqualToString:@"SGRVisualiserView"]) return view;
    }
    return nil;
}

// The tallest a hill stands over the screen's foot, in points, from its path's bounding box.
static CGFloat hillHeight(UIView *view, NSString *ivar) {
    CAShapeLayer *shape = [view valueForKey:ivar];
    if (!shape.path) return 0;
    return view.bounds.size.height > 0 ? [[view valueForKey:@"baseline"] doubleValue] - CGPathGetPathBoundingBox(shape.path).origin.y : 0;
}

- (void)runVisualiserChecks {
    after(3, ^{
        UIView *hills = visualiserView();
        CADisplayLink *link = [hills valueForKey:@"_link"];
        CGFloat front = hillHeight(hills, @"_frontShape"), back = hillHeight(hills, @"_backShape");
        [self expect:hills && SGRPlayerVisualiserShowing() && SGRPlayerField().fluid && SGRPlayerField().motionHeld && link && SGRHarnessReading() && front > 40
                step:@"playing"
              detail:[NSString stringWithFormat:@"hills %@, field fluid %d held %d, link %@ at up to %.0f fps, reader %@, front %.0f pt, back %.0f pt",
                      hills ? @"on the field" : @"missing", SGRPlayerField().fluid, SGRPlayerField().motionHeld, link ? @"running" : @"stopped",
                      link.preferredFrameRateRange.maximum, SGRHarnessReading() ? @"on" : @"off", front, back]];
        NSLog(@"[harness] visualizer: screenshot the hills now");
    });
    after(4, ^{ SGRPlayerToggleLyrics(); });
    after(5.5, ^{
        UIView *hills = visualiserView();
        UIVisualEffectView *blur = [hills valueForKey:@"_lyricsBlur"];
        CADisplayLink *link = [hills valueForKey:@"_link"];
        [self expect:SGRPlayerLyricsOpen() && blur.effect && link.preferredFrameRateRange.maximum == 30 step:@"behind the lyrics"
              detail:[NSString stringWithFormat:@"lyrics %@, blur %@, link at up to %.0f fps", SGRPlayerLyricsOpen() ? @"up" : @"down",
                      blur.effect ? @"on" : @"off", link.preferredFrameRateRange.maximum]];
        NSLog(@"[harness] visualizer: screenshot the lyrics now");
    });
    after(6.5, ^{ SGRPlayerToggleLyrics(); });
    after(7.5, ^{ SGRHarnessSetTrack(@"spotify:track:harnessA", imageURI(@"aaaa"), YES); });
    after(8, ^{
        CADisplayLink *link = [visualiserView() valueForKey:@"_link"];
        [self expect:link && !SGRHarnessReading() step:@"paused, settling"
              detail:[NSString stringWithFormat:@"link %@, reader %@", link ? @"still running" : @"stopped", SGRHarnessReading() ? @"on" : @"off"]];
    });
    after(12, ^{
        UIView *hills = visualiserView();
        CADisplayLink *link = [hills valueForKey:@"_link"];
        CGFloat front = hillHeight(hills, @"_frontShape");
        [self expect:!link && !SGRHarnessReading() && front < 15 step:@"paused, settled"
              detail:[NSString stringWithFormat:@"link %@, reader %@, front %.0f pt", link ? @"running" : @"stopped", SGRHarnessReading() ? @"on" : @"off", front]];
        NSLog(@"[harness] visualizer: screenshot the paused hills now");
        SGRHarnessSetTrack(@"spotify:track:harnessA", imageURI(@"aaaa"), NO);
    });
    after(13.5, ^{
        UIView *hills = visualiserView();
        [self expect:[hills valueForKey:@"_link"] && SGRHarnessReading() && hillHeight(hills, @"_frontShape") > 40 step:@"playing again"
              detail:[NSString stringWithFormat:@"front %.0f pt", hillHeight(hills, @"_frontShape")]];
        SGRPlayerMenuSetBackground(SGRPlayerBackgroundFluid);
    });
    after(14.2, ^{
        [self expect:!visualiserView() && !SGRPlayerVisualiserShowing() && !SGRPlayerField().motionHeld && !SGRHarnessReading()
                step:@"switched to Fluid from the menu"
              detail:[NSString stringWithFormat:@"hills %@, field %@, reader %@", visualiserView() ? @"still there" : @"gone",
                      SGRPlayerField().motionHeld ? @"held" : @"moving", SGRHarnessReading() ? @"on" : @"off"]];
        SGRPlayerMenuSetBackground(SGRPlayerBackgroundVisualiser);
    });
    after(15.5, ^{
        UIView *hills = visualiserView();
        [self expect:hills && SGRPlayerField().motionHeld && SGRHarnessReading() && hillHeight(hills, @"_frontShape") > 40 step:@"back from the menu"
              detail:[NSString stringWithFormat:@"hills %@, field %@, front %.0f pt", hills ? @"on the field" : @"missing",
                      SGRPlayerField().motionHeld ? @"held" : @"moving", hillHeight(hills, @"_frontShape")]];
        NSLog(@"[harness] visualizer checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks,
              self->_failures ? @"FAIL" : @"PASS");
    });
}

// Up must be taken back to the top, down (the dismissal's pull) left where it went.
- (void)runScrollChecks {
    after(2, ^{
        UIScrollView *list = self->_list;
        CGFloat top = -list.adjustedContentInset.top;
        list.contentOffset = CGPointMake(0, top + 120);
        BOOL up = list.contentOffset.y == top;
        list.contentOffset = CGPointMake(0, top - 80);
        BOOL down = list.contentOffset.y == top - 80;
        [list setContentOffset:CGPointMake(0, top + 300) animated:NO];
        BOOL again = list.contentOffset.y == top;
        list.contentOffset = CGPointMake(0, top);
        NSLog(@"[harness] scroll checks: up %@, down %@, again %@ -- %@", up ? @"held" : @"moved", down ? @"kept" : @"lost",
              again ? @"held" : @"moved", up && down && again ? @"PASS" : @"FAIL");
    });
    // Issue #172: the list's pan is off while the progress bar is scrubbed, back once the scrub ends however
    // it ends, and a pan that was off already stays off.
    after(3, ^{
        UIView *duration = self->_units[2].view;
        UISlider *slider = [[_TtCO17NowPlaying_ECMKit11ProgressBar6Slider alloc] initWithFrame:CGRectMake(24, 0, duration.bounds.size.width - 48, 20)];
        slider.hidden = YES;
        [duration addSubview:slider];
        UIPanGestureRecognizer *pan = self->_list.panGestureRecognizer;
        UITouch *none = nil;   // the mock tracks without one
        NSMutableArray<NSString *> *wrong = [NSMutableArray array];
        void (^expect)(NSString *, BOOL) = ^(NSString *step, BOOL ok) { if (!ok) [wrong addObject:step]; };
        [slider beginTrackingWithTouch:none withEvent:nil];
        expect(@"held while scrubbing", !pan.enabled);
        [slider endTrackingWithTouch:none withEvent:nil];
        expect(@"back at the end", pan.enabled);
        [slider beginTrackingWithTouch:none withEvent:nil];
        [slider cancelTrackingWithEvent:nil];
        expect(@"back at a cancel", pan.enabled);
        [slider beginTrackingWithTouch:none withEvent:nil];
        [slider removeFromSuperview];
        expect(@"back when the slider left the window", pan.enabled);
        [duration addSubview:slider];
        pan.enabled = NO;
        [slider beginTrackingWithTouch:none withEvent:nil];
        [slider endTrackingWithTouch:none withEvent:nil];
        expect(@"off already, left off", !pan.enabled);
        pan.enabled = YES;
        [slider removeFromSuperview];
        NSLog(@"[harness] scrub checks: %@ -- %@", wrong.count ? [wrong componentsJoinedByString:@", "] : @"all right",
              wrong.count ? @"FAIL" : @"PASS");
    });
}

#pragma mark - the cover's room

// Issue #77: Spotify keeps room for the lyric preview under the cover of a track with lyrics, so the cover
// was smaller and higher with a blank band under it. Here the cover is untouched first (a track without
// lyrics), then given Spotify's layout for one with lyrics, and must fill its room again.
- (void)runCoverChecks {
    __block NSUInteger right = 0, checks = 0;
    void (^check)(NSString *, BOOL, NSString *) = ^(NSString *step, BOOL ok, NSString *detail) {
        checks++;
        if (ok) right++;
        NSLog(@"[harness] cover %@: %@ -- %@", step, detail, ok ? @"ok" : @"WRONG");
    };
    UIView *tilt = _tilt, *room = tilt.superview;
    UIView *preview = nil;
    for (UIView *view in room.subviews) {
        if ([view isKindOfClass:_TtC22Lyrics_NPVContainerKit19LyricsContainerView.class]) preview = view;
    }
    CGFloat side = MIN(room.bounds.size.width, room.bounds.size.height);
    CGRect square = CGRectMake(round((room.bounds.size.width - side) / 2), round((room.bounds.size.height - side) / 2), side, side);
    after(1.5, ^{
        check(@"without lyrics", CGRectEqualToRect(tilt.frame, square), NSStringFromCGRect(tilt.frame));
        NSLog(@"[harness] cover: screenshot without lyrics now");
    });
    after(2, ^{
        // What Spotify does for a track with lyrics: the preview under the cover, the cover shrunk above it.
        CGFloat small = side - 72;
        tilt.frame = CGRectMake(round((room.bounds.size.width - small) / 2), 0, small, small);
        preview.frame = CGRectMake(0, small + 8, room.bounds.size.width, 64);
        [preview invalidateIntrinsicContentSize];
        [self->_covers setNeedsLayout];
        [self->_covers layoutIfNeeded];
    });
    after(2.5, ^{
        check(@"the preview is hidden", preview && preview.hidden, preview.hidden ? @"hidden" : @"on screen");
        check(@"with lyrics, the cover fills its room", CGRectEqualToRect(tilt.frame, square), NSStringFromCGRect(tilt.frame));
        CGRect drawn = SGRPlayerCoverFrameIn(room);
        check(@"the Kit sees it", CGRectEqualToRect(CGRectIntegral(drawn), square),
              [NSString stringWithFormat:@"%@, the picture %@", NSStringFromCGRect(drawn), NSStringFromCGSize(self->_cover.bounds.size)]);
        NSLog(@"[harness] cover: screenshot with lyrics now");
    });
    after(2.7, ^{
        // Large text: too little room for the preview under a whole cover, so the cover comes smaller than its tilt view.
        UIView *large = [[_TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView alloc] initWithFrame:square];
        UIView *cover = box(large, UIView.class, CGRectMake(0, 0, side - 92, side - 92), nil);
        box(cover, _TtC22NowPlaying_ElementsKitP33_1D6A1393FEB35D7207F503DA17E7748E14ImageViewProxy.class, cover.bounds, nil);
        [room addSubview:large];
        [large setNeedsLayout];
        [large layoutIfNeeded];
        check(@"with large text, the cover fills its tilt view", CGSizeEqualToSize(cover.bounds.size, square.size) && fabs(cover.center.x - side / 2) < 0.5,
              [NSString stringWithFormat:@"%@ in the middle of %.0f", NSStringFromCGSize(cover.bounds.size), side]);
        [large removeFromSuperview];
    });
    after(3, ^{
        NSLog(@"[harness] cover checks: %lu of %lu right -- %@", (unsigned long)right, (unsigned long)checks, right == checks ? @"PASS" : @"FAIL");
    });
}

#pragma mark - Customize Player

// The sheet opened as the ⋯ menu does, over a player whose lyrics and style (a stub's) come and go under it.
- (void)runCustomizeChecks {
    __block UINavigationController *nav;
    UITableView *(^table)(void) = ^{ return ((UITableViewController *)nav.topViewController).tableView; };
    // The rows of each section: the lyrics' look, the style, the background, the cover.
    void (^rows)(NSString *, NSArray<NSNumber *> *) = ^(NSString *step, NSArray<NSNumber *> *wanted) {
        NSMutableArray<NSNumber *> *shown = [NSMutableArray array];
        for (NSInteger i = 0; i < table().numberOfSections; i++) [shown addObject:@([table() numberOfRowsInSection:i])];
        [self expect:[shown isEqualToArray:wanted] step:step detail:[NSString stringWithFormat:@"rows %@", [shown componentsJoinedByString:@" "]]];
    };
    void (^cover)(NSString *, CGFloat, CGFloat) = ^(NSString *step, CGFloat radius, CGFloat scale) {
        CALayer *layer = self->_cover.superview.layer;   // the Encore.ImageView, which the picture fills
        CGFloat drawn = [[layer valueForKeyPath:@"transform.scale.x"] doubleValue];
        [self expect:fabs(layer.cornerRadius - radius) < 0.01 && fabs(drawn - scale) < 0.001 step:step
              detail:[NSString stringWithFormat:@"corners %.1f, scale %.3f", layer.cornerRadius, drawn]];
    };
    after(1.5, ^{
        cover(@"the cover as it comes", SGRRadiusArtwork, 1);
        [SGRPlayerCustomizeItem(self->_host) performWithSender:nil target:nil];
    });
    after(3, ^{
        nav = (UINavigationController *)self.window.rootViewController.presentedViewController;
        CGRect sheet = [nav.view convertRect:nav.view.bounds toView:nil], area = SGRPlayerArtworkAreaIn(self.window);
        [self expect:nav && CGRectGetMinY(sheet) >= CGRectGetMaxY(area) - 1 && sheet.size.height >= 250 step:@"the sheet is under the cover"
              detail:[NSString stringWithFormat:@"sheet %@, the cover's room %@", NSStringFromCGRect(sheet), NSStringFromCGRect(area)]];
        rows(@"the cover up", @[@0, @1, @1, @2]);
        NSLog(@"[harness] customize: screenshot the sheet now");
    });
    after(4, ^{
        NSArray<SGModRow *> *look = SGRPlayerCoverRows(nil);
        look[0].setSegmentIndex(1);
        look[1].setNumber(80);
    });
    after(5, ^{
        cover(@"square and at 80 %", 0, 0.8);
        NSIndexPath *backgrounds = [NSIndexPath indexPathForRow:0 inSection:2];
        [table() scrollToRowAtIndexPath:backgrounds atScrollPosition:UITableViewScrollPositionTop animated:NO];
        [table() layoutIfNeeded];
        for (UIControl *card in firstOfClass([table() cellForRowAtIndexPath:backgrounds], @"SGPictureStrip").subviews) {
            if ([card isKindOfClass:UIControl.class] && card.tag == SGRPlayerBackgroundPhoto) [card sendActionsForControlEvents:UIControlEventTouchUpInside];
        }
        [self expect:SGRPlayerBackground() == SGRPlayerBackgroundFluid step:@"Photo with none picked waits for the picker"
              detail:SGRPlayerBackgroundNames()[(NSUInteger)SGRPlayerBackground()]];
        if (sgr_harnessPhotoPicked) sgr_harnessPhotoPicked();
    });
    after(6, ^{
        [self expect:SGRPlayerBackground() == SGRPlayerBackgroundPhoto step:@"and is on once one is picked"
              detail:SGRPlayerBackgroundNames()[(NSUInteger)SGRPlayerBackground()]];
        rows(@"Photo", @[@0, @1, @2, @2]);
        sgr_harnessStyled = YES;
    });
    after(8, ^{
        rows(@"under a style", @[@0, @2, @0, @0]);
        SGRPlayerToggleLyrics();
    });
    after(10, ^{
        rows(@"the lyrics up", @[@1, @0, @2, @0]);
        NSLog(@"[harness] customize: screenshot the lyrics' rows now");
    });
    after(12, ^{
        sgr_harnessStyled = NO;
        SGRPlayerToggleLyrics();
    });
    after(14, ^{
        rows(@"the cover back", @[@0, @1, @2, @2]);
        cover(@"as it was left", 0, 0.8);
        SGRPlayerCoverRows(nil)[0].setSegmentIndex(2);
        [(SGModPage *)nav.topViewController refreshVisibility];
    });
    after(15, ^{
        // The picture takes the card's place, and the row that brings the card back stays; a size it has none.
        rows(@"at full width, no size to set", @[@0, @1, @2, @1]);
        [table() scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:3] atScrollPosition:UITableViewScrollPositionBottom animated:NO];
        NSLog(@"[harness] customize: screenshot the cover's row now");
    });
    after(17, ^{
        [nav dismissViewControllerAnimated:NO completion:nil];
        NSLog(@"[harness] customize checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks, self->_failures ? @"FAIL" : @"PASS");
    });
}

#pragma mark - the cover at full width

// Cover shape at Full width: where the cover stands, what it gives way to, and that it adds nothing that moves.
- (void)runFillChecks {
    UIImage *busy = poster(@"busy"), *white = poster(@"white"), *dark = poster(@"dark");
    UIImage *(^shown)(void) = ^{
        CGImageRef picture = (__bridge CGImageRef)((CALayer *)[motionView() valueForKey:@"_still"]).contents;
        return picture ? [UIImage imageWithCGImage:picture] : nil;
    };
    // What the picture server sends is another UIImage of the same pixels, so they are told apart by their middle.
    BOOL (^shows)(UIImage *) = ^BOOL(UIImage *want) {
        return shown() && near(bottomOf(shown().CGImage).CGColor, bottomOf(want.CGImage));
    };
    CALayer *(^picture)(void) = ^{ return ((UIView *)[motionView() valueForKey:@"_picture"]).layer; };
    NSString *(^now)(void) = ^{
        return [NSString stringWithFormat:@"picture %@ at %@, alpha %.2f, the card %@", motionView() ? @"in" : @"out", NSStringFromCGRect(motionView().frame),
                picture().opacity, self->_covers.layer.mask ? @"hidden" : @"shown"];
    };
    BOOL (^fills)(void) = ^BOOL { return motionView() && self->_covers.layer.mask && picture().opacity == 1; };
    BOOL (^card)(void) = ^BOOL { return !motionView() && !self->_covers.layer.mask; };
    void (^play)(NSString *, NSString *, UIImage *, NSTimeInterval) = ^(NSString *uri, NSString *image, UIImage *cover, NSTimeInterval late) {
        serve(imageURI(image), cover, late, NO);
        [self playTrack:uri image:imageURI(image)];
    };
    UIView *surface = [UIView new];
    __block id video;
    __block UIView *before;
    __block CGFloat tall;

    after(1.5, ^{
        CGRect frame = motionView().frame, area = SGRPlayerArtworkAreaIn(SGRPlayerField());
        CGFloat width = self.window.bounds.size.width;
        CALayer *still = [motionView() valueForKey:@"_still"];
        tall = frame.size.height;
        [self expect:fills() && CGPointEqualToPoint(frame.origin, CGPointZero) && frame.size.width == width && frame.size.height > width
                     && CGRectGetMaxY(frame) <= CGRectGetMaxY(area) + 1 step:@"edge to edge from the top, down to the title"
              detail:[NSString stringWithFormat:@"%@, the cover's room ends at %.0f", now(), CGRectGetMaxY(area)]];
        [self expect:[still.contentsGravity isEqualToString:kCAGravityResizeAspectFill] && still.masksToBounds && still.cornerRadius == 0
                step:@"cut at its sides, not stretched" detail:still.contentsGravity];
        NSArray *fade = ((CAGradientLayer *)still.mask).colors;
        [self expect:fade.count > 3 && stopAlpha((CAGradientLayer *)still.mask, 0) == 1 && stopAlpha((CAGradientLayer *)still.mask, fade.count - 1) == 0
                     && [motionView() valueForKey:@"_seamBlur"] && ![(UIVisualEffectView *)[motionView() valueForKey:@"_seamBlur"] effect]
                     && ((CALayer *)[motionView() valueForKey:@"_foot"]).hidden step:@"faded into the field, with no color or blur over that" detail:now()];
        [self expect:![motionView() valueForKey:@"_player"] && picture().shouldRasterize && !SGRPlayerField().covered && !SGRPlayerField().motionHeld
                step:@"no player, kept as one bitmap, and the field goes on"
              detail:[NSString stringWithFormat:@"field covered %d, held %d", SGRPlayerField().covered, SGRPlayerField().motionHeld]];
        SGRPlayerToggleLyrics();
    });
    after(3, ^{
        UIView *thumb = [lyricsOverlay(self->_host) valueForKey:@"thumb"];
        [self expect:motionView() && picture().opacity == 0 && thumb.alpha > 0.99 step:@"away behind the lyrics" detail:now()];
        SGRPlayerToggleLyrics();
    });
    after(4.5, ^{
        [self expect:fills() step:@"back after the lyrics" detail:now()];
        SGRHarnessSetTrack(@"spotify:track:harnessA", imageURI(@"aaaa"), YES);
    });
    after(5.2, ^{
        [self expect:fills() && motionView().frame.size.height == tall && CATransform3DIsIdentity(motionView().layer.transform)
                step:@"paused, it keeps its size" detail:now()];
        before = motionView();
        play(@"spotify:track:harnessB", @"bbbb", white, 0.1);
    });
    after(6.2, ^{
        CAGradientLayer *dim = [motionView() valueForKey:@"_dim"];
        [self expect:fills() && motionView() == before && shows(white) step:@"a skip crosses over in place" detail:now()];
        [self expect:dim.opacity > 0.5 && stopAlpha(dim, 0) == 1 && stopAlpha(dim, dim.colors.count - 1) == 0
                step:@"a white cover is dimmed at the top alone" detail:[NSString stringWithFormat:@"dim %.2f", dim.opacity]];
        SGRHarnessSetTrack(@"spotify:track:harnessB2", imageURI(@"bbbb"), NO);   // the next song of the album
    });
    after(7.2, ^{
        [self expect:fills() && motionView() == before && shows(white) step:@"the album's next song keeps it" detail:now()];
        play(@"spotify:track:harnessC", @"cccc", busy, 1.2);
    });
    after(7.4, ^{ [self expect:motionView() && shows(white) step:@"a late picture: the last one a moment longer" detail:now()]; });
    after(8.1, ^{ [self expect:card() step:@"then the card, never the last song's picture" detail:now()]; });
    after(9.2, ^{
        [self expect:fills() && shows(busy) step:@"and the picture once it is in" detail:now()];
        play(@"spotify:episode:harness", @"dddd", dark, 0.1);
    });
    after(10, ^{
        [self expect:card() step:@"an episode keeps the card" detail:now()];
        UIImage *coarse = [busy imageByPreparingThumbnailOfSize:CGSizeMake(120, 120)];
        play(@"spotify:track:harnessE", @"eeee", coarse, 0.1);
    });
    after(10.8, ^{
        [self expect:card() step:@"a picture too coarse keeps the card" detail:now()];
        [self showOnScreen:busy];   // Spotify's placeholder, for a song whose metadata names no picture
        SGRHarnessSetTrack(@"spotify:local:harness", nil, NO);
        [self->_covers setNeedsLayout];
    });
    after(12, ^{
        [self expect:card() step:@"a file with no cover keeps the card" detail:now()];
        play(@"spotify:track:harnessF", @"ffff", busy, 0.1);
    });
    after(13, ^{
        [self expect:fills() step:@"a song again" detail:now()];
        video = [NSClassFromString(@"_TtC22NowPlaying_ElementsKit14VideoElementUI") new];
        [surface.layer addSublayer:[CALayer layer]];
        [video videoSurfaceDidAttachVideo:surface];
    });
    after(13.8, ^{
        [self expect:card() step:@"a music video takes its place" detail:now()];
        [video videoSurfaceDidDetachVideo:surface];
    });
    after(14.6, ^{
        [self expect:fills() step:@"the video gone" detail:now()];
        id hold = nil;
        for (UIGestureRecognizer *recognizer in self->_tilt.gestureRecognizers) {
            if ([NSStringFromClass(recognizer.class) isEqualToString:@"SGRCoverHold"]) hold = recognizer;
        }
        [hold showBadge:YES on:self->_tilt];
        UIView *badge = [hold valueForKey:@"_badge"];
        [self expect:badge.window && ![badge isDescendantOfView:self->_covers] step:@"the hold's 2x is over the picture"
              detail:[NSString stringWithFormat:@"at %@", NSStringFromCGRect([badge convertRect:badge.bounds toView:nil])]];
        [hold showBadge:NO on:self->_tilt];
    });
    // Every background, the clip's among them for a song that has none.
    for (NSInteger kind = SGRPlayerBackgroundStill; kind <= SGRPlayerBackgroundPhoto; kind++) {
        after(15 + kind * 0.8, ^{ SGRPlayerMenuSetBackground(kind); });
        after(15.7 + kind * 0.8, ^{
            NSArray *over = SGRPlayerField().subviews;
            UIView *hills = firstOfClass(SGRPlayerField(), @"SGRVisualiserView");
            BOOL ordered = kind != SGRPlayerBackgroundVisualiser || (hills && [over indexOfObject:hills] > [over indexOfObject:motionView()]);
            [self expect:fills() && ordered && !SGRPlayerField().covered step:[@"over " stringByAppendingString:SGRPlayerBackgroundNames()[(NSUInteger)kind]] detail:now()];
        });
    }
    after(21, ^{
        SGSetInt(@"spotifyglass.redesign.player.coverShape", 1);
        SGRPlayerCoverLookChanged();
    });
    after(21.8, ^{
        [self expect:card() step:@"Square picked, the card at once" detail:now()];
        SGSetInt(@"spotifyglass.redesign.player.coverShape", 2);
        SGRPlayerCoverLookChanged();
    });
    after(22.6, ^{
        [self expect:fills() step:@"Full width picked, the picture at once" detail:now()];
        // An open iPhone Duo: a screen nearly as wide as it is tall.
        CGRect frame = self.window.frame;
        self.window.frame = CGRectMake(0, 0, frame.size.width, frame.size.width * 1.2);
        [self layOut];
        after(0.7, ^{
            [self expect:card() step:@"a player too wide keeps the card" detail:now()];
            self.window.frame = frame;
            [self layOut];
        });
    });
    after(24.2, ^{
        [self expect:fills() step:@"and tall again, the picture" detail:now()];
        if (!getenv("HARNESS_CANVAS_FILE")) return;
        SGRPlayerMenuSetBackground(SGRPlayerBackgroundAnimated);
        setenv("HARNESS_CANVAS", "https://canvas.harness/fill.mp4", 1);
        play(@"spotify:track:harnessG", @"abcd", white, 0.1);
    });
    after(26.5, ^{
        if (getenv("HARNESS_CANVAS_FILE")) {
            [self expect:SGRPlayerMotionShowing() && self->_covers.layer.mask && fieldCovered() step:@"a song with a clip shows the clip" detail:now()];
            unsetenv("HARNESS_CANVAS");
            play(@"spotify:track:harnessH", @"bcde", busy, 0.1);
        }
    });
    after(28.5, ^{
        if (getenv("HARNESS_CANVAS_FILE")) [self expect:!SGRPlayerMotionShowing() && fills() && shows(busy) step:@"the next without one its cover" detail:now()];
        SGRPlayerMenuSetBackground(SGRPlayerBackgroundFluid);
        play(@"spotify:track:harnessI", @"cdef", white, 0.1);
    });
    // Behind a closed player the album moves on: the same picture, which nothing announces.
    after(29.5, ^{
        [self->_plane removeFromSuperview];
        SGRHarnessSetTrack(@"spotify:track:harnessI2", imageURI(@"cdef"), NO);
    });
    after(30, ^{
        [self->_list insertSubview:self->_plane atIndex:0];
        [self layOut];
        [self expect:fills() && shows(white) step:@"opened again on the album's next song" detail:now()];
        // The bar's own small picture is read for the next song before the fetched one is in.
        before = motionView();
        self->_barCover.image = [busy imageByPreparingThumbnailOfSize:CGSizeMake(120, 120)];
        play(@"spotify:track:harnessJ", @"defa", busy, 0.25);
        [self->_bar viewDidLayoutSubviews];
    });
    after(30.15, ^{ [self expect:motionView() == before && fills() step:@"the bar's small picture does not end the wait" detail:now()]; });
    after(31, ^{
        [self expect:motionView() == before && fills() && shows(busy) step:@"and the cover crosses over" detail:now()];
        // An open Duo whose song changes while the player is closed.
        CGRect frame = self.window.frame;
        self.window.frame = CGRectMake(0, 0, frame.size.width, frame.size.width * 1.2);
        [self layOut];
        after(0.6, ^{
            [self->_plane removeFromSuperview];
            play(@"spotify:track:harnessK", @"efab", white, 0.05);
        });
        after(1.2, ^{
            [self->_list insertSubview:self->_plane atIndex:0];
            [self layOut];
        });
        after(1.9, ^{ [self expect:card() step:@"a wide player opened on another song keeps the card" detail:now()];
            self.window.frame = frame;
            [self layOut];
            play(@"spotify:track:harnessL", @"fabc", dark, 0.05);
        });
    });
    after(34.2, ^{
        // Light words on a dark cover, right behind the header's.
        CAGradientLayer *dim = [motionView() valueForKey:@"_dim"];
        [self expect:fills() && shows(dark) && dim.opacity > 0.4 step:@"light words behind the header are dimmed too"
              detail:[NSString stringWithFormat:@"dim %.2f", dim.opacity]];
        NSLog(@"[harness] fill checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks, self->_failures ? @"FAIL" : @"PASS");
    });
}

#pragma mark - the lines on their own

static UIView *lyricsOverlay(UIView *host) {
    for (UIView *view in host.subviews) {
        if ([NSStringFromClass(view.class) isEqualToString:@"SGRPlayerLyricsOverlay"]) return view;
    }
    return nil;
}

// The lyrics over a music video: its band and the small cover before the title go while they are up, the cover grown into
// the thumbnail with the title beside it, and both are back once they close. Then opened while the video is still coming back.
- (void)runVideoChecksWithCover:(UIView *)small title:(UIView *)title {
    UIView *host = _host, *list = _covers;
    CGRect before = [host convertRect:small.bounds fromView:small], band = [host convertRect:list.bounds fromView:list];
    CGFloat titleAt = CGRectGetMinX([host convertRect:title.bounds fromView:title]);
    void (^closed)(NSString *) = ^(NSString *step) {
        CGFloat at = CGRectGetMinX([host convertRect:title.bounds fromView:title]);
        [self expect:!lyricsOverlay(host) && list.alpha == 1 && small.alpha == 1 && at == titleAt step:step
              detail:[NSString stringWithFormat:@"video %.2f, small cover %.2f, title at %.0f", list.alpha, small.alpha, at]];
    };
    void (^open)(NSString *) = ^(NSString *step) {
        UIView *thumb = [lyricsOverlay(host) valueForKey:@"thumb"], *stage = [lyricsOverlay(host) valueForKey:@"stage"];
        CGRect frame = [host convertRect:thumb.bounds fromView:thumb], lines = [host convertRect:stage.bounds fromView:stage];
        CGFloat at = CGRectGetMinX([host convertRect:title.bounds fromView:title]);
        BOOL placed = fabs(frame.size.width - 72) < 0.1 && fabs(frame.size.height - 72) < 0.1 && fabs(CGRectGetMinX(frame) - CGRectGetMinX(before)) < 0.6
            && fabs(CGRectGetMinY(frame) - CGRectGetMinY(band) - 8) < 0.6;
        [self expect:placed && at == CGRectGetMinX(before) + 72 + 11 && list.alpha == 0 && small.alpha == 0 && stage.alpha == 1 && CGRectGetMinY(lines) > CGRectGetMaxY(frame) step:step
              detail:[NSString stringWithFormat:@"thumbnail %@, title at %.0f, lines %@, video %.2f, small cover %.2f", NSStringFromCGRect(frame), at,
                      NSStringFromCGRect(lines), list.alpha, small.alpha]];
    };
    after(2, ^{ closed(@"closed"); SGRPlayerToggleLyrics(); });
    after(4, ^{ open(@"open"); SGRPlayerToggleLyrics(); });
    after(6, ^{ closed(@"closed again"); SGRPlayerToggleLyrics(); });
    after(7, ^{ SGRPlayerToggleLyrics(); });
    after(7.2, ^{ SGRPlayerToggleLyrics(); });
    after(9, ^{
        open(@"opened as it came back");
        NSLog(@"[harness] video checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks, self->_failures ? @"FAIL" : @"PASS");
    });
}

// A music video's player, made by Spotify as high as its parts, takes the screen's height each time one comes on: the
// second time too, after a song in the same view, with new parts and constraints as Spotify makes them.
- (void)runHeightChecks {
    CGFloat width = 402, height = 874;
    UIView *list = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, height)];
    list.accessibilityIdentifier = @"scrolling_npv_collection_view_accessibility_identifier";
    UIView *item = [[_TtC12Element_List21SupplementaryItemView alloc] initWithFrame:list.bounds], *host = [UIView new];
    host.accessibilityIdentifier = @"SPTNowPlayingView";
    [_host.window insertSubview:list atIndex:0];
    [list addSubview:item];
    [item addSubview:host];
    host.frame = item.bounds;
    host.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    for (NSString *step in @[@"a video", @"a song after it", @"a second video"]) {
        BOOL video = [step hasSuffix:@"video"];
        SGRHarnessSetTrack([@"spotify:track:" stringByAppendingString:[step stringByReplacingOccurrencesOfString:@" " withString:@""]], nil, YES);
        for (UIView *old in host.subviews.copy) [old removeFromSuperview];
        UIView *content = [UIView new];
        UIStackView *units = [UIStackView new];
        for (UIView *part in @[content, units]) {
            part.translatesAutoresizingMaskIntoConstraints = NO;
            [host addSubview:part];
            [NSLayoutConstraint activateConstraints:@[[part.leadingAnchor constraintEqualToAnchor:host.leadingAnchor], [part.trailingAnchor constraintEqualToAnchor:host.trailingAnchor]]];
        }
        [NSLayoutConstraint activateConstraints:@[[content.topAnchor constraintEqualToAnchor:host.topAnchor constant:110], [units.heightAnchor constraintEqualToConstant:309]]];
        if (video) {
            NSLayoutConstraint *shape = [content.heightAnchor constraintEqualToAnchor:content.widthAnchor multiplier:9 / 16.0];
            [NSLayoutConstraint activateConstraints:@[shape, [content.bottomAnchor constraintEqualToAnchor:units.topAnchor], [units.bottomAnchor constraintEqualToAnchor:host.bottomAnchor constant:-16]]];
        } else {
            [NSLayoutConstraint activateConstraints:@[[content.heightAnchor constraintEqualToConstant:394], [units.topAnchor constraintEqualToAnchor:content.bottomAnchor]]];
        }
        item.frame = CGRectMake(0, 0, width, video ? 661 : height);
        [item setNeedsLayout];
        [list layoutIfNeeded];
        CGFloat top = CGRectGetMinY([list convertRect:units.bounds fromView:units]);
        [self expect:item.bounds.size.height == height && fabs(top - 504) < 1 && fabs(content.bounds.size.height - 394) < 1 step:step
              detail:[NSString stringWithFormat:@"player %.0f high, units at %.0f, content %.0f high", item.bounds.size.height, top, content.bounds.size.height]];
    }
    NSLog(@"[harness] height checks: %lu of %lu right -- %@", (unsigned long)(_checks - _failures), (unsigned long)_checks, _failures ? @"FAIL" : @"PASS");
}

// Whether a tap somewhere from `top` to `bottom`, in the player, would seek.
static BOOL seeksBetween(SGRKaraokeView *lyrics, UIView *host, CGFloat top, CGFloat bottom) {
    for (CGFloat y = top + 1; y < bottom; y += 4) {
        if ([lyrics tapSeeksAt:[lyrics convertPoint:CGPointMake(CGRectGetMidX(host.bounds), y) fromView:host]]) return YES;
    }
    return NO;
}

// The lyrics up and left alone past the rest: everything but the lines fades, or with HARNESS_KEEP_TITLE=1 the controls
// under the title row alone. The lines grow into the room, still scroll, and seek only where they were; a tap elsewhere
// brings the controls back and is not a seek, a scroll hides them again, and the thumbnail closes the lyrics once back.
- (void)runImmersiveChecks {
    __block NSUInteger right = 0, checks = 0;
    void (^check)(NSString *, BOOL, NSString *) = ^(NSString *step, BOOL ok, NSString *detail) {
        checks++;
        if (ok) right++;
        NSLog(@"[harness] immersive %@: %@ -- %@", step, detail, ok ? @"ok" : @"WRONG");
    };
    UIView *host = _host;
    BOOL keeps = getenv("HARNESS_KEEP_TITLE") != NULL;
    [NSUserDefaults.standardUserDefaults setInteger:keeps ? SGRLyricsHideControls : SGRLyricsHideAll forKey:SGRKeyLyricsAutoHide];
    UIView *header = _units[0].view, *info = _units[1].view, *duration = _units[2].view, *playback = _units[4].view, *footer = _units[5].view;
    UIGestureRecognizer *wake = nil;
    for (UIGestureRecognizer *recognizer in host.gestureRecognizers) {
        if ([NSStringFromClass(recognizer.class) isEqualToString:@"SGRPlayerWake"]) wake = recognizer;
    }
    __block CGRect withControls = CGRectNull;
    UIView *(^stage)(void) = ^UIView *{ return [lyricsOverlay(host) valueForKey:@"stage"]; };
    SGRKaraokeView *(^lines)(void) = ^SGRKaraokeView *{ return [lyricsOverlay(host) valueForKey:@"lyrics"]; };
    // Everything in the bottom stack but the title row and the chips: the volume row too, where there is one.
    NSMutableArray<UIView *> *lower = [NSMutableArray array];
    for (UIView *view in info.superview.subviews) {
        if (view != info && view != self->_units[3].view) [lower addObject:view];
    }
    BOOL (^lowerHidden)(void) = ^BOOL { for (UIView *v in lower) if (v.alpha != 0) return NO; return lower.count >= 3; };
    BOOL (^linesSeek)(void) = ^BOOL { return seeksBetween(lines(), host, 0, CGRectGetMaxY(host.bounds)); };
    BOOL (^lowerShown)(void) = ^BOOL { for (UIView *v in lower) if (v.alpha != 1) return NO; return lower.count >= 3; };

    after(1.5, ^{ SGRPlayerToggleLyrics(); });
    after(3, ^{
        withControls = [host convertRect:stage().bounds fromView:stage()];
        check(@"open, with the controls", SGRPlayerLyricsOpen() && lowerShown() && !wake.enabled && linesSeek(),
              [NSString stringWithFormat:@"lines %@, wake %d, lines seek %d", NSStringFromCGRect(withControls), wake.enabled, linesSeek()]);
    });
    // kRest is 4 s from the open.
    after(7, ^{
        UIView *thumb = [lyricsOverlay(host) valueForKey:@"thumb"];
        check(keeps ? @"only the controls under the lines fade" : @"all but the lines fades", lowerHidden() && info.alpha == keeps && thumb.alpha == keeps && header.alpha == keeps,
              [NSString stringWithFormat:@"%lu views under the title row %@, progress %.0f, buttons %.0f, footer %.0f, title row %.0f, thumbnail %.0f, header %.0f",
               (unsigned long)lower.count, lowerHidden() ? @"faded" : @"not all faded", duration.alpha, playback.alpha, footer.alpha, info.alpha, thumb.alpha, header.alpha]);
        CGRect alone = [host convertRect:stage().bounds fromView:stage()];
        CGRect safe = UIEdgeInsetsInsetRect(host.bounds, host.safeAreaInsets);
        check(keeps ? @"the lines grow down only" : @"the lines grow up and down", (keeps ? CGRectGetMinY(alone) == CGRectGetMinY(withControls)
              : CGRectGetMinY(alone) < CGRectGetMinY(withControls) && CGRectGetMinY(alone) >= CGRectGetMinY(safe)) && CGRectGetMaxY(alone) > CGRectGetMaxY(withControls)
              && CGRectGetMaxY(alone) <= CGRectGetMaxY(safe),
              [NSString stringWithFormat:@"%@ from %@, safe area to %.0f", NSStringFromCGRect(alone), NSStringFromCGRect(withControls), CGRectGetMaxY(safe)]);
        // Where the buttons were, the lines now take the touch: a drag scrolls them.
        CGPoint onButtons = [host convertPoint:CGPointMake(CGRectGetMidX(playback.bounds), CGRectGetMidY(playback.bounds)) fromView:playback];
        UIView *hit = [host hitTest:onButtons withEvent:nil];
        check(@"a touch on the lines lands on them", [hit isDescendantOfView:lines()],
              [NSString stringWithFormat:@"%@", NSStringFromClass(hit.class)]);
        CGPoint onThumb = [host convertPoint:CGPointMake(CGRectGetMidX(thumb.bounds), CGRectGetMidY(thumb.bounds)) fromView:thumb];
        UIView *thumbHit = [host hitTest:onThumb withEvent:nil];
        check(keeps ? @"the thumbnail takes its touch" : @"the faded thumbnail takes no touch", [thumbHit isDescendantOfView:thumb] == keeps, NSStringFromClass(thumbHit.class));
        BOOL inside = seeksBetween(lines(), host, CGRectGetMinY(withControls), CGRectGetMaxY(withControls));
        BOOL outside = seeksBetween(lines(), host, 0, CGRectGetMinY(withControls)) || seeksBetween(lines(), host, CGRectGetMaxY(withControls), CGRectGetMaxY(host.bounds));
        check(@"a tap wakes, and seeks only where the lines were", wake.enabled && inside && !outside,
              [NSString stringWithFormat:@"wake %d, lines seek there %d, elsewhere %d", wake.enabled, inside, outside]);
        NSLog(@"[harness] immersive: screenshot alone now");
    });
    after(8, ^{
        [wake sgr_woke];
        // Off still for the rest of this turn of the run loop, which the tap that woke is part of.
        check(@"the waking tap does not seek", lowerShown() && !linesSeek(),
              [NSString stringWithFormat:@"controls %.0f, lines seek %d", duration.alpha, linesSeek()]);
    });
    after(8.5, ^{
        check(@"woken", lowerShown() && !wake.enabled && linesSeek(),
              [NSString stringWithFormat:@"controls %.0f, wake %d, lines seek %d", duration.alpha, wake.enabled, linesSeek()]);
        // A scroll through the lines leaves them alone at once.
        lines().browsingBegan(YES);
        check(@"a scroll hides the controls", lowerHidden() && wake.enabled, [NSString stringWithFormat:@"controls %.0f", duration.alpha]);
    });
    after(9.5, ^{
        [lyricsOverlay(host) sgr_thumbTapped];
        check(@"while alone the thumbnail closes nothing", SGRPlayerLyricsOpen() && lowerHidden(),
              [NSString stringWithFormat:@"lyrics %@, controls %.0f", SGRPlayerLyricsOpen() ? @"up" : @"down", duration.alpha]);
        [wake sgr_woke];
        [lyricsOverlay(host) sgr_thumbTapped];
        check(@"woken, it closes the lyrics", !SGRPlayerLyricsOpen() && lowerShown() && !wake.enabled,
              [NSString stringWithFormat:@"lyrics %@, controls %.0f", SGRPlayerLyricsOpen() ? @"up" : @"down", duration.alpha]);
        // Closing them once made a second lyrics button in the player's corner, and the footer's was no longer followed.
        NSUInteger strays = 0;
        for (UIView *view in lyricsOverlay(host).superview.subviews) strays += [view isKindOfClass:SGRGlyphButton.class];
        BOOL footers = [SGRPlayerLyricsGlyph() isDescendantOfView:footer];
        check(@"the footer's lyrics button stays the only one", lyricsOverlay(host).superview && !strays && footers,
              [NSString stringWithFormat:@"%lu beside the overlay, the followed one %@ the footer", (unsigned long)strays, footers ? @"in" : @"outside"]);
    });
    // A sheet over the player keeps the controls up past the rest, and the clock runs again behind it, so
    // they fade within a rest of the sheet going.
    after(11.5, ^{ SGRPlayerToggleLyrics(); });
    __block UIViewController *sheet = nil;
    after(12, ^{
        sheet = [UIViewController new];
        sheet.view.backgroundColor = UIColor.darkGrayColor;
        [self.window.rootViewController presentViewController:sheet animated:NO completion:nil];
    });
    after(17, ^{
        check(@"a sheet keeps the controls up", SGRPlayerLyricsOpen() && lowerShown(), [NSString stringWithFormat:@"controls %.0f", duration.alpha]);
        [sheet dismissViewControllerAnimated:NO completion:nil];
    });
    after(22, ^{
        check(@"they fade once the sheet has gone", lowerHidden(), [NSString stringWithFormat:@"controls %.0f", duration.alpha]);
        // Sing's mic stays with the lines on their own, and takes its own touch.
        UIView *mic = nil;
        for (UIView *view in lines().subviews) {
            if ([NSStringFromClass(view.class) isEqualToString:@"SGRSingButton"]) mic = view;
        }
        CGPoint onMic = [host convertPoint:CGPointMake(CGRectGetMidX(mic.bounds), CGRectGetMidY(mic.bounds)) fromView:mic];
        UIView *hit = [host hitTest:onMic withEvent:nil];
        CGRect drawn = [host convertRect:mic.bounds fromView:mic];
        check(@"the mic stays and takes its touch", mic && ![[mic valueForKey:@"tucked"] boolValue] && mic.userInteractionEnabled && [hit isDescendantOfView:mic]
              && CGRectGetMaxY(drawn) > CGRectGetMaxY(withControls),
              [NSString stringWithFormat:@"mic %@ at %@, hit %@", mic ? @"there" : @"missing", NSStringFromCGRect(drawn), NSStringFromClass(hit.class)]);
        NSLog(@"[harness] immersive: screenshot the mic alone now");
    });
    after(28, ^{ [wake sgr_woke]; });
    // A finger held on the player (Sing's slider) holds the clock, and lifting it starts the clock over.
    __block UIGestureRecognizer *watcher = nil;
    after(28.5, ^{
        for (UIGestureRecognizer *recognizer in host.gestureRecognizers) {
            if ([NSStringFromClass(recognizer.class) isEqualToString:@"SGRPlayerTouchWatcher"]) watcher = recognizer;
        }
        [watcher touchesBegan:[NSSet set] withEvent:[UIEvent new]];
    });
    after(34, ^{
        check(@"a finger held keeps the controls up", watcher && lowerShown(), [NSString stringWithFormat:@"controls %.0f", duration.alpha]);
        [watcher reset];
    });
    after(39, ^{
        check(@"lifted, the clock runs out", lowerHidden(), [NSString stringWithFormat:@"controls %.0f", duration.alpha]);
    });
    after(40, ^{
        NSLog(@"[harness] immersive checks: %lu of %lu right -- %@", (unsigned long)right, (unsigned long)checks, right == checks ? @"PASS" : @"FAIL");
    });
}

#pragma mark - tap to seek

// The tap around the progress bar (PlayerControls.x): where it lands, what it maps to, and how it seeks. The
// slider is the mock's, given Spotify's identifier, with the two times beside it. A tap is the recognizer's
// action with its starting point set, since the harness cannot make a touch.
- (void)runSeekChecks {
    __block NSUInteger right = 0, checks = 0;
    void (^check)(NSString *, BOOL, NSString *) = ^(NSString *step, BOOL ok, NSString *detail) {
        checks++;
        if (ok) right++;
        NSLog(@"[harness] seek %@: %@ -- %@", step, detail, ok ? @"ok" : @"WRONG");
    };
    UIViewController *durationUnit = _units[2];
    UIView *unit = durationUnit.view;
    CGFloat W = unit.bounds.size.width;
    UISlider *slider = [[_TtCO17NowPlaying_ECMKit11ProgressBar6Slider alloc] initWithFrame:CGRectMake(24, 2, W - 48, 14)];
    slider.accessibilityIdentifier = @"SPTNowPlayingSliderV2";
    slider.value = 0.22;
    [unit addSubview:slider];
    UILabel *taken = [[UILabel alloc] initWithFrame:CGRectMake(24, 20, 44, 16)];
    taken.accessibilityIdentifier = @"now-playing-time-take-label";
    UILabel *remaining = [[UILabel alloc] initWithFrame:CGRectMake(W - 24 - 44, 20, 44, 16)];
    remaining.accessibilityIdentifier = @"now-playing-time-remaning-label";
    [unit addSubview:taken];
    [unit addSubview:remaining];
    [durationUnit viewDidLayoutSubviews];
    [SGPlayerState() setValue:@200 forKey:@"duration"];

    UIGestureRecognizer *tap = nil;
    for (UIGestureRecognizer *recognizer in unit.gestureRecognizers) {
        if ([NSStringFromClass(recognizer.class) isEqualToString:@"SGRSeekTap"]) tap = recognizer;
    }
    CGRect bar = slider.frame;
    CGRect thumb = [unit convertRect:[slider thumbRectForBounds:slider.bounds trackRect:[slider trackRectForBounds:slider.bounds] value:slider.value] fromView:slider];
    check(@"on the duration unit", tap != nil, tap ? @"a recognizer there" : @"none");
    check(@"under the bar", SGRSeekTapLands(unit, slider, CGPointMake(W / 2, CGRectGetMaxY(bar) + 12)), @"12pt below the bar");
    check(@"past the ends", SGRSeekTapLands(unit, slider, CGPointMake(CGRectGetMinX(bar) - 10, 8)) && SGRSeekTapLands(unit, slider, CGPointMake(CGRectGetMaxX(bar) + 10, 8))
          && !SGRSeekTapLands(unit, slider, CGPointMake(CGRectGetMinX(bar) - 20, 8)), @"10pt past either end, not 20");
    check(@"not on the thumb", !SGRSeekTapLands(unit, slider, CGPointMake(CGRectGetMidX(thumb), CGRectGetMidY(thumb))), NSStringFromCGRect(thumb));
    check(@"not on the times", !SGRSeekTapLands(unit, slider, taken.center) && !SGRSeekTapLands(unit, slider, remaining.center), @"either time");
    CGFloat end = SGRSeekShareAt(slider, CGPointMake(slider.bounds.size.width - 1, 7)), start = SGRSeekShareAt(slider, CGPointMake(1, 7));
    CGFloat middle = SGRSeekShareAt(slider, CGPointMake(slider.bounds.size.width / 2, 7));
    check(@"the ends are the song's", end == 1 && start == 0 && fabs(middle - 0.5) < 0.001,
          [NSString stringWithFormat:@"start %.3f, middle %.3f, end %.3f", start, middle, end]);

    // A tap at three quarters of the thumb's travel, played to the slider as a drag.
    NSMutableArray<NSNumber *> *events = [NSMutableArray array];
    __block BOOL answers = NO;
    for (NSNumber *event in @[@(UIControlEventTouchDown), @(UIControlEventValueChanged), @(UIControlEventTouchUpInside)]) {
        [slider addAction:[UIAction actionWithHandler:^(UIAction *action) {
            [events addObject:event];
            if (answers && event.unsignedIntegerValue == UIControlEventTouchUpInside) SGKaraokeSeek((NSInteger)(slider.value * 200000));
        }] forControlEvents:event.unsignedIntegerValue];
    }
    CGFloat from = CGRectGetMidX([slider thumbRectForBounds:slider.bounds trackRect:[slider trackRectForBounds:slider.bounds] value:0]);
    CGFloat to = CGRectGetMidX([slider thumbRectForBounds:slider.bounds trackRect:[slider trackRectForBounds:slider.bounds] value:1]);
    void (^tapAt)(CGFloat) = ^(CGFloat share) {
        CGPoint point = [unit convertPoint:CGPointMake(from + share * (to - from), 7) fromView:slider];
        [tap setValue:[NSValue valueWithCGPoint:point] forKey:@"start"];
        ((void (*)(id, SEL))objc_msgSend)(tap, NSSelectorFromString(@"sgr_seek"));
    };
    tapAt(0.75);
    NSArray *drag = @[@(UIControlEventTouchDown), @(UIControlEventValueChanged), @(UIControlEventTouchUpInside)];
    check(@"played as a drag", [events isEqualToArray:drag] && fabs(slider.value - 0.75) < 0.001 && slider.isTracking,
          [NSString stringWithFormat:@"%lu events, value %.3f, tracking %d", (unsigned long)events.count, slider.value, slider.isTracking]);
    // Nothing seeked for it: after a second the tap seeks directly, and the slider lets go.
    after(1.3, ^{
        NSInteger at = SGKaraokePositionMs();
        check(@"a drag that did not seek is seeked", labs(at - 150000) < 1000 && !slider.isTracking,
              [NSString stringWithFormat:@"at %ld ms, tracking %d", (long)at, slider.isTracking]);
        // Spotify seeking for the drag: the slider lets go as the position arrives.
        answers = YES;
        tapAt(0.3);
        NSInteger now = SGKaraokePositionMs();
        check(@"the slider lets go once the position is there", labs(now - 60000) < 1000 && !slider.isTracking,
              [NSString stringWithFormat:@"at %ld ms, tracking %d", (long)now, slider.isTracking]);
    });
    after(2.6, ^{
        NSLog(@"[harness] seek checks: %lu of %lu right -- %@", (unsigned long)right, (unsigned long)checks, right == checks ? @"PASS" : @"FAIL");
    });
}

// The grabber and the ⋯ of the title row (PlayerHeader.x), by a finger's touches: what each reaches and which of Spotify's
// buttons, both at alpha 0, it fires.
- (void)spotifyCloses { _closes++; }
- (void)spotifyMenus { _mores++; }

- (void)runHeaderChecks {
    __block NSUInteger right = 0, checks = 0;
    void (^check)(NSString *, BOOL, NSString *) = ^(NSString *step, BOOL ok, NSString *detail) {
        checks++;
        if (ok) right++;
        NSLog(@"[harness] header %@: %@ -- %@", step, detail, ok ? @"ok" : @"WRONG");
    };
    UIWindow *window = self.window;
    UIView *(^find)(NSString *) = ^UIView *(NSString *name) { return SGFirstView(window, ^BOOL(UIView *v) { return [v.accessibilityIdentifier isEqualToString:name]; }); };
    CGRect (^onScreen)(UIView *) = ^CGRect(UIView *view) { return [view convertRect:view.bounds toView:nil]; };
    CGPoint (^middle)(UIView *) = ^CGPoint(UIView *view) { CGRect f = onScreen(view); return CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)); };
    UIControl *arrow = (UIControl *)find(@"now-playing-minimize-button"), *menu = (UIControl *)find(@"Context menu");
    [arrow addTarget:self action:@selector(spotifyCloses) forControlEvents:UIControlEventTouchUpInside];
    [menu addTarget:self action:@selector(spotifyMenus) forControlEvents:UIControlEventTouchUpInside];
    UIView *header = _units.firstObject.view, *add = find(@"Components.UI.AddToButton"), *title = find(@"now-playing-title-label");

    after(2, ^{
        UIView *bar = find(@"vitrine-player-grabber"), *more = find(@"vitrine-player-more");
        check(@"spotify's", arrow.alpha == 0 && !arrow.hidden && menu.alpha == 0 && !menu.hidden, @"the arrow and the corner's ⋯ at alpha 0, neither hidden");
        CGRect at = onScreen(bar);
        check(@"grabber", at.size.width == 60 && at.size.height == 4 && fabs(CGRectGetMidX(at) - window.bounds.size.width / 2) < 1, NSStringFromCGRect(at));
        UIView *touch = [window hitTest:middle(bar) withEvent:nil];
        check(@"grabber", touch.bounds.size.height >= 44 && touch.bounds.size.width >= 44 && ![touch isKindOfClass:UIControl.class],
              [NSString stringWithFormat:@"a touch on it lands on a %@ %.0fx%.0f, no control", touch.class, touch.bounds.size.width, touch.bounds.size.height]);
        CGPoint name = CGPointMake(CGRectGetMidX(at), CGRectGetMinY(onScreen(header)) + 30);
        check(@"name", [window hitTest:name withEvent:nil] != touch, @"a touch on the name under it is not the grabber's");
        SGHarnessTap(window, middle(bar));

        CGRect row = onScreen(add.superview), a = onScreen(add), m = onScreen(more), t = onScreen(title);
        check(@"row", CGRectGetMaxX(t) <= CGRectGetMinX(a) && CGRectGetMaxX(a) <= CGRectGetMinX(m) && CGRectGetMidX(m) < CGRectGetMaxX(row),
              [NSString stringWithFormat:@"the title ends at %.1f, add is %.1f to %.1f, the ⋯ %.1f to %.1f", CGRectGetMaxX(t), CGRectGetMinX(a), CGRectGetMaxX(a), CGRectGetMinX(m), CGRectGetMaxX(m)]);
        check(@"row", m.size.width >= 44 && m.size.height >= 44 && fabs(CGRectGetMidY(m) - CGRectGetMidY(a)) < 1, @"the ⋯ takes 44 pt, level with add");
    });
    after(2.6, ^{
        check(@"grabber", self->_closes == 1, [NSString stringWithFormat:@"a tap on it pressed the arrow %lu times", (unsigned long)self->_closes]);
        SGHarnessTap(window, middle(find(@"vitrine-player-more")));
    });
    after(3.2, ^{
        check(@"more", self->_mores == 1, [NSString stringWithFormat:@"a tap on it pressed Spotify's ⋯ %lu times", (unsigned long)self->_mores]);
        [self->_units.lastObject accessibilityPerformEscape];
        check(@"escape", self->_closes == 2, @"VoiceOver's escape pressed the arrow");
        UIView *touch = [window hitTest:middle(find(@"vitrine-player-grabber")) withEvent:nil];
        header.alpha = 0;
        check(@"faded", [window hitTest:middle(find(@"vitrine-player-grabber")) withEvent:nil] != touch, @"with the header faded the grabber takes no touch");
        header.alpha = 1;
        SGRPlayerToggleLyrics();
    });
    after(5, ^{
        UIView *more = find(@"vitrine-player-more");
        CGFloat end = CGRectGetMaxX(onScreen(title.subviews.lastObject));
        check(@"lyrics", SGRPlayerLyricsOpen(), @"the lyrics are open");
        check(@"lyrics", [window hitTest:middle(more) withEvent:nil] == more && [window hitTest:middle(add) withEvent:nil] == add, @"over the lyrics add and the ⋯ still take their touches");
        check(@"lyrics", end <= CGRectGetMinX(onScreen(add)), [NSString stringWithFormat:@"the title ends at %.1f, before add at %.1f", end, CGRectGetMinX(onScreen(add))]);
        add.hidden = YES;   // an ad, an episode with nothing to add
        [self->_units[1].view setNeedsLayout];
        [self->_units[1].view layoutIfNeeded];
    });
    after(5.6, ^{
        UIView *more = find(@"vitrine-player-more");
        CGFloat end = CGRectGetMaxX(onScreen(title.subviews.lastObject));
        check(@"no add", end <= CGRectGetMinX(onScreen(more)), [NSString stringWithFormat:@"with no add button the title ends at %.1f, before the ⋯ at %.1f", end, CGRectGetMinX(onScreen(more))]);
        add.hidden = NO;
        SGRPlayerToggleLyrics();
        // Spotify takes the header's row out and puts it back on top; a wider player lays the title row out anew.
        UIView *player = header.superview;
        [header removeFromSuperview];
        [player addSubview:header];
        [self->_units.firstObject viewDidLayoutSubviews];
        check(@"put back", [NSStringFromClass([window hitTest:middle(find(@"vitrine-player-grabber")) withEvent:nil].class) isEqualToString:@"SGRPlayerGrabberTouch"], @"the grabber takes its touch over a header put back on top");
        UIView *info = self->_units[1].view, *outer = info.subviews.firstObject;
        outer.frame = CGRectInset(outer.frame, 20, 0);
        [outer addConstraint:[outer.subviews.firstObject.widthAnchor constraintEqualToAnchor:outer.widthAnchor]];
        outer.subviews.firstObject.translatesAutoresizingMaskIntoConstraints = NO;
        [self->_units[1] viewDidLayoutSubviews];
        UIView *row = add.superview;
        CGFloat inset = CGRectGetMaxX(onScreen(row)) - CGRectGetMidX(onScreen(more));
        check(@"narrower", fabs(inset - 21) < 0.5, [NSString stringWithFormat:@"after one pass the ⋯ is %.1f from the end of the row, %.0f wide", inset, row.bounds.size.width]);
        NSLog(@"[harness] header checks: %lu of %lu right -- %@", (unsigned long)right, (unsigned long)checks, right == checks && checks == 16 ? @"PASS" : @"FAIL");
    });
}

// The DJ's name in the header (DJLabels.x, moved by PlayerHeader.x), with HARNESS_DJ=1 and a HARNESS_REASON too long for a line.
// The DJ speaks before a song (PlayerVoice.h) with the lyrics open: they go, and come back with the song, unless the listener
// did something with the player meanwhile.
- (void)runVoiceChecks:(UIViewController *)player {
    __block NSUInteger songs = 0;
    void (^voice)(BOOL) = ^(BOOL speaks) {
        SGPlayerSetVoice(speaks);
        if (speaks) songs++;
        SGRHarnessSetTrack([NSString stringWithFormat:@"spotify:track:voice%lu", (unsigned long)songs], nil, NO);
    };
    __block double at = 2;
    void (^talk)(NSString *, BOOL, BOOL, dispatch_block_t, dispatch_block_t) = ^(NSString *step, BOOL open, BOOL back, dispatch_block_t during, dispatch_block_t afterwards) {
        after(at, ^{ if (SGRPlayerLyricsOpen() != open) SGRPlayerToggleLyrics(); });
        after(at + 1, ^{
            voice(YES);
            BOOL gone = !SGRPlayerLyricsOpen();
            if (during) during();
            after(1, ^{
                BOOL away = gone && !SGRPlayerLyricsOpen();
                voice(NO);
                after(1, ^{
                    [self expect:away && SGRPlayerLyricsOpen() == back step:step detail:[NSString stringWithFormat:@"%@ for the voice, %@ with the song", away ? @"away" : @"open", SGRPlayerLyricsOpen() ? @"open" : @"closed"]];
                    if (afterwards) afterwards();
                });
            });
        });
        at += 4.5;
    };
    talk(@"open lyrics", YES, YES, nil, nil);
    talk(@"closed lyrics", NO, NO, nil, nil);
    talk(@"a touch on the player", YES, NO, ^{ SGHarnessTap(self.window, CGPointMake(CGRectGetMidX(self.window.bounds), CGRectGetMaxY(self.window.bounds) - 20)); }, nil);
    talk(@"the player closed", YES, NO, ^{ [player viewWillDisappear:NO]; }, ^{ [player viewDidAppear:NO]; });
    talk(@"a sheet over the player", YES, NO, ^{ [self.window.rootViewController presentViewController:[UIViewController new] animated:NO completion:nil]; },
         ^{ [self.window.rootViewController dismissViewControllerAnimated:NO completion:nil]; });
    talk(@"two sentences", YES, YES, ^{ voice(NO); voice(YES); }, nil);
    // On its side the screen has the lines or the controls as the player says.
    talk(@"on its side", YES, YES, nil, ^{
        UIViewController *screen = landscapeScreen();
        [self expect:[[screen valueForKey:@"lines"] boolValue] step:@"the screen on its side" detail:screen ? @"it has the lines" : @"there is none"];
        SGRPlayerShowLandscape(NO);
        NSLog(@"[harness] voice checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks, self->_failures || self->_checks != 8 ? @"FAIL" : @"PASS");
    });
    after(at - 4.3, ^{ SGRPlayerShowLandscape(YES); });
}

- (void)runDJChecks {
    __block NSUInteger right = 0, checks = 0;
    void (^check)(NSString *, BOOL, NSString *) = ^(NSString *step, BOOL ok, NSString *detail) {
        checks++;
        if (ok) right++;
        NSLog(@"[harness] dj %@: %@ -- %@", step, detail, ok ? @"ok" : @"WRONG");
    };
    UIWindow *window = self.window;
    UIView *(^find)(NSString *) = ^UIView *(NSString *name) { return SGFirstView(window, ^BOOL(UIView *v) { return [v.accessibilityIdentifier isEqualToString:name]; }); };
    CGRect (^onScreen)(UIView *) = ^CGRect(UIView *view) { return [view convertRect:view.bounds toView:nil]; };
    UIView *header = _units.firstObject.view;
    BOOL redesigned = SGRedesignedUI();
    NSString *reason = NSProcessInfo.processInfo.environment[@"HARNESS_REASON"];

    after(2, ^{
        UIButton *heading = (UIButton *)find(@"vitrine-dj-heading");
        CGRect row = onScreen(header), text = onScreen(heading.titleLabel), mark = onScreen(heading.imageView), both = CGRectUnion(text, mark);
        CGFloat middle = CGRectGetMinY(row) + (redesigned ? 30 : 24), center = CGRectGetMidX(window.bounds);
        BOOL mirrored = heading.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        check(@"one line", [heading.titleLabel.text isEqualToString:@"DJ"] && !heading.subtitleLabel.text.length && fabs(heading.titleLabel.font.pointSize - nameFont(heading.traitCollection).pointSize) < 0.1 && heading.titleLabel.font.pointSize < 20,
              [NSString stringWithFormat:@"\"%@\" in %.0f pt, nothing under it", heading.titleLabel.text, heading.titleLabel.font.pointSize]);
        check(@"place", fabs(CGRectGetMidY(text) - middle) < 1 && fabs(CGRectGetMidY(mark) - middle) < 1.5 && fabs(CGRectGetMidX(both) - center) < 1,
              [NSString stringWithFormat:@"the name %@ and the mark %@, meant for a middle of %.1f, %.1f", NSStringFromCGRect(text), NSStringFromCGRect(mark), center, middle]);
        check(@"mark", mark.size.width > 0 && mark.size.width < heading.titleLabel.font.pointSize && (mirrored ? CGRectGetMaxX(mark) <= CGRectGetMinX(text) : CGRectGetMinX(mark) >= CGRectGetMaxX(text)), [NSString stringWithFormat:@"%.1f pt wide, %@ the name", mark.size.width, mirrored ? @"before" : @"after"]);
        check(@"voiceover", [heading.accessibilityLabel isEqualToString:@"DJ"] && reason.length && [heading.accessibilityValue isEqualToString:reason] && (heading.accessibilityTraits & UIAccessibilityTraitButton), @"DJ, the whole reason, a button");
        CGFloat first = CGRectGetMinY(row) + (redesigned ? 19 : 1), last = CGRectGetMinY(row) + (redesigned ? 61 : 47);
        BOOL takes = YES;
        for (NSNumber *x in @[@-78, @0, @78]) for (NSNumber *y in @[@(first), @((first + last) / 2), @(last)])
            takes = takes && [[window hitTest:CGPointMake(center + x.doubleValue, y.doubleValue) withEvent:nil] isDescendantOfView:heading];
        check(@"touch", takes, [NSString stringWithFormat:@"160 pt wide from %.0f to %.0f", first, last]);
        check(@"touch", ![[window hitTest:CGPointMake(center, last + 3) withEvent:nil] isDescendantOfView:heading], @"and nothing under that");
        if (redesigned) check(@"touch", [NSStringFromClass([window hitTest:CGPointMake(center, first - 3) withEvent:nil].class) isEqualToString:@"SGRPlayerGrabberTouch"], @"over it is the bar's");
        header.alpha = 0;
        check(@"faded", ![[window hitTest:CGPointMake(center, last) withEvent:nil] isDescendantOfView:heading], @"with the header faded it takes no touch");
        header.alpha = 1;
        SGHarnessTap(window, CGPointMake(center, last));
    });
    after(3.5, ^{
        check(@"menu", SGRHarnessDJMenus() == 1, [NSString stringWithFormat:@"a tap at its lower edge opened the menu %lu times", (unsigned long)SGRHarnessDJMenus()]);
        NSLog(@"[harness] dj checks: %lu of %lu right -- %@", (unsigned long)right, (unsigned long)checks, right == checks && checks == (redesigned ? 9 : 8) ? @"PASS" : @"FAIL");
    });
}

// The DJ's X in the title row (PlayerHeader.x), with HARNESS_DJ=1 and the long title of the harness, or a longer one in HARNESS_SONG.
- (void)runRefuseChecks {
    __block NSUInteger right = 0, checks = 0;
    void (^check)(NSString *, BOOL, NSString *) = ^(NSString *step, BOOL ok, NSString *detail) {
        checks++;
        if (ok) right++;
        NSLog(@"[harness] refuse %@: %@ -- %@", step, detail, ok ? @"ok" : @"WRONG");
    };
    UIWindow *window = self.window;
    UIView *(^find)(NSString *) = ^UIView *(NSString *name) { return SGFirstView(window, ^BOOL(UIView *v) { return [v.accessibilityIdentifier isEqualToString:name]; }); };
    CGRect (^onScreen)(UIView *) = ^CGRect(UIView *view) { return [view convertRect:view.bounds toView:nil]; };
    CGFloat (^middle)(UIView *) = ^CGFloat(UIView *view) { return CGRectGetMidX(onScreen(view)); };
    UIView *add = find(@"Components.UI.AddToButton"), *title = find(@"now-playing-title-label");
    BOOL mirrored = title.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    // From the title's end to `to`'s near edge.
    CGFloat (^gap)(UIView *) = ^CGFloat(UIView *to) {
        UIView *drawn = firstOfClass(title, @"SGMarqueeLabel");   // Spotify's own label keeps its width with the lyrics open
        return mirrored ? CGRectGetMinX(onScreen(drawn)) - CGRectGetMaxX(onScreen(to)) : CGRectGetMinX(onScreen(to)) - CGRectGetMaxX(onScreen(drawn));
    };
    __block CGFloat wide = 0;
    void (^stands)(NSString *) = ^(NSString *step) {
        UIView *refuse = find(@"vitrine-player-refuse"), *more = find(@"vitrine-player-more");
        SGRGlyphView *glyph = ((SGRGlyphButton *)refuse).glyph;
        check(step, !refuse.hidden && fabs(fabs(middle(add) - middle(refuse)) - 48) < 0.6 && fabs(fabs(middle(more) - middle(add)) - 48) < 0.6 && (middle(refuse) < middle(add)) != mirrored && fabs(CGRectGetMidY(onScreen(refuse)) - CGRectGetMidY(onScreen(add))) < 0.6,
              [NSString stringWithFormat:@"the X at %.1f, add at %.1f, the ⋯ at %.1f", middle(refuse), middle(add), middle(more)]);
        check(step, gap(glyph) >= 8, [NSString stringWithFormat:@"the title ends %.1f before the X's glyph", gap(glyph)]);
        CGPoint at = CGPointMake(middle(refuse), CGRectGetMidY(onScreen(refuse)));
        BOOL takes = [window hitTest:at withEvent:nil] == refuse && [window hitTest:CGPointMake(at.x - 20, at.y - 20) withEvent:nil] == refuse && [window hitTest:CGPointMake(at.x + 20, at.y + 20) withEvent:nil] == refuse;
        check(step, takes && [window hitTest:CGPointMake(middle(add), at.y) withEvent:nil] != refuse, @"44 pt to touch, and add keeps its own");
    };
    after(2, ^{
        stands(@"closed");
        UIView *refuse = find(@"vitrine-player-refuse");
        check(@"voiceover", [refuse.accessibilityLabel isEqualToString:SGL(@"Not this song")] && (refuse.accessibilityTraits & UIAccessibilityTraitButton), refuse.accessibilityLabel);
        wide = title.superview.bounds.size.width;
        SGHarnessTap(window, CGPointMake(middle(refuse), CGRectGetMidY(onScreen(refuse))));
    });
    after(3.5, ^{
        check(@"tap", SGRHarnessDJRefused() == 1, [NSString stringWithFormat:@"refused %lu times", (unsigned long)SGRHarnessDJRefused()]);
        SGRPlayerToggleLyrics();
    });
    after(5.5, ^{
        stands(@"lyrics open");
        SGRPlayerToggleLyrics();
    });
    after(7.5, ^{
        SGRHarnessDJAsked(YES);
        [self playTrack:@"spotify:track:asked" image:imageURI(@"b")];
    });
    after(8, ^{
        check(@"asked for", find(@"vitrine-player-refuse").hidden && fabs(title.superview.bounds.size.width - wide - 48) < 0.6, [NSString stringWithFormat:@"no X on a song the listener asked for, and the title has %.0f pt more", title.superview.bounds.size.width - wide]);
        SGRHarnessDJAsked(NO);
        [self playTrack:@"spotify:track:chosen" image:imageURI(@"c")];
    });
    after(8.5, ^{
        stands(@"back");
        NSLog(@"[harness] refuse checks: %lu of %lu right -- %@", (unsigned long)right, (unsigned long)checks, right == checks && checks == 12 ? @"PASS" : @"FAIL");
    });
}

// The title's and the artist's type (PlayerTitle.x) over a mock of Encore's marquee.
- (void)runTitleChecks {
    __block NSUInteger right = 0, checks = 0;
    void (^check)(NSString *, BOOL, NSString *) = ^(NSString *step, BOOL ok, NSString *detail) {
        checks++;
        if (ok) right++;
        NSLog(@"[harness] title %@: %@ -- %@", step, detail, ok ? @"ok" : @"WRONG");
    };
    typedef _TtCE14Encore_TextKitO16EncoreFoundation6Encore12MarqueeLabel Marquee;
    Marquee *title = (Marquee *)withIdentifier(self.window, @"now-playing-title-label"), *artist = (Marquee *)withIdentifier(self.window, @"now-playing-subtitle-label");
    UIView *badges = withIdentifier(self.window, @"harness-badges");
    UIFont *semibold = [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold], *regular = [UIFont systemFontOfSize:20];
    CGRect (^onScreen)(UIView *) = ^CGRect(UIView *view) { return [view convertRect:view.bounds toView:nil]; };
    BOOL (^typed)(Marquee *, UIFont *) = ^BOOL(Marquee *marquee, UIFont *font) {
        NSDictionary *has = [marquee.label.attributedText attributesAtIndex:0 effectiveRange:NULL];
        CGFloat wide = ceil([marquee.text sizeWithAttributes:@{NSFontAttributeName: font}].width);
        return [[has[NSFontAttributeName] fontName] isEqualToString:font.fontName] && [has[NSFontAttributeName] pointSize] == font.pointSize && !has[NSKernAttributeName]
            && fabs(marquee.label.bounds.size.width - wide) < 1.5 && fabs(marquee.bounds.size.height - 24) < 0.5;
    };
    NSString *(^told)(Marquee *) = ^NSString *(Marquee *marquee) {
        return [NSString stringWithFormat:@"%@ %.0f, its label %.0f wide, %.1f high", marquee.label.font.fontName, marquee.label.font.pointSize, marquee.label.bounds.size.width, marquee.bounds.size.height];
    };
    __block CGFloat middle = 0;
    after(2, ^{
        check(@"type", typed(title, semibold), told(title));
        check(@"type", typed(artist, regular), told(artist));
        title.text = @"Ein anderes Lied";
        artist.text = @"Two Names, One Line";
        badges.hidden = NO;
        [title.superview setNeedsLayout];
        [title.superview layoutIfNeeded];
        check(@"new song", typed(title, semibold) && typed(artist, regular), [NSString stringWithFormat:@"%@; %@", told(title), told(artist)]);
        check(@"new song", fabs(CGRectGetMinY(onScreen(artist)) - CGRectGetMaxY(onScreen(title))) < 0.5, @"the artist stands right under the title");

        title.text = @"ที่นี่ ผู้หญิง ปู่";
        [title.superview setNeedsLayout];
        [title.superview layoutIfNeeded];
        check(@"tall script", title.bounds.size.height > 26 && title.bounds.size.height < 34 && [[title.label.attributedText attribute:NSBaselineOffsetAttributeName atIndex:0 effectiveRange:NULL] doubleValue] >= 1, [NSString stringWithFormat:@"Thai marks get a line %.1f high", title.bounds.size.height]);
        title.text = @"Ein anderes Lied";
        [title.superview setNeedsLayout];
        [title.superview layoutIfNeeded];

        [self runBadgeChecks:check];
        SGRPlayerField().solidBlack = YES;
        CGFloat r = 0, g = 0, b = 0, a = 0;
        [[artist.label.attributedText attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] getRed:&r green:&g blue:&b alpha:&a];
        check(@"color", r == g && g == b && fabs(r * a - 0.65) < 0.01, [NSString stringWithFormat:@"over black the artist is white at %.2f", r * a]);
        SGRArtworkField *field = [[SGRArtworkField alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
        [field setProvisionalColor:[UIColor colorWithRed:0.35 green:0.17 blue:0.16 alpha:1]];
        [SGRPlayerArtistColor(field) getRed:&r green:&g blue:&b alpha:&a];
        check(@"color", r > g + 0.05 && g > 0.8 && a == 0.7, [NSString stringWithFormat:@"over a red cover %.2f %.2f %.2f at %.2f", r, g, b, a]);
        middle = CGRectGetMidY(CGRectUnion(onScreen(title), onScreen(artist)));
        SGRPlayerToggleLyrics();
    });
    after(4, ^{
        CGRect t = onScreen(title), l = onScreen(artist), b = onScreen(badges), row = onScreen(title.superview);
        check(@"small", SGRPlayerLyricsOpen() && fabs(t.size.height - 24 * 0.85) < 0.5 && fabs(l.size.height - 24 * 0.75) < 0.5,
              [NSString stringWithFormat:@"beside the lyrics' cover the title is %.1f high and the artist %.1f, for 17 and 15 pt", t.size.height, l.size.height]);
        check(@"small", fabs(CGRectGetMinX(t) - CGRectGetMinX(row)) < 0.5 && fabs(CGRectGetMinX(b) - CGRectGetMinX(row)) < 0.5 && fabs(CGRectGetMinX(l) - CGRectGetMinX(row) - 18 * 0.78) < 0.5 && t.size.width > title.bounds.size.width * 0.86,
              [NSString stringWithFormat:@"title and badge start at the row's %.1f, the artist %.1f after it", CGRectGetMinX(row), CGRectGetMinX(l) - CGRectGetMinX(row)]);
        check(@"small", fabs(CGRectGetMinY(l) - CGRectGetMaxY(t)) < 0.5 && fabs(CGRectGetMidY(CGRectUnion(t, l)) - CGRectGetMidY(row)) < 0.5 && fabs(CGRectGetMidY(b) - CGRectGetMidY(l)) < 0.5,
              @"one under the other, in the middle of the row, the badge level with the artist");
        title.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
        SGRPlayerPlaceTitle(title, YES);
        check(@"right to left", fabs(CGRectGetMaxX(onScreen(title)) - CGRectGetMaxX(row)) < 0.5, [NSString stringWithFormat:@"the title ends at the row's end, %.1f", CGRectGetMaxX(row)]);
        title.semanticContentAttribute = UISemanticContentAttributeUnspecified;
        SGRPlayerToggleLyrics();
    });
    after(6, ^{
        check(@"back", CGAffineTransformIsIdentity(title.transform) && CGAffineTransformIsIdentity(artist.transform) && CGAffineTransformIsIdentity(badges.transform)
              && fabs(CGRectGetMidY(CGRectUnion(onScreen(title), onScreen(artist))) - middle) < 0.5, @"full size again, where it was");
        // A line that has had its two turns rests, until the player opens again.
        title.text = @"A made up title that is much too long for the width a phone has for it";
        [title.superview setNeedsLayout];
        [title.superview layoutIfNeeded];
        UIView *line = firstOfClass(title, @"SGMarqueeLabel");
        [line setValue:@NO forKey:@"paused"];
        [line layoutIfNeeded];
        BOOL (^turning)(void) = ^BOOL { [line setNeedsLayout]; [line layoutIfNeeded]; return [line.subviews.firstObject.layer animationForKey:@"sg.marquee"] != nil; };
        BOOL first = turning();
        [line.subviews.firstObject.layer removeAnimationForKey:@"sg.marquee"];
        [line setValue:@2 forKey:@"_turns"];
        check(@"turns", first && !turning(), @"a long title turns, and rests after its second turn");
        [line setValue:@YES forKey:@"paused"];
        SGSetEnabled(SGKeyMotionTitles, YES);
        [NSNotificationCenter.defaultCenter postNotificationName:SGMotionChangedNotification object:nil];
        check(@"turns", turning(), @"with Keep long titles scrolling on it turns, paused too");
        SGSetEnabled(SGKeyMotionTitles, NO);
        [NSNotificationCenter.defaultCenter postNotificationName:SGMotionChangedNotification object:nil];
        check(@"turns", !turning(), @"and with it off again it rests");
        [line setValue:@NO forKey:@"paused"];
        turning();
        [line.subviews.firstObject.layer removeAnimationForKey:@"sg.marquee"];
        [line setValue:@2 forKey:@"_turns"];
        // The backdrop's colors, at their two rates.
        float (^rate)(BOOL) = ^float(BOOL smooth) {
            SGSetEnabled(SGRKeyFlowSmooth, smooth);
            SGRFlowLayer *flow = [SGRFlowLayer layer];
            flow.frame = CGRectMake(0, 0, 300, 600);
            [flow layoutIfNeeded];
            flow.moving = YES;
            for (CALayer *disc in flow.sublayers) {
                CAAnimation *drift = [disc animationForKey:@"drift"];
                if (drift) return drift.preferredFrameRateRange.preferred;
            }
            return 0;
        };
        float smooth = rate(YES), calm = rate(NO);
        check(@"backdrop", smooth == 30 && calm == 20, [NSString stringWithFormat:@"%.0f frames a second with Smoother color motion, %.0f without", smooth, calm]);
        [NSNotificationCenter.defaultCenter postNotificationName:SGPlayerTransitionNotification object:nil];
        check(@"turns", turning(), @"it turns again as the player opens");
        NSLog(@"[harness] title checks: %lu of %lu right -- %@", (unsigned long)right, (unsigned long)checks, right == checks && checks == 23 ? @"PASS" : @"FAIL");
    });
}

// The rows under the cover (PlayerRows.m), in a stack like Spotify's, and the cover's pause (PlayerArtwork.x).
- (void)runRowsChecks {
    __block NSUInteger checks = 0, right = 0;
    void (^check)(NSString *, BOOL, NSString *) = ^(NSString *step, BOOL ok, NSString *detail) {
        checks++;
        if (ok) right++;
        NSLog(@"[harness] rows %@: %@ -- %@", step, detail, ok ? @"ok" : @"WRONG");
    };
    after(1, ^{
        for (NSValue *screen in @[@(CGSizeMake(440, 956)), @(CGSizeMake(375, 667))]) {
            CGSize size = screen.CGSizeValue;
            CGFloat in = size.width == 440 ? 4 : 0;   // as Spotify has it
            UIView *player = [[UIView alloc] initWithFrame:(CGRect){CGPointZero, size}];
            player.hidden = YES;
            [self.window addSubview:player];
            UIStackView *stack = [UIStackView new];
            stack.accessibilityIdentifier = @"npv.bottomStackView";
            stack.axis = UILayoutConstraintAxisVertical;
            stack.translatesAutoresizingMaskIntoConstraints = NO;
            [player addSubview:stack];
            NSMutableArray<UIView *> *rows = [NSMutableArray array];
            for (NSNumber *height in @[@67, @41, @88, @44]) {
                UIView *row = [UIView new];
                [row.heightAnchor constraintEqualToConstant:height.doubleValue].active = YES;
                [stack addArrangedSubview:row];
                [rows addObject:row];
            }
            UIView *bar = [UIView new];
            bar.accessibilityIdentifier = @"Components.UI.ProgressBarUnitNowPlaying";
            bar.translatesAutoresizingMaskIntoConstraints = NO;
            [rows[1] addSubview:bar];
            [NSLayoutConstraint activateConstraints:@[
                [stack.leadingAnchor constraintEqualToAnchor:player.leadingAnchor constant:in], [stack.trailingAnchor constraintEqualToAnchor:player.trailingAnchor constant:-in],
                [stack.bottomAnchor constraintEqualToAnchor:player.bottomAnchor constant:-74],
                [bar.leadingAnchor constraintEqualToAnchor:rows[1].leadingAnchor constant:24], [bar.trailingAnchor constraintEqualToAnchor:rows[1].trailingAnchor constant:-24],
                [bar.topAnchor constraintEqualToAnchor:rows[1].topAnchor], [bar.bottomAnchor constraintEqualToAnchor:rows[1].bottomAnchor],
            ]];
            [player layoutIfNeeded];
            CGFloat before = CGRectGetMinY(stack.frame);
            SGRPlayerSpaceRows(stack, rows[2]);
            [player layoutIfNeeded];
            CGFloat up = before - CGRectGetMinY(stack.frame);
            CGRect drawn = [bar convertRect:bar.bounds toView:player];
            check(@"margin", CGRectGetMinX(drawn) == 32 && CGRectGetMaxX(drawn) == size.width - 32, [NSString stringWithFormat:@"at %.0f wide the bar goes from %.0f to %.0f", size.width, CGRectGetMinX(drawn), CGRectGetMaxX(drawn)]);
            check(@"higher", (size.width == 440 ? up >= 70 && up <= 74 : up == 0), [NSString stringWithFormat:@"at %.0f x %.0f the title goes %.0f up", size.width, size.height, up]);
            SGRPlayerSpaceRows(stack, rows[2]);
            [player layoutIfNeeded];
            check(@"still", before - CGRectGetMinY(stack.frame) == up, @"a second pass changes nothing");
            [player removeFromSuperview];
        }
    });
    __block CGFloat full = 0;
    CGFloat (^width)(void) = ^CGFloat {
        // The scale drawn now, from the plate, whose transform is the cover's.
        UIView *plate = SGFirstView(self->_host, ^BOOL(UIView *v) { return [v isKindOfClass:NSClassFromString(@"SGRShadowPlate")] && v.bounds.size.width > 200 && v.window; });
        CALayer *seen = plate.layer.presentationLayer ?: plate.layer;
        return [[seen valueForKeyPath:@"transform.scale.x"] doubleValue];
    };
    void (^sample)(void (^)(CGFloat, CGFloat, CGFloat)) = ^(void (^done)(CGFloat, CGFloat, CGFloat)) {
        __block CGFloat least = 9, most = 0;
        __block int left = 75;
        [NSTimer scheduledTimerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *t) {
            CGFloat now = width();
            least = MIN(least, now);
            most = MAX(most, now);
            if (--left) return;
            [t invalidate];
            done(least, most, now);
        }];
    };
    after(3, ^{
        full = width();
        SGRHarnessSetTrack(@"spotify:track:harness", nil, YES);
        sample(^(CGFloat least, CGFloat most, CGFloat end) {
            check(@"pause", fabs(end / full - 0.73) < 0.005 && least / full > 0.725, [NSString stringWithFormat:@"down to %.3f of %.2f, %.3f at the least", end / full, full, least / full]);
        });
    });
    after(6, ^{
        SGRHarnessSetTrack(@"spotify:track:harness", nil, NO);
        sample(^(CGFloat least, CGFloat most, CGFloat end) {
            check(@"play", fabs(end / full - 1) < 0.005 && most / full > 1.01 && most / full < 1.05, [NSString stringWithFormat:@"back to %.3f, %.3f at the most", end / full, most / full]);
        });
    });
    after(9, ^{
        NSLog(@"[harness] rows checks: %lu of %lu right -- %@", (unsigned long)right, (unsigned long)checks, right == checks && checks == 8 ? @"PASS" : @"FAIL");
    });
}

// Spotify's badges as it lays them out (NowPlaying_ElementsKit's TrackInfoContainerView, constraints read on 9.2.10): an
// explicit song's, then one beside a Jam.
- (void)runBadgeChecks:(void (^)(NSString *step, BOOL ok, NSString *detail))check {
    UIView *info = [[UIView alloc] initWithFrame:CGRectMake(0, 100, 243, 48)];
    [self.window addSubview:info];
    marquee(info, @"Short", 24, UIColor.whiteColor, @"now-playing-title-label");
    UIStackView *badges = [UIStackView new];
    [info addSubview:badges];
    marquee(info, @"Name", 16, UIColor.whiteColor, @"now-playing-subtitle-label");
    _TtCE14Encore_TextKitO16EncoreFoundation6Encore12MarqueeLabel *title = (id)info.subviews[0], *artist = (id)info.subviews[2];
    badges.spacing = 4;
    UIView *jam = [UIView new], *holder = [UIView new], *icon = [UIView new];
    icon.accessibilityIdentifier = @"Components.UI.ExplicitIcon";
    [holder addSubview:icon];
    for (UIView *badge in @[jam, holder]) {
        [badge.widthAnchor constraintEqualToConstant:12].active = [badge.heightAnchor constraintEqualToConstant:12].active = YES;
        [badges addArrangedSubview:badge];
    }
    jam.hidden = YES;
    for (UIView *view in @[title, badges, artist]) view.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [title.topAnchor constraintEqualToAnchor:info.topAnchor], [title.leadingAnchor constraintEqualToAnchor:info.leadingAnchor], [title.trailingAnchor constraintEqualToAnchor:info.trailingAnchor],
        [badges.leadingAnchor constraintEqualToAnchor:info.leadingAnchor], [badges.centerYAnchor constraintEqualToAnchor:artist.centerYAnchor],
        [artist.topAnchor constraintEqualToAnchor:title.bottomAnchor], [artist.leadingAnchor constraintEqualToAnchor:badges.trailingAnchor constant:8], [artist.trailingAnchor constraintEqualToAnchor:info.trailingAnchor],
    ]];
    void (^layOut)(void) = ^{
        for (int i = 0; i < 3; i++) {
            [title setNeedsLayout];
            [info setNeedsLayout];
            [info layoutIfNeeded];
        }
    };
    UIImageView *(^ours)(void) = ^UIImageView *{
        for (UIView *view in info.subviews) if ([view isKindOfClass:UIImageView.class] && !view.hidden) return (UIImageView *)view;
        return nil;
    };
    CGFloat (^at)(UIView *) = ^CGFloat(UIView *view) { return CGRectGetMinX(view.frame); };
    layOut();
    check(@"badge", ours() && fabs(at(ours()) - ceil(title.label.intrinsicContentSize.width) - 6) < 0.5 && fabs(ours().center.y - title.center.y) < 0.5 && holder.alpha == 0 && at(artist) == 0,
          [NSString stringWithFormat:@"it starts at %.1f, the title ends at %.1f, the artist starts at %.1f", at(ours()), title.label.intrinsicContentSize.width, at(artist)]);
    title.text = @"A Name That Is Much Too Long For The Room It Has";
    layOut();
    check(@"badge", CGRectGetMaxX(title.frame) < at(ours()) && CGRectGetMaxX(ours().frame) <= 243.5, [NSString stringWithFormat:@"a long title ends at %.1f and the badge goes from %.1f to %.1f", CGRectGetMaxX(title.frame), at(ours()), CGRectGetMaxX(ours().frame)]);
    jam.hidden = NO;
    layOut();
    check(@"badge", !ours() && holder.alpha == 1 && at(artist) == 36 && CGRectGetMaxX(title.frame) == 243, [NSString stringWithFormat:@"beside a Jam's both are Spotify's, the artist at %.1f", at(artist)]);
    jam.hidden = holder.hidden = YES;
    layOut();
    check(@"badge", !ours() && CGRectGetMaxX(title.frame) == 243, @"a song without one has none");
    // A song change with the lyrics open: the badge follows the new title, drawn as small as it.
    holder.hidden = NO;
    layOut();
    SGRPlayerPlaceTitle(title, YES);
    title.text = @"Short";
    layOut();
    CGFloat ends = title.frame.origin.x + title.label.intrinsicContentSize.width * title.transform.a;
    check(@"badge", at(ours()) > ends + 3 && at(ours()) < ends + 7 && ours().transform.d == title.transform.d, [NSString stringWithFormat:@"beside the lyrics' cover a new title ends at %.1f and the badge starts at %.1f", ends, at(ours())]);
    holder.hidden = YES;
    layOut();
    check(@"badge", fabs(at(title)) < 0.1, [NSString stringWithFormat:@"beside the lyrics' cover a song without one has its title at %.1f, at the row's edge", at(title)]);
    [info removeFromSuperview];
}

// Device name under the footer's device button (PlayerDeviceName.m): off, on, the phone's speaker, a name too long for its
// room, and its touches, which lie under the row's own bounds.
- (void)runDeviceChecks {
    UIWindow *window = self.window;
    UIView *(^named)(NSString *) = ^(NSString *name) { return withIdentifier(window, name); };
    CGRect (^onScreen)(UIView *) = ^(UIView *view) { return [view convertRect:view.bounds toView:window]; };
    UIView *connect = named(@"Components.ConnectButtonOutputSwitcher"), *queue = named(@"QueueButtonNowPlaying");
    UIView *(^name)(void) = ^{ return named(@"vitrine-player-device-name"); };
    CGRect (^glyph)(void) = ^{ return onScreen(SGFirstView(connect, ^BOOL(UIView *v) { return [v isKindOfClass:UIImageView.class]; })); };
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(connectTapped)];
    [connect addGestureRecognizer:tap];
    void (^expect)(NSString *, BOOL, NSString *) = ^(NSString *step, BOOL right, NSString *detail) { [self expect:right step:step detail:detail]; };
    NSString *airpods = @"Michael\u2019s AirPods Pro";
    __block CGRect connectWas, queueWas;
    after(1.5, ^{
        SGSetEnabled(SGRKeyPlayerDeviceName, NO);
        routeTo(airpods);
    });
    after(2, ^{
        [self layOut];
        connectWas = glyph();
        queueWas = onScreen(queue);
        expect(@"off", !name(), @"no name is made");
        SGSetEnabled(SGRKeyPlayerDeviceName, YES);
        SGRPlayerDeviceNameChanged();
        [self layOut];
    });
    after(2.5, ^{
        [window layoutIfNeeded];
        UIView *shown = name();
        UILabel *label = (UILabel *)shown.subviews.firstObject;
        CGRect at = onScreen(label), device = glyph();
        expect(@"on", shown && !shown.hidden && [label.text isEqualToString:airpods] && label.intrinsicContentSize.width <= label.bounds.size.width, label.text);
        expect(@"place", fabs(CGRectGetMidX(at) - CGRectGetMidX(device)) < 1.1 && CGRectGetMinY(at) >= CGRectGetMaxY(device) && CGRectGetMaxY(at) <= window.bounds.size.height - (window.safeAreaInsets.bottom > 0 ? 14 : 0),
               [NSString stringWithFormat:@"the glyph %@, the name %@ in a window %.0f high", NSStringFromCGRect(device), NSStringFromCGRect(at), window.bounds.size.height]);
        expect(@"still", CGRectEqualToRect(device, connectWas) && CGRectEqualToRect(onScreen(queue), queueWas), @"the row's glyphs stay where they were");
        for (NSNumber *share in @[@0.1, @0.9]) {
            CGPoint point = CGPointMake(CGRectGetMidX(at), CGRectGetMinY(at) + at.size.height * share.doubleValue);
            expect(@"touch", [window hitTest:point withEvent:nil] == shown || [[window hitTest:point withEvent:nil] isDescendantOfView:connect], NSStringFromClass([window hitTest:point withEvent:nil].class));
        }
        CGPoint under = CGPointMake(CGRectGetMidX(queueWas), CGRectGetMidY(queueWas) + 20);
        expect(@"beside", [[window hitTest:under withEvent:nil] isDescendantOfView:queue], @"the queue button keeps its touches");
        expect(@"voiceover", shown.accessibilityElementsHidden, @"the button says it already");
        SGHarnessTap(window, CGPointMake(CGRectGetMidX(at), CGRectGetMidY(at)));
    });
    after(3, ^{
        expect(@"tap", self->_connectTaps == 1, [NSString stringWithFormat:@"the device picker asked for %lu times", (unsigned long)self->_connectTaps]);
        routeTo(@"Living room speaker of the family on the second floor");
    });
    after(3.5, ^{
        [window layoutIfNeeded];
        UILabel *label = (UILabel *)name().subviews.firstObject;
        expect(@"long", [label.text hasPrefix:@"Living room"] && CGRectGetMaxX(onScreen(label)) < CGRectGetMidX(queueWas) - 10 && label.numberOfLines == 1 && label.layer.animationKeys.count == 0,
               [NSString stringWithFormat:@"%.0f pt of text in %.0f", label.intrinsicContentSize.width, label.bounds.size.width]);
        routeTo(nil);
    });
    after(4, ^{
        expect(@"phone", name().hidden, @"no name for the phone's own speaker");
        routeTo(airpods);
    });
    after(4.5, ^{
        expect(@"back", !name().hidden, @"headphones again");
        SGSetEnabled(SGRKeyPlayerDeviceName, NO);
        SGRPlayerDeviceNameChanged();
        expect(@"off again", name().hidden, @"gone at once");
        SGSetEnabled(SGRKeyPlayerDeviceName, YES);
        SGRPlayerDeviceNameChanged();
        NSLog(@"[harness] device checks: %lu of %lu right -- %@", (unsigned long)(self->_checks - self->_failures), (unsigned long)self->_checks,
              self->_failures || self->_checks != 13 ? @"FAIL" : @"PASS");
    });
}

- (void)connectTapped { _connectTaps++; }

- (void)runLook {
    UIImage *second = secondArtwork();
    // Issue #54: the footer row moved down past the bottom stack's bounds must still take its touches,
    // at the bottom edge of each glyph as well as the middle. Both take a square 44 pt high, though Spotify's queue
    // control is 32: a touch 20 pt over or under the middle is the control's own.
    void (^touchFooter)(void) = ^{
        CGFloat bottom = 0;
        for (NSString *control in @[@"QueueButtonNowPlaying", @"Components.ConnectButtonOutputSwitcher"]) {
            UIView *holder = SGFirstView(self.window, ^BOOL(UIView *v) { return [v.accessibilityIdentifier isEqualToString:control]; });
            UIView *found = SGFirstView(holder, ^BOOL(UIView *v) { return [v isKindOfClass:UIImageView.class]; });
            CGRect drawn = [found convertRect:found.bounds toView:self.window];
            bottom = CGRectGetMaxY(drawn);
            for (NSNumber *dy in @[@0, @8, @-20, @20]) {
                CGPoint at = CGPointMake(CGRectGetMidX(drawn), CGRectGetMidY(drawn) + dy.doubleValue);
                UIView *hit = [self.window hitTest:at withEvent:nil];
                BOOL inRow = NO;
                BOOL isQueue = [control isEqualToString:@"QueueButtonNowPlaying"];
                for (UIView *v = hit; v; v = v.superview) inRow = inRow || (isQueue ? [v.accessibilityIdentifier isEqualToString:@"QueueButtonNowPlaying"] : [NSStringFromClass(unitOf(v).class) containsString:@"FooterElementsUnit"]);
                NSLog(@"[harness] touch on %@ at y %.0f (%+.0f): %@ -- %@", control, at.y, dy.doubleValue, NSStringFromClass(hit.class), inRow ? @"the footer's" : @"MISSED");
            }
        }
        NSLog(@"[harness] footer glyphs end at %.0f of %.0f", bottom, self.window.bounds.size.height);
    };
    after(3, touchFooter);
    // A switch to video and back to audio: Spotify takes the bottom stack out and puts it in again, over what the
    // redesign added meanwhile, with an empty view under it down to the player's bottom edge.
    after(5, ^{
        UIView *stack = SGFirstView(self->_host, ^BOOL(UIView *v) { return [v.accessibilityIdentifier isEqualToString:@"npv.bottomStackView"]; });
        [stack removeFromSuperview];
        [self->_host addSubview:stack];
        CGFloat end = CGRectGetMaxY(stack.frame);
        [self->_host addSubview:[[UIView alloc] initWithFrame:CGRectMake(0, end, self->_host.bounds.size.width, self->_host.bounds.size.height - end)]];
        [self layOut];
        NSLog(@"[harness] back from video");
        touchFooter();
    });
    after(8, ^{
        serve(imageURI(@"ffff"), second, 0.25, NO);
        [self playTrack:@"spotify:track:harnessF" image:imageURI(@"ffff")];
    });
    after(8.4, ^{ [self showOnScreen:second]; });
}

@end

// Before every %ctor, so the redesign's gate reads on, and every session gets the picture server.
__attribute__((constructor(101))) static void sgr_harnessDefaults(void) {
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"spotifyglass.redesign"];
    if ([scenario() isEqualToString:@"visualiser"]) [NSUserDefaults.standardUserDefaults setInteger:4 forKey:@"spotifyglass.redesign.player.background"];
    if ([scenario() isEqualToString:@"switch"]) {
        [NSUserDefaults.standardUserDefaults setBool:!getenv("HARNESS_SWITCH") forKey:@"lyricsButtonNPVEnabled"];
    }
    if ([scenario() isEqualToString:@"still"] || [scenario() isEqualToString:@"fill"]) {
        NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
        BOOL fill = [scenario() isEqualToString:@"fill"];
        [store setInteger:fill ? 2 : 0 forKey:@"spotifyglass.redesign.player.coverShape"];
        [store setInteger:atoi(getenv("HARNESS_BACKGROUND") ?: "2") forKey:@"spotifyglass.redesign.player.background"];
        if (fill) setenv("HARNESS_KIT_LAST", "1", 1);
        if (fill) [NSURLProtocol registerClass:SGRHarnessPictureServer.class];
    }
    if ([scenario() isEqualToString:@"customize"]) {
        for (NSString *key in @[@"player.coverShape", @"player.coverSize", @"player.style"]) {
            [NSUserDefaults.standardUserDefaults removeObjectForKey:[@"spotifyglass.redesign." stringByAppendingString:key]];
        }
        [NSUserDefaults.standardUserDefaults setInteger:2 forKey:@"spotifyglass.redesign.player.background"];
    }
    // The cover's shape, by its index, for a picture of any scenario; still takes HARNESS_BACKGROUND too.
    if (getenv("HARNESS_SHAPE")) {
        [NSUserDefaults.standardUserDefaults setInteger:atoi(getenv("HARNESS_SHAPE")) forKey:@"spotifyglass.redesign.player.coverShape"];
    }
    // Still at launch, so the player looks up no clip; an address of this run's own, so the store has none of it yet.
    if ([scenario() isEqualToString:@"preview"]) {
        [NSUserDefaults.standardUserDefaults setInteger:0 forKey:@"spotifyglass.redesign.player.background"];
        setenv("HARNESS_CANVAS", [NSString stringWithFormat:@"https://canvas.harness/preview-%d.mp4", getpid()].UTF8String, 1);
        setenv("HARNESS_CANVAS_DELAY", "2", 1);
        [NSURLProtocol registerClass:SGRHarnessPictureServer.class];
    }
    // card: HARNESS_BACKGROUND (an index, Fluid if unset), and with HARNESS_LAST=1 a last track played whose cover is
    // the picture server's first picture; without it, no track ever played.
    if ([scenario() isEqualToString:@"card"]) {
        NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
        const char *background = getenv("HARNESS_BACKGROUND");
        [store setInteger:background ? atoi(background) : 2 forKey:@"spotifyglass.redesign.player.background"];
        if (getenv("HARNESS_LAST")) {
            [store setObject:@{@"uri": @"spotify:track:last", @"title": @"Holocene, the Long Version Recorded Live at the Old Church",
                               @"artist": @"Bon Iver", @"artwork": [@"https://i.scdn.co/image/" stringByAppendingString:[imageURI(@"aaaa") substringFromIndex:14]],
                               @"canvas": [NSString stringWithFormat:@"https://canvas.harness/last-%d.mp4", getpid()]}
                      forKey:@"spotifyglass.lastTrack"];
        } else {
            [store removeObjectForKey:@"spotifyglass.lastTrack"];
        }
        [NSURLProtocol registerClass:SGRHarnessPictureServer.class];
    }
    // The shared session the catalog asks with.
    if ([scenario() isEqualToString:@"catalog"]) [NSURLProtocol registerClass:SGRHarnessPictureServer.class];
    if ([scenario() isEqualToString:@"motion"] || [scenario() isEqualToString:@"settings"]) {
        [NSUserDefaults.standardUserDefaults setInteger:3 forKey:@"spotifyglass.redesign.player.background"];
        setenv("HARNESS_CANVAS", "https://canvas.harness/clip.mp4", 1);
        [NSURLProtocol registerClass:SGRHarnessPictureServer.class];
    }
    Method original = class_getClassMethod(NSURLSessionConfiguration.class, @selector(defaultSessionConfiguration));
    Method harness = class_getClassMethod(NSURLSessionConfiguration.class, @selector(sgr_harnessDefault));
    method_exchangeImplementations(original, harness);
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(SGRHarnessDelegate.class));
    }
}
