// Artist redesign: the header the playlist and album pages have. The photo runs full bleed across the top
// of the page and dissolves into the page's field, stretching when the page is pulled down (the Kit's
// SGRStretchHero); the name and the monthly listeners are centered on the bottom of that dissolve; and under
// them one row -- an "i" that opens About, a round white Play, and Follow.
//
// Tree (trees/clean/artist/01.txt:37-170). The header is TemplateKit's HeaderContainer, 568pt, the first view
// of the page's stack, holding an element view that holds the ImageHeaderView:
//
//     UIView 402x424 clips                    the photo (Components.Header.UI.ArtworkImage) and a gradient
//     UIView {16, 334}                        the name, Encore.AdaptiveTitle, 45pt
//     ImageHeaderView.VerifiedBadge           "Verified by Spotify"
//     Components.Header.UI.Metadata           "58,4M monthly listeners"
//     UIStackView {4, 456} 394x48             explore, Follow (Curation.FollowButtonElementKit.FollowButton,
//                                             a text button), more, Components.UI.ShuffleButton, and
//                                             header-play-button
//     UIStackView {0, 504} 402x64             Components.UI.ArtistHeadline, "Pre-save the upcoming album"
//     HeaderForegroundView                    the 100pt navigation bar with the name, shown collapsed
//
// Scrolled (02.txt:26-30), the container keeps its 568pt and scrolls away with the page, while the element
// view slides down inside it and the ImageHeaderView shrinks to the 100pt bar, pinned at the top of the
// screen. So the photo and the redesign's text are the container's, not the ImageHeaderView's: in the header
// view they would be pinned at the top with it. The bar stays Spotify's, drawing the name once the page is
// scrolled, with its gradient masked out as the album's is.
//
// Everything else of the ImageHeaderView is drawn by nothing (an empty mask) and takes no touches: the badge,
// Explore, and the headline go with it -- the headline's pre-save is also the list's own Release Countdown
// section. The Kit's SGRHeaderInfo reads the name and the listeners off Spotify's concealed labels and draws
// and fires Spotify's play and Follow, Follow as a glyph from the collection (ArtistFollow.x). More stays in Spotify's row, where the row needs it (ArtistField.x), and the Kit's pinned ⋯
// (SGRPinnedMore) draws and fires it from the top trailing corner of the page, level with the back button.
#import <objc/runtime.h>
#import <objc/message.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/Navigation/Links.h"
#import "Shared/Pixie/PixieDownloads.h"
#import "Shared/Player/PlayerState.h"
#import "Redesigned/Album/Album.h"
#import "Artist.h"

// The dissolve and the scrim are the Kit's stretching hero's (SGRStretchHero.h), the playlist's and the album's.
// A photo bright across its top (a white studio wall) turned the pinned Back and ⋯ into white discs with their white glyphs
// lost in them: the scrim grows with the top's brightness, from SGRStretchHeroScrimAlpha at kBrightFrom up to
// kBrightScrimAlpha for a white top.
static const CGFloat kBrightFrom = 0.45, kBrightScrimAlpha = 0.62;
// A photo view narrower than this is a placeholder glyph, and a picture shorter than this one mid load.
static const CGFloat kMinCover = 80, kMinHero = 120;
// The collapsed ImageHeaderView, Spotify's navigation bar; the text fades out over the last kFade before it.
static const CGFloat kBar = 100, kFade = 150, kSidewaysBar = 78, kSidewaysFade = 100;

static char kInfoKey, kHeroKey, kHeroHeightKey, kContainerHeightKey, kRowWatchedKey, kSizeKey;
static char kTitleKey, kMetaKey, kPlayKey, kFollowKey, kArtworkKey, kMoreKey, kMoreButtonKey;
static char kDownloadsKey;

@interface SGRArtistDownloadsContext : NSObject
@property (nonatomic, copy) NSString *uri, *name;
@property (nonatomic, weak) UIViewController *presenter;
@property (nonatomic, copy) void (^action)(void);
@end
@implementation SGRArtistDownloadsContext @end

static NSString *exactArtistURI(NSString *value) {
    NSString *prefix = @"spotify:artist:";
    if (![value isKindOfClass:NSString.class] || ![value hasPrefix:prefix]) return nil;
    NSString *identifier = [value substringFromIndex:prefix.length];
    static NSCharacterSet *invalid;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        invalid = [NSCharacterSet characterSetWithCharactersInString:@"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"].invertedSet;
    });
    return identifier.length == 22 && [identifier rangeOfCharacterFromSet:invalid].location == NSNotFound ? value : nil;
}

// These are the same verified identity sources ArtistFollow.x uses: spt_pageURI
// on the owning controller, or Components.UI.ContextMenuButton-<artist id> from
// this header. No artist is inferred from its display name or the playing song.
static void (^artistDownloads(SGRHeaderInfo *info, UIView *page, UIView *more, NSString *name))(void) {
    if (!SGPixieCanShowArtistDownloads()) return nil;
    SGRArtistDownloadsContext *context = objc_getAssociatedObject(info, &kDownloadsKey);
    if (!context) {
        context = [SGRArtistDownloadsContext new];
        __weak SGRArtistDownloadsContext *weakContext = context;
        context.action = ^{
            SGRArtistDownloadsContext *current = weakContext;
            if (current.uri && current.presenter) SGPixieShowArtistDownloads(current.uri, current.name ?: @"Artist", current.presenter);
        };
        objc_setAssociatedObject(info, &kDownloadsKey, context, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    context.name = name;
    NSString *moreIdentifier = more.accessibilityIdentifier;
    NSString *pageURI = nil;
    UIViewController *presenter = nil;
    for (UIResponder *responder = page; responder; responder = responder.nextResponder) {
        if (![responder isKindOfClass:UIViewController.class]) continue;
        if (!presenter) presenter = (UIViewController *)responder;
        SEL selector = NSSelectorFromString(@"spt_pageURI");
        Method method = class_getInstanceMethod(object_getClass(responder), selector);
        char type[16] = {0};
        if (!method || method_getNumberOfArguments(method) != 2) continue;
        method_getReturnType(method, type, sizeof(type));
        if (type[0] != '@') continue;
        id value = ((id (*)(id, SEL))objc_msgSend)(responder, selector);
        if ([value isKindOfClass:NSURL.class]) pageURI = exactArtistURI([value absoluteString]);
        if (pageURI) { presenter = (UIViewController *)responder; break; }
    }
    NSString *prefix = @"Components.UI.ContextMenuButton-";
    NSString *headerURI = [moreIdentifier hasPrefix:prefix]
        ? exactArtistURI([@"spotify:artist:" stringByAppendingString:[moreIdentifier substringFromIndex:prefix.length]]) : nil;
    // A reused header between two artists must settle before its action can run.
    context.uri = pageURI && headerURI && ![pageURI isEqualToString:headerURI] ? nil : pageURI ?: headerURI;
    context.presenter = presenter;
    return context.uri && context.presenter ? context.action : nil;
}

#pragma mark - Spotify's views

// Drawn by nothing and out of the way of touches, whatever Spotify does to it: an empty mask. Not hidden --
// the header's OverflowStackView traps when a view in it hides, and a hidden view is one the redesign still
// has to read and fire.
static void blank(UIView *view) {
    if (!view) return;
    if (!view.layer.mask) view.layer.mask = [CALayer layer];
    if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
    view.accessibilityElementsHidden = YES;
}

static void setFrame(UIView *view, CGRect frame) {
    if (view && !CGRectIsEmpty(frame) && !CGRectEqualToRect(view.frame, frame)) view.frame = frame;
}

static NSString *trimmed(NSString *text) {
    NSString *clean = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return clean.length ? clean : nil;
}

// Tells the header's round play when the player reports, so it draws Pause the moment this artist starts playing.
@interface SGRArtistPlayWatch : NSObject <SGPlayerStateObserver>
@property (nonatomic, weak) SGRHeaderInfo *info;
@end
@implementation SGRArtistPlayWatch
- (void)playerStateDidChange:(SPTPlayerState *)state {
    [self.info playingStateChanged];
}
@end
static char kLogoNameKey, kPlayWatchKey, kLogoTokenKey;

// The artist's own logo (Kit/SGRLogo.h) in place of the name, else Apple Music's logo for the artist, where Apple Music
// has one. Asked once per name (a pick or a removal clears the memory); the catalog keeps Apple's
// answer. Of the answers that come back only the newest is shown.
static NSString *artistIDOf(UIView *header);

static void showLogo(SGRHeaderInfo *info, NSString *name, UIView *header) {
    NSString *asked = objc_getAssociatedObject(info, &kLogoNameKey);
    if (!name.length || !SGEnabled(SGRKeyArtistLogo) || [asked isEqualToString:name]) return;
    // After the check above: this runs at every layout of the header, and the id is a walk of the page. A page whose
    // id is not known yet is remembered apart, and asked again only once the id is there.
    NSString *artistID = artistIDOf(header);
    NSString *unsure = [name stringByAppendingString:@"\n"];
    if (!artistID && [asked isEqualToString:unsure]) return;
    objc_setAssociatedObject(info, &kLogoNameKey, artistID ? name : unsure, OBJC_ASSOCIATION_COPY_NONATOMIC);
    id token = [NSObject new];
    objc_setAssociatedObject(info, &kLogoTokenKey, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak SGRHeaderInfo *weakInfo = info;
    void (^show)(SGRLogo *, NSString *) = ^(SGRLogo *logo, NSString *whose) {
        SGRHeaderInfo *shown = weakInfo;
        if (!shown || objc_getAssociatedObject(shown, &kLogoTokenKey) != token) return;
        SGRShowLogo(shown, logo);
        if (logo) SGLog(@"redesign artist: %@ logo for %@", whose, name);
    };
    void (^apple)(void) = ^{
        CGFloat pixels = UIScreen.mainScreen.bounds.size.width * UIScreen.mainScreen.scale;
        SGMotionArtistLogo(name, pixels, ^(UIImage *logo) { show(logo ? [SGRLogo logoWithImage:logo] : nil, @"Apple Music's"); });
    };
    if (!artistID || !SGRHasLogo(artistID)) return apple();
    // A file that cannot be read leaves Apple's logo.
    SGRLoadLogo(artistID, ^(SGRLogo *own) { if (own) show(own, @"the own"); else apple(); });
}

static NSString *firstText(UIView *root) {
    __block NSString *found = nil;
    SGFirstView(root, ^BOOL(UIView *v) {
        if (![v isKindOfClass:UILabel.class]) return NO;
        found = trimmed(((UILabel *)v).text);
        return found != nil;
    });
    return found;
}

// The TemplateKit container the header sits in, which scrolls with the page.
static UIView *containerOf(UIView *header) {
    for (UIView *v = header.superview; v; v = v.superview) {
        if (SGClassNamed(v.class, @"HeaderContainer")) return v;
    }
    return nil;
}

static id ivarNamed(UIView *view, const char *name) {
    Ivar ivar = class_getInstanceVariable(view.class, name);
    return ivar ? object_getIvar(view, ivar) : nil;
}

static NSString *artistIDOf(UIView *header) {
    UIView *more = SGRFindByIdentifier(header, @"Components.UI.ContextMenuButton*", &kMoreKey);
    return SGRArtistID(SGRArtistPageOf(containerOf(header)), more.accessibilityIdentifier);
}

#pragma mark - the photo, full bleed

// The picture across the top of the page with the field showing through the bottom of it: the Kit's stretching
// hero (SGRStretchHero.h), whose bottom is masked away as the playlist's and the album's are, under a scrim for
// the status bar. Pulled down past the top, it grows upward by as much, so the photo stays one piece with the
// name and the list under it and zooms in, as the Music app's does, rather than sliding down and leaving the
// field showing above it (issue #169). The photo fills the hero's content, so a pull only resizes it.
// The Kit's placement, overridden below to start the hero above the page's top.
@interface SGRStretchHero (ArtistTopOverscan)
- (void)sgr_placeForPull:(CGFloat)pull;
@end

@interface SGRArtistHero : SGRStretchHero
@property (nonatomic, readonly) UIImageView *picture;
// The photo in Spotify's artwork view, and every photo it puts there afterward: the hero keeps itself
// right, rather than being handed a picture on each of the header's passes and staying empty between them.
// The same view again only re-reads it.
- (void)followArtwork:(UIImageView *)source;
@end

@implementation SGRArtistHero {
    __weak UIImageView *_artwork;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.logName = @"artist";
    _picture = [[UIImageView alloc] initWithFrame:self.bounds];
    _picture.contentMode = UIViewContentModeScaleAspectFill;
    _picture.clipsToBounds = YES;
    _picture.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.content addSubview:_picture];
    return self;
}

// The hero starts up to 36pt higher than the Kit places it, under the status bar, and is as much taller; its lower
// edge stays where the Kit puts it, so nothing new covers the list. Placed in one write: the Kit's frame then ours
// would be two frame changes, and a hero taller than its rest height is placed on every step of the scroll.
- (void)sgr_placeForPull:(CGFloat)pull {
    UIView *host = self.superview;
    CGFloat overhang = self.window ? MIN(36, MAX(0, self.window.safeAreaInsets.top)) : 0;
    if (self.sideways || overhang < 1 || !host || self.restHeight < 1 || host.bounds.size.width < 1) {
        [super sgr_placeForPull:pull];
        return;
    }
    CGRect across = SGRCoverAcross(host);
    CGRect placed = CGRectMake(CGRectGetMinX(across), -pull - overhang, across.size.width, self.restHeight + pull + overhang);
    if (!CGRectEqualToRect(self.frame, placed)) self.frame = placed;
    SGRFadeUnderPlayer(self, host);
}

- (void)followArtwork:(UIImageView *)source {
    if (!source) return;
    [self takeArtwork:source late:NO];
    if (_artwork == source) return;
    _artwork = source;
    __weak SGRArtistHero *weakSelf = self;
    SGRObserveImage(source, NULL, ^(UIImageView *view) { [weakSelf takeArtwork:view late:YES]; });
}

// The mean luminance of the band of `image` the scrim covers, as the hero shows it (aspect fill, the top of a picture
// taller than the hero kept): drawn into a few pixels and averaged.
static CGFloat topBrightness(UIImage *image, CGSize shown) {
    CGSize size = image.size;
    if (size.width < 1 || size.height < 1 || shown.width < 1 || shown.height < 1) return 0;
    CGFloat scale = MAX(shown.width / size.width, shown.height / size.height);
    CGFloat band = MIN(SGRStretchHeroScrim, shown.height) / scale;
    CGFloat inset = (size.width - shown.width / scale) / 2;
    enum { W = 12, H = 3 };
    uint8_t pixels[W * H * 4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, W, H, 8, W * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return 0;
    UIGraphicsPushContext(context);
    CGContextTranslateCTM(context, 0, H);
    CGContextScaleCTM(context, 1, -1);
    CGFloat sx = W / (size.width - 2 * inset), sy = H / band;
    [image drawInRect:CGRectMake(-inset * sx, 0, size.width * sx, size.height * sy)];
    UIGraphicsPopContext();
    CGContextRelease(context);
    CGFloat sum = 0;
    for (int i = 0; i < W * H; i++) {
        sum += (0.2126 * pixels[i * 4] + 0.7152 * pixels[i * 4 + 1] + 0.0722 * pixels[i * 4 + 2]) / 255.0;
    }
    return sum / (W * H);
}

- (void)darkenScrimFor:(UIImage *)image {
    CGSize shown = self.bounds.size.width > 0 ? self.bounds.size : CGSizeMake(UIScreen.mainScreen.bounds.size.width, SGRStretchHeroScrim * 3);
    CGFloat light = topBrightness(image, shown);
    CGFloat t = MAX(0, MIN(1, (light - kBrightFrom) / (1 - kBrightFrom)));
    CGFloat alpha = SGRStretchHeroScrimAlpha + (kBrightScrimAlpha - SGRStretchHeroScrimAlpha) * t;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.scrim.colors = @[(id)[UIColor colorWithWhite:0 alpha:alpha].CGColor, (id)UIColor.clearColor.CGColor];
    [CATransaction commit];
}

// `late` is a photo that arrived after the header had laid out -- the artist opened for the first time,
// whose picture is still being fetched while the page is already on screen (issue #52). The log line says
// once that the watch, and not one of the header's passes, is what filled the hero.
- (void)takeArtwork:(UIImageView *)source late:(BOOL)late {
    UIImage *image = source.image;
    if (!image || _picture.image == image) return;
    _picture.image = image;
    [self darkenScrimFor:image];
    SGRArtistSetArtwork(self, image);
    static BOOL logged;
    if (late && !logged) {
        logged = YES;
        SGLog(@"redesign artist: the photo landed after the header had laid out; the hero took it");
    }
}

@end

// The image view of Spotify's artwork: the one with the photo in it, or, before the photo has been fetched,
// the empty one it will land in, so it can be watched from the first pass. Either way one the size of the
// picture, never a small placeholder glyph beside it.
static UIImageView *photoIn(UIView *artwork) {
    __block UIImageView *found = nil, *empty = nil;
    SGForEachView(artwork, ^(UIView *v) {
        if (found || ![v isKindOfClass:UIImageView.class]) return;
        UIImageView *image = (UIImageView *)v;
        if (image.bounds.size.width < kMinCover) return;
        if (image.image) found = image;
        else if (!empty) empty = image;
    });
    return found ?: empty;
}

// The picture from the top of the container down to `bottom`, which comes from the container at rest and only
// ever grows, so it does not change size while the page loads or scrolls. On a phone on its side it is at `sideways` instead.
static void applyHero(UIView *container, UIView *artwork, CGFloat bottom, CGRect sideways) {
    SGRArtistHero *hero = objc_getAssociatedObject(container, &kHeroKey);
    if (!hero) {
        hero = [[SGRArtistHero alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(container, &kHeroKey, hero, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (hero.superview != container) [container insertSubview:hero atIndex:0];
    else if (container.subviews.firstObject != hero) [container sendSubviewToBack:hero];

    hero.sidewaysFrame = sideways;
    if (!CGRectIsEmpty(sideways)) {
        [hero followArtwork:photoIn(artwork)];
        return;
    }
    CGFloat height = [objc_getAssociatedObject(hero, &kHeroHeightKey) doubleValue];
    if (bottom > height + 0.5) {
        height = round(bottom);
        objc_setAssociatedObject(hero, &kHeroHeightKey, @(height), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGLog(@"redesign artist: hero %.0fpt across the top of the page", height);
    }
    if (height < kMinHero) return;
    hero.restHeight = height;
    [hero sgr_place];
    [hero followArtwork:photoIn(artwork)];
}

#pragma mark - the header's pass

static void applyHeader(UIView *header, BOOL full);
static void applyContent(UIView *header, UIView *container, SGRHeaderInfo *info, NSString *name, UIView *listeners, UIColor *fieldColor);

// Drawn by nothing, whatever Spotify does to it: an empty mask, which -setHidden: and alpha never touch.
static void maskGradient(UIView *view) {
    if (SGClassNamed(view.class, @"GradientView") && !view.layer.mask) view.layer.mask = [CALayer layer];
}

// Spotify's navigation bar, the one part of the header kept: collapsed, it is where the name is. Its gradient
// is a flat dark band over the field, as the album's was (Album/AlbumHeader.x); the soft top edge every
// redesigned page has keeps the name legible instead.
static UIView *keepBar(UIView *header) {
    UIView *foreground = nil;
    for (UIView *sub in header.subviews) {
        if (SGClassNamed(sub.class, @"HeaderForegroundView")) foreground = sub;
    }
    // On every pass: Spotify adds the bar's gradient as the page scrolls, after the first pass has looked
    // (scrolled, the bar's GradientView had no mask).
    if (foreground) SGForEachView(foreground, ^(UIView *v) { maskGradient(v); });
    return foreground;
}

// `full` NO is the header's own pass: a step of the collapse (its height changed, its width did not) then only
// moves and fades, unless the name or the listeners changed; any other pass and the row's take everything again.
static void applyHeader(UIView *header, BOOL full) {
    CGSize size = header.bounds.size;
    NSValue *last = objc_getAssociatedObject(header, &kSizeKey);
    if (!full) full = !last || last.CGSizeValue.width != size.width || last.CGSizeValue.height == size.height;
    UIView *container = containerOf(header);
    UIView *artwork = SGRFindByIdentifier(header, @"Components.Header.UI.ArtworkImage", &kArtworkKey);
    UIView *page = SGRArtistPageOf(container);
    if (!container || !artwork || !page) return;
    objc_setAssociatedObject(header, &kSizeKey, [NSValue valueWithCGSize:size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UIView *bar = keepBar(header);
    // Spotify's "AI Persona", in a plain view that has the tap; there only for such an artist, with Spotify's flag on
    // (Shared/Flags/AIBadges.m). Looked for here, not through the whole header: this runs on every step of a scroll.
    UIView *badge = nil;
    for (UIView *sub in header.subviews) {
        if (sub != bar) blank(sub);
        if (!badge && [sub.subviews.firstObject.accessibilityIdentifier isEqualToString:@"ImageHeaderView.AiPersonaBadge"]) badge = sub;
    }

    SGRHeaderInfo *info = objc_getAssociatedObject(container, &kInfoKey);
    if (!info) {
        info = [[SGRHeaderInfo alloc] initWithFrame:CGRectZero];
        // Follow's only state is its title in the app's language, so the glyph takes it from the collection.
        __weak UIView *weakPage = SGRArtistPageOf(container);
        __weak SGRHeaderInfo *weakInfo = info;
        __weak UIView *weakHeader = header;
        info.trailingState = ^BOOL(BOOL *on) {
            UIView *more = SGRFindByIdentifier(weakHeader, @"Components.UI.ContextMenuButton*", &kMoreKey);
            return SGRArtistFollowing(weakPage, more.accessibilityIdentifier, on, ^{ [weakInfo trailingStateChanged]; });
        };
        // The "i" opens About where Spotify's card further down the page does: the spotify:artist:<id>:about link.
        info.infoAction = ^{
            UIView *more = SGRFindByIdentifier(weakHeader, @"Components.UI.ContextMenuButton*", &kMoreKey);
            NSURL *artist = SGRArtistURI(weakPage, more.accessibilityIdentifier);
            NSURL *about = artist ? [NSURL URLWithString:[artist.absoluteString stringByAppendingString:@":about"]] : nil;
            SGLog(@"redesign artist: About opens %@", about.absoluteString);
            if (about) SGOpenSpotifyURI(about);
        };
        info.playing = ^BOOL {
            UIView *more = SGRFindByIdentifier(weakHeader, @"Components.UI.ContextMenuButton*", &kMoreKey);
            return SGRArtistPlaying(weakPage, more.accessibilityIdentifier);
        };
        SGRArtistPlayWatch *watch = [SGRArtistPlayWatch new];
        watch.info = info;
        objc_setAssociatedObject(info, &kPlayWatchKey, watch, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGAddPlayerStateObserver(watch);
        info.titleImageScaled = ^{ [weakHeader setNeedsLayout]; };
        // A long press of the name or the logo: choose an own logo, or remove it. Only where the logos are on.
        info.titleMenu = ^UIMenu *{
            NSString *artistID = weakHeader ? artistIDOf(weakHeader) : nil;
            if (!artistID || !SGEnabled(SGRKeyArtistLogo)) return nil;
            void (^changed)(void) = ^{
                objc_setAssociatedObject(weakInfo, &kLogoNameKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
                if (weakHeader) applyHeader(weakHeader, YES);
            };
            return SGRLogoMenu(artistID, weakInfo, changed);
        };
        info.trailingOffSymbol = @"person.badge.plus";
        info.trailingOnSymbol = @"person.fill.checkmark";
        objc_setAssociatedObject(container, &kInfoKey, info, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (info.superview != container) {
        [container addSubview:info];
        if (SGRSideways(container)) [container setNeedsLayout];
    }
    SGRForgetSideways(header, ^{
        objc_setAssociatedObject(container, &kContainerHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(objc_getAssociatedObject(container, &kHeroKey), &kHeroHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [info fadeUnderBarOf:nil];
    });
    BOOL sideways = SGRSideways(container);
    info.leading = sideways;
    setFrame(info, SGRHeaderRoom(container));

    UIView *title = SGRFindByIdentifier(header, @"Encore.AdaptiveTitle", &kTitleKey);
    UIView *listeners = SGRFindByIdentifier(header, @"Components.Header.UI.Metadata", &kMetaKey);
    NSString *name = firstText(title) ?: firstText(bar);
    // The badge on the line under the name; a tap opens Spotify's explanation of it.
    full |= [info showTitle:name creator:firstText(badge) length:firstText(listeners) about:nil];
    [info showCreatorLink:badge];
    // Play's glyph and word are drawn in the field's color, which lands whenever the photo's has been read.
    UIColor *fieldColor = SGRArtistFieldColor(container);
    full |= ![fieldColor isEqual:info.handedPlayColor];
    // Until the buttons' row is found and watched, every pass looks for it: it can arrive after the last full one.
    full |= !info.rowFound;
    if (full) {
        info.handedPlayColor = fieldColor;
        applyContent(header, container, info, name, listeners, fieldColor);
    }

    // Collapsing, the text would pass over Spotify's bar with the name in it: it goes over the last kFade of
    // the collapse, from the header's own height, which this pass runs on every step of. More stays: it is
    // outside the header and has nothing to pass over. Upright from iOS 26 on nothing fades: it goes under the shade of
    // the page's own bar title (SGRBarTitle.h).
    CGFloat alpha = MAX(0, MIN(1, (header.bounds.size.height - (sideways ? kSidewaysBar : kBar)) / (sideways ? kSidewaysFade : kFade)));
    if (!sideways && !SGBelowiOS26()) alpha = 1;
    if (fabs(info.alpha - alpha) > 0.01) info.alpha = alpha;
    if (sideways && alpha > 0) [info fadeUnderBarOf:page];
    SGRBarTitleFollow(page, info, nil, !SGEnabled(SGRKeyArtistHideTabs));

    // The picture reaches to where the content's top is at rest, plus the name. The container keeps its
    // height as the header collapses, and only ever grows as the page loads. Not while the page is pulled down
    // past its top: should Spotify grow the container with the pull, that height is not the rest, and the hero
    // would stay that much too tall once the page is let go.
    CGFloat rest = [objc_getAssociatedObject(container, &kContainerHeightKey) doubleValue];
    SGRArtistHero *hero = objc_getAssociatedObject(container, &kHeroKey);
    if (container.bounds.size.height > rest && hero.pull <= 0) {
        rest = container.bounds.size.height;
        objc_setAssociatedObject(container, &kContainerHeightKey, @(rest), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGFloat bottom = rest - SGRHeaderInfoBottom - [info contentHeightForWidth:SGRHeaderRoom(container).size.width] + SGRHeaderInfoTitleRise;
    applyHero(container, artwork, bottom, SGRSidewaysCoverIn(container));
    // The cover beside the text goes with it.
    hero = objc_getAssociatedObject(container, &kHeroKey);
    CGFloat shown = sideways ? alpha : 1;
    if (SGRAppTurns() && hero.alpha != shown) hero.alpha = shown;
}

// What the header shows besides its text: the logo, the buttons, More, and the watch on the buttons' row.
static void applyContent(UIView *header, UIView *container, SGRHeaderInfo *info, NSString *name, UIView *listeners, UIColor *fieldColor) {
    showLogo(info, name, header);

    UIView *play = SGRFindByIdentifier(header, @"header-play-button", &kPlayKey);
    UIView *follow = SGRFindByIdentifier(header, @"Curation.FollowButtonElementKit.FollowButton", &kFollowKey);
    UIView *more = SGRFindByIdentifier(header, @"Components.UI.ContextMenuButton*", &kMoreKey);
    UIView *page = SGRArtistPageOf(container);
    [info showArtistInfoPlay:play trailing:follow downloadAction:artistDownloads(info, page, more, name) playColor:fieldColor];

    // More, in the top trailing corner of the page itself rather than of the container, which scrolls away
    // with the photo: pinned there it is the same button in the same place on the album and the playlist,
    // and the page keeps it however far down the list one is (issue #57).
    SGRPinnedMore(page, &kMoreButtonKey, more);
    SGRPinnedBack(page, header);

    // The buttons arrive after the header has laid out, in a row that keeps its size and so lays nothing out
    // again (Native/Artist/Artist.x): the row's own pass is watched, a plain UIStackView.
    UIView *row = play ?: follow;
    while (row && row.superview != header) row = row.superview;
    if (row && [row class] == UIStackView.class && !objc_getAssociatedObject(row, &kRowWatchedKey)) {
        objc_setAssociatedObject(row, &kRowWatchedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIView *weakHeader = header;
        SGRObserveLayout(row, ^(UIView *view) {
            if (weakHeader) applyHeader(weakHeader, YES);
        });
    }
    if (row && objc_getAssociatedObject(row, &kRowWatchedKey)) info.rowFound = YES;

    static BOOL logged;
    if (!logged && header.window && name) {
        logged = YES;
        SGLog(@"redesign artist: own block \"%@\", \"%@\"; play %@, follow %@, more %@", name,
              firstText(listeners) ?: @"no listeners", play ? @"found" : @"missing",
              follow ? @"found" : @"missing", more ? @"found" : @"missing");
    }
}

// Scrolled, Spotify fades UIKit's navigation bar in over the artist page with an opaque black background
// (SPNavigationBar's _UIBarBackground, 116pt), where the album's own bar lets the page's field show through
// (issue #28). The page's item gets the same bar with no background, again whenever Spotify sets its own.
static void clearNavigationBar(UIView *header) {
    static char kClearKey;
    UIResponder *responder = header;
    while (responder && !([responder isKindOfClass:UIViewController.class]
                          && [((UIViewController *)responder).parentViewController isKindOfClass:UINavigationController.class]))
        responder = responder.nextResponder;
    UIViewController *page = (UIViewController *)responder;
    if (!page) return;
    UINavigationItem *item = page.navigationItem;
    UINavigationBarAppearance *clear = objc_getAssociatedObject(page, &kClearKey);
    if (clear && item.standardAppearance == clear && item.scrollEdgeAppearance == clear) return;
    if (!clear) {
        clear = [page.navigationController.navigationBar.standardAppearance copy] ?: [UINavigationBarAppearance new];
        [clear configureWithTransparentBackground];
        objc_setAssociatedObject(page, &kClearKey, clear, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    item.standardAppearance = clear;
    item.scrollEdgeAppearance = clear;
    item.compactAppearance = clear;
    item.compactScrollEdgeAppearance = clear;
}

%hook _TtC35CreativeWorkPlatform_ImageHeaderKit15ImageHeaderView
- (void)layoutSubviews {
    %orig;
    applyHeader((UIView *)self, NO);
    clearNavigationBar((UIView *)self);
}
%end

// The bar is Spotify's, so its gradient is masked from the bar's own passes too: the header lays out only when
// the page's header does, and a gradient added to the bar between two of those showed as a band under the name.
%hook _TtC28EncoreConsumerMobile_BaseKit19HeaderNavigationBar
- (void)layoutSubviews {
    %orig;
    UIView *bar = (UIView *)self;
    if (!SGRArtistPageOf(bar)) return;
    SGRBarTitleReplace(bar);
    for (UIView *sub in bar.subviews) maskGradient(sub);
}

- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (SGRArtistPageOf((UIView *)self)) maskGradient(subview);
}
%end

// Spotify makes the header as tall as the page is wide, measured again on every pass, and takes what was scrolled off it: on a
// phone on its side it never got down to the bar. `tracker` is as far down as the page is scrolled.
%group SGRArtistSideways
%hook SGHeaderContainer
- (void)layoutSubviews {
    %orig;
    UIView *container = (UIView *)self;
    if (!SGRSideways(container) || !objc_getAssociatedObject(container, &kInfoKey)) return;
    NSLayoutConstraint *room = ivarNamed(container, "containerHeightConstraint"), *header = ivarNamed(container, "headerViewHeightConstraint");
    UIView *tracker = ivarNamed(container, "tracker");
    room.constant = SGRSidewaysHeaderHeight();
    header.constant = SGRSidewaysHeaderHeight() - CGRectGetMinY(tracker.frame);
}
%end
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    if (SGRAppTurns()) {
        Class container = SGRPrivateSwiftClass(@"CreativeWorkPlatform_TemplateKit", @"HeaderContainer");
        if (container) %init(SGRArtistSideways, SGHeaderContainer = container);
        else SGLog(@"redesign artist: no HeaderContainer, so the header does not collapse on a phone on its side");
    }
    SGRequireClasses(@[
        @"_TtC35CreativeWorkPlatform_ImageHeaderKit15ImageHeaderView",
        @"_TtC28EncoreConsumerMobile_BaseKit19HeaderNavigationBar",
    ]);
}
