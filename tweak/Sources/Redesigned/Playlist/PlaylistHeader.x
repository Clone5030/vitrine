// Playlist redesign: the header the Music app gives a playlist (iOS 26.4). The cover runs full bleed across
// the top of the page and dissolves into the page's color; the title, the creator and the length are centered
// on the bottom of that dissolve, above the playback and library controls and the description.
//
// Tree (trees/clean/playlist/01.txt:640-869). Spotify's header is id=PL.Header, and at rest its
// HeaderContentLayout starts at the very top of the page. It holds exactly two things:
//
//     Components.Header.UI.ArtworkImage   a ShadowContainer, the cover square, centered at {80, 68} 243x243
//     the block                           a plain UIView at {0, 327} 386x178: a column of title, description,
//                                         creator row and length, and under it the action row
//
// A mix Spotify makes (Indie Rock Mix, Discover Weekly) is laid out the same way but draws its cover
// differently: there is no artwork square, and in its place a HeaderFullbleedCentralView holds the picture
// full bleed with Spotify's own big title over the bottom of it (trees/continuous/4.txt:1066). So the cover
// is whichever of the two the layout has, and the block is the one thing that is neither.
//
// Nothing is measured from what the header shows: -[SPTFreeTierPlaylistEncoreHeaderViewController update]
// counts a stored fullHeaderHeight and pins headerViewHeightConstraint to it. So the redesign changes no
// height but for a square cover (fitSquare): the cover's square is where the full bleed picture goes, and the block keeps its place, its size
// and its fading as the header collapses.
//
// What is in the block is the redesign's own (the Kit's SGRHeaderInfo), not Spotify's rearranged. Moving Spotify's
// column and controls meant answering every layout pass of theirs -- stacks re-arranging, Auto Layout putting
// frames back, buttons flashing where Spotify wanted them -- so Spotify's contents of the block are concealed
// whole and one view of the redesign's own is drawn in their place, which nothing of Spotify's lays out. It
// reads what it shows from the page's view model (FTPViewModelImplementation: the name, the description,
// whose playlist it is; device 2026-09-18) and from Spotify's concealed labels where the model has no getter
// (the creator, and the length line, already in the app's language). Its buttons draw Spotify's glyphs and
// fire Spotify's own concealed controls, so every action, state and language stays Spotify's.
#import "Core/SGCore.h"
#import "Core/SGEntities.h"
#import "Settings/SGPageStyle.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRSearchDock.h"
#import "Playlist.h"
#import "Redesigned/Kit/SGRDrawnCover.h"
#import <objc/message.h>

// How much of the cover's height the dissolve into the field covers, and the scrim over the top of it that
// keeps the status bar and the back button legible on a bright picture.
static const CGFloat kDissolve = 0.46, kTopScrim = 140, kTopScrimAlpha = 0.28;
// A header whose cover square is smaller than this is one mid collapse or mid load, not one to measure
// the hero from; and an artwork view narrower than this is a placeholder glyph rather than the cover.
static const CGFloat kMinHero = 120, kMinCover = 80;
// Give the native header rubber band a head start; the search is a separate gesture phase.
static const CGFloat kFindPullLeadIn = 50, kFindPullDistance = 42;
static char kFindPullKey, kFindActionKey;

static char kCoverKey, kMetaKey, kPlayKey, kLayoutKey, kToolbarKey, kScrimKey, kBarScrimKey;
static char kShuffleKey, kAddKey, kInfoKey, kBlockHeightKey, kBlockWatchedKey, kLiftKey;
static char kAccessoryKey, kListKey, kListHeroKey, kListBarKey, kSquareFitKey, kWideFindKey;
static char kHeroKey, kHeroHeightKey, kRestPlaneKey, kRowKey, kRowWatchedKey, kMoreKey, kCreatorKey, kPinnedMoreKey, kSortKey, kTitleKey;

#pragma mark - finding things

@interface SGRWeakView : NSObject
@property (nonatomic, weak) UIView *view;
@end
@implementation SGRWeakView
@end

// The page the header is on: FTPViewController's own view -- or, for the songs the user liked by one artist,
// CollectionArtistViewController's, the same header kit with no cover -- which holds the field, the list and the
// header and does not scroll. Walked from the header rather than taken off sgr_playlistRoot, so a playlist under
// another one on the stack pins its own ⋯ and not the one on top.
UIView *SGRPlaylistPageOf(UIView *view) {
    for (UIResponder *r = view; r; r = r.nextResponder) {
        if (![r isKindOfClass:UIViewController.class]) continue;
        if (SGClassNamed(r.class, @"FTPViewController") || SGClassEndsWith(r.class, @"CollectionArtistViewController"))
            return ((UIViewController *)r).viewIfLoaded;
    }
    return nil;
}

UIViewController *SGRPlaylistHeaderOf(UIView *view) {
    for (UIResponder *r = view; r; r = r.nextResponder) {
        if (![r isKindOfClass:UIViewController.class]) continue;
        return SGClassNamed(r.class, @"FreeTierPlaylist") || SGClassEndsWith(r.class, @"CollectionArtistHeaderViewController")
                   ? (UIViewController *)r : nil;
    }
    return nil;
}

// Invisible for good, whatever Spotify does to it. It fades its cover square and its color wash back in
// from the scroll itself (trees/continuous/1.txt, 2026-09-17), which a hidden layer shrugs off; but pressing
// Play reconfigures the header, and that shows the wash, the find bar and the play disc again with
// -setHidden:NO, which writes the layer's own hidden and so undid this: the wash came back over the
// picture as a dark band and the green disc beside the capsule (trees/continuous/1.txt, 2026-09-18).
//
// So two things, each for what the other cannot do. `hidden` on the layer costs nothing while it holds --
// the layer is not drawn at all -- and, unlike -[UIView setHidden:], tells neither KVO nor the stack views,
// which is what makes it safe on Spotify's Encore layouts. An empty mask is what holds when Spotify shows
// the view anyway: nothing Spotify does to these views touches a mask, and a layer masked by nothing draws
// nothing. The album page found the same (Album/AlbumHeader.x) and masks its gradients.
static void conceal(UIView *view) {
    if (!view) return;
    if (!view.layer.hidden) view.layer.hidden = YES;
    if (!view.layer.mask) view.layer.mask = [CALayer layer];
    if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
    view.accessibilityElementsHidden = YES;
}

static UIView *firstOfClass(UIView *root, Class wanted) {
    return SGFirstView(root, ^BOOL(UIView *v) {
        return [v isKindOfClass:wanted];
    });
}

#pragma mark - the cover, full bleed

// The picture across the top of the page, a scrim over its top for the status bar, and its bottom masked
// away so the field shows through whatever color it is at that height: pulled down, the hero ends where
// the field is already fading to black, and a fade to the field's flat color showed as an edge.
@interface SGRPlaylistHero : UIView
@property (nonatomic, readonly) UIImageView *picture;
@property (nonatomic) CGFloat coverPixels;   // the widest copy of the artwork it has been shown
// The cover in Spotify's artwork view, and every cover it puts there afterward: the hero keeps itself
// right, rather than being handed a picture on each of the header's passes and staying empty between them.
- (void)followCover:(UIImageView *)source;
// A picture that is in no view of Spotify's: one of PlaylistLiked.x's.
- (void)takeImage:(UIImage *)image;
// A drawn cover across the page: how tall it is with the list at rest.
@property (nonatomic) CGFloat restHeight;
// Full bleed covers off: the picture as the centered square a playlist has then, rather than across the page.
@property (nonatomic) BOOL square;
// The CD cover (SGRKeyAlbumDisc): the disc beside the square, nil unless that is picked.
@property (nonatomic, strong) SGRDiscView *disc;
// The shadow under the upright square, a view of its own as the hero clips; nil until there is such a square. With Full
// bleed covers off the hero draws the square in place of Spotify's picture, in the header's block, so it scrolls away with
// the title as an album's does, neither shrinking nor fading.
@property (nonatomic, strong) UIView *shade;
// How far down the header a drawn page's block starts with the list at rest, 0 before it is seen there.
@property (nonatomic) CGFloat restBlockTop;
@end

@interface SGRPlaylistShade : UIView
@end
@implementation SGRPlaylistShade

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    SGRSquareCoverShadow(self.layer);
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:SGRRadiusHeaderCover].CGPath;
}

@end

@implementation SGRPlaylistHero {
    CAGradientLayer *_scrim, *_dissolve;   // the dissolve is the layer's mask
    __weak UIImageView *_cover;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    self.clipsToBounds = YES;

    _picture = [[UIImageView alloc] initWithFrame:self.bounds];
    _picture.contentMode = UIViewContentModeScaleAspectFill;
    _picture.clipsToBounds = YES;
    _picture.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:_picture];

    // Above the picture's own layer whatever else is added to the view later.
    _scrim = [CAGradientLayer layer];
    _scrim.zPosition = 1;
    _scrim.colors = @[(id)[UIColor colorWithWhite:0 alpha:kTopScrimAlpha].CGColor, (id)UIColor.clearColor.CGColor];
    [self.layer addSublayer:_scrim];

    _dissolve = [CAGradientLayer layer];
    _dissolve.colors = @[(id)UIColor.blackColor.CGColor, (id)UIColor.blackColor.CGColor,
                         (id)[UIColor colorWithWhite:0 alpha:0.28].CGColor, (id)UIColor.clearColor.CGColor];
    self.layer.mask = _dissolve;
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _scrim.frame = CGRectMake(0, 0, bounds.size.width, MIN(kTopScrim, bounds.size.height));
    CGFloat height = MAX(1, bounds.size.height), fade = round(height * kDissolve);
    _dissolve.frame = bounds;
    _dissolve.locations = @[@0, @((height - fade) / height), @((height - fade * 0.38) / height), @1];
    [CATransaction commit];
}

- (void)takeImage:(UIImage *)image {
    if (!image) return;
    // The page's field takes its color from the same picture. Handed over on every call, since a hero not yet on
    // the page finds no field; the field ignores a picture it already has.
    SGRPlaylistSetArtwork(self, image);
    if (_picture.image == image) return;
    self.coverPixels = image.size.width;
    _picture.image = image;
    _disc.artwork = image;
    _shade.alpha = 1;   // no shadow of a square with nothing in it
    [_disc slideOutFrom:CGRectGetMidX(self.frame)];   // once placed: it waited for the cover
}

- (void)setSquare:(BOOL)square {
    if (square == _square) return;
    _square = square;
    _scrim.hidden = square;
    self.layer.mask = square ? nil : _dissolve;
    self.layer.cornerRadius = square ? SGRRadiusHeaderCover : 0;
}

- (void)followCover:(UIImageView *)source {
    if (!source) return;
    [self takeCover:source late:NO];
    if (_cover == source) return;
    _cover = source;
    __weak SGRPlaylistHero *weakSelf = self;
    SGRObserveImage(source, NULL, ^(UIImageView *view) { [weakSelf takeCover:view late:YES]; });
}

// Spotify loads the artwork at the size the cover square is asking for, and the square shrinks as the
// header collapses: scrolled down it swapped a 105px copy in for the 254px one and the picture across the
// top of the page went soft with it (trees/continuous/2.txt, 2026-09-17). So a copy is taken only while the
// square is still at full size, which is the only time Spotify asks for one worth showing.
//
// `late` is a cover that arrived after the header had laid out -- a playlist opened for the first time,
// whose artwork is still being fetched while the page is already on screen. The log line says once that the
// watch, and not one of the header's passes, is what filled the hero.
- (void)takeCover:(UIImageView *)source late:(BOOL)late {
    UIImage *image = source.image;
    if (!image || source.bounds.size.width < kMinHero) return;

    // The same picture again is still handed on: the field may not have had it (-takeImage:).
    BOOL same = _picture.image == image;
    [self takeImage:image];
    static BOOL logged;
    if (late && !same && !logged) {
        logged = YES;
        SGLog(@"redesign playlist: the cover landed after the header had laid out; the hero took it");
    }
}

@end

// The image view of Spotify's artwork square: the one with the cover in it, or, before the cover has been
// fetched, the empty one it will land in, so it can be watched from the first pass.
static UIImageView *coverImageIn(UIView *cover) {
    __block UIImageView *found = nil, *empty = nil;
    SGForEachView(cover, ^(UIView *v) {
        // The CD's own pictures, in the square with the cover, are not it.
        if (found || ![v isKindOfClass:UIImageView.class] || [v.superview isKindOfClass:SGRDiscView.class]) return;
        UIImageView *image = (UIImageView *)v;
        if (image.bounds.size.width < kMinCover) return;
        if (image.image) found = image;
        else if (!empty) empty = image;
    });
    return found ?: empty;
}

// Between a cover that rides in the block and the block, as Spotify has it under its square.
static const CGFloat kRideGap = 16;
// The bar over a header, under the safe area.
static const CGFloat kNavBar = 44;

// Full bleed covers is off with the CD picked, from the launch after.
static BOOL discPicked(void) {
    return SGHidden(SGRKeyAlbumDisc) && !SGRFullBleedCovers();
}

// The side of a playlist's square cover: beside a CD it is the size of an album's there.
CGFloat SGRPlaylistSquareSide(CGFloat width, UIWindow *window) {
    if (!discPicked()) return SGRSquareCoverSide(width);
    return SGRDiscCoverSide(width, (window ?: SGTopController().view.window).safeAreaInsets.top);
}

// A drawn full bleed cover by how far the list is scrolled: up with the list and fading as an album's picture does, which
// Spotify fades with its header, over the picture's height less the bar's. Below 0 `scrolled` is a pull, which the picture
// grows by. An upright square is not placed here: it rides in the block (applyHero).
static void placeDrawn(SGRPlaylistHero *hero, CGFloat scrolled) {
    CGRect across = SGRCoverAcross(hero.superview);
    CGFloat pull = MAX(0, -scrolled);
    scrolled = MAX(0, scrolled);
    CGFloat end = MAX(1, hero.restHeight - hero.window.safeAreaInsets.top - kNavBar);
    CGFloat alpha = MAX(0, MIN(1, 1 - scrolled / end));
    CGRect frame = CGRectMake(CGRectGetMinX(across), -scrolled, across.size.width, hero.restHeight + pull);
    // Sized from the scroll alone: the plane goes from collapsed to full height under a page that opened scrolled, and
    // took the picture with it, down over the songs (iPhone, 9.2.10, 2026-12-22).
    if (hero.autoresizingMask != UIViewAutoresizingNone) hero.autoresizingMask = UIViewAutoresizingNone;
    if (hero.alpha != alpha) hero.alpha = alpha;
    if (!CGRectEqualToRect(hero.frame, frame)) hero.frame = frame;
    SGRFadeUnderPlayer(hero.picture, hero.superview);
}

// How far `list` is scrolled from its rest, where a find bar `bar` tall is still above the screen.
static CGFloat scrolledFrom(UIScrollView *list, CGFloat bar) {
    return list ? list.contentOffset.y + list.adjustedContentInset.top - bar : 0;
}

// The list's own pass: the disc's reflections turn with the scroll. The square itself rides in the header, which moves it.
void SGRPlaylistSquareScrolled(UIScrollView *list) {
    SGRPlaylistHero *hero = (SGRPlaylistHero *)((SGRWeakView *)objc_getAssociatedObject(list, &kListHeroKey)).view;
    [hero.disc turnForScroll:scrolledFrom(list, [objc_getAssociatedObject(list, &kListBarKey) doubleValue])];
}

// The header's pass can run a step behind the scroll, and an artist's liked songs do not lay theirs out on every step, so
// a drawn full bleed cover follows the list's own pass.
void SGRPlaylistCoverScrolled(UIScrollView *list, CGFloat bar) {
    SGRPlaylistHero *hero = (SGRPlaylistHero *)((SGRWeakView *)objc_getAssociatedObject(list, &kListHeroKey)).view;
    if (!hero) return;
    if (!SGRFullBleedCovers()) {
        [hero.disc turnForScroll:scrolledFrom(list, bar)];
        return;
    }
    if (hero.restHeight > 0 && !SGRSideways(list) && ![hero.superview isKindOfClass:SGRWidePane.class]) placeDrawn(hero, scrolledFrom(list, bar));
}

// The hero sits in the plane Spotify's color wash is drawn on, which slides away as the header collapses, so
// Core Animation carries it and its frame is only measured at rest: reading the header per frame flickers.
// Pulled down past the top the plane grows and the hero stretches with it, bottom kept in place.
// `cover` is Spotify's view of the picture, or nil where it has none and `art` is drawn instead; `scrolled`, how far the
// list is from its rest, and `bar`, its find bar's height, are asked for `art` only.
static CGFloat textOverBlock(UIView *layout);
static CGFloat overBlock(UIView *headerRoot, CGFloat blockHeight);

static id headerControllerOf(UIViewController *headerVC);
static void applyHero(UIView *layout, UIView *cover, UIImage *art, UIView *plane, UIView *block, CGFloat reach, CGFloat stretch, CGFloat scrolled, CGFloat bar) {
    if (!plane || !block) return;
    SGRPlaylistHero *hero = objc_getAssociatedObject(plane, &kHeroKey);
    if (!hero) {
        hero = [[SGRPlaylistHero alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(plane, &kHeroKey, hero, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        // Full bleed covers is off with the CD picked, from the launch after.
        // Your Episodes is no music and keeps the square alone.
        if (discPicked() && !SGRPlaylistIsYourEpisodes(headerControllerOf(SGRPlaylistHeaderOf(layout)))) hero.disc = [SGRDiscView new];
    }
    SGRWidePane *pane = [SGRWidePane on:SGRPlaylistPageOf(layout)];
    // On its side: the cover beside the text, still a square, and in the text's view, which moves and fades with the header.
    // The plane is no use for it: it keeps the height it has upright, folded away.
    BOOL sideways = SGRSideways(layout);
    // Full bleed covers off, the square is the hero's: Spotify's artwork square, a mix's full bleed picture cut square, or
    // a drawn cover.
    BOOL riding = !SGRFullBleedCovers() && !sideways && !pane;
    UIView *host = pane ?: sideways ? objc_getAssociatedObject(SGRPlaylistHeaderOf(layout).view, &kInfoKey) : riding ? block : plane;
    if (hero.superview != host) [host insertSubview:hero atIndex:0];
    else if (host.subviews.firstObject != hero && host.subviews.firstObject != hero.disc && host.subviews.firstObject != hero.shade) [host sendSubviewToBack:hero];
    if (sideways || pane) {
        // As on an album's page, no disc beside a cover there.
        hero.disc.covered = YES;
        hero.shade.hidden = YES;
        hero.autoresizingMask = UIViewAutoresizingNone;
        hero.square = YES;
        hero.hidden = NO;
        hero.alpha = 1;
        SGRFadeUnderPlayer(hero.picture, nil);
        if (pane) {
            hero.frame = pane.cover;
        } else {
            SGRSidewaysHeader at = SGRSidewaysHeaderIn(layout);
            hero.frame = CGRectOffset(at.cover, -CGRectGetMinX(at.text), -CGRectGetMinY(at.text));
        }
        if (cover) [hero followCover:coverImageIn(cover)];
        else [hero takeImage:art];
        conceal(cover);
        return;
    }
    if (riding) {
        // Spotify's first passes are over a block with no size, and a slide begun from there set out beside the square.
        if (block.bounds.size.width < 1) return;
        CGRect room = [block convertRect:SGRHeaderRoom(layout) fromView:layout];
        CGFloat side = hero.disc ? SGRPlaylistSquareSide(CGRectGetWidth(room), layout.window) : SGRSquareCoverSide(CGRectGetWidth(room));
        // Over the block by Spotify's gap, where its own square ends, and over our text where that is the taller. A header
        // with Spotify's picture was made taller for that text (fitSquare); a drawn one has the room it has, so there the
        // square gives up side rather than go up over the pinned buttons.
        CGFloat over;
        if (cover) {
            over = textOverBlock(layout);
        } else {
            over = overBlock(SGRPlaylistHeaderOf(layout).view, MAX(block.bounds.size.height, [objc_getAssociatedObject(block, &kBlockHeightKey) doubleValue]));
            if (stretch < 0.5 && scrolled < 0.5) hero.restBlockTop = CGRectGetMinY([block convertRect:block.bounds toView:layout]);
            CGFloat most = hero.restBlockTop - over - kRideGap - SGRSquareCoverTop(CGRectGetWidth(room));
            if (hero.restBlockTop > 0 && most < side) side = MAX(kMinHero, most);
        }
        CGRect square = CGRectMake(CGRectGetMidX(room) - side / 2, -kRideGap - over - side, side, side);
        CGRect disc = hero.disc ? SGRDiscBeside(&square, CGRectGetWidth(room)) : CGRectZero;
        hero.autoresizingMask = UIViewAutoresizingNone;
        hero.square = YES;
        hero.hidden = NO;
        hero.alpha = 1;
        if (!CGRectEqualToRect(hero.frame, square)) hero.frame = square;
        if (hero.disc) {
            if (hero.disc.superview != block) [block insertSubview:hero.disc belowSubview:hero];
            // By bounds and center: the slide holds a transform.
            hero.disc.bounds = (CGRect){CGPointZero, disc.size};
            hero.disc.center = CGPointMake(CGRectGetMidX(disc), CGRectGetMidY(disc));
            hero.disc.covered = NO;
        }
        if (!hero.shade) {
            hero.shade = [SGRPlaylistShade new];
            hero.shade.alpha = hero.picture.image ? 1 : 0;
        }
        if (block.subviews.firstObject != hero.shade) [block insertSubview:hero.shade atIndex:0];
        hero.shade.hidden = NO;
        if (!CGRectEqualToRect(hero.shade.frame, square)) hero.shade.frame = square;
        SGRFadeUnderPlayer(hero.picture, nil);
        if (cover) [hero followCover:coverImageIn(cover)];
        else [hero takeImage:art];
        [hero.disc slideOutFrom:CGRectGetMidX(square)];
        conceal(cover);
        return;
    }
    hero.square = NO;

    // Grow-only: a header still loading puts the block higher than it ends up. One given its room here can put it lower
    // too (an artist's liked songs: 367pt, then 338), so there it is the block's place whenever the list is at rest.
    CGFloat height = [objc_getAssociatedObject(hero, &kHeroHeightKey) doubleValue];
    CGFloat top = CGRectGetMinY(block.frame);
    // A page that opens scrolled is given that place too, as its block is above it by the scroll, until it is at rest.
    CGFloat above = !cover && height < kMinHero ? MAX(0, scrolled) : 0;
    if (stretch < 0.5 && (cover ? top > height + 0.5 : scrolled - above < 0.5 && fabs(top + above - height) > 0.5)) {
        height = top + above;
        objc_setAssociatedObject(hero, &kHeroHeightKey, @(height), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGLog(@"redesign playlist: hero %.0fpt across the top of the plane", height);
    }
    if (height < kMinHero) return;
    // On past the block's top by `reach`, so the title sits on the bottom of the dissolve the way the Music app
    // sets it on the picture. `reach` comes from the block at rest (applyHeader).
    // Keep main's artwork expansion even during the independent find preview.
    CGFloat bottom = MAX(kMinHero, round(height + reach)) + stretch;
    if (!cover) {
        hero.restHeight = bottom - stretch;
        placeDrawn(hero, scrolled);
        [hero takeImage:art];
        return;
    }
    // Both flexible, for a plane resized after this pass in the same frame.
    hero.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    CGRect across = SGRCoverAcross(plane), frame = CGRectMake(CGRectGetMinX(across), 0, across.size.width, bottom);
    if (!CGRectEqualToRect(hero.frame, frame)) hero.frame = frame;
    SGRFadeUnderPlayer(hero.picture, plane);
    [hero followCover:coverImageIn(cover)];
    conceal(cover);
}

// What a playlist's header was last fitted to a square cover for.
@interface SGRSquareFit : NSObject
// The page's width, and the tallest the block has been at it: 0 before it is laid out. It only grows, so a refit has an end,
// where the height kept on the block is forgotten while Spotify counts.
@property (nonatomic) CGFloat width, blockHeight;
@property (nonatomic, weak) UIView *block;
// How far our text stands over that block, on whose bottom it sits: the block has no room for a description, and the title
// went up over the cover by it (9.1.90 and 9.2.10, simulator, 2026-12-24).
@property (nonatomic) CGFloat over;
@end
@implementation SGRSquareFit
@end

static CGFloat overBlock(UIView *headerRoot, CGFloat blockHeight) {
    if (SGRSideways(headerRoot) || SGRIsWide(SGRPlaylistPageOf(headerRoot))) return 0;
    SGRHeaderInfo *info = objc_getAssociatedObject(headerRoot, &kInfoKey);
    CGFloat width = info.bounds.size.width;
    if (width < 1 || blockHeight <= 0) return 0;
    return MAX(0, ceil([info contentHeightForWidth:width] + SGRHeaderInfoBottom - blockHeight));
}

static CGFloat textOverBlock(UIView *layout) {
    return ((SGRSquareFit *)objc_getAssociatedObject(SGRPlaylistHeaderOf(layout), &kSquareFitKey)).over;
}

// Full bleed covers off, Spotify's square is another size than the redesign's (SGRSquareCoverSide) and starts beside the
// pinned buttons, not under them (SGRSquareCoverTop). It stands on the block, no wider than the page less a number. That
// number becomes ours, and the header as much taller: its full height, its guide's and the ones Spotify fixes inside it.
// Spotify counts them anew on every -update, so it is done on every one. The header is never made lower than Spotify has it:
// Spotify takes that for a collapsed one and closes the gap under the cover (iPad, 9.2.10, 2026-12-24).
static UIView *layoutIn(UIView *root);
static UIView *fullbleedIn(UIView *layout);
static UIView *blockIn(UIView *layout, UIView *cover, UIView *fullbleed);
static const CGFloat kSpotifyTop = 68, kSpotifyGap = 16;   // over the square, and from it to the block

// The header `more` taller: its full height, its guide's and the ones Spotify fixes inside it, in `layout` and above, where
// `height` is its content under a find bar of `bar`.
static void makeRoom(UIViewController<SGPlaylistHeaderHeights> *header, UIView *layout, CGFloat height, CGFloat bar, CGFloat more) {
    SGRPlaylistRaiseFixed(layout, height, bar, more);
    header.fullHeaderHeight += more;
    header.layoutGuideHeightConstraint.constant += more;
    UIScrollView *list = header.parentScrollView;
    if (list) objc_setAssociatedObject(list, &kListBarKey, @(bar), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void fitSquare(UIViewController<SGPlaylistHeaderHeights> *header) {
    static char kCoverKey, kOwnKey, kMostKey;
    UIView *view = header.viewIfLoaded;
    UIView *cover = view ? SGRFindByIdentifier(view, @"Components.Header.UI.ArtworkImage", &kCoverKey) : nil;
    NSLayoutConstraint *cap = nil, *pin = nil;
    UIView *under = nil;
    for (NSLayoutConstraint *c in cover.superview.constraints) {
        if (c.firstItem != cover || !c.secondItem) continue;
        if (c.firstAttribute == NSLayoutAttributeWidth && c.relation == NSLayoutRelationLessThanOrEqual) cap = c;
        if (c.firstAttribute == NSLayoutAttributeTop && c.relation == NSLayoutRelationGreaterThanOrEqual) pin = c;
        if (c.firstAttribute == NSLayoutAttributeBottom && c.secondAttribute == NSLayoutAttributeTop) under = c.secondItem;
    }
    // A mix has no artwork square, only the full bleed picture, and its block where a playlist's is under a 182pt one.
    UIView *layout = view && !cover && !SGRFullBleedCovers() ? layoutIn(view) : nil;
    UIView *mix = layout ? fullbleedIn(layout) : nil;
    if (mix) under = blockIn(layout, mix, mix);
    // Kept whatever comes of it, as squareMisfits asks for another -update by it: Spotify's first ones come before the cover
    // has its constraints.
    SGRSquareFit *last = objc_getAssociatedObject(header, &kSquareFitKey), *fit = SGRFullBleedCovers() ? nil : [SGRSquareFit new];
    fit.width = view.bounds.size.width;
    fit.block = under ?: last.block;
    fit.blockHeight = MAX(last && fabs(last.width - fit.width) < 0.5 ? last.blockHeight : 0, [objc_getAssociatedObject(fit.block, &kBlockHeightKey) doubleValue]);
    fit.over = overBlock(view, fit.blockHeight);
    objc_setAssociatedObject(header, &kSquareFitKey, fit, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (mix) {
        // Before the block is laid out there is nothing to measure; squareMisfits asks for another -update once it is.
        if (!fit || fit.blockHeight <= 0 || SGRSideways(view) || SGRIsWide(SGRPlaylistPageOf(view))) return;
        CGFloat bar = header.topAccessoryViewHeight, height = header.fullHeaderHeight - bar;
        CGFloat side = SGRPlaylistSquareSide(fit.width, view.window);
        CGFloat more = MAX(0, SGRSquareCoverTop(fit.width) + side + kSpotifyGap + fit.over - (height - fit.blockHeight));
        makeRoom(header, mix.superview, height, bar, more);
        SGLog(@"redesign playlist: square cover %.0f for a full bleed picture, header %.0fpt taller", side, more);
        return;
    }
    if (!cap || !under) return;
    // Spotify's square stands on the block, and goes up by what our text has over that. By a transform, as Spotify itself
    // writes the constraint between the two (9.1.90, 2026-12-24). The place where the square stops on a scroll and starts to
    // shrink goes down by as much, which leaves it where it was on the screen.
    CGAffineTransform up = CGAffineTransformMakeTranslation(0, -fit.over);
    if (!CGAffineTransformEqualToTransform(cover.transform, up)) cover.transform = up;
    NSNumber *stop = objc_getAssociatedObject(pin, &kOwnKey);
    if (pin && !stop) objc_setAssociatedObject(pin, &kOwnKey, stop = @(pin.constant), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (pin.constant != stop.doubleValue + fit.over) pin.constant = stop.doubleValue + fit.over;
    NSNumber *own = objc_getAssociatedObject(cap, &kOwnKey);
    if (!own) objc_setAssociatedObject(cap, &kOwnKey, own = @(cap.constant), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // Two limits that do not go by the page's width: one that did pushed a page still being put together wider, which moved it
    // again, without end (iPad, 9.2.10, 2026-12-24).
    NSLayoutConstraint *most = objc_getAssociatedObject(cover, &kMostKey);
    if (!most) {
        most = [cover.widthAnchor constraintLessThanOrEqualToConstant:SGRSquareCoverSide(CGFLOAT_MAX)];
        objc_setAssociatedObject(cover, &kMostKey, most, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL fits = fit && !SGRSideways(view) && !SGRIsWide(SGRPlaylistPageOf(view));
    CGFloat limit = discPicked() ? SGRPlaylistSquareSide(fit.width, view.window) : SGRSquareCoverSide(CGFLOAT_MAX);
    if (fits && most.constant != limit) most.constant = limit;
    if (most.active != fits) most.active = fits;
    CGFloat inset = fits ? SGRSquareCoverSide(0) : own.doubleValue;
    if (cap.constant != inset) cap.constant = inset;
    if (!fits) return;
    CGFloat bar = header.topAccessoryViewHeight;
    // An iPad's header is half the screen tall, and its square what the block leaves of that. Before the block has been laid
    // out it goes by a phone's, whose header is as tall as its content.
    CGFloat height = header.fullHeaderHeight - bar;
    CGFloat blockTop = fit.blockHeight > 0 ? height - fit.blockHeight - fit.over : kSpotifyTop + fit.width + own.doubleValue + kSpotifyGap;
    CGFloat side = SGRPlaylistSquareSide(fit.width, view.window);
    CGFloat more = MAX(0, SGRSquareCoverTop(fit.width) + side + kSpotifyGap - blockTop);
    makeRoom(header, cover.superview, height, bar, more);
    UIView *art = cover.subviews.lastObject;
    art.layer.cornerRadius = SGRRadiusHeaderCover;
    art.layer.cornerCurve = kCACornerCurveContinuous;
    art.clipsToBounds = YES;
    SGLog(@"redesign playlist: square cover %.0f, header %.0fpt taller", side, more);
}

// Whether the page has another width by now, a taller block or other text than the header was fitted for.
static BOOL squareMisfits(UIViewController<SGPlaylistHeaderHeights> *header) {
    SGRSquareFit *fit = objc_getAssociatedObject(header, &kSquareFitKey);
    if (!fit) return NO;
    if (fabs(fit.width - header.view.bounds.size.width) > 0.5) return YES;
    if ([objc_getAssociatedObject(fit.block, &kBlockHeightKey) doubleValue] > fit.blockHeight + 0.5) return YES;
    return fabs(overBlock(header.view, fit.blockHeight) - fit.over) > 0.5;
}

#pragma mark - the block, the redesign's own

// The page's view model: the header controller's defaultHeaderViewModel, FTPViewModelImplementation on every
// playlist, Liked Songs and a shared playlist alike (device, 2026-09-18). Its getters are plain ObjC --
// playlistName and playlistDescription @, isOwnedBySelf B, formatListType @ (Spotify 9.1.78) -- and each is
// checked before it is called, so a Spotify without one shows Spotify's text for it rather than crashing.
static id headerControllerOf(UIViewController *headerVC) {
    SEL sel = NSSelectorFromString(@"headerController");
    return [headerVC respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(headerVC, sel) : nil;
}

static id viewModelOf(UIViewController *headerVC) {
    SEL modelSel = NSSelectorFromString(@"defaultHeaderViewModel");
    id controller = headerControllerOf(headerVC);
    if (![controller respondsToSelector:modelSel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(controller, modelSel);
}

static NSString *modelString(id model, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    if (![model respondsToSelector:sel]) return nil;
    id value = ((id (*)(id, SEL))objc_msgSend)(model, sel);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static BOOL modelFlag(id model, NSString *name, BOOL fallback) {
    SEL sel = NSSelectorFromString(name);
    if (![model respondsToSelector:sel]) return fallback;
    return ((BOOL (*)(id, SEL))objc_msgSend)(model, sel);
}

// A description is HTML: links to other playlists as <a> and entities for quotes and ampersands.
static NSString *plainText(NSString *html) {
    if (!html.length) return nil;
    // The header's passes hand the same description over on every step of the collapse.
    static NSString *lastHTML, *lastText;
    if ([html isEqualToString:lastHTML]) return lastText;
    static NSRegularExpression *tags;
    if (!tags) tags = [NSRegularExpression regularExpressionWithPattern:@"<[^>]+>" options:0 error:NULL];
    NSString *text = SGDecodedEntities([tags stringByReplacingMatchesInString:html options:0 range:NSMakeRange(0, html.length) withTemplate:@""]);
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    lastHTML = [html copy];
    lastText = trimmed.length ? trimmed : nil;
    return lastText;
}

static NSString *firstText(UIView *root, UIView *skip) {
    __block NSString *found = nil;
    SGFirstView(root, ^BOOL(UIView *v) {
        if (![v isKindOfClass:UILabel.class] || (skip && [v isDescendantOfView:skip])) return NO;
        NSString *text = [((UILabel *)v).text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (text.length) found = text;
        return found != nil;
    });
    return found;
}

// The creator is on no getter of the page's model; Spotify's own creator row has the name beside the facepile
// (its avatars, whose initial is a one-letter label of its own: "D | Darkk" on the device, 2026-09-18). A
// shared playlist's reads "Darkk" as well, with the others in the facepile. Looked for no further up than the
// facepile's own row, where the title would be the next label found.
static NSString *creatorIn(UIView *block) {
    UIView *facepile = SGFirstView(block, ^BOOL(UIView *v) {
        return SGClassNamed(v.class, @"FacepileView");
    });
    UIView *row = facepile.superview;
    for (NSUInteger level = 0; row && row != block && level < 3; level++, row = row.superview) {
        NSString *name = firstText(row, facepile);
        if (name) return name;
    }
    return nil;
}

// The length line, as Spotify words it in the app's language: "8 saves • 41h 14m", "1 038 songs".
static NSString *lengthIn(UIView *block) {
    return firstText(SGRFindByIdentifier(block, @"Components.Header.UI.Metadata", &kMetaKey), nil);
}

// The header of the songs the user liked by one artist: the playlist page's kit with no playlist behind it.
static BOOL isCollectionArtist(UIView *root) {
    return SGClassEndsWith(SGRPlaylistHeaderOf(root).class, @"CollectionArtistHeaderViewController");
}

// The name on the songs liked by one artist: the page's big label. Not the first text of the block, which is the
// word on Spotify's Follow button for as long as the name has not been filled in.
static NSString *artistTitle(UIView *block) {
    UIView *label = SGRFindByIdentifier(block, @"Encore.Label-internal", &kTitleKey);
    NSString *text = [label isKindOfClass:UILabel.class] ? ((UILabel *)label).text : nil;
    text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return text.length ? text : nil;
}

static UIScrollView *artistListOf(UIView *root) {
    return (UIScrollView *)SGRFindByIdentifier(SGRPlaylistPageOf(root), @"CollectionArtistView.tableView", &kListKey);
}

// What the playlist's header shows: the name and the description from the page's model, the creator and the
// length from Spotify's concealed labels. Add and Download each get a button when Spotify supplies both.
static void showPlaylist(SGRHeaderInfo *info, UIView *block, UIView *root, id model) {
    BOOL artistPage = isCollectionArtist(root);
    NSString *title = modelString(model, @"playlistName") ?: (artistPage ? artistTitle(block) : firstText(block, nil));
    NSString *length = artistPage ? SGRPlaylistArtistCount((UITableView *)artistListOf(root)) : lengthIn(block);
    [info showTitle:title creator:creatorIn(block) length:length
              about:plainText(modelString(model, @"playlistDescription"))];

    BOOL liked = SGRPlaylistModelIsLiked(model);
    BOOL own = modelFlag(model, @"isOwnedBySelf", YES) || liked;
    UIView *shuffle = SGRFindByIdentifier(block, @"Components.UI.ShuffleButton", &kShuffleKey);
    UIView *play = SGRFindByIdentifier(root, @"header-play-button", &kPlayKey);
    UIView *save = own ? nil : SGRFindByIdentifier(block, @"Components.UI.AddToButton", &kAddKey);
    // The Granular button of the playlist pages, or the plain one the songs liked by one artist have.
    UIControl *download = SGRHeaderDownloadControl(block);
    [info showShuffle:shuffle play:play add:save download:download playColor:SGRPlaylistFieldColor(info)];
    // Only what the button draws goes: a concealed layer still sends the actions the capsule fires.
    conceal(play);

    // Whoever made the playlist, opened from the line that names them. Spotify's own button carries the
    // facepile and the name and takes the tap to a profile -- or, for a playlist several people are on, to
    // the picker it opens itself (issue #56).
    UIView *creator = SGRFindByIdentifier(block, @"Components.PlaylistHeader.collaboratorsButton", &kCreatorKey);
    [info showCreatorLink:creator];
    // And their picture before their name, the first face of the facepile that button carries.
    [info showCreatorPicture:SGRCreatorPicture(creator)];

    // More, pinned over the page rather than left in the block, which is concealed and scrolls away; and
    // Spotify's own Sort, from the find-on-page toolbar this header conceals, for the ⋯ sheet to fire.
    UIView *page = SGRPlaylistPageOf(root);
    SGRPinnedMore(page, &kPinnedMoreKey, SGRFindByIdentifier(block, @"Components.UI.ContextMenuButton*", &kMoreKey));
    SGRPlaylistTakeSort(page, SGRFindByIdentifier(root, @"Components.Header.UI.Toolbar.Button", &kSortKey));

    static BOOL logged;
    if (!logged && info.window && (title || play)) {
        logged = YES;
        SGLog(@"redesign playlist: own block \"%@\" by %@, \"%@\"; shuffle %@, play %@, %@; model %@",
              title, creatorIn(block) ?: @"nobody", length ?: @"no length", shuffle ? @"found" : @"missing",
              play ? @"found" : @"missing", save ? @"save" : (download ? @"download" : @"nothing on the right"),
              model ? NSStringFromClass([model class]) : @"missing");
    }
}

static SGRHeaderInfo *applyInfo(UIView *block, UIView *headerRoot, UIViewController *headerVC);

// `view`'s own pass puts the block together again, installed once under `key`.
static void reapplyOnPass(UIView *view, const void *key, UIView *block, UIView *headerRoot, UIViewController *headerVC) {
    if (!view || objc_getAssociatedObject(view, key)) return;
    objc_setAssociatedObject(view, key, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakBlock = block;
    __weak UIView *weakRoot = headerRoot;
    __weak UIViewController *weakVC = headerVC;
    SGRObserveLayout(view, ^(UIView *laidOut) {
        // A block the view has since left is Spotify's to lay out alone.
        UIView *holder = [objc_getAssociatedObject(weakRoot, &kInfoKey) superview];
        if (!weakBlock || !weakRoot || !weakVC || (holder != weakBlock && ![holder isKindOfClass:SGRWidePane.class])) return;
        applyInfo(weakBlock, weakRoot, weakVC);
    });
}

static UIView *fullbleedIn(UIView *layout);

// At the largest text sizes a playlist with a long header has Play behind the now playing bar. The text and the buttons then
// stand that much higher on the picture, and the room this leaves under them is behind the bar while the page is at its top.
// A square cover stands on the block, so there the text only takes what is free in the block.
static CGFloat liftOverBar(UIView *block, UIView *headerRoot, UIViewController *headerVC, SGRHeaderInfo *info) {
    static const CGFloat kOverBar = 12;
    if (info.leading || isCollectionArtist(headerRoot)) return 0;
    // By the bar over the whole tab bar: in the minimized one's row it is another height, which would move the text.
    NSNumber *known = objc_getAssociatedObject(headerRoot, &kLiftKey);
    CGFloat shift = SGRNowPlayingBarInlineShift();
    if (known && (!headerRoot.window || shift != 0)) return known.doubleValue;
    CGRect bar = SGRNowPlayingCardFrameIn(headerRoot.window, NULL);
    if (CGRectIsNull(bar)) return 0;
    id<SGPlaylistHeaderHeights> header = (id<SGPlaylistHeaderHeights>)headerVC;
    CGFloat width = info.bounds.size.width;
    CGFloat end = header.fullHeaderHeight - header.topAccessoryViewHeight - SGRHeaderInfoBottom - [info aboutHeightForWidth:width];
    CGFloat lift = MAX(0, ceil(end + kOverBar - (CGRectGetMinY(bar) - shift)));
    if (!SGRFullBleedCovers() && !fullbleedIn(block.superview)) {
        CGFloat rest = MAX(block.bounds.size.height, [objc_getAssociatedObject(block, &kBlockHeightKey) doubleValue]);
        lift = MIN(lift, MAX(0, floor(rest - SGRHeaderInfoBottom - [info contentHeightForWidth:width])));
    }
    if (shift == 0) objc_setAssociatedObject(headerRoot, &kLiftKey, @(lift), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return lift;
}

// The block's own content goes, whole, and the redesign's takes its place. Spotify adds to the block as the page
// loads and shows parts of it again when Play is pressed, so everything of Spotify's in it is concealed on every
// pass and again from the block's own pass; concealing is idempotent and costs nothing once done.
static SGRHeaderInfo *applyInfo(UIView *block, UIView *headerRoot, UIViewController *headerVC) {
    // One per page, kept on the header's root: if Spotify ever hands over another block, the same view moves
    // into it rather than a second one being drawn beside the first.
    SGRHeaderInfo *info = objc_getAssociatedObject(headerRoot, &kInfoKey);
    if (!info) {
        info = [[SGRHeaderInfo alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(headerRoot, &kInfoKey, info, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    SGRWidePane *pane = [SGRWidePane on:SGRPlaylistPageOf(headerRoot)];
    UIView *host = pane ?: block;
    if (info.superview != host) {
        if (info.superview && !pane) SGLog(@"redesign playlist: the block moved, %@ -> %@", NSStringFromCGRect(info.superview.frame), NSStringFromCGRect(block.frame));
        [host addSubview:info];
    }
    else if (host.subviews.lastObject != info) [host bringSubviewToFront:info];
    for (UIView *sub in block.subviews) {
        // The cover and its disc ride here too (applyHero).
        if (sub != info && ![sub isKindOfClass:SGRPlaylistHero.class] && ![sub isKindOfClass:SGRDiscView.class]
            && ![sub isKindOfClass:SGRPlaylistShade.class]) conceal(sub);
    }
    // The page's width, centered on the screen: Spotify's block is 16pt narrower than the page (386 of 402).
    CGFloat x = -[block convertPoint:CGPointZero toView:headerRoot].x;
    CGRect room = SGRHeaderRoom(headerRoot);
    CGRect frame = CGRectMake(round(x + room.origin.x), 0, room.size.width, block.bounds.size.height);
    BOOL sideways = SGRSideways(headerRoot);
    info.leading = sideways || pane;
    info.fillsRow = pane != nil;
    if (sideways) {
        // The find bar of Liked Songs is part of the header, over the screen until the page is pulled down. An artist's liked
        // songs have none, and their controller is of another kind.
        CGFloat findBar = isCollectionArtist(headerRoot) ? 0 : ((id<SGPlaylistHeaderHeights>)headerVC).topAccessoryViewHeight;
        frame = [block convertRect:CGRectOffset(SGRSidewaysHeaderIn(headerRoot).text, 0, findBar) fromView:headerRoot];
    }
    if (!pane && fabs(info.bounds.size.width - frame.size.width) > 0.5) info.frame = frame;
    showPlaylist(info, block, headerRoot, viewModelOf(headerVC));
    frame.size.height -= liftOverBar(block, headerRoot, headerVC, info);
    if (!pane && !CGRectEqualToRect(info.frame, frame)) info.frame = frame;

    reapplyOnPass(block, &kBlockWatchedKey, block, headerRoot, headerVC);
    // Save arrives after the header has laid out on a playlist opened for the first time, in a row that lays
    // nothing else out: Play's right drew download, or nothing, until the page was opened again (issue #19). The
    // row's own pass is watched too, a plain UIStackView, as the album's and the artist's are.
    reapplyOnPass(SGRFindByIdentifier(block, @"HeaderActionsRow", &kRowKey), &kRowWatchedKey, block, headerRoot, headerVC);
    return info;
}

#pragma mark - the header's pass

// A playlist's artwork and track list are siblings. Track the pull on their page,
// but leave Spotify's scrolling and native search action in charge.
static char kPullGlassKey, kPullDimKey, kPullPreviewKey;

// A committed preview stays in the same window until the real playlist
// search dock consumes it. If Spotify doesn't present the page, remove it.
static void stagePullPreview(UIView *preview) {
    UIWindow *window = preview.window;
    if (!window) return;
    UIView *old = objc_getAssociatedObject(window, &kPullPreviewKey);
    if (old != preview) [old removeFromSuperview];
    objc_setAssociatedObject(window, &kPullPreviewKey, preview, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIWindow *weakWindow = window;
    __weak UIView *weakPreview = preview;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIWindow *live = weakWindow;
        UIView *pending = weakPreview;
        if (pending && objc_getAssociatedObject(live, &kPullPreviewKey) == pending) {
            objc_setAssociatedObject(live, &kPullPreviewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [pending removeFromSuperview];
        }
    });
}

UIView *SGRPlaylistPendingPullPreview(UIWindow *window) {
    return window ? objc_getAssociatedObject(window, &kPullPreviewKey) : nil;
}

void SGRPlaylistConsumePullPreview(UIWindow *window, UIView *preview) {
    if (window && preview && SGRPlaylistPendingPullPreview(window) == preview)
        objc_setAssociatedObject(window, &kPullPreviewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// The backdrop lives in window coordinates, independently of the capsule.
// A pending preview owns it until the dock takes over or the pull cancels.
@interface SGRPlaylistPullPreview : UIView
@property(nonatomic, strong) UIVisualEffectView *backdrop;
@property(nonatomic, strong) UIViewPropertyAnimator *backdropAnimator;
@property(nonatomic) CGFloat blurStrength;
@property(nonatomic) BOOL holdsBackdrop;
- (void)prepareBackdrop;
@end
@implementation SGRPlaylistPullPreview
- (void)prepareBackdrop {
    UIVisualEffectView *blur = self.backdrop;
    if (!blur) return;
    // Animate the effect itself; changing a visual effect view's alpha
    // is not a reliable way of controlling backdrop blur on UIKit.
    self.backdropAnimator = [[UIViewPropertyAnimator alloc] initWithDuration:1 curve:UIViewAnimationCurveLinear animations:^{
        blur.effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark];
    }];
    self.backdropAnimator.pausesOnCompletion = YES;
    [self.backdropAnimator startAnimation];
    [self.backdropAnimator pauseAnimation];
    self.backdropAnimator.fractionComplete = 0;
}
- (void)setBlurStrength:(CGFloat)strength {
    _blurStrength = strength;
    self.backdropAnimator.fractionComplete = strength;
}
- (void)setAlpha:(CGFloat)alpha {
    [super setAlpha:alpha];
    // The preview and its independent blur leave together on cancellation
    // or when the real dock consumes this preview.
    UIViewPropertyAnimator *animator = self.backdropAnimator;
    if (!self.holdsBackdrop && alpha <= 0.001 && animator.state == UIViewAnimatingStateActive && !animator.isRunning) {
        animator.reversed = YES;
        [animator continueAnimationWithTimingParameters:nil durationFactor:0.23];
    }
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) {
        if (self.backdropAnimator.state == UIViewAnimatingStateActive) [self.backdropAnimator stopAnimation:YES];
        self.backdropAnimator = nil;
        [self.backdrop removeFromSuperview];
        self.backdrop = nil;
    }
}
@end

// Once the native controller is taking over, fading the preview capsule
// must not uncover the old playlist. The search list releases the blur.
void SGRPlaylistHoldPullBackdrop(UIView *view, BOOL hold) {
    if ([view isKindOfClass:SGRPlaylistPullPreview.class])
        ((SGRPlaylistPullPreview *)view).holdsBackdrop = hold;
}
void SGRPlaylistReleasePullBackdrop(UIView *view, BOOL animated) {
    if (![view isKindOfClass:SGRPlaylistPullPreview.class]) { [view removeFromSuperview]; return; }
    SGRPlaylistPullPreview *preview = (SGRPlaylistPullPreview *)view;
    if (!preview.window || !animated || SGRReduceMotion()) { [preview removeFromSuperview]; return; }
    preview.holdsBackdrop = NO;
    UIViewPropertyAnimator *animator = preview.backdropAnimator;
    if (animator.state == UIViewAnimatingStateActive && !animator.isRunning) {
        animator.reversed = YES;
        [animator continueAnimationWithTimingParameters:nil durationFactor:0.12];
    }
    // The effect animator pauses at its endpoints. Always remove the
    // temporary views, including on an interrupted navigation transition.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [preview removeFromSuperview];
    });
}

// The concealed header field routes first-responder activation to Spotify's
// playlist search controller. Keep its mask in place while allowing that call.
static BOOL activatePlaylistFind(UITextField *field) {
    BOOL hidden = field.layer.hidden;
    BOOL interaction = field.userInteractionEnabled;
    field.layer.hidden = NO;
    field.userInteractionEnabled = YES;
    BOOL activated = [field becomeFirstResponder];
    field.layer.hidden = hidden;
    field.userInteractionEnabled = interaction;
    return activated;
}

@interface SGRPlaylistFindPull : NSObject
@property(nonatomic, weak) UITextField *field;
@property(nonatomic, weak) UIScrollView *list;
@property(nonatomic, weak) UIView *accessory;
@property(nonatomic, strong) UIAccessibilityCustomAction *findAction;
@property(nonatomic, strong) SGRPlaylistPullPreview *preview;
@property(nonatomic, strong) UIImageView *icon;
@property(nonatomic, strong) UILabel *label;
@property(nonatomic) CGFloat progress, startTranslation, restOffsetY;
@property(nonatomic) BOOL armed, expanded, released, gestureCommitted, revealFinished;
@property(nonatomic) NSUInteger revealGeneration;
- (void)panChanged:(UIPanGestureRecognizer *)pan;
- (CGFloat)restingOffsetForList:(UIScrollView *)list;
- (void)restorePullRest;
- (void)commitReveal;
@end

@implementation SGRPlaylistFindPull
- (CGFloat)restingOffsetForList:(UIScrollView *)list {
    return SGRPlaylistRestingOffset(list);
}

- (BOOL)canArm:(UIPanGestureRecognizer *)pan {
    UIScrollView *list = self.list;
    if (!list.window || self.field.window != list.window || self.field.isFirstResponder || !list.scrollEnabled) return NO;
    CGPoint velocity = [pan velocityInView:list];
    CGPoint translation = [pan translationInView:list.window];
    if (velocity.y <= fabs(velocity.x) && translation.y <= fabs(translation.x)) return NO;
    CGFloat rest = [self restingOffsetForList:list];
    return isfinite(rest) && list.contentOffset.y <= rest + 2;
}

// Do not write the list offset while tracking, decelerating, or cancelling.
// Spotify owns the artwork stretch and its rubber-band return. Only a
// committed search restores the starting geometry behind the preview blur.
- (void)restorePullRest {
    UIScrollView *list = self.list;
    if (!list.window || !isfinite(self.restOffsetY) || list.contentOffset.y >= self.restOffsetY - 0.1) return;
    CGPoint offset = list.contentOffset;
    offset.y = self.restOffsetY;
    [list setContentOffset:offset animated:NO];
}

- (void)removePreviewAnimated:(BOOL)animated committed:(BOOL)committed {
    UIView *preview = self.preview;
    self.preview = nil;
    self.icon = nil;
    self.label = nil;
    self.progress = 0;
    self.expanded = NO;
    self.released = NO;
    self.revealFinished = NO;
    self.revealGeneration++;
    if (!preview) return;
    if (!animated || SGRReduceMotion()) { [preview removeFromSuperview]; return; }
    [UIView animateWithDuration:committed ? 0.18 : 0.22 delay:0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
        animations:^{
            preview.alpha = 0;
            if (!committed) preview.transform = CGAffineTransformMakeTranslation(0, 18);
        } completion:^(__unused BOOL finished) { [preview removeFromSuperview]; }];
}

- (void)showProgress:(CGFloat)progress {
    UIWindow *window = self.field.window;
    if (!window || window != self.list.window) { [self removePreviewAnimated:NO committed:NO]; return; }
    // Keep one hint for the entire drag, even if it retreats through zero.
    // Its effect animator must stay paused/scrubbable until actual release.
    if (progress <= 0.001 && !self.preview) return;
    CGRect safe = UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets);
    CGFloat height = 48, bottom = CGRectGetMaxY(safe) - 8;
    CGFloat smallWidth = MIN(82, CGRectGetWidth(safe) - 16);
    BOOL created = !self.preview;
    if (created) {
        SGRPlaylistPullPreview *preview = [SGRPlaylistPullPreview new];
        preview.userInteractionEnabled = NO;
        preview.accessibilityElementsHidden = YES;
        preview.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        preview.frame = CGRectMake(CGRectGetMidX(safe) - smallWidth / 2, bottom - height, smallWidth, height);
        preview.alpha = 0;
        UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:nil];
        blur.frame = window.bounds;
        blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        blur.userInteractionEnabled = NO;
        blur.accessibilityElementsHidden = YES;
        preview.backdrop = blur;
        [window addSubview:blur];
        self.preview = preview;
        self.icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass"
            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium]]];
        self.icon.contentMode = UIViewContentModeCenter;
        self.icon.tintColor = UIColor.whiteColor;
        self.icon.frame = CGRectMake((smallWidth - 48) / 2, 0, 48, height);
        [preview addSubview:self.icon];
        self.label = [UILabel new];
        self.label.font = [UIFont systemFontOfSize:16];
        self.label.textColor = [UIColor colorWithWhite:1 alpha:0.72];
        self.label.text = self.field.placeholder ?: self.field.accessibilityLabel ?: NSLocalizedString(@"Search", nil);
        self.label.alpha = 0;
        [preview addSubview:self.label];
        [window addSubview:preview];
        [preview prepareBackdrop];
        SGRStyleSearchPullHint(preview, &kPullGlassKey, &kPullDimKey);
    }
    self.progress = progress;
    BOOL full = progress >= 1;
    // The gesture controls only the hint/backdrop before the threshold.
    // Crossing it starts a single independent spring from the centre;
    // holding or moving farther must not continuously resize the capsule.
    self.preview.alpha = MAX(0.0011, SGRSearchPullHintAlpha(progress));
    self.preview.blurStrength = full ? 1 : MIN(0.85, progress);
    if (full == self.expanded && !created) return;
    self.expanded = full;
    self.revealFinished = NO;
    NSUInteger generation = ++self.revealGeneration;
    CGFloat width = full ? MAX(48, CGRectGetWidth(safe) - 16) : smallWidth;
    CGFloat centre = CGRectGetMidX(safe);
    SGRPlaylistPullPreview *preview = self.preview;
    UIImageView *icon = self.icon;
    UILabel *label = self.label;
    void (^layout)(void) = ^{
        CGRect frame = CGRectMake(centre - width / 2, bottom - height, width, height);
        SGRLayoutSearchPullHint(preview, icon, label, frame, full, &kPullGlassKey, &kPullDimKey);
    };
    void (^finished)(BOOL) = ^(BOOL completed) {
        if (!completed || !full || self.revealGeneration != generation || self.preview != preview || !self.expanded) return;
        self.revealFinished = YES;
        [self commitReveal];
    };
    if (SGRReduceMotion() || (created && !full)) { layout(); finished(YES); return; }
    [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
        animations:layout completion:finished];
}

// Crossing the full-reveal threshold arms the native focus. Only a
// released gesture commits; the already-running reveal is handed to the
// keyboard transition rather than waiting at the bottom for its completion.
- (void)commitReveal {
    if (self.gestureCommitted || self.armed || !self.released || !self.expanded || self.progress < 1) return;
    UITextField *field = self.field;
    UIView *preview = self.preview;
    UIWindow *window = preview.window;
    if (!window || field.window != window || self.list.window != window) {
        self.armed = NO;
        [self removePreviewAnimated:NO committed:NO];
        return;
    }
    self.gestureCommitted = YES;
    self.armed = NO;
    self.released = NO;
    [self restorePullRest];
    stagePullPreview(preview);
    // Mark committed before the native action: it may cancel the current pan
    // synchronously as the find controller is presented.
    if (activatePlaylistFind(field)) {
        self.preview = nil;
        self.icon = nil;
        self.label = nil;
        self.progress = 0;
        self.expanded = NO;
        self.revealFinished = NO;
    } else {
        SGRPlaylistConsumePullPreview(window, preview);
        [self removePreviewAnimated:YES committed:NO];
    }
}

- (void)panChanged:(UIPanGestureRecognizer *)pan {
    if (pan != self.list.panGestureRecognizer) return;
    if (self.gestureCommitted && pan.state != UIGestureRecognizerStateBegan) return;
    CGFloat translation = [pan translationInView:self.list.window ?: self.list].y;
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self removePreviewAnimated:NO committed:NO];
        self.gestureCommitted = NO;
        self.armed = [self canArm:pan];
        if (self.armed) self.restOffsetY = [self restingOffsetForList:self.list];
        self.startTranslation = 0;
    }
    if (pan.state == UIGestureRecognizerStateChanged && !self.armed && [self canArm:pan]) {
        self.armed = YES;
        // A drag that began further down the list only counts after reaching
        // its top. A recognizer that starts at the top counts from frame one.
        self.restOffsetY = [self restingOffsetForList:self.list];
        // The scroll to the top is not the pull. Count only translation
        // after crossing the resting boundary.
        self.startTranslation = translation;
    }
    if (self.armed && self.list.contentOffset.y > self.restOffsetY + 2) {
        self.armed = NO;
        [self removePreviewAnimated:YES committed:NO];
    }
    CGFloat progress = self.armed ? MAX(0, MIN(1, (translation - self.startTranslation - kFindPullLeadIn) / kFindPullDistance)) : 0;
    switch (pan.state) {
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateChanged:
            if (self.armed) {
                [self showProgress:progress];
            }
            break;
        case UIGestureRecognizerStateEnded: {
            BOOL reached = self.armed && progress >= 1 && self.field.window && self.field.window == self.list.window;
            self.armed = NO;
            if (reached) {
                self.released = YES;
                [self showProgress:1];
                // Do not wait for the spring on a fast release. The dock
                // takes over its presentation geometry.
                [self commitReveal];
            } else {
                [self removePreviewAnimated:YES committed:NO];
            }
            break;
        }
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            self.armed = NO;
            [self removePreviewAnimated:YES committed:NO];
            break;
        }
        default: break;
    }
}

- (void)dealloc {
    [_list.panGestureRecognizer removeTarget:self action:@selector(panChanged:)];
    [_preview removeFromSuperview];
}
@end

void SGRPlaylistFindDidReturn(UIView *page) {
    if (!page) return;
    SGRPlaylistFindPull *pull = objc_getAssociatedObject(page, &kFindPullKey);
    if (!pull || !pull.gestureCommitted) return;
    pull.gestureCommitted = NO;
    pull.released = NO;
}

static BOOL installFindPull(UIView *page, UIView *field, UIView *accessory) {
    if (!SGHidden(SGRKeyBottomSearch)) return NO;
    if (!page || ![field isKindOfClass:UITextField.class] || page.traitCollection.horizontalSizeClass != UIUserInterfaceSizeClassCompact)
        return NO;
    static char kListKey;
    UIView *view = SGRFindByIdentifier(page, SGRPlaylistListIdentifier, &kListKey);
    if (![view isKindOfClass:UIScrollView.class]) return NO;
    SGRPlaylistFindPull *pull = objc_getAssociatedObject(page, &kFindPullKey);
    if (!pull) {
        pull = [SGRPlaylistFindPull new];
        objc_setAssociatedObject(page, &kFindPullKey, pull, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (pull.list != view) {
        UIScrollView *oldList = pull.list;
        if (pull.findAction) {
            NSMutableArray *actions = [oldList.accessibilityCustomActions mutableCopy];
            [actions removeObjectIdenticalTo:pull.findAction];
            oldList.accessibilityCustomActions = actions;
            objc_setAssociatedObject(oldList, &kFindActionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            pull.findAction = nil;
        }
        [pull.list.panGestureRecognizer removeTarget:pull action:@selector(panChanged:)];
        pull.list = (UIScrollView *)view;
        pull.armed = NO;
        [pull.list.panGestureRecognizer addTarget:pull action:@selector(panChanged:)];
    }
    pull.field = (UITextField *)field;
    pull.accessory = accessory;
    if (!isfinite([pull restingOffsetForList:pull.list])) return NO;
    if (!pull.findAction) {
        __weak SGRPlaylistFindPull *weakPull = pull;
        pull.findAction = [[UIAccessibilityCustomAction alloc] initWithName:SGL(@"Find on this page")
            actionHandler:^BOOL(__unused UIAccessibilityCustomAction *action) {
                if (!SGHidden(SGRKeyBottomSearch)) return NO;
                SGRPlaylistFindPull *live = weakPull;
                if (!live.field.window || live.field.window != live.list.window) return NO;
                return activatePlaylistFind(live.field);
            }];
        NSArray *actions = pull.list.accessibilityCustomActions ?: @[];
        pull.list.accessibilityCustomActions = [actions arrayByAddingObject:pull.findAction];
        objc_setAssociatedObject(pull.list, &kFindActionKey, pull.findAction, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return YES;
}
static void glassUp(UIView *box, const void *key) {
    CGSize size = box.bounds.size;
    if (size.width < 1 || size.height < 1) return;
    if (box.backgroundColor != UIColor.clearColor) box.backgroundColor = UIColor.clearColor;
    if (box.layer.cornerRadius != size.height / 2) box.layer.cornerRadius = size.height / 2;
    SGRGlassCapsuleInside(box, key, size, NO);
}

// The _contentViewContainer height collapses with every scroll. Its local
// origin (the reserved chrome), unlike its height, is invariant. The outer
// PL.Header retains the full header height. Recover the native resting
// position without ever using the current collapsed/stretched content height.
CGFloat SGRPlaylistRestingOffset(UIScrollView *list) {
    static char kPullHeaderKey, kPullContentKey;
    if (!list) return NAN;
    UIView *page = SGRPlaylistPageOf(list);
    if (!page) return NAN;
    UIView *header = SGRFindByIdentifier(page, @"PL.Header", &kPullHeaderKey);
    UIView *content = SGRFindByIdentifier(header, @"_contentViewContainer", &kPullContentKey);
    if (!header || !content || ![content.superview.accessibilityIdentifier isEqualToString:@"_headerContentContainer"])
        return NAN;
    CGFloat full = CGRectGetHeight(header.bounds);
    CGFloat reserved = CGRectGetMinY(content.frame);
    CGFloat inset = list.adjustedContentInset.top;
    if (!isfinite(full) || !isfinite(reserved) || full <= reserved || reserved < 0 ||
        fabs(full - inset) > 2 || reserved > 200) return NAN;
    return reserved - full;
}

// The toolbar reserves space for the mirrored Sort button even after its original
// view stops drawing. Reclaim that space on the shared content view's layout.
static void fillFindToolbar(UIView *field, UIView *sort) {
    CGRect frame = field.frame;
    CGRect occupied = CGRectUnion(frame, sort.frame);
    frame.origin.x = CGRectGetMinX(occupied);
    frame.size.width = CGRectGetWidth(occupied);
    if (!CGRectEqualToRect(field.frame, frame)) field.frame = frame;
}

static void expandFindField(UIView *field, UIView *sort) {
    UIView *content = field.superview;
    if (!content || sort.superview != content) return;
    static char kExpandedFindFieldKey;
    SGRWeakView *observed = objc_getAssociatedObject(content, &kExpandedFindFieldKey);
    if (observed.view != sort) {
        __weak UIView *weakField = field;
        __weak UIView *weakSort = sort;
        if (SGRObserveLayout(content, ^(UIView *laidOut) {
            UIView *input = weakField;
            UIView *sortSlot = weakSort;
            if (input.superview != laidOut || sortSlot.superview != laidOut || !sortSlot.layer.hidden) return;
            fillFindToolbar(input, sortSlot);
        })) {
            if (!observed) {
                observed = [SGRWeakView new];
                objc_setAssociatedObject(content, &kExpandedFindFieldKey, observed, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            observed.view = sort;
        }
    }
    fillFindToolbar(field, sort);
}

static void applyToolbar(UIView *headerRoot, UIViewController *headerVC) {
    static char kFieldKey, kSortBoxKey, kFieldGlassKey, kSortGlassKey;
    static char kFieldDimKey, kSortDimKey;
    UIView *page = SGRPlaylistPageOf(headerRoot);
    SGRPinnedBack(page, headerRoot);
    // A playlist's field and its Sort button share Components.Header.UI.Toolbar.Content. Your Episodes has the
    // field alone, straight in the header.
    // A header with none of the three is searched once for all of them.
    const void *const keys[] = {&kToolbarKey, &kFieldKey, &kSortBoxKey};
    UIView *found[3];
    SGRFindByIdentifiers(headerRoot, @[@"Components.Header.UI.Toolbar.Content", @"Components.Header.UI.Toolbar.SearchField",
                                       @"Components.Header.UI.Toolbar.ButtonContainer"], keys, found);
    UIView *toolbar = found[0];
    UIView *field = toolbar ? SGRFindByIdentifier(toolbar, @"Components.Header.UI.Toolbar.SearchField", &kFieldKey) : found[1];
    UIView *sort = toolbar ? SGRFindByIdentifier(toolbar, @"Components.Header.UI.Toolbar.ButtonContainer", &kSortBoxKey) : found[2];
    BOOL pullInstalled = NO;
    if (SGHidden(SGRKeyBottomSearch)) {
        static char kFallbackFieldKey, kAccessoryKey;
        if (!field && toolbar)
            field = SGRFindByIdentifier(headerRoot, @"Components.Header.UI.Toolbar.SearchField", &kFallbackFieldKey);
        // Some headers wrap the field or have no separate accessory.
        UIView *input = [field isKindOfClass:UITextField.class] ? field : firstOfClass(field, UITextField.class);
        if (input) {
            UIView *accessory = SGRFindByIdentifier(headerRoot, @"_topAccessoryViewContainer", &kAccessoryKey);
            pullInstalled = installFindPull(page, input, accessory ?: toolbar ?: field);
        }
    }
    UIView *nativeSort = SGRFindByIdentifier(sort, @"Components.Header.UI.Toolbar.Button", &kSortKey);
    UIView *more = objc_getAssociatedObject(page, &kPinnedMoreKey);
    if (nativeSort && SGRPlaylistPlaceSort(page, nativeSort, more, headerVC)) {
        conceal(sort);
        if (!SGBelowiOS26() && field && !pullInstalled) expandFindField(field, sort);
        sort = nil;
    }
    if (pullInstalled) {
        SGRPlaylistTakeSort(page, nativeSort);
        if (toolbar && !nativeSort && [field isDescendantOfView:toolbar]) conceal(toolbar);
        else conceal(field);
        return;
    }
    if (SGBelowiOS26()) {
        UIView *searchGlass = SGRGlassFlatBox(field, &kFieldGlassKey, NO);
        UIView *sortGlass = SGRGlassFlatBox(sort, &kSortGlassKey, NO);
        SGRDarkenGlass(searchGlass, &kFieldDimKey, field.bounds.size.height / 2, SGRBarDim);
        SGRDarkenGlass(sortGlass, &kSortDimKey, sort.bounds.size.height / 2, SGRBarDim);
    } else if (toolbar) {
        // iOS 26: the system's glass in the boxes, as before the legacy glass.
        glassUp(field, &kFieldGlassKey);
        glassUp(sort, &kSortGlassKey);
    }
    // Logged only when the field got glass: on iOS 26 a field with no toolbar around it (Your Episodes) gets none.
    static BOOL logged;
    BOOL glassed = SGBelowiOS26() || toolbar;
    if (!logged && glassed && field.window) {
        logged = YES;
        SGLog(@"redesign playlist: find field %@ in glass, %.0fx%.0f", field.accessibilityLabel,
              field.bounds.size.width, field.bounds.size.height);
    }
}

// Two scrims Spotify fades in under the navigation bar as the page scrolls, each tinted with its own color
// for the page rather than the field's: LiquidGlass.gradientContainer (124pt, a child of HeaderLayout) and
// the HeaderNavigationBar's GradientView. On Liked Songs the first is Spotify's blue, a band across the top
// of a black page (trees/continuous/2.txt, 2026-09-18). UIKit's own scroll edge effect is still there under
// the bar and keeps the back button legible, as on Home, Search and Library. Concealed rather than faded:
// Spotify writes their alpha on every step of the scroll, and the navigation bar's with -setHidden:.
static void applyScrims(UIView *headerRoot) {
    conceal(SGRFindByIdentifier(headerRoot, @"LiquidGlass.gradientContainer", &kScrimKey));
    // A concealed view stays concealed, so the bar is looked for until it is found and then never again:
    // the header lays out on every step of its collapse.
    if (objc_getAssociatedObject(headerRoot, &kBarScrimKey)) return;
    static Class bar;
    if (!bar) bar = NSClassFromString(@"_TtC28EncoreConsumerMobile_BaseKit19HeaderNavigationBar");
    UIView *navigation = firstOfClass(headerRoot, bar);
    SGRBarTitleReplace(navigation);
    for (UIView *sub in navigation.subviews) {
        if (!SGClassNamed(sub.class, @"GradientView")) continue;
        conceal(sub);
        objc_setAssociatedObject(headerRoot, &kBarScrimKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// Spotify's color wash goes, so the page's field shows through, and the plane it was drawn on is handed
// back: it is where the hero belongs (applyHero).
//
// The wash is a gradient on a plain view of its own, and that view is painted the base surface. Spotify
// keeps it at alpha 0 on an ordinary playlist, so concealing the gradient was enough; with the Mix feature
// turned on it raises the alpha and the view -- opaque black, drawn after the hero -- covered the picture
// whole (device, trees/continuous/1.txt 2026-09-20, issue #53). So the paint comes off everything on the
// plane as well, which is the same thing the field does to the rest of the page. The hero is left alone:
// the picture is drawn in it.
static UIView *applyBackground(UIView *layout) {
    UIView *container = nil;
    for (UIView *v = layout.superview; v && !container; v = v.superview) {
        for (UIView *sub in v.subviews) {
            if ([sub.accessibilityIdentifier isEqualToString:@"_backgroundViewContainer"]) container = sub;
        }
    }
    UIView *plane = container.subviews.firstObject;
    SGRPlaylistHero *hero = objc_getAssociatedObject(plane, &kHeroKey);
    SGForEachView(container, ^(UIView *v) {
        if (hero && (v == hero || [v isDescendantOfView:hero])) return;
        if (SGClassNamed(v.class, @"GradientView")) {
            conceal(v);
            return;
        }
        CGColorRef color = v.layer.backgroundColor;
        if (color && SGIsBaseSurface(color)) v.backgroundColor = UIColor.clearColor;
    });
    return plane;
}

// The full bleed picture a mix is given instead of the artwork square: a child of the layout, as wide as the
// page and at the top of it.
static UIView *fullbleedIn(UIView *layout) {
    static Class fullbleed;
    if (!fullbleed) fullbleed = NSClassFromString(@"_TtC28EncoreConsumerMobile_BaseKit26HeaderFullbleedCentralView");
    for (UIView *sub in layout.subviews) {
        if ([sub isKindOfClass:fullbleed]) return sub;
    }
    return nil;
}

// The layout holds the cover square and, under it, the block of text and controls: the one child nearly as
// wide as the page. Taken by width, not by being lowest: Liked Songs' layout also holds a 45pt slot for its
// icon, which while the page loads sits below the block, and taken for it the header was drawn twice, once
// in the slot and once in the block (device, 2026-09-18).
//
// A mix's full bleed picture is as wide as the page too, and while the block is still unmeasured it is the
// only child wide enough to be taken for it -- which drew the redesign inside it and concealed the picture
// along with the rest of what it holds, leaving a black hero for good, since concealing does not come undone
// (trees/continuous/3.txt against 4.txt, 2026-09-20). It is never the block, so it is skipped like the cover.
//
// On an iPad the block is as wide as the songs' column, not the page: 656 of 1194pt sideways.
static UIView *blockIn(UIView *layout, UIView *cover, UIView *fullbleed) {
    UIView *block = nil;
    CGFloat wide = MIN(layout.bounds.size.width, SGRHeaderColumn) * 0.6;
    for (UIView *sub in layout.subviews) {
        if (sub == cover || sub == fullbleed || [sub isKindOfClass:SGRPlaylistHero.class] || sub.bounds.size.width < wide) continue;
        if (!block || CGRectGetMinY(sub.frame) > CGRectGetMinY(block.frame)) block = sub;
    }
    return block;
}

// The block's text and buttons scroll up and stop at the top of the page with the pinned header, where they
// were under Spotify's navigation bar. That bar is gone now (PlaylistBar.x), so they show beside the ⋯ and the
// title's glass instead. Each goes as its top rises through the band below the pinned buttons (44pt at y 47, so down to 91), the way a row goes
// under the Music app's bar. A view's own alpha is free here: nothing of the redesign writes the info's.
static const CGFloat kBarBottom = 91, kFadeSpan = 48;

static void fadeUnderBar(SGRHeaderInfo *info, UIView *page) {
    if (SGRSideways(page)) {
        [info fadeUnderBarOf:page];
        return;
    }
    if (@available(iOS 26.0, *)) return;
    if (!page) return;
    for (UIView *sub in info.subviews) {
        CGFloat top = CGRectGetMinY([info convertRect:sub.frame toView:page]);
        CGFloat alpha = [SGRWidePane on:page] ? 1 : MAX(0, MIN(1, (top - kBarBottom) / kFadeSpan));
        if (fabs(sub.alpha - alpha) > 0.01) sub.alpha = alpha;
    }
}

// The pane of a page in two columns (SGRWide.h), or nil on one column. The header keeps the page's width and lies over the
// songs' part, low (PlaylistWide.x).
static SGRWidePane *applyWide(UIView *headerRoot, UIView *page) {
    if (![SGRWidePane on:page] && !SGRIsWide(page)) return nil;
    // The songs liked by one artist are on a page of another kind, with no such list, which keeps its one column.
    UIScrollView *list = (UIScrollView *)SGRFindByIdentifier(page, SGRPlaylistListIdentifier, &kListKey);
    UIView *findBar = SGRFindByIdentifier(headerRoot, @"_topAccessoryViewContainer", &kWideFindKey);
    SGRWidePane *pane = [SGRWidePane fit:page songs:!list ? @[] : findBar ? @[list, findBar] : @[list] list:list];
    SGRPlaylistWideMargins(list);
    return pane;
}

static void applyHeader(UIView *layout) {
    UIViewController *headerVC = SGRPlaylistHeaderOf(layout);
    UIView *headerRoot = headerVC.viewIfLoaded;
    if (!headerRoot) return;

    // A playlist's artwork square, or a mix's full bleed picture where there is no square. Either way it is
    // the view the picture is read from and the view that is concealed once the hero is drawing it.
    UIView *fullbleed = fullbleedIn(layout);
    UIView *cover = SGRFindByIdentifier(layout, @"Components.Header.UI.ArtworkImage", &kCoverKey) ?: fullbleed;
    UIView *block = blockIn(layout, cover, fullbleed);
    if (!block) { applyToolbar(headerRoot, headerVC); return; }

    UIView *plane = applyBackground(layout);
    UIView *page = SGRPlaylistPageOf(headerRoot);
    SGRWidePane *pane = applyWide(headerRoot, page);
    SGRForgetSideways(headerRoot, ^{
        objc_setAssociatedObject(plane, &kRestPlaneKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(block, &kBlockHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(objc_getAssociatedObject(plane, &kHeroKey), &kHeroHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(headerRoot, &kLiftKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [(SGRHeaderInfo *)objc_getAssociatedObject(headerRoot, &kInfoKey) fadeUnderBarOf:nil];
    });
    applyScrims(headerRoot);
    SGRHeaderInfo *info = applyInfo(block, headerRoot, headerVC);
    [pane layOut:info];
    applyToolbar(headerRoot, headerVC);
    fadeUnderBar(info, page);
    // With the row of chips kept, Spotify 9.2.10 pins it under the bar.
    SGRBarTitleFollow(page, info, isCollectionArtist(headerRoot) ? artistListOf(headerRoot)
                                                                 : (UIScrollView *)SGRFindByIdentifier(page, SGRPlaylistListIdentifier, &kListKey), SGHidden(SGRKeyPlaylistGlassChips));

    // How far the page is pulled down past the top: the plane grows by that much and the block moves with it,
    // so nothing is measured then. Rest is the smallest the plane has been.
    CGFloat planeHeight = plane.bounds.size.height;
    CGFloat restPlane = [objc_getAssociatedObject(plane, &kRestPlaneKey) doubleValue];
    if (planeHeight > 0 && (restPlane <= 0 || planeHeight < restPlane - 0.5)) {
        restPlane = planeHeight;
        objc_setAssociatedObject(plane, &kRestPlaneKey, @(restPlane), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(objc_getAssociatedObject(plane, &kHeroKey), &kHeroHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(block, &kBlockHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGFloat stretch = MAX(0, planeHeight - restPlane);

    id model = viewModelOf(headerVC);
    BOOL artistPage = isCollectionArtist(headerRoot);
    BOOL episodes = SGRPlaylistIsYourEpisodes(headerControllerOf(headerVC));
    BOOL drawn = !cover && (artistPage || episodes || SGRPlaylistModelHasDrawnCover(model));
    UIScrollView *list = nil;
    CGFloat scrolled = 0, findBar = 0;
    if (drawn && artistPage) {
        list = artistListOf(headerRoot);
        SGRPlaylistArtistFit(headerRoot, layout, list);
        SGRPlaylistArtistTighten((UITableView *)list, layout);
        SGRPlaylistArtistSettle(list, headerRoot);
        stretch = list ? SGRPlaylistLikedPull(list, 0) : 0;
        scrolled = scrolledFrom(list, 0);
    } else if (drawn) {
        list = (UIScrollView *)SGRFindByIdentifier(page, SGRPlaylistListIdentifier, &kListKey);
        UIView *bar = SGRFindByIdentifier(page, @"_topAccessoryViewContainer", &kAccessoryKey);
        SGRPlaylistLikedFit(layout, list, bar);
        // This header starts at Spotify's own height and grows, so its smallest plane is not its rest.
        stretch = list ? SGRPlaylistLikedPull(list, bar.bounds.size.height) : 0;
        findBar = bar.bounds.size.height;
        scrolled = scrolledFrom(list, findBar);
    }

    // How far into the block the picture reaches: past the block's top by the title and the creator. The
    // block's height only grows (loading the description grows it, collapsing shrinks it).
    CGFloat rest = [objc_getAssociatedObject(block, &kBlockHeightKey) doubleValue];
    if (stretch < 0.5 && block.bounds.size.height > rest) {
        rest = block.bounds.size.height;
        objc_setAssociatedObject(block, &kBlockHeightKey, @(rest), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGFloat reach = rest - liftOverBar(block, headerRoot, headerVC, info) - SGRHeaderInfoBottom - [info contentHeightForWidth:info.bounds.size.width] + SGRHeaderInfoTitleRise;
    if (cover) {
        applyHero(layout, cover, nil, plane, block, reach, stretch, 0, 0);
        // For the list's passes to turn the disc's reflections.
        SGRPlaylistHero *hero = objc_getAssociatedObject(plane, &kHeroKey);
        UIScrollView *tracks = hero.disc ? (UIScrollView *)SGRFindByIdentifier(page, SGRPlaylistListIdentifier, &kListKey) : nil;
        if (tracks && ((SGRWeakView *)objc_getAssociatedObject(tracks, &kListHeroKey)).view != hero) {
            SGRWeakView *box = [SGRWeakView new];
            box.view = hero;
            objc_setAssociatedObject(tracks, &kListHeroKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (drawn) {
        // Spotify has no cover for these pages; one is drawn here (PlaylistLiked.x). An artist's photo still being
        // fetched lays the header out again when it is in, and the page waits for it as a playlist's does for its cover.
        UIImage *art = artistPage ? SGRPlaylistArtistPhoto(headerRoot, layout) : episodes ? SGRYourEpisodesCover() : SGRPlaylistDrawnCover(model, layout);
        if (art) applyHero(layout, nil, art, plane, block, reach, stretch, scrolled, findBar);
        else if (!artistPage) SGRPlaylistShowPage(layout);
        UIView *hero = objc_getAssociatedObject(plane, &kHeroKey);
        if (list && hero && ((SGRWeakView *)objc_getAssociatedObject(list, &kListHeroKey)).view != hero) {
            SGRWeakView *box = [SGRWeakView new];
            box.view = hero;
            objc_setAssociatedObject(list, &kListHeroKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (info.window && modelString(model, @"playlistName")) {
        // No cover at all, so there is nothing for the page to wait for once it has its title.
        SGRPlaylistShowPage(layout);
    }
}

// The content layout of the page `root` belongs to, kept weakly on it: the header lays out on every step of
// its collapse and a walk of its tree each time would be the redesign's own cost.
static UIView *layoutIn(UIView *root) {
    if (!root) return nil;
    SGRWeakView *box = objc_getAssociatedObject(root, &kLayoutKey);
    UIView *layout = box.view;
    if (layout && [layout isDescendantOfView:root]) return layout;
    static Class content;
    if (!content) content = NSClassFromString(@"_TtC28EncoreConsumerMobile_BaseKit19HeaderContentLayout");
    layout = firstOfClass(root, content);
    if (!layout) return nil;
    if (!box) {
        box = [SGRWeakView new];
        objc_setAssociatedObject(root, &kLayoutKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    box.view = layout;
    return layout;
}

%hook _TtC28EncoreConsumerMobile_BaseKit19HeaderContentLayout
- (void)layoutSubviews {
    %orig;
    if (SGRPlaylistHeaderOf((UIView *)self)) applyHeader((UIView *)self);
}
%end

// The play button arrives in the header's foreground plane after the row that replaces it has been laid
// out, so a page opening showed Spotify's green disc in the corner until something else laid the header out
// (device, 2026-09-17). Its own pass is where it goes, and the class is Spotify's own so nothing else pays
// for the check.
%hook _TtC28EncoreConsumerMobile_BaseKit14PlayButtonView
- (void)layoutSubviews {
    %orig;
    UIView *button = (UIView *)self;
    if (button.layer.hidden || ![button.accessibilityIdentifier isEqualToString:@"header-play-button"]) return;
    if (SGRPlaylistHeaderOf(button)) {
        conceal(button);
        return;
    }
    // Spotify 9.2 puts another in UIKit's bar once the header has folded away, over the pinned ⋯.
    BOOL playlist = NO;
    for (UIView *v = button.superview; v && ![v isKindOfClass:UINavigationBar.class]; v = v.superview) {
        if (strstr(object_getClassName(v), "PLPlaylistEntityModel")) playlist = YES;
        if (!playlist || !SGClassNamed(v.class, @"ItemWrapperView")) continue;
        conceal(v);
        return;
    }
}
%end

%hook SPTFreeTierPlaylistEncoreHeaderViewController
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *layout = layoutIn(((UIViewController *)self).viewIfLoaded);
    if (layout) applyHeader(layout);
    // Spotify does not count again for a page that has another width (PlaylistWide.x).
    UIViewController<SGPlaylistHeaderHeights> *header = (UIViewController<SGPlaylistHeaderHeights> *)self;
    if (squareMisfits(header)) [header update];
}

// What the page's model says changes without a layout pass of the header's: the saves count comes in after the
// page opens (0, then 4647, device 2026-09-18), and a Save or an edit to the name updates it again.
- (void)update {
    %orig;
    fitSquare((UIViewController<SGPlaylistHeaderHeights> *)self);
    UIView *layout = layoutIn(((UIViewController *)self).viewIfLoaded);
    if (layout) applyHeader(layout);
}

%end

// Focus lands on the track row itself, which provides its own actions.
%group SGRPlaylistFindRowActions
%hook _TtCE16Encore_LayoutKitO16EncoreFoundation6Encore7ListRow
- (NSArray<UIAccessibilityCustomAction *> *)accessibilityCustomActions {
    if (!SGHidden(SGRKeyBottomSearch)) return %orig;
    UIView *cell = ((UIView *)self).superview;
    while (cell && ![cell isKindOfClass:UICollectionViewCell.class]) cell = cell.superview;
    if (![cell.accessibilityIdentifier isEqualToString:@"Playlist.ItemCell"]) return %orig;

    NSArray *actions = %orig;
    for (UIView *view = cell.superview; view; view = view.superview) {
        UIAccessibilityCustomAction *find = objc_getAssociatedObject(view, &kFindActionKey);
        if (find) return [actions containsObject:find] ? actions : [(actions ?: @[]) arrayByAddingObject:find];
    }
    return actions;
}
%end
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    Class row = NSClassFromString(@"_TtCE16Encore_LayoutKitO16EncoreFoundation6Encore7ListRow");
    if (row) { %init(SGRPlaylistFindRowActions, _TtCE16Encore_LayoutKitO16EncoreFoundation6Encore7ListRow = row); }
    SGRequireClasses(@[
        @"_TtC28EncoreConsumerMobile_BaseKit19HeaderContentLayout",
        @"SPTFreeTierPlaylistEncoreHeaderViewController",
        @"_TtC28EncoreConsumerMobile_BaseKit14PlayButtonView",
    ]);
}
