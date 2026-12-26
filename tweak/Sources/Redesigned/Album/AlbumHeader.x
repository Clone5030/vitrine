// Album redesign: the header the Music app gives an album (iOS 26.4), the same one the playlist redesign
// gives a playlist. The cover runs full bleed across the top of the page and dissolves into the page's
// field, stretching when the page is pulled down (the Kit's SGRStretchHero); the title, the artist and the
// kind and date are centered on the bottom of that dissolve, above the playback and library controls.
//
// Tree (trees/clean/album/01.txt:39-152). The header is one element of the page's scrolling stack,
// id=CreativeWorkPlatform.Components.UI.CreativeWorkHeader, a plain UIView whose height the element framework
// measures from what it holds, down a chain of four stack views:
//
//     UIView {0, 78}                     the top inset, the status bar and the navigation bar's room
//       UIStackView                      the two groups
//         UIView 402x321                 the top group: the cover square, a spacer, and the title block --
//                                        TitleRow, and ParentRow, the artist with a facepile
//         UIView {0, 329} 402x71         the bottom group: Components.UI.MetadataRow (the kind and the date,
//                                        cells of a collection view) and the action row
//
// What the header shows is the redesign's own (the Kit's SGRHeaderInfo), not Spotify's rearranged: moving
// Spotify's stacks meant answering every pass of theirs, and the element framework measured the title for
// its own font. So Spotify's whole column is concealed and the Kit's view is drawn over the header in its
// place, reading its text off Spotify's concealed labels -- so it is in the app's language and follows
// whatever Spotify shows -- and drawing and firing Spotify's own controls. The header keeps its height, its
// fade as the page scrolls and its place in the stack.
//
// Play and shuffle are not in the header. The album page floats them over the page, pinned to the top
// trailing corner outside the scroll (01.txt:1431, :1436): they are concealed where they are, and the row
// draws them and fires them all the same.
#import <AVFoundation/AVFoundation.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Settings/SGPageStyle.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/AnimatedArtwork/SGAlbumAbout.h"
#import "Shared/Player/PlayerEvents.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"
#import "Album.h"
#import "Redesigned/Playlist/Playlist.h"

// The dissolve and the scrim are the Kit's stretching hero's (SGRStretchHero.h), the playlist's numbers.
// A header whose text begins nearer the top than this is one mid load, not one to measure the hero from;
// and an artwork view narrower than this is a placeholder glyph rather than the cover.
static const CGFloat kMinHero = 120, kMinCover = 80;
// The CD cover (SGRKeyAlbumDisc; the disc and its place beside the square are the Kit's, SGRDiscView.h).
// From the safe area's top to the pair: under the pinned back and ⋯ buttons, which the pair is wide enough to reach.
static const CGFloat kDiscTop = 52;

static char kHeaderKey, kCoverKey, kTitleKey, kParentKey, kMetaKey, kAddKey, kPlayKey, kShuffleKey;
static char kHeroKey, kHeroHeightKey, kHeaderHeightKey, kInfoKey, kHeaderWatchedKey, kRetryKey;
static char kExploreKey, kRowWatchedKey, kMoreKey, kPinnedMoreKey, kFollowKey, kBellKey, kSettingsKey;
static char kPageURIKey, kDrawnHostKey, kLineRoomKey, kShowAskedKey, kShowCoverKey, kRoomWaitsKey, kNoteWaitsKey, kNoteShownKey, kMissKey;
// From the bottom of Local Files' square cover to the title, as under an album's, and the longer way to it on a podcast
// and with the cover across the page.
static const CGFloat kDrawnGap = 16, kDrawnAcrossGap = 24;
// A pull uncovers the find field by moving the page this far.
static const CGFloat kDrawnFindPull = 52;
// A podcast's square is this far down, and so is where Local Files' text goes by with a cover across the page.
static const CGFloat kDrawnTop = 68;
// A podcast's field comes out over that square: a pull of this much uncovers it, and the square gives up this much of its
// side to clear it (9.1.78, 2026-12-22).
static const CGFloat kShowFindPull = 48, kShowFindClear = 52;
// Spotify's column of rows sits this far down its header.
static const CGFloat kDrawnColumnTop = 8;
// Over how much of the scroll Local Files' title and buttons go before the bar.
static const CGFloat kDrawnInfoFade = 60;

// The line under the title ("5 items • 0 of 100 import hours used"), as tall as Spotify lays it.
static const CGFloat kDrawnLine = 18;

#pragma mark - moving Spotify's views

// Invisible for good. Spotify fades the header and the two floating controls by alpha as the page scrolls,
// so a redesign that answers with alpha is in a fight it loses a frame of on every scroll. `hidden` on the
// layer cannot be undone by a write to alpha, costs nothing per frame, and, unlike -[UIView setHidden:],
// tells neither KVO nor the stack views of it, which is what makes it safe on Spotify's Encore layouts; an
// empty mask holds when Spotify shows the view again with -setHidden:NO, which the playlist page does when
// Play is pressed (Playlist/PlaylistHeader.x).
static void conceal(UIView *view) {
    if (!view) return;
    if (!view.layer.hidden) view.layer.hidden = YES;
    if (!view.layer.mask) view.layer.mask = [CALayer layer];
    if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
    view.accessibilityElementsHidden = YES;
}

// Drawn by nothing but not hidden: for Spotify's own column of the header, which the redesign still reads. A
// hidden collection view makes no cells, and the kind and the date are cells ("no metadata" in the harness
// with the column hidden, 2026-09-18), so the column keeps laying itself out and only its drawing goes.
static void blank(UIView *view) {
    if (!view) return;
    if (!view.layer.mask) view.layer.mask = [CALayer layer];
    if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
    view.accessibilityElementsHidden = YES;
}

// The outermost view that still wraps the control exactly: the element view Spotify's layout places, so
// concealing it leaves the control itself alone to be read and fired.
static UIView *wrapperFor(UIView *control, UIView *stop) {
    UIView *wrapper = control;
    for (UIView *v = control.superview; v && v != stop; v = v.superview) {
        if (fabs(v.bounds.size.width - control.bounds.size.width) > 4) break;
        if (fabs(v.bounds.size.height - control.bounds.size.height) > 4) break;
        wrapper = v;
    }
    return wrapper;
}

// One of the two controls Spotify floats over the page. They are direct children of the page and 48pt
// across, so only the small children are searched: the wash, the tab and the navigation bar are the width
// of the page, and walking into the tab would be walking the whole list on every pass that missed.
static UIView *floatingIn(UIView *page, NSString *identifier, const void *cacheKey) {
    for (UIView *sub in page.subviews) {
        if (sub.bounds.size.width > 120) continue;
        UIView *found = SGRFindByIdentifier(sub, identifier, cacheKey);
        if (found) return found;
    }
    return nil;
}

static void setFrame(UIView *view, CGRect frame) {
    if (view && !CGRectIsEmpty(frame) && !CGRectEqualToRect(view.frame, frame)) view.frame = frame;
}

static UIView *rowOf(UIView *button, UIView *header) {
    for (UIView *v = button.superview; v && v != header; v = v.superview) {
        if ([v isKindOfClass:UIStackView.class]) return v;
    }
    return nil;
}

static void watch(UIView *view, const void *key, void (^laidOut)(UIView *view)) {
    if (!view || objc_getAssociatedObject(view, key)) return;
    objc_setAssociatedObject(view, key, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SGRObserveLayout(view, laidOut);
}

#pragma mark - the cover, full bleed

// The picture across the top of the page with the field showing through the bottom of it: the Kit's stretching
// hero (SGRStretchHero.h), whose bottom is masked away as the playlist's is, under a scrim for the status bar.
// Pulled down past the top, it grows upward by as much, so the picture stays one piece with the text and the
// list under it and zooms in, as the Music app's does, rather than sliding down and leaving the field showing
// above it (issue #169).
//
// Here the hero adds the cover square with Full bleed covers off, its shadow, and Apple Music's animated cover,
// which goes in the hero's masked content over the picture and so dissolves with it.
@interface SGRAlbumHero : SGRStretchHero <UIContextMenuInteractionDelegate, UIEditMenuInteractionDelegate>
@property (nonatomic, readonly) UIImageView *picture;
// Where Spotify lays its cover square out, in the hero's coordinates at rest. With Full bleed covers off the
// picture is drawn there instead, on the field with no scrim and no mask, until an animated cover fills the
// hero over it.
@property (nonatomic) CGRect square;
// The cover in Spotify's artwork view, and every cover it puts there afterward: the hero keeps itself
// right, rather than being handed a picture on each of the header's passes and staying empty between them.
- (void)followCover:(UIImageView *)source;
// Apple Music's animated cover over the picture, where the album has one. The same album again is a no-op.
- (void)playMotionForArtist:(NSString *)artist album:(NSString *)album;
// The square's shadow, copied off whichever layer under Spotify's concealed cover casts one (its ShadowContainer),
// so the album's square has the shadow the playlist's -- Spotify's own square -- does. Once found, a no-op.
- (void)takeShadowFrom:(UIView *)cover;
// The album the page is, whose own picture (AlbumCover.m) shows in place of Spotify's cover while there is one; a long
// press of the cover offers to choose or remove it. The picture is decoded once, when the id is first given.
@property (nonatomic, copy) NSString *albumID;
@property (nonatomic) CGFloat spotifySide;   // Spotify's square at its widest: it shrinks as the header collapses
@property (nonatomic, readonly) BOOL hasDisc;
// Whether the picture runs across the top of the page: Full bleed covers, unless this album shows its CD cover.
@property (nonatomic, readonly) BOOL fullBleed;
@property (nonatomic, readonly) BOOL fullBleedUpright;   // sideways the picture always fills its frame
// The CD cover, for a hero that has its album id when it is made, before its first layout.
- (void)addDisc;
// An episode, and whether its picture turned out to be a square one, which then stands as an album's does.
@property (nonatomic) BOOL episode;
@property (nonatomic, readonly) BOOL squareArt;
@end

@implementation SGRAlbumHero {
    CALayer *_shadow;   // under the square, which clips and so cannot cast its own; beside the masked content
    __weak UIImageView *_cover;
    UIImage *_own;   // the album's own picture, or the first frame of its own video; nil without one
    NSURL *_clip;   // the album's own video, nil without one
    BOOL _ownLoading;   // its file is there and being decoded: no animated cover is fetched meanwhile
    NSUInteger _ownGeneration;   // counts setOwn:, so a decode that finishes after a pick or a removal is dropped
    UIView *_extension;   // iOS 26's UIBackgroundExtensionView around the picture, nil before it
    NSString *_motionAlbum;
    NSString *_artist, *_album;   // as playMotionForArtist:album: last had them, for the choice of an edition
    AVPlayerLayer *_motion;
    AVQueuePlayer *_player;
    AVPlayerLooper *_looper;
    UIEditMenuInteraction *_editionInteraction;   // VoiceOver's way to the editions (sgr_chooseEdition), made on first use
    BOOL _motionOn;   // what the player was last asked, so a scroll's steps ask it nothing again
    BOOL _motionSeen; // whether the hero was on screen when the player was last asked
    SGRDiscView *_disc;   // the CD beside the square, in the content under it; nil unless the option is on
}

static void *kReadyContext = &kReadyContext;

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.logName = @"album";

    _picture = [[UIImageView alloc] initWithFrame:self.bounds];
    _picture.contentMode = UIViewContentModeScaleAspectFill;
    _picture.clipsToBounds = YES;
    // The cover is square and the hero runs a little taller, so a fill cut its sides: a title set edge to
    // edge on the cover lost its ends. On iOS 26 the cover stays whole at the top and the system carries its
    // bottom edge down the rest, as the Music app's album page does; before, it fills as it always did.
    Class extension = NSClassFromString(@"UIBackgroundExtensionView");
    if (extension) {
        _extension = [[extension alloc] initWithFrame:self.bounds];
        [_extension setValue:@NO forKey:@"automaticallyPlacesContentView"];
        [_extension setValue:_picture forKey:@"contentView"];
        [self.content addSubview:_extension];
    } else {
        _picture.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self.content addSubview:_picture];
    }

    _shadow = [CALayer layer];
    _shadow.hidden = YES;
    [self.layer insertSublayer:_shadow atIndex:0];

    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification, UIApplicationWillResignActiveNotification,
                                      NSProcessInfoPowerStateDidChangeNotification, UIAccessibilityReduceMotionStatusDidChangeNotification,
                                      UIAccessibilityVideoAutoplayStatusDidChangeNotification, SGRCoveringWindowDidChangeNotification]) {
        [center addObserver:self selector:@selector(sgr_updateMotionSoon) name:name object:nil];
    }
    // The open player covers the page: the clip holds its frame under it, and moves again as the player starts down.
    SGRObservePlayerTransition(self, ^(id owner) { [owner sgr_updateMotion]; }, ^(id owner) { [owner sgr_updateMotion]; });
    // The Kit's hero takes no touches; this one takes the long press of its cover. Its content stays inert.
    self.userInteractionEnabled = YES;
    [self addInteraction:[[UIContextMenuInteraction alloc] initWithDelegate:self]];
    return self;
}

- (CGRect)accessibilityFrame {
    return UIAccessibilityConvertFrameToScreenCoordinates(_picture.bounds, _picture);
}

- (NSArray<UIAccessibilityCustomAction *> *)accessibilityCustomActions {
    if (!_albumID) return nil;
    __weak SGRAlbumHero *weakSelf = self;
    NSMutableArray<UIAccessibilityCustomAction *> *actions = [NSMutableArray arrayWithObject:
        [[UIAccessibilityCustomAction alloc] initWithName:SGL(@"Choose picture") actionHandler:^BOOL(UIAccessibilityCustomAction *action) {
            [weakSelf sgr_choosePicture];
            return YES;
        }]];
    [actions addObject:[[UIAccessibilityCustomAction alloc] initWithName:SGL(@"Choose video") actionHandler:^BOOL(UIAccessibilityCustomAction *action) {
        [weakSelf sgr_chooseVideo];
        return YES;
    }]];
    if ([self sgr_hasEditions]) {
        [actions addObject:[[UIAccessibilityCustomAction alloc] initWithName:SGL(@"Animated cover") actionHandler:^BOOL(UIAccessibilityCustomAction *action) {
            [weakSelf sgr_chooseEdition];
            return YES;
        }]];
    }
    if (SGRAlbumHasCover(_albumID)) {
        [actions addObject:[[UIAccessibilityCustomAction alloc] initWithName:[self sgr_removeTitle] actionHandler:^BOOL(UIAccessibilityCustomAction *action) {
            [weakSelf sgr_removePicture];
            return YES;
        }]];
    }
    return actions;
}

- (void)sgr_choosePicture {
    __weak SGRAlbumHero *weakSelf = self;
    SGRAlbumPickCover(_albumID, self, ^(UIImage *image) { [weakSelf setOwn:image clip:nil]; });
}

- (void)sgr_chooseVideo {
    __weak SGRAlbumHero *weakSelf = self;
    SGRAlbumPickClip(_albumID, self, ^(UIImage *still, NSURL *clip) { [weakSelf setOwn:still clip:clip]; });
}

// Whether Apple Music's animated cover may show on this album: an own picture or video takes its place.
- (BOOL)sgr_hasEditions {
    return !_own && !_ownLoading && _artist.length && _album.length && SGEnabled(SGRKeyAlbumMotion) && SGMotionAppleMusicOn();
}

// Editions of one album (deluxe, anniversary) may each have an animated cover; the catalog's first match shows unless
// one is chosen here. The search runs when the menu is asked for, never before.
- (UIMenu *)sgr_editionMenu {
    __weak SGRAlbumHero *weakSelf = self;
    UIDeferredMenuElement *rows = [UIDeferredMenuElement elementWithUncachedProvider:^(void (^done)(NSArray<UIMenuElement *> *)) {
        [weakSelf sgr_editions:done];
    }];
    return [UIMenu menuWithTitle:SGL(@"Animated cover") image:[UIImage systemImageNamed:@"film"] identifier:nil options:0 children:@[rows]];
}

// The menu's rows: an edition each, the one showing checked, or why there is no choice.
- (void)sgr_editions:(void (^)(NSArray<UIMenuElement *> *))done {
    NSString *artist = _artist, *album = _album;
    __weak SGRAlbumHero *weakSelf = self;
    SGMotionAlbumEditions(artist, album, ^(NSArray<NSString *> *names) {
        SGLog(@"redesign album: editions with an animated cover: %lu", (unsigned long)names.count);
        if (names.count < 2) {
            NSString *why = SGL(names ? @"No other edition of this album has an animated cover." : @"Apple Music could not be reached. Try again later.");
            UIAction *none = [UIAction actionWithTitle:why image:nil identifier:nil handler:^(UIAction *action) {}];
            none.attributes = UIMenuElementAttributesDisabled;
            done(@[none]);
            return;
        }
        NSString *chosen = SGMotionChosenEdition(artist, album);
        NSString *showing = [names containsObject:chosen] ? chosen : names.firstObject;
        NSMutableArray<UIAction *> *actions = [NSMutableArray array];
        for (NSString *name in names) {
            UIAction *row = [UIAction actionWithTitle:name image:nil identifier:nil handler:^(UIAction *action) {
                SGRAlbumHero *hero = weakSelf;
                // The hero may show another album by now, or a picture picked meanwhile.
                if (!hero || hero->_own || ![hero->_album isEqualToString:album]) return;
                SGMotionSetAlbumEdition(artist, album, name);
                // As a removed picture: the clip goes, and the header's cover is asked for again.
                [hero setOwn:nil clip:nil];
                [hero playMotionForArtist:artist album:album];
            }];
            row.state = [name isEqualToString:showing] ? UIMenuElementStateOn : UIMenuElementStateOff;
            [actions addObject:row];
        }
        done(actions);
    });
}

// The same menu for VoiceOver's action on the cover, which opens no menu of the hero's own.
- (void)sgr_chooseEdition {
    if (!self.window) return;
    if (!_editionInteraction) {
        _editionInteraction = [[UIEditMenuInteraction alloc] initWithDelegate:self];
        [self addInteraction:_editionInteraction];
    }
    CGRect picture = [self convertRect:_picture.bounds fromView:_picture];
    CGPoint middle = CGPointMake(CGRectGetMidX(picture), CGRectGetMidY(picture));
    [_editionInteraction presentEditMenuWithConfiguration:[UIEditMenuConfiguration configurationWithIdentifier:nil sourcePoint:middle]];
}

- (UIMenu *)editMenuInteraction:(UIEditMenuInteraction *)interaction menuForConfiguration:(UIEditMenuConfiguration *)configuration
               suggestedActions:(NSArray<UIMenuElement *> *)suggested {
    return [UIMenu menuWithChildren:@[[self sgr_editionMenu]]];
}

- (NSString *)sgr_removeTitle {
    return SGL(_clip ? @"Remove video" : @"Remove picture");
}

- (void)sgr_removePicture {
    SGRAlbumRemoveCover(_albumID);
    [self setOwn:nil clip:nil];
}

- (void)setAlbumID:(NSString *)albumID {
    if (!albumID || [albumID isEqualToString:_albumID]) return;
    _albumID = [albumID copy];
    // Spotify's cover is concealed, so VoiceOver gets the hero as the album's cover, with the menu's actions. A
    // podcast episode, which shares the header, has no album id and no element.
    self.accessibilityElementsHidden = NO;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = SGL(@"Album cover");
    self.accessibilityTraits = UIAccessibilityTraitImage;
    // Most albums have no picture of their own: one stat, and nothing is dispatched.
    if (!SGRAlbumHasCover(albumID)) return;
    _ownLoading = YES;
    NSUInteger generation = _ownGeneration;
    __weak SGRAlbumHero *weakSelf = self;
    SGRAlbumLoadCover(albumID, ^(UIImage *image, NSURL *clip) {
        SGRAlbumHero *hero = weakSelf;
        if (!hero) return;
        // A file that cannot be read leaves Spotify's cover, and its animated one at the header's next pass. A pick or
        // a removal made meanwhile is newer.
        hero->_ownLoading = NO;
        if (image && hero->_ownGeneration == generation) [hero setOwn:image clip:clip];
    });
}

- (BOOL)hasDisc {
    return _disc != nil;
}

- (BOOL)fullBleed {
    return self.sideways || self.fullBleedUpright;
}

- (BOOL)fullBleedUpright {
    return !_disc && SGRFullBleedCovers();
}

// In the content, so an animated cover covers it as it covers the square; the square's shadow moves in with it, to
// fall on the disc.
- (void)addDisc {
    _disc = [SGRDiscView new];
    _disc.artwork = _picture.image;
    [self.content insertSubview:_disc atIndex:0];
    [self.content.layer insertSublayer:_shadow above:_disc.layer];
    // Set here, over Spotify's own: the square has to stand off a disc with the same picture on it.
    _shadow.shadowOpacity = 0.45;
    _shadow.shadowRadius = 10;
    _shadow.shadowOffset = CGSizeMake(0, 4);
    [self setNeedsLayout];
}

// nil puts Spotify's cover back. Apple's animated cover would show over the picture, so an own picture has none; an own
// video goes through the same player, under the same gates (sgr_updateMotion) and the switch for animated covers.
- (void)setOwn:(UIImage *)image clip:(NSURL *)clip {
    _ownGeneration++;
    _own = image;
    _clip = image ? clip : nil;
    // Without the picture the header's next pass may fetch the animated cover again.
    if (!image) _motionAlbum = nil;
    if (_motion) {
        [_player pause];
        _player = nil;
        _looper = nil;
        [self sgr_dropMotion];
    }
    [self takeCover:_cover late:NO];
    if (_clip && SGEnabled(SGRKeyAlbumMotion)) [self showMotion:_clip];
}

- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction configurationForMenuAtLocation:(CGPoint)location {
    // A page whose controller had no URI yet when the hero was made gets its id here.
    if (!_albumID) self.albumID = SGRAlbumIDOf(SGRAlbumPageOf(self));
    NSString *albumID = _albumID;
    if (!albumID || !CGRectContainsPoint([self convertRect:_picture.bounds fromView:_picture], location)) return nil;
    __weak SGRAlbumHero *weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
        NSMutableArray<UIMenuElement *> *actions = [NSMutableArray arrayWithObject:
            [UIAction actionWithTitle:SGL(@"Choose picture") image:[UIImage systemImageNamed:@"photo"] identifier:nil handler:^(UIAction *action) {
                [weakSelf sgr_choosePicture];
            }]];
        [actions addObject:[UIAction actionWithTitle:SGL(@"Choose video") image:[UIImage systemImageNamed:@"video"] identifier:nil handler:^(UIAction *action) {
            [weakSelf sgr_chooseVideo];
        }]];
        SGRAlbumHero *hero = weakSelf;
        if ([hero sgr_hasEditions]) [actions addObject:[hero sgr_editionMenu]];
        if (SGRAlbumHasCover(albumID)) {
            UIAction *remove = [UIAction actionWithTitle:[hero sgr_removeTitle] image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(UIAction *action) {
                [weakSelf sgr_removePicture];
            }];
            remove.attributes = UIMenuElementAttributesDestructive;
            [actions addObject:remove];
        }
        return [UIMenu menuWithChildren:actions];
    }];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self sgr_dropMotion];
}

- (void)setSquare:(CGRect)square {
    if (CGRectEqualToRect(_square, square)) return;
    _square = square;
    // A path, so the shadow is drawn from it rather than from an offscreen pass over the layer every frame. In the
    // layer's own coordinates, so it holds wherever -layoutSubviews puts the layer; beside a disc that sizes it too.
    if (!_disc) _shadow.shadowPath = [UIBezierPath bezierPathWithRoundedRect:(CGRect){CGPointZero, square.size} cornerRadius:SGRRadiusHeaderCover].CGPath;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    // A square cover's mask follows whether a clip covers the whole hero: the square itself reaches into the
    // dissolve, so only a clip is masked. Set before the Kit lays the content out, so both land in one pass.
    BOOL full = self.fullBleed, bleeds = _motion.opacity == 1;
    self.dissolves = full || bleeds;
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    if (bounds.size.height < 1) return;
    // Pulled down, the hero is `stretch` taller than at rest and as much higher in the header, so what sits on
    // the content -- the square, the picture's bottom -- is placed from the rest height and moved down by the
    // stretch, and the picture over it grows by the same.
    CGFloat stretch = self.stretch, rest = bounds.size.height - stretch;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _disc.hidden = self.sideways;
    UIView *holder = _extension ?: _picture;
    if (full) {
        // What the square had, for a cover that is one upright.
        holder.layer.cornerRadius = 0;
        _shadow.hidden = YES;
        if (!_extension) {
            _picture.frame = bounds;
        } else {
            _extension.frame = bounds;
            // Scaled about its middle by as much as its bottom moves down: zoomed in, never cut off.
            CGFloat side = MIN(bounds.size.width, rest), width = bounds.size.width * (side + stretch) / side;
            _picture.frame = CGRectMake((bounds.size.width - width) / 2, 0, width, side + stretch);
        }
    } else {
        // Stays square under an animated cover too: the clip covers the whole hero, so nothing moves under its fade.
        CGRect square = CGRectOffset(_square, 0, stretch);
        if (_disc) {
            // An episode's picture is laid out wide: the square in the middle of it.
            CGFloat cut = square.size.width - square.size.height;
            if (cut > 0.5) square = CGRectInset(square, cut / 2, 0);
            CGFloat over = self.window.safeAreaInsets.top + kDiscTop - _square.origin.y;
            if (over > 0 && over < square.size.height / 2) {
                square = CGRectMake(square.origin.x + over / 2, square.origin.y + over, square.size.width - over, square.size.height - over);
            }
            _disc.frame = SGRDiscBeside(&square, bounds.size.width);
            [_disc slideOutFrom:CGRectGetMidX(square)];
        }
        holder.frame = square;
        holder.layer.cornerRadius = SGRRadiusHeaderCover;
        holder.layer.cornerCurve = kCACornerCurveContinuous;
        holder.clipsToBounds = YES;
        if (_extension) _picture.frame = _extension.bounds;
        BOOL resized = !CGSizeEqualToSize(_shadow.frame.size, square.size);
        _shadow.frame = square;
        if (_disc && resized) _shadow.shadowPath = [UIBezierPath bezierPathWithRoundedRect:(CGRect){CGPointZero, square.size} cornerRadius:SGRRadiusHeaderCover].CGPath;
        _shadow.hidden = bleeds;
        if (!bleeds) _disc.covered = NO;
        self.scrim.hidden = !bleeds;
    }
    _motion.frame = bounds;
    [CATransaction commit];
    // On an iPad the page widens as the player closes from its side, and the hero reads as off screen until it is laid out.
    [self listDidScroll];
}

- (void)playMotionForArtist:(NSString *)artist album:(NSString *)album {
    _artist = [artist copy];
    _album = [album copy];
    NSString *key = artist.length && album.length ? [NSString stringWithFormat:@"%@\n%@", artist, album] : nil;
    if (!key || _own || _ownLoading || [key isEqualToString:_motionAlbum] || !SGEnabled(SGRKeyAlbumMotion) || !SGMotionAppleMusicOn()) return;
    _motionAlbum = key;
    // The player's size: at the screen's full width a square cover ran to the 1920 stream, tens of MB.
    CGFloat pixels = SGMotionPixels();
    __weak SGRAlbumHero *weakSelf = self;
    // Tall, as the Music app's album page: the hero runs past the title, taller than wide, and a square clip
    // filled into it lost its sides. An album with only a square clip gets that one.
    SGMotionAlbumCover(nil, artist, album, SGMotionTall, pixels, NO, ^(NSURL *file) {
        SGRAlbumHero *hero = weakSelf;
        if (hero && file && !hero->_own && [hero->_motionAlbum isEqualToString:key]) [hero showMotion:file];
    });
}

// Muted and looping, over the picture in the hero's masked content and under the scrim. The picture stays
// under it until the first frame is decoded, and only then does the clip fade in: a fade started at once was
// spent on a layer with nothing in it, and the clip cut in after it.
- (void)showMotion:(NSURL *)file {
    SGMotionHold(self, file);
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:file];
    _player = [AVQueuePlayer new];
    _player.muted = YES;
    _player.preventsDisplaySleepDuringVideoPlayback = NO;
    // A file on the phone: nothing to buffer against, so it starts as soon as it can.
    _player.automaticallyWaitsToMinimizeStalling = NO;
    _looper = [AVPlayerLooper playerLooperWithPlayer:_player templateItem:item];
    [self sgr_dropMotion];
    _motion = [AVPlayerLayer playerLayerWithPlayer:_player];
    _motion.videoGravity = AVLayerVideoGravityResizeAspectFill;
    _motion.zPosition = 0.5;
    _motion.frame = self.bounds;
    _motion.opacity = 0;
    [self.content.layer addSublayer:_motion];
    [_motion addObserver:self forKeyPath:@"readyForDisplay" options:NSKeyValueObservingOptionInitial context:kReadyContext];
    _motionOn = NO;
    [self sgr_updateMotion];
    SGLog(@"redesign album: animated cover %@", file.lastPathComponent);
}

- (void)sgr_dropMotion {
    [_motion removeObserver:self forKeyPath:@"readyForDisplay" context:kReadyContext];
    [_motion removeFromSuperlayer];
    _motion = nil;
    // A square cover's scrim, mask and shadow follow whether a clip covers it.
    if (!self.fullBleed) [self setNeedsLayout];
}

// The Kit watches the page's list for the pull; on the same steps, with a clip, whether the hero has left the
// screen or come back to it. A hero with no clip, which most album pages have, costs the scroll nothing more.
- (void)listDidScroll {
    if (_player && [self sgr_seen] != _motionSeen) [self sgr_updateMotion];
    // The hero goes up with the list, and pulled down its top stays while it grows.
    if (_disc && self.window) [_disc turnForScroll:-[self convertPoint:CGPointZero toView:nil].y - self.stretch];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != kReadyContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    __weak SGRAlbumHero *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf sgr_fadeInMotion:object]; });
}

// Once, when the clip has a frame to show: over 0.2 s on a curve most of the way there at once (the Kit's response,
// an entrance being quick), on screen; at once off it.
- (void)sgr_fadeInMotion:(AVPlayerLayer *)layer {
    if (layer != _motion || !layer.readyForDisplay || layer.opacity == 1) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.opacity = 1;
    // A square cover's hero has no scrim and no mask until the clip fills it. Its layout pass, run now, gives it
    // both, and they come in with the clip, the mask from opaque all the way down, so the square under the clip
    // is not cut into as it fades in.
    BOOL square = !self.fullBleed;
    if (square) {
        [self setNeedsLayout];
        [self layoutIfNeeded];
    }
    // Once the clip is in over the disc, not under its fade.
    __weak SGRAlbumHero *weakSelf = self;
    [CATransaction setCompletionBlock:^{ [weakSelf sgr_coverDisc]; }];
    if (self.window) {
        CAMediaTimingFunction *curve = [CAMediaTimingFunction functionWithControlPoints:0.23 :1 :0.32 :1];
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @0;
        fade.toValue = @1;
        fade.duration = 0.2;
        fade.timingFunction = curve;
        for (CALayer *each in square ? @[layer, self.scrim] : @[layer]) [each addAnimation:fade forKey:@"fade"];
        if (square) [self revealDissolveOver:fade.duration curve:curve];
    }
    [CATransaction commit];
}

- (void)sgr_coverDisc {
    _disc.covered = _motion.opacity == 1;
}

// The power state is reported off the main thread.
- (void)sgr_updateMotionSoon {
    dispatch_async(dispatch_get_main_queue(), ^{ [self sgr_updateMotion]; });
}

// The clip moves under the conditions the player's does (Player/PlayerMotion.x), and only with Auto-Play
// Video Previews on; otherwise it holds its frame. Off screen it stops: an album page left on the
// navigation stack would otherwise keep decoding, and so would one scrolled down to its tracks, where the
// hero is above the top of the screen. Scrolled back, the clip goes on from the frame it stopped on.
- (BOOL)sgr_seen {
    UIWindow *window = self.window;
    return window && CGRectIntersectsRect([self convertRect:self.bounds toView:window], window.bounds);
}

- (void)sgr_updateMotion {
    BOOL front = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
    BOOL seen = _motionSeen = [self sgr_seen];
    BOOL may = seen && front && !SGRReduceMotion() && !NSProcessInfo.processInfo.lowPowerModeEnabled
            && UIAccessibilityIsVideoAutoplayEnabled() && !SGPlayerIsOpen() && !SGRCoveredByWindow(self);
    if (may == _motionOn) return;
    _motionOn = may;
    if (may) [_player play];
    else [_player pause];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self sgr_updateMotion];
    if (_disc) [self setNeedsLayout];   // the safe area it keeps under is the window's
}

- (void)takeShadowFrom:(UIView *)cover {
    if (_shadow.shadowOpacity > 0) return;
    __block CALayer *found = nil;
    SGFirstView(cover, ^BOOL(UIView *v) {
        if (v.layer.shadowOpacity > 0) found = v.layer;
        return found != nil;
    });
    if (!found) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _shadow.shadowColor = found.shadowColor;
    _shadow.shadowOpacity = found.shadowOpacity;
    _shadow.shadowRadius = found.shadowRadius;
    _shadow.shadowOffset = found.shadowOffset;
    [CATransaction commit];
    SGLog(@"redesign album: square shadow from %@, opacity %.2f radius %.1f offset %@", NSStringFromClass(found.delegate.class),
          found.shadowOpacity, found.shadowRadius, NSStringFromCGSize(found.shadowOffset));
    [self setNeedsLayout];
}

- (void)followCover:(UIImageView *)source {
    if (!source) return;
    [self takeCover:source late:NO];
    if (_cover == source) return;
    _cover = source;
    __weak SGRAlbumHero *weakSelf = self;
    SGRObserveImage(source, NULL, ^(UIImageView *view) { [weakSelf takeCover:view late:YES]; });
}

// `late` is a cover that arrived after the header had laid out -- an album opened for the first time, whose
// artwork is still being fetched while the page is already on screen. The log line says once that the watch,
// and not one of the header's passes, is what filled the hero.
- (void)takeCover:(UIImageView *)source late:(BOOL)late {
    UIImage *image = _own ?: source.image;
    if (!image || source.bounds.size.width < kMinCover || _picture.image == image) return;
    _picture.image = image;
    if (_disc) {
        _disc.artwork = image;
        [self setNeedsLayout];   // the slide waits for the cover
    }
    if (_episode && !_squareArt && fabs(image.size.width - image.size.height) <= image.size.width * 0.02) {
        _squareArt = YES;
        [self.superview setNeedsLayout];   // the header makes room for the square
    }
    SGRAlbumSetArtwork(self, image);
    static BOOL logged;
    if (late && !logged) {
        logged = YES;
        SGLog(@"redesign album: the cover landed after the header had laid out; the hero took it");
    }
}

@end

// The image view of Spotify's artwork square: the one with the cover in it, or, before the cover has been
// fetched, the empty one it will land in, so it can be watched from the first pass.
static UIImageView *coverImageIn(UIView *cover) {
    __block UIImageView *found = nil, *empty = nil;
    SGFirstView(cover, ^BOOL(UIView *v) {
        if (![v isKindOfClass:UIImageView.class]) return NO;
        UIImageView *image = (UIImageView *)v;
        if (image.bounds.size.width < kMinCover) return NO;
        if (image.image) found = image;
        else if (!empty) empty = image;
        return found != nil;
    });
    return found ?: empty;
}

static void setSquareBottom(UIView *header, UIView *cover, CGFloat bottom);

// The picture runs from the top of the header down past where its text begins, so the title and the artist
// sit on the bottom of its dissolve; the dissolve is a mask, so what shows through it is the page's field at
// that height, whatever color it is there, pulled down or not, and there is no seam to see.
//
// `bottom` is taken from the header at rest, never from where it is mid scroll, and only ever grows: a header
// still loading is shorter than it will end up, and once the cover and the artist are in it settles and the
// picture does not change size again.
// In two columns (`pane`) it is a square in the pane.
static NSString *pageURI(UIView *page);

static void applyHero(UIView *header, UIView *cover, CGFloat bottom, SGRWidePane *pane) {
    SGRAlbumHero *hero = objc_getAssociatedObject(header, &kHeroKey);
    if (!hero) {
        hero = [[SGRAlbumHero alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(header, &kHeroKey, hero, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        // Read once, by reflection: the header has its cover by now, so the page's controller has its URI. A podcast
        // episode, which shares this header, has no album id and keeps Spotify's cover.
        hero.albumID = SGRAlbumIDOf(SGRAlbumPageOf(header));
        // An album has its disc from the start. An episode's waits for its picture; a show and Local Files have their
        // covers drawn (SGRDrawnCoverHero).
        hero.episode = !hero.albumID && [pageURI(SGRAlbumPageOf(header)) hasPrefix:@"spotify:episode:"];
        if (SGHidden(SGRKeyAlbumDisc) && hero.albumID) [hero addDisc];
    }
    UIView *host = pane ?: header;
    if (hero.superview != host) [host insertSubview:hero atIndex:0];
    else if (host.subviews.firstObject != hero) [host sendSubviewToBack:hero];

    hero.sidewaysFrame = pane ? pane.cover : SGRSidewaysCoverIn(header);
    if (hero.sideways) {
        [hero followCover:coverImageIn(cover)];
        conceal(cover);
        return;
    }
    CGFloat height = [objc_getAssociatedObject(hero, &kHeroHeightKey) doubleValue];
    if (bottom > height + 0.5) {
        height = round(bottom);
        objc_setAssociatedObject(hero, &kHeroHeightKey, @(height), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGLog(@"redesign album: hero %.0fpt across the top of the header", height);
    }
    if (height < kMinHero) return;
    hero.restHeight = height;
    [hero sgr_place];
    // Spotify's square at full size, in the header's coordinates, which are the hero's: grow-only like the height,
    // so the square stays put while the header fades and collapses. Its bottom too, since the cover can reach its
    // full size before the header's top inset is in.
    if (!hero.fullBleed) {
        CGRect square = [cover convertRect:cover.bounds toView:header];
        // The redesign's is wider than Spotify's and lower, under the pinned buttons. The rows go down until Spotify's ends
        // where this one does. Beside a CD an album keeps Spotify's size. An episode's picture is laid out wide, so a square
        // one is given the side Local Files has, with or without the disc.
        BOOL ours = hero.squareArt || (hero.albumID && !hero.hasDisc);
        if (ours && square.size.width >= MAX(kMinCover, hero.spotifySide - 0.5)) {
            hero.spotifySide = MAX(hero.spotifySide, square.size.width);
            CGFloat width = SGRHeaderRoom(header).size.width, top = SGRSquareCoverTop(width);
            CGFloat side = SGRSquareCoverSide(width);
            setSquareBottom(header, cover, top + side);
            square = CGRectMake(CGRectGetMidX(square) - side / 2, top, side, side);
        }
        if (square.size.width >= kMinCover && (square.size.width > hero.square.size.width + 0.5
                                               || CGRectGetMaxY(square) > CGRectGetMaxY(hero.square) + 0.5)) hero.square = square;
        [hero takeShadowFrom:cover];
    }
    [hero followCover:coverImageIn(cover)];
    conceal(cover);
}

#pragma mark - the drawn cover: Local Files and podcasts

// Spotify 9.2.10 gives some accounts a Local Files on this template, with imports and no cover (simulator, 2026-12-22); the
// others have it as a playlist (Playlist/PlaylistLiked.x). It gets the same drawn cover and its title the same place.
@interface SGRDrawnCoverHero : SGRStretchHero
@property (nonatomic, readonly) UIImageView *picture;
// The page's list, and how far down the screen its content starts at rest. The list rests short of its top, with the find
// row hidden above, so what pulls the cover is measured from here and not from the list's inset.
@property (nonatomic, weak) UIScrollView *list;
// A podcast's or an audiobook's cover: always the square, as its artwork carries the name and the network's mark up to its
// edges, and at the size and place Spotify's has, which leaves the first episodes on the screen.
@property (nonatomic, readonly) BOOL show;
- (instancetype)initForShow:(BOOL)show;
// The page has a find row that a pull uncovers. An audiobook's has none.
@property (nonatomic) BOOL findRow;
@property (nonatomic) CGFloat restTop;
// The title and the buttons, and how far into the scroll they are gone, where Spotify shows the name in the bar.
@property (nonatomic, weak) UIView *info;
@property (nonatomic) CGFloat infoGone;
- (void)takeImage:(UIImage *)image;
@end

static void *kFadedContext = &kFadedContext;
static NSString *const kOpaqueKey = @"spotifyglass.redesign.opaque";

// The cover scrolls away with the page and nothing fades it, as an album's. Spotify fades the whole header from the first
// point of the scroll. On Local Files the alpha it writes on the header's element is put back as it is written, and the
// title and the buttons go at the bar. A podcast's is read back by Spotify to bring the name into the bar, which stayed
// empty with it held (9.1.78, 2026-12-22), so there only what is on screen is held.
@implementation SGRDrawnCoverHero {
    SGRDiscView *_disc;   // beside the square when picked, nil otherwise
    CALayer *_shadow;     // under the square, which clips and so cannot cast its own
    UIView *_faded;       // the element, an ancestor, held only while the hero is in a window
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    UIView *faded = self.window ? self.superview.superview.superview : nil;   // the host, the header, its element
    if (faded == _faded) return;
    if (_show) [_faded.layer removeAnimationForKey:kOpaqueKey];
    else [_faded removeObserver:self forKeyPath:@"alpha" context:kFadedContext];
    _faded = faded;
    if (_show) [self keepOpaque];
    else [faded addObserver:self forKeyPath:@"alpha" options:NSKeyValueObservingOptionInitial context:kFadedContext];
}

// An animation from 1 to 1 over a podcast's alpha, which stays what Spotify wrote. Paused, so it holds its value and
// draws no frame of its own. Core Animation drops it as the app
// leaves the front, so a scroll adds it again.
- (void)keepOpaque {
    if (!_show || !_faded || [_faded.layer animationForKey:kOpaqueKey]) return;
    CABasicAnimation *opaque = [CABasicAnimation animationWithKeyPath:@"opacity"];
    opaque.fromValue = opaque.toValue = @1;
    opaque.duration = 1e9;
    opaque.speed = 0;
    opaque.removedOnCompletion = NO;
    [_faded.layer addAnimation:opaque forKey:kOpaqueKey];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != kFadedContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    if (((UIView *)object).alpha < 1) ((UIView *)object).alpha = 1;
}

- (CGFloat)scrolled {
    UIScrollView *list = _list;
    return list ? MAX(0, list.contentOffset.y + _restTop) : 0;
}

- (void)listDidScroll {
    CGFloat scrolled = [self scrolled];
    [self keepOpaque];
    [_disc turnForScroll:scrolled];
    UIView *info = _info;
    CGFloat shown = _infoGone > 0 ? MAX(0, MIN(1, (_infoGone - scrolled) / kDrawnInfoFade)) : 1;
    if (info && info.alpha != shown) info.alpha = shown;
}

// Where an album's is: still in the header, and down with a pull, at its size. A podcast's starts higher and makes way for
// the find field.
- (void)placeSquare {
    CGFloat width = self.bounds.size.width;
    if (width < 1) return;
    CGFloat pull = self.stretch, cleared = _show && _findRow ? kShowFindClear * MIN(1, pull / kShowFindPull) : 0;
    CGFloat side = _show ? SGRSpotifyCoverSide(width) - cleared : _disc ? SGRPlaylistSquareSide(width, self.window) : SGRSquareCoverSide(width);
    CGFloat top = _show ? kDrawnTop + cleared : SGRSquareCoverTop(width);
    CGRect square = CGRectMake((width - side) / 2, top + pull, side, side);
    CGRect disc = _disc ? SGRDiscBeside(&square, width) : CGRectZero;
    [self drawSquare:square];
    if (!_disc) return;
    // By bounds and center: the slide holds a transform.
    _disc.bounds = (CGRect){CGPointZero, disc.size};
    _disc.center = CGPointMake(CGRectGetMidX(disc), CGRectGetMidY(disc));
    [_disc slideOutFrom:CGRectGetMidX(square)];
}

// The picture and its shadow, at once: a layer of our own would follow a step behind.
- (void)drawSquare:(CGRect)square {
    if (CGRectEqualToRect(_picture.frame, square) && CGRectEqualToRect(_shadow.frame, square)) return;
    BOOL resized = !CGSizeEqualToSize(_shadow.frame.size, square.size);
    _picture.frame = square;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _shadow.frame = square;
    if (resized) _shadow.shadowPath = [UIBezierPath bezierPathWithRoundedRect:(CGRect){CGPointZero, square.size} cornerRadius:SGRRadiusHeaderCover].CGPath;
    [CATransaction commit];
}

- (instancetype)initForShow:(BOOL)show {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _show = show;
    self.logName = show ? @"show" : @"local files";
    _picture = [UIImageView new];
    _picture.contentMode = UIViewContentModeScaleAspectFill;
    _picture.clipsToBounds = YES;
    [self.content addSubview:_picture];
    if (!show && SGRFullBleedCovers()) return self;
    self.dissolves = NO;
    self.scrim.hidden = YES;
    _picture.layer.cornerRadius = SGRRadiusHeaderCover;
    _picture.layer.cornerCurve = kCACornerCurveContinuous;
    // Full bleed covers is off with a disc picked, from the launch after. A show, podcast or audiobook, is no record and keeps the square alone.
    if (!show && SGHidden(SGRKeyAlbumDisc)) {
        _disc = [SGRDiscView new];
        [self.content insertSubview:_disc belowSubview:_picture];
    }
    _shadow = [CALayer layer];
    SGRSquareCoverShadow(_shadow);
    [self.content.layer insertSublayer:_shadow below:_picture.layer];
    return self;
}

- (CGFloat)pull {
    UIScrollView *list = _list;
    return list ? MAX(0, -(list.contentOffset.y + _restTop)) : 0;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _disc.covered = self.dissolves || self.sideways;   // as on an album's page, none beside a cover there
    BOOL whole = self.dissolves || self.sideways;
    _shadow.hidden = whole;
    if (whole) _picture.frame = self.bounds;
    else [self placeSquare];
}

- (void)takeImage:(UIImage *)image {
    if (_picture.image == image) return;
    _picture.image = image;
    _disc.artwork = image;
    [self setNeedsLayout];   // the slide waits for the cover
}

@end

// The page's own URI, "" while no controller above it has one.
static NSString *pageURI(UIView *page) {
    NSString *known = objc_getAssociatedObject(page, &kPageURIKey);
    if (known) return known;
    SEL sel = NSSelectorFromString(@"URI");
    for (UIResponder *r = page.nextResponder; r; r = r.nextResponder) {
        if (![r isKindOfClass:UIViewController.class] || ![r respondsToSelector:sel]) continue;
        id uri = ((id (*)(id, SEL))objc_msgSend)(r, sel);
        if (![uri isKindOfClass:NSURL.class]) continue;
        known = [uri absoluteString];
        objc_setAssociatedObject(page, &kPageURIKey, known, OBJC_ASSOCIATION_COPY_NONATOMIC);
        return known;
    }
    return @"";
}

BOOL SGRAlbumIsLocalFiles(UIView *page) { return [pageURI(page) isEqualToString:@"spotify:local-files"]; }
BOOL SGRAlbumIsShow(UIView *page) { return [pageURI(page) hasPrefix:@"spotify:show:"]; }
BOOL SGRAlbumMayBeEpisode(UIView *page) {
    NSString *uri = pageURI(page);
    return !uri.length || [uri hasPrefix:@"spotify:episode:"];
}

static void applyHeader(UIView *header, UIView *page);

// Spotify's line under the title has no height until the import hours have loaded, a quarter of a second into the page:
// the header was 371pt tall and then 389, which moved the title and Play down 22pt and the cover 9 (9.2.10, 2026-12-22).
// So the line's place in the column, over the row of buttons, has its height from the first pass. The place and not the
// line, which comes after Spotify has measured the header, too late for a constraint on it to count.
static void reserveLine(UIStackView *column) {
    UIStackView *rows = nil;
    for (UIView *v = column.arrangedSubviews.lastObject; v && !rows; v = v.subviews.firstObject) {
        if ([v isKindOfClass:UIStackView.class]) rows = (UIStackView *)v;
    }
    UIView *place = rows.arrangedSubviews.count > 1 ? rows.arrangedSubviews.firstObject : nil;
    if (!place || objc_getAssociatedObject(place, &kLineRoomKey)) return;
    NSLayoutConstraint *room = [place.heightAnchor constraintGreaterThanOrEqualToConstant:kDrawnLine];
    // Gives way where Spotify hides the line.
    room.priority = UILayoutPriorityRequired - 1;
    room.active = YES;
    objc_setAssociatedObject(place, &kLineRoomKey, room, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// How far Local Files' column goes down for its title to start `under` the cover: the title's place without the room, the
// same before and after the column has been laid out with it. Measured in the column, which nothing outside it moves.
static CGFloat localFilesRoom(UIStackView *column, UIView *title, CGFloat under) {
    reserveLine(column);
    CGFloat titleTop = kDrawnColumnTop + [title convertRect:title.bounds toView:column].origin.y - CGRectGetMinY(column.arrangedSubviews.firstObject.frame);
    return MAX(0, round(under - titleTop));
}

// A podcast's: Spotify's column stands beside its cover, taller than the redesign's text, so the header is as tall as the
// text under the square and not as the column, and the text starts under the square.
static CGFloat showRoom(UIView *header, UIStackView *column, SGRHeaderInfo *info, CGFloat under, BOOL fitted) {
    info.pinnedTop = under;
    CGFloat width = header.bounds.size.width, now = column.layoutMarginsRelativeArrangement ? column.directionalLayoutMargins.top : 0;
    CGFloat wanted = under + [info contentHeightForWidth:SGRHeaderRoom(header).size.width] + SGRHeaderInfoBottom;
    if (fabs(header.bounds.size.height - wanted) <= 1) return now;
    // Asked of Auto Layout: the header on screen can still be the one from before the last change of the margin.
    CGFloat own = [column systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height)
                        withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height - now;
    CGFloat room = round(wanted - own - 2 * kDrawnColumnTop);
    // `fitted`, an audiobook's: Spotify's concealed rows are taller than what is drawn over them, so the margin goes below
    // 0 and Page Match follows the buttons, where it stood 124pt under them (9.2.10, 2026-12-25).
    return fitted ? room : MAX(0, room);
}

// Spotify's own column of rows in the header, the outermost of its stacks.
static UIStackView *columnIn(UIView *header) {
    UIStackView *column = nil;
    for (UIView *v = SGRFindByIdentifier(header, @"CreativeWorkPlatform.Components.UI.TitleRow", &kTitleKey).superview; v && v != header; v = v.superview) {
        if ([v isKindOfClass:UIStackView.class]) column = (UIStackView *)v;
    }
    return column;
}

static UIScrollView *listAbove(UIView *header) {
    UIView *v = header.superview;
    while (v && ![v isKindOfClass:UIScrollView.class]) v = v.superview;
    return (UIScrollView *)v;
}

// A podcast's page has the find row over its header. An audiobook's, on the same page controller under the same kind of
// URI, has none and rests at its top: taken for a podcast's, its cover stood 52pt low (9.2.10, 2026-12-25).
static BOOL hasFindRow(UIView *page) {
    static char kFindKey;
    // A miss is not remembered by the lookup, and it walks the whole page, on an audiobook's several times a layout pass. The
    // page's own pass forgets it (applyPage): a podcast's row can come after its header, which stood 52pt low until then.
    CFTimeInterval now = CACurrentMediaTime();
    NSNumber *missed = objc_getAssociatedObject(page, &kMissKey);
    if (missed && now - missed.doubleValue < 0.5) return NO;
    BOOL found = SGRFindByIdentifier(page, @"Components.Header.UI.Toolbar.SearchField", &kFindKey) != nil;
    if (!found) objc_setAssociatedObject(page, &kMissKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return found;
}

// How far down the screen the header starts with the page at rest. An album's starts at its top; a podcast's and Local
// Files' under the bar, with the find row hidden above (applyDrawnCover). An iPhone Duo has no bar at the top: there a podcast
// rests 14pt down with the find row in view (9.2.10, 2026-12-24). 0 before the page has its insets.
static CGFloat aboveHeader(UIScrollView *list, UIView *page) {
    CGFloat top = list.contentInset.top;
    if (SGRAlbumIsShow(page)) return round(hasFindRow(page) && top > kDrawnFindPull ? top - kDrawnFindPull : top);
    return SGRAlbumIsLocalFiles(page) ? round(list.safeAreaInsets.top - kDrawnFindPull) : 0;
}

// Sideways the header is as tall as the cover and not as Spotify's column, all of it concealed, which hangs out under it:
// the one constraint that sizes the header, its bottom to the column's, makes way for a height of ours. 0 puts it back. Called
// on every pass, since Spotify may lay a new column. The constraint is kept on its column, and so never outlives it.
static void holdHeight(UIView *header, CGFloat height) {
    static char kOwnKey, kOursKey;
    NSLayoutConstraint *ours = objc_getAssociatedObject(header, &kOursKey);
    if (height <= 0) {
        if (!ours.active) return;
        ours.active = NO;
        for (UIView *column in header.subviews) ((NSLayoutConstraint *)objc_getAssociatedObject(column, &kOwnKey)).active = YES;
        return;
    }
    for (NSLayoutConstraint *c in header.constraints) {
        if (c.firstAttribute != NSLayoutAttributeBottom || c.secondAttribute != NSLayoutAttributeBottom || c.secondItem != header) continue;
        objc_setAssociatedObject(c.firstItem, &kOwnKey, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        c.active = NO;
        break;
    }
    if (!ours) {
        ours = [header.heightAnchor constraintEqualToConstant:height];
        objc_setAssociatedObject(header, &kOursKey, ours, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (fabs(ours.constant - height) > 0.5) ours.constant = height;
    if (!ours.active) ours.active = YES;
}

// The room is a margin over the rows of Spotify's own column in the header, so the header itself is that much taller:
// Spotify fades it, and brings the name into the bar, over its height less the bar's (alpha 0.13 at 86pt with 215pt of
// header, 9.2.10, 2026-12-22), and with the room outside the header all of it was gone 99pt into the scroll. `bottom` is
// where the cover ends, in the header.
static void applyDrawnCover(UIView *header, SGRHeaderInfo *info, CGFloat bottom, UIImage *image, UIView *page) {
    BOOL show = SGRAlbumIsShow(page);
    UIView *title = SGRFindByIdentifier(header, @"CreativeWorkPlatform.Components.UI.TitleRow", &kTitleKey);
    UIStackView *column = columnIn(header);
    UIScrollView *list = listAbove(header);
    if (!image || !column.arrangedSubviews.count || !list || title.bounds.size.height < 1) return;
    // The list rests with the find row hidden: its content 64pt down, under a safe area of 116 (9.2.10, 2026-12-22). The
    // row itself is no measure of that, as it moves with every step of the scroll.
    BOOL sideways = SGRSideways(header);
    // Over the name, which is in the middle of what an iPhone Duo's sides leave.
    CGRect across = sideways ? header.bounds : SGRHeaderRoom(header);
    CGFloat inset = aboveHeader(list, page);
    UIView *host = objc_getAssociatedObject(header, &kDrawnHostKey);
    if (inset <= 0) {
        // Not on the page yet, or a Local Files on an iPhone Duo: there only the sides still change, as the player opens over it.
        setFrame(host, CGRectMake(across.origin.x, host.frame.origin.y, across.size.width, host.bounds.size.height));
        [(SGRDrawnCoverHero *)host.subviews.firstObject sgr_place];
        return;
    }
    CGFloat width = across.size.width;
    BOOL square = !show && !SGRFullBleedCovers();
    CGFloat under = (square ? SGRSquareCoverTop(width) + SGRPlaylistSquareSide(width, header.window) + kDrawnGap
                            : kDrawnTop + SGRSpotifyCoverSide(width) + kDrawnAcrossGap) - inset;
    CGFloat room = sideways ? 0 : show ? showRoom(header, column, info, under, !hasFindRow(page)) : localFilesRoom(column, title, under);
    NSDirectionalEdgeInsets margins = column.directionalLayoutMargins;
    if (!column.layoutMarginsRelativeArrangement || fabs(margins.top - room) > 0.5) {
        // The column ignored its margins until now, so its sides are to have none.
        margins = column.layoutMarginsRelativeArrangement ? margins : NSDirectionalEdgeInsetsZero;
        margins.top = room;
        column.insetsLayoutMarginsFromSafeArea = NO;
        column.directionalLayoutMargins = margins;
        column.layoutMarginsRelativeArrangement = YES;
        SGLog(@"redesign album: %@ header %.0fpt taller for a cover", show ? @"a podcast's" : @"Local Files'", room);
        // The header has its new height by the next turn of the run loop, and no pass of ours hears of it before the import
        // hours come: until then the title and the cover were where a header without the room has them.
        __weak UIView *weakHeader = header;
        __weak UIView *weakPage = page;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (weakHeader && weakPage) applyHeader(weakHeader, weakPage);
        });
    }
    SGRDrawnCoverHero *hero = host.subviews.firstObject;
    if (!host) {
        host = [UIView new];
        host.userInteractionEnabled = NO;
        hero = [[SGRDrawnCoverHero alloc] initForShow:show];
        [host addSubview:hero];
        objc_setAssociatedObject(header, &kDrawnHostKey, host, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (host.superview != header) [header insertSubview:host atIndex:0];
    else if (header.subviews.firstObject != host) [header sendSubviewToBack:host];
    // A show's picture ends by where its title is put. Measured back from the header's height, as `bottom` is, an
    // audiobook's ran behind the buttons, by the rows it has under them (9.2.10, 2026-12-25).
    if (show) bottom = under + SGRHeaderInfoTitleRise;
    setFrame(host, CGRectMake(across.origin.x, -inset, across.size.width, sideways ? SGRSidewaysHeaderHeight() : inset + bottom));
    hero.sidewaysFrame = SGRSidewaysCoverIn(header);
    hero.list = list;
    hero.findRow = show && hasFindRow(page);
    hero.restTop = inset;
    hero.info = info;
    hero.infoGone = show ? 0 : header.bounds.size.height - list.safeAreaInsets.top + inset;
    hero.restHeight = host.bounds.size.height;
    [hero sgr_place];
    [hero listDidScroll];
    [hero takeImage:image];
    SGRAlbumSetArtwork(host, image);
}

// Spotify loads a podcast's cover at the 112pt it draws it, soft at the square's size, so the large one is asked for once
// and Spotify's shows until it is in.
static void applyShowCover(UIView *header, UIView *cover, SGRHeaderInfo *info, UIView *page, CGFloat bottom) {
    __weak UIView *weakHeader = header;
    __weak UIView *weakPage = page;
    if (!objc_getAssociatedObject(header, &kShowAskedKey)) {
        objc_setAssociatedObject(header, &kShowAskedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGSpotifyShowCover(pageURI(page), ^(UIImage *large) {
            if (!large || !weakHeader || !weakPage) return;
            objc_setAssociatedObject(weakHeader, &kShowCoverKey, large, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            applyHeader(weakHeader, weakPage);
        });
    }
    UIImageView *small = coverImageIn(cover);
    UIImage *large = objc_getAssociatedObject(header, &kShowCoverKey);
    if (small && !large) {
        SGRObserveImage(small, NULL, ^(UIImageView *view) {
            if (weakHeader && weakPage) applyHeader(weakHeader, weakPage);
        });
    }
    applyDrawnCover(header, info, bottom, large ?: small.image, page);
    conceal(cover);
}

#pragma mark - the note's room

// The margins of Spotify's column. It ignored them until the first of ours, so it has none before.
static NSDirectionalEdgeInsets roomOf(UIStackView *column) {
    return column.layoutMarginsRelativeArrangement ? column.directionalLayoutMargins : NSDirectionalEdgeInsetsZero;
}

static void setRoom(UIView *header, UIStackView *column, NSDirectionalEdgeInsets margins) {
    column.insetsLayoutMarginsFromSafeArea = NO;
    column.directionalLayoutMargins = margins;
    column.layoutMarginsRelativeArrangement = YES;
    // As for a drawn cover: the header has its new height by the next turn of the run loop.
    __weak UIView *weakHeader = header;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *page = weakHeader ? SGRAlbumPageOf(weakHeader) : nil;
        if (page) applyHeader(weakHeader, page);
    });
}

// Spotify's header is as tall as its own column, which has no description. The note's height goes under the column's rows
// as a margin, as a drawn cover's goes over them (applyDrawnCover), so the header grows by it and the tracks start under it.
// Answers how much more it is than before.
static CGFloat setNoteRoom(UIView *header, UIStackView *column, CGFloat room) {
    NSDirectionalEdgeInsets margins = roomOf(column);
    CGFloat more = room - margins.bottom;
    if (fabs(more) < 0.5) return 0;
    margins.bottom = room;
    setRoom(header, column, margins);
    SGLog(@"redesign album: header %.0fpt taller for the note", room);
    return more;
}

// And over the rows, for Spotify's cover in the first of them to end at `bottom`. Measured from that row, as Local Files'
// title is, so it is the same before and after the column has been laid out with the room.
static void setSquareBottom(UIView *header, UIView *cover, CGFloat bottom) {
    UIStackView *column = columnIn(header);
    if (!column || ![cover isDescendantOfView:column]) return;
    NSDirectionalEdgeInsets margins = roomOf(column);
    CGFloat own = [column convertPoint:column.bounds.origin toView:header].y + CGRectGetMaxY([cover convertRect:cover.bounds toView:column])
                - CGRectGetMinY(column.arrangedSubviews.firstObject.frame);
    CGFloat room = MAX(0, round(bottom - own));
    if (fabs(room - margins.top) < 0.5) return;
    margins.top = room;
    setRoom(header, column, margins);
    SGLog(@"redesign album: header %.0fpt taller for the square cover", room);
}

// Whether the page is scrolled to where nothing of the header is left under the bar. Sideways the header has a height of its
// own (holdHeight), which no room changes. A page not scrolled at all may have a header with no height yet.
static BOOL scrolledPast(UIView *header, UIScrollView *list) {
    if (list.contentOffset.y <= 0 || SGRSideways(header)) return NO;
    return CGRectGetMaxY([header convertRect:header.bounds toView:list]) <= list.contentOffset.y + list.safeAreaInsets.top;
}

// Spotify lays a list of its own over the header and the songs, and moves the one under it by code: a finger may be on either.
static BOOL moving(UIView *header, UIView *page) {
    static char kOverKey;
    UIScrollView *under = listAbove(header), *over = (UIScrollView *)SGRFindByIdentifier(page, @"PCFFTabLayoutViewController.overlayScrollView", &kOverKey);
    return under.tracking || under.dragging || under.decelerating || over.tracking || over.dragging || over.decelerating;
}

static void showLateNote(UIView *header, UIView *page);

// A header out of sight grows with the list moved on by as much, so the songs on the screen stay where they are. Outside its
// own pass, so both are in one frame, and only once the list is still: a new offset stops a fling, and a drag goes by the
// offset it began at. A page back at its header by then gets the note as one that came late.
static void growOutOfSight(UIView *header, NSTimeInterval wait) {
    __weak UIView *weakHeader = header;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *header = weakHeader;
        if (!header) return;
        UIScrollView *list = listAbove(header);
        BOOL past = scrolledPast(header, list);
        if (past && moving(header, SGRAlbumPageOf(header))) {
            growOutOfSight(header, 0.25);
            return;
        }
        objc_setAssociatedObject(header, &kRoomWaitsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIView *page = SGRAlbumPageOf(header);
        UIStackView *column = columnIn(header);
        if (!page || !column) return;
        if (!past) {
            showLateNote(header, page);
            return;
        }
        SGRHeaderInfo *info = objc_getAssociatedObject(header, &kInfoKey);
        CGFloat more = setNoteRoom(header, column, [info aboutHeightForWidth:SGRHeaderRoom(header).size.width]);
        [page layoutIfNeeded];
        list.contentOffset = CGPointMake(list.contentOffset.x, list.contentOffset.y + more);
    });
}

static void applyNoteRoom(UIView *header, SGRHeaderInfo *info) {
    UIStackView *column = columnIn(header);
    if (!column) return;
    CGFloat room = [info aboutHeightForWidth:SGRHeaderRoom(header).size.width];
    // The rows do not move for the room, so what is under them tells whether the header has it yet.
    UIView *rows = column.arrangedSubviews.lastObject;
    CGFloat under = header.bounds.size.height - CGRectGetMaxY([rows convertRect:rows.bounds toView:header]);
    info.aboutRoom = under >= room ? room : 0;
    if (objc_getAssociatedObject(header, &kRoomWaitsKey)) return;
    if (!scrolledPast(header, listAbove(header))) {
        setNoteRoom(header, column, room);
        return;
    }
    CGFloat has = column.layoutMarginsRelativeArrangement ? column.directionalLayoutMargins.bottom : 0;
    if (fabs(room - has) < 0.5) return;
    objc_setAssociatedObject(header, &kRoomWaitsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    growOutOfSight(header, 0);
}

// A note that comes while the list moves waits until it is still, or its room would push the songs down under the finger.
static void showNoteAtRest(UIView *header, NSTimeInterval wait) {
    __weak UIView *weakHeader = header;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *header = weakHeader, *page = header ? SGRAlbumPageOf(header) : nil;
        if (page && moving(header, page)) {
            showNoteAtRest(header, 0.25);
            return;
        }
        if (!header) return;
        objc_setAssociatedObject(header, &kNoteWaitsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (page) showLateNote(header, page);
    });
}

static BOOL noteWaits(UIView *header, UIView *page) {
    if (objc_getAssociatedObject(header, &kNoteWaitsKey)) return YES;
    if (!moving(header, page)) return NO;
    objc_setAssociatedObject(header, &kNoteWaitsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    showNoteAtRest(header, 0.25);
    return YES;
}

#pragma mark - what the header shows

static NSString *trimmed(NSString *text) {
    NSString *clean = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return clean.length ? clean : nil;
}

// The first label under `root` that is no avatar's: an artist's initial, under the picture, is a label of its own.
static NSString *firstText(UIView *root) {
    __block NSString *found = nil;
    SGFirstView(root, ^BOOL(UIView *v) {
        if (![v isKindOfClass:UILabel.class]) return NO;
        for (UIView *up = v.superview; up && up != root; up = up.superview) {
            if (SGClassNamed(up.class, @"AvatarView")) return NO;
        }
        found = trimmed(((UILabel *)v).text);
        return found != nil;
    });
    return found;
}

// The kind and the date ("Album • 31. 1. 2025", "Single • 2024") are cells of a collection view, a label each;
// read in the order they are drawn in: line by line, as Spotify breaks a podcast's at the accessibility text sizes, and
// from the right in a right to left language.
static NSString *metadataText(UIView *metadata) {
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    SGForEachView(metadata, ^(UIView *v) {
        if ([v isKindOfClass:UILabel.class] && trimmed(((UILabel *)v).text) && v.window) [labels addObject:(UILabel *)v];
    });
    BOOL rtl = SGRRightToLeft(metadata);
    [labels sortUsingComparator:^NSComparisonResult(UILabel *a, UILabel *b) {
        CGRect af = [a convertRect:a.bounds toView:metadata], bf = [b convertRect:b.bounds toView:metadata];
        if (CGRectGetMaxY(af) < CGRectGetMidY(bf)) return NSOrderedAscending;
        if (CGRectGetMaxY(bf) < CGRectGetMidY(af)) return NSOrderedDescending;
        CGFloat ax = rtl ? -CGRectGetMaxX(af) : af.origin.x, bx = rtl ? -CGRectGetMaxX(bf) : bf.origin.x;
        return ax < bx ? NSOrderedAscending : (ax > bx ? NSOrderedDescending : NSOrderedSame);
    }];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    // The release date, the cell after the kind and its bullet, as its year: Spotify gives it already formatted.
    static NSRegularExpression *year;
    if (!year) year = [NSRegularExpression regularExpressionWithPattern:@"(?<!\\d)\\d{4}(?!\\d)" options:0 error:nil];
    for (UILabel *label in labels) {
        NSString *text = trimmed(label.text);
        NSTextCheckingResult *found = parts.count ? [year firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] : nil;
        if (found) text = [text substringWithRange:found.range];
        // Isolated (U+2068, U+2069), or a rating would stand among the English words before it.
        [parts addObject:rtl ? [NSString stringWithFormat:@"\u2068%@\u2069", text] : text];
    }
    // Isolated text gives the line no direction: the mark (U+200F) does.
    return parts.count ? [rtl ? @"\u200F" : @"" stringByAppendingString:[parts componentsJoinedByString:@" "]] : nil;
}

#pragma mark - two columns

// What holds an album's songs to a column in the middle of their part: a layout guide's width.
static NSLayoutConstraint *columnOf(UIView *page) {
    static char kHeadingKey, kColumnKey;
    UIView *host = SGRFindByIdentifier(page, @"Components.UI.TabsSection*", &kHeadingKey).superview;
    if (!host) return nil;
    NSLayoutConstraint *column = objc_getAssociatedObject(host, &kColumnKey);
    if (column.active) return column;
    for (NSLayoutConstraint *c in host.constraints) {
        if ([c.firstItem isKindOfClass:UILayoutGuide.class] && c.firstAttribute == NSLayoutAttributeWidth && !c.secondItem
            && c.constant == SGRHeaderColumn) column = c;
    }
    objc_setAssociatedObject(host, &kColumnKey, column, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return column;
}

// The pane of an album's page in two columns (SGRWide.h), or nil on one column. A podcast and Local Files keep one.
static SGRWidePane *applyWide(UIView *page) {
    static char kTabKey, kListKey, kBarKey, kColumnKey;
    BOOL had = [SGRWidePane on:page] != nil;
    if (!had && !(SGRIsWide(page) && !SGRAlbumIsShow(page) && !SGRAlbumIsLocalFiles(page))) return nil;
    UIView *songs = SGRFindByIdentifier(page, @"CreativeWorkPlatform.Tab", &kTabKey);
    // Spotify's list over the header and the songs both, which moves the two as one.
    UIScrollView *list = (UIScrollView *)SGRFindByIdentifier(page, @"PCFFTabLayoutViewController.overlayScrollView", &kListKey);
    SGRWidePane *pane = [SGRWidePane fit:page songs:songs ? @[songs] : @[] list:list];
    // An iPhone Duo's player closed over the page: its inset goes, and leaves the songs that far off to the side.
    UIScrollView *column = pane ? (UIScrollView *)SGRFindByIdentifier(page, @"PCFFTabLayoutViewController.containerScrollView", &kColumnKey) : nil;
    if (column.contentOffset.x != 0) column.contentOffset = CGPointMake(0, column.contentOffset.y);
    // Spotify took the low header off the page once it was scrolled away, and puts the high one on only with the next scroll.
    if (had && !pane && list.contentOffset.y > 0) dispatch_async(dispatch_get_main_queue(), ^{
        [page layoutIfNeeded];
        list.contentOffset = CGPointMake(list.contentOffset.x, list.contentOffset.y - 1);
        [page layoutIfNeeded];
        list.contentOffset = CGPointMake(list.contentOffset.x, list.contentOffset.y + 1);
    });
    // Spotify's bar has a haze over the whole page, and before 9.2 the name.
    UIView *bar = SGRFindByIdentifier(page, @"CreativeWorkPlatform.HeaderNavigationBar", &kBarKey);
    if (bar && !pane == !!bar.layer.mask) {
        bar.layer.mask = pane ? [CALayer layer] : nil;
        bar.accessibilityElementsHidden = pane != nil;
    }
    return pane;
}

// The Kit's view over the whole header, its content on the header's bottom edge, or in the pane; Spotify's own column goes.
static SGRHeaderInfo *applyInfo(UIView *header, UIView *page, SGRWidePane *pane, NSString **artist, NSString **album) {
    SGRHeaderInfo *info = objc_getAssociatedObject(header, &kInfoKey);
    if (!info) {
        info = [[SGRHeaderInfo alloc] initWithFrame:CGRectZero];
        info.aboutLines = 0;   // cut to a line or two already, with "More" at its end
        objc_setAssociatedObject(header, &kInfoKey, info, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *host = pane ?: header;
    if (info.superview != host) [host addSubview:info];
    else if (host.subviews.lastObject != info) [host bringSubviewToFront:info];
    SGRAlbumHero *hero = objc_getAssociatedObject(header, &kHeroKey);
    UIView *drawn = objc_getAssociatedObject(header, &kDrawnHostKey);
    for (UIView *sub in header.subviews) {
        if (sub != info && sub != hero && sub != drawn) blank(sub);
    }
    BOOL sideways = SGRSideways(header);
    info.leading = sideways || pane;
    info.fillsRow = pane != nil;
    // An episode and an audiobook have no shuffle, so their buttons are centered without its place.
    info.unshuffled = [pageURI(page) hasPrefix:@"spotify:episode:"] || (SGRAlbumIsShow(page) && !hasFindRow(page));
    if (!pane) setFrame(info, sideways ? CGRectOffset(SGRHeaderRoom(header), 0, -aboveHeader(listAbove(header), page)) : SGRHeaderRoom(header));
    if (info.leading) info.pinnedTop = info.aboutRoom = 0;

    UIView *title = SGRFindByIdentifier(header, @"CreativeWorkPlatform.Components.UI.TitleRow", &kTitleKey);
    // Spotify's header grows and shrinks as its Play turns to Pause (issue #25), its title row does not. A podcast's text
    // goes by its cover (applyDrawnCover).
    BOOL show = SGRAlbumIsShow(page);
    if (title.window && !show && !info.leading) {
        CGFloat top = [title convertRect:title.bounds toView:header].origin.y;
        if (fabs(top - info.pinnedTop) > 0.5) info.pinnedTop = top;
    }
    // Who made it: an album's artists, a podcast's publisher.
    UIView *parent = SGRFindByIdentifier(header, show ? @"CreativeWorkPlatform.Components.UI.AgentRow"
                                                      : @"CreativeWorkPlatform.Components.UI.ParentRow", &kParentKey);
    UIView *metadata = SGRFindByIdentifier(header, @"Components.UI.MetadataRow", &kMetaKey);
    NSString *length = metadataText(metadata), *line = firstText(parent);
    *album = firstText(title);
    *artist = line ?: trimmed(parent.accessibilityLabel);
    // Local Files' line comes late (reserveLine): a blank one keeps its place, or Play and the cover move as it comes.
    NSString *genre = length ? SGRAlbumGenre(page) : nil;
    if (genre) length = [NSString stringWithFormat:SGRRightToLeft(header) ? @"\u200F\u2068%@\u2069 • %@" : @"%@ • %@", genre, length];
    // An album's note goes where a playlist's description is.
    BOOL roomy = !pane && !show && !SGRAlbumIsLocalFiles(page) && header.bounds.size.width >= 1;
    SGAlbumAbout *about = SGRAlbumAboutOf(page);
    if (roomy && about.teaser.length && !objc_getAssociatedObject(header, &kNoteShownKey)) {
        if (noteWaits(header, page)) about = nil;
        else objc_setAssociatedObject(header, &kNoteShownKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [info showTitle:*album creator:*artist length:length ?: (SGRAlbumIsLocalFiles(page) ? @" " : nil) about:about.teaser];
    if (!!info.aboutAction != (about.note != nil)) {
        __weak UIView *notePage = page;
        info.aboutAction = about.note ? ^{ SGRAlbumShowNote(notePage); } : nil;
    }
    NSString *uri = pageURI(page);
    if ([uri hasPrefix:@"spotify:album:"]) SGRAlbumOfferContinue(info, uri);
    // Local Files and a podcast have their own margins on the column, and no note.
    if (roomy) applyNoteRoom(header, info);
    // The line as it reads, without the accessibility label to fall back on: no line, no row loses its artist.
    // A podcast has none: with one, its rows are an album's (AlbumRows.x).
    SGRAlbumSetArtist(page, show ? nil : line);
    // The kind and the date are cells the metadata row's collection view makes on its own pass, after the
    // header's, and nothing lays the header out again when they arrive; the collection is Spotify's own Swift
    // class, which cannot be watched. So an empty row is read again a moment later, a few times at most. Local Files'
    // line has its room before it comes (reserveLine), so not even the header's size tells of it: that one is read for
    // half a minute, less and less often.
    NSInteger tries = [objc_getAssociatedObject(header, &kRetryKey) integerValue];
    BOOL local = SGRAlbumIsLocalFiles(page);
    if (!length && (metadata || local) && tries < (local ? 12 : 6)) {
        objc_setAssociatedObject(header, &kRetryKey, @(tries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIView *weakHeader = header;
        __weak UIView *weakPage = page;
        double wait = tries < 6 ? 0.25 : 0.25 * (1 << (tries - 5));
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (weakHeader && weakPage) applyHeader(weakHeader, weakPage);
        });
    }

    // The artist under the title, opened from the line that names them. ParentRow is one control for the
    // whole line however many artists are on the album, so several of them open Spotify's own picker
    // (issue #56).
    [info showCreatorLink:show ? nil : parent];
    [info showCreatorPicture:SGRCreatorPicture(parent)];

    // More, pinned over the page rather than left in the header, which is blanked and scrolls away.
    SGRPinnedMore(page, &kPinnedMoreKey, SGRFindByIdentifier(header, @"Components.UI.ContextMenuButton*", &kMoreKey));

    UIView *play = floatingIn(page, @"header-play-button", &kPlayKey);
    UIView *shuffle = floatingIn(page, @"Components.UI.ShuffleButton", &kShuffleKey);
    UIView *add = SGRFindByIdentifier(header, @"Components.UI.AddToButton", &kAddKey);
    UIControl *download = SGRHeaderDownloadControl(header);
    // A show has none of those. Its row is settings, Follow and the new episodes bell, which were blanked with the
    // rest and left the page with no way to follow it: Follow takes the capsule, its word Spotify's, and the bell
    // says on or off by being selected. Explore, the video feed's door, is left out.
    // Only the granular button rules a show out, as before; a plain one is matched for the album row alone.
    BOOL granular = [download.accessibilityIdentifier hasPrefix:@"DownloadButton.Granular"];
    UIView *follow = add || granular ? nil : SGRFindByIdentifier(header, @"Curation.FollowButtonElementKit.FollowButton", &kFollowKey);
    // The template serves playlists and episodes too: only a show's row has the bell or settings beside Follow.
    UIView *bell = follow ? SGRFindByIdentifier(header, @"Components.UI.NotificationButton", &kBellKey) : nil;
    UIView *settings = follow ? SGRFindByIdentifier(header, @"SettingsButton", &kSettingsKey) : nil;
    if (bell || settings) {
        if (!info.trailingState) {
            info.leadingFallback = [UIImage systemImageNamed:@"gearshape"];
            info.trailingOffSymbol = @"bell";
            info.trailingOnSymbol = @"bell.fill";
            __weak UIView *weakHeader = header;
            info.trailingState = ^BOOL(BOOL *on) {
                UIControl *shown = (UIControl *)SGRFindByIdentifier(weakHeader, @"Components.UI.NotificationButton", &kBellKey);
                if (![shown isKindOfClass:UIControl.class]) return NO;
                *on = shown.selected;
                return YES;
            };
        }
        [info showShuffle:settings play:follow trailing:bell.hidden ? nil : bell
         trailingFallback:nil playColor:SGRAlbumFieldColor(header)];
    } else {
        info.trailingState = nil;
        info.leadingFallback = nil;
        [info showShuffle:shuffle play:play add:add download:download playColor:SGRAlbumFieldColor(header)];
    }
    // Only what the two floating buttons draw goes: a concealed layer still sends the actions the row fires.
    if (play) conceal(wrapperFor(play, page));
    if (shuffle) conceal(wrapperFor(shuffle, page));

    // Add arrives after the header has laid out on an album opened for the first time (the next time its state
    // is cached and it is there from the start), in a row that lays nothing else out (Native/Album/Album.x): the
    // row drew download on Play's right, or nothing, until the page was opened again (issue #19). So the row's
    // own pass is watched, a plain UIStackView, as the artist page's is, found from whichever of Spotify's
    // buttons is in it already.
    UIView *inRow = add ?: download ?: follow ?: SGRFindByIdentifier(header, @"Components.UI.WatchFeedEntityExplorerButton", &kExploreKey);
    __weak UIView *weakHeader = header;
    __weak UIView *weakPage = page;
    watch(rowOf(inRow, header), &kRowWatchedKey, ^(UIView *view) {
        if (weakHeader && weakPage) applyHeader(weakHeader, weakPage);
    });

    static BOOL logged;
    if (!logged && header.window && title) {
        logged = YES;
        SGLog(@"redesign album: own block \"%@\" by %@, \"%@\"; shuffle %@, play %@, %@", firstText(title),
              firstText(parent) ?: trimmed(parent.accessibilityLabel) ?: @"nobody", metadataText(metadata) ?: @"no metadata", shuffle ? @"found" : @"missing",
              play ? @"found" : @"missing", add ? @"add" : (download ? @"download" : @"nothing on the right"));
    }
    return info;
}

#pragma mark - the header's pass

// Drawn by nothing, whatever Spotify does to it: an empty mask. Spotify switches the navigation bar's
// gradient on and off with -setHidden:, which writes the layer's own hidden and so undoes conceal(); and
// it fades both gradients by alpha. Neither touches a mask.
static void maskOut(UIView *view) {
    if (!view || view.layer.mask) return;
    view.layer.mask = [CALayer layer];
    view.accessibilityElementsHidden = YES;
}

// The color Spotify painted the wash in: the first opaque color of the gradient layer it draws with,
// whether that is the view's own layer or one under it. nil when it draws some other way, or has
// no color yet.
static UIColor *washColorOf(UIView *gradient) {
    NSMutableArray<CALayer *> *layers = [NSMutableArray arrayWithObject:gradient.layer];
    [layers addObjectsFromArray:gradient.layer.sublayers ?: @[]];
    for (CALayer *layer in layers) {
        if (![layer isKindOfClass:CAGradientLayer.class]) continue;
        for (id value in ((CAGradientLayer *)layer).colors) {
            CGColorRef cg = (__bridge CGColorRef)value;
            if (CFGetTypeID(cg) != CGColorGetTypeID() || CGColorGetAlpha(cg) < 0.5) continue;
            // The page's base surface is what a wash is before Spotify has a color for it, not a color.
            if (SGIsBaseSurface(cg)) return nil;
            return [UIColor colorWithCGColor:cg];
        }
    }
    return nil;
}

// Spotify's color wash behind the header goes, so the page's field shows through, and the color it was
// painted in goes to the field, to show until the cover's own main color has been read.
//
// The navigation bar's gradient goes too. Hidden at rest, it is shown as the page scrolls under the
// title, and over the field it was a flat dark band across the top (device, 2026-09-18). What keeps the
// title legible over the list is the shade behind the page's own name in the bar (SGRBarTitle.h), and below iOS 26
// the soft top edge.
static void applyWash(UIView *page) {
    for (UIView *sub in page.subviews) {
        Class cls = sub.class;
        if (!SGClassNamed(cls, @"HeaderView") && !SGClassNamed(cls, @"HeaderNavigationBar")) continue;
        BOOL wash = !SGClassNamed(cls, @"NavigationBar");
        for (UIView *v in sub.subviews) {
            if (!SGClassNamed(v.class, @"GradientView")) continue;
            if (wash) {
                UIColor *color = washColorOf(v);
                static BOOL logged;
                if (!logged) {
                    logged = YES;
                    SGLog(@"redesign album: Spotify's wash %@ on %@, color %@", NSStringFromClass(v.class),
                          NSStringFromClass(v.layer.class), color ?: @"not found");
                }
                SGRAlbumSetSpotifyColor(page, color);
            }
            maskOut(v);
        }
    }
}

// The note came with the page on screen: it and the genre fade in, and the tracks move down for it rather than jump.
static void showLateNote(UIView *header, UIView *page) {
    SGRHeaderInfo *info = objc_getAssociatedObject(header, &kInfoKey);
    if (!info.window) {
        applyHeader(header, page);
        return;
    }
    [page layoutIfNeeded];   // what was waiting for a pass already is not part of the move
    [info fadeInLateText:^{ applyHeader(header, page); }];
    SGRAnimateLayout(page, ^{ [page layoutIfNeeded]; }, nil);
}

static void applyHeader(UIView *header, UIView *page) {
    if (!SGRFindByIdentifier(header, @"CreativeWorkPlatform.Components.UI.TitleRow", &kTitleKey)) return;
    SGRAlbumHoldPage(page);
    applyWash(page);
    NSString *artist, *album;
    SGRWidePane *pane = applyWide(page);
    SGRForgetSideways(header, ^{
        SGRAlbumHero *hero = objc_getAssociatedObject(header, &kHeroKey);
        hero.square = CGRectZero;
        hero.spotifySide = 0;
        objc_setAssociatedObject(hero, &kHeroHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(header, &kHeaderHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    });
    // The first song's row has 8pt above it. Spotify fades its header over what there is of it below the bar, so there is a little.
    holdHeight(header, pane ? MAX(SGRWideSongsTop(page) - 8, page.safeAreaInsets.top + 1)
                     : SGRSideways(header) ? SGRSidewaysHeaderHeight() - aboveHeader(listAbove(header), page) : 0);
    SGRHeaderInfo *info = applyInfo(header, page, pane, &artist, &album);
    [pane layOut:info];
    if (pane) [pane set:columnOf(page) to:page.bounds.size.width - pane.width];
    SGRBarTitleFollow(page, info, listAbove(header), SGRAlbumIsShow(page));

    // The picture reaches to where the content's top is at rest, plus the title and the artist. The header at
    // rest is the tallest it has been, so the picture does not change size as the header loads or scrolls.
    CGFloat rest = MAX([objc_getAssociatedObject(header, &kHeaderHeightKey) doubleValue], header.bounds.size.height);
    objc_setAssociatedObject(header, &kHeaderHeightKey, @(rest), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGFloat bottom = rest - SGRHeaderInfoBottom - [info contentHeightForWidth:SGRHeaderRoom(header).size.width] + SGRHeaderInfoTitleRise;
    UIView *cover = SGRFindByIdentifier(header, @"CreativeWorkPlatform.Components.UI.ArtWorkElement.WithCoverArt", &kCoverKey);
    if (cover && SGRAlbumIsShow(page)) applyShowCover(header, cover, info, page, bottom);
    else if (cover) applyHero(header, cover, bottom, pane);
    else if (SGRAlbumIsLocalFiles(page)) applyDrawnCover(header, info, bottom, SGRLocalFilesCover(), page);
    SGRAlbumHero *hero = objc_getAssociatedObject(header, &kHeroKey);
    [hero playMotionForArtist:artist album:album];
    // Only an album has an id: the template serves shows and playlists too.
    if (!hero.albumID) return;
    if (!info.titleMenu) {
        NSString *albumID = hero.albumID;
        // Low enough to start where the name does: a taller one rises (SGRHeaderInfo), over the square cover.
        if (!hero.fullBleedUpright) info.titleImageMaxHeight = 36;
        __weak SGRHeaderInfo *weakInfo = info;
        void (^show)(void) = ^{ SGRLoadLogo(albumID, ^(SGRLogo *logo) { SGRShowLogo(weakInfo, logo); }); };
        // A long press of the name or the logo, as on an artist's page.
        info.titleMenu = ^UIMenu *{ return SGRLogoMenu(albumID, weakInfo, show); };
        if (SGRHasLogo(albumID)) show();
    }
    __weak UIView *weakHeader = header;
    __weak UIView *weakPage = page;
    SGRAlbumAskCounts(page, hero.albumID);
    // One already known answers at once, in this pass, and the page opens with it.
    __block BOOL late = NO;
    SGRAlbumAskAbout(page, artist, album, ^{
        if (!weakHeader || !weakPage) return;
        if (late) showLateNote(weakHeader, weakPage);
        else applyHeader(weakHeader, weakPage);
    });
    late = YES;
}

// An iPhone Duo with its bar down the side has nothing at the top but the ⋯, and Spotify's find row is as high up: the
// row ends before the ⋯ there and is level with it. Its end is Spotify's constraint, which keeps the value it had.
static void clearOfMore(UIView *page, UIView *row, CGFloat gap) {
    static char kEndKey, kEndWasKey;
    UIView *more = objc_getAssociatedObject(page, &kPinnedMoreKey);
    UIEdgeInsets sides = SGRSideInsets(page);
    BOOL beside = more && !more.hidden && fabs(sides.left - sides.right) >= 1;
    NSLayoutConstraint *end = objc_getAssociatedObject(row, &kEndKey);
    if (!beside && !end) return;
    if (!end.active) {
        end = nil;
        for (NSLayoutConstraint *c in row.superview.constraints) {
            if ((c.firstItem == row && c.firstAttribute == NSLayoutAttributeTrailing)
                || (c.secondItem == row && c.secondAttribute == NSLayoutAttributeTrailing)) end = c;
        }
        objc_setAssociatedObject(row, &kEndKey, end, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!end) return;
    NSNumber *was = objc_getAssociatedObject(end, &kEndWasKey);
    if (!was) objc_setAssociatedObject(end, &kEndWasKey, was = @(end.constant), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGFloat taken = beside ? more.bounds.size.width + gap : 0;
    CGFloat wanted = was.doubleValue + (end.firstItem == row ? -taken : taken);
    if (end.constant != wanted) end.constant = wanted;
    CGFloat down = beside ? more.center.y - row.center.y : 0;
    CGAffineTransform level = CGAffineTransformMakeTranslation(0, down);
    if (!CGAffineTransformEqualToTransform(row.transform, level)) row.transform = level;
}

static NSString *const kFindRow = @"CreativeWorkPlatform.Components.UI.FindRow";

// The page's find toolbar and find row in one walk, which leaves out the lists' cells: they hold most of the page's views
// and never one of these two.
static void findBars(UIView *view, UIView **toolbar, UIView **row) {
    NSString *identifier = view.accessibilityIdentifier;
    if (!*toolbar && [identifier isEqualToString:@"Components.Header.UI.Toolbar.Content"]) *toolbar = view;
    if (!*row && [identifier isEqualToString:kFindRow]) *row = view;
    if ([view isKindOfClass:UICollectionViewCell.class]) return;
    for (UIView *sub in view.subviews) {
        if (*toolbar && *row) return;
        findBars(sub, toolbar, row);
    }
}

// Find on this page sits above the cover the way it does on a playlist (PlaylistHeader.x), and the
// template is shared with a podcast episode and Your Episodes (AlbumField.x).
static void glassAlbumToolbar(UIView *page) {
    static char kFieldKey, kSortBoxKey, kFieldGlassKey, kSortGlassKey, kRowFieldKey, kRowGlassKey;
    SGRMirrorButton *back = SGRPinnedBack(page, page);
    // From iOS 26 on only the row is dressed, and it is a view of the page itself (every recorded tree that has one), so an
    // album, which has none, is not walked on each step of a scroll. The page of a podcast or Local Files is walked while
    // it has no such row.
    UIView *toolbar = nil, *row = nil;
    for (UIView *sub in page.subviews) {
        if ([sub.accessibilityIdentifier isEqualToString:kFindRow]) row = sub;
    }
    if (SGBelowiOS26() || (!row && (SGRAlbumIsShow(page) || SGRAlbumIsLocalFiles(page)))) findBars(page, &toolbar, &row);
    if (toolbar) {
        SGRGlassFlatBox(SGRFindByIdentifier(toolbar, @"Components.Header.UI.Toolbar.SearchField", &kFieldKey), &kFieldGlassKey, NO);
        SGRGlassFlatBox(SGRFindByIdentifier(toolbar, @"Components.Header.UI.Toolbar.ButtonContainer", &kSortBoxKey), &kSortGlassKey, NO);
    }
    // A podcast's "Find in this show" is not in that toolbar: it is a row of the page's own, 16pt in from the sides
    // and 36pt high, set 12pt up into the 100pt bar where Spotify's back button was 32pt, so the pinned circles (44pt,
    // from the safe area's top) reached 3pt over it. Its box is glass like a playlist's, and the row is moved down to
    // clear the circles by the gap a playlist's field has under them. A transform and not a frame: Spotify's
    // constraints put the frame back at every pass.
    if (!row) return;
    UIView *field = SGRFindByIdentifier(row, @"Components.Header.UI.Toolbar.SearchField", &kRowFieldKey);
    // SGRGlassFlatBox is a box's glass below iOS 26 only. From 26 on it is the system's, as in a playlist's (PlaylistHeader.x).
    CGSize size = field.bounds.size;
    if (SGBelowiOS26()) {
        SGRGlassFlatBox(field, &kRowGlassKey, NO);
    } else if (size.width >= 1 && size.height >= 1) {
        if (field.backgroundColor != UIColor.clearColor) field.backgroundColor = UIColor.clearColor;
        if (field.layer.cornerRadius != size.height / 2) field.layer.cornerRadius = size.height / 2;
        SGRGlassCapsuleInside(field, &kRowGlassKey, size, NO);
    }
    static const CGFloat kRowGap = 8;
    clearOfMore(page, row, kRowGap);
    if (!back || back.hidden) return;
    CGFloat top = row.center.y - row.bounds.size.height / 2;
    CGFloat shift = MAX(CGRectGetMaxY(back.frame) + kRowGap - top, 0);
    CGAffineTransform wanted = CGAffineTransformMakeTranslation(0, shift);
    if (!CGAffineTransformEqualToTransform(row.transform, wanted)) row.transform = wanted;
}

static void applyPage(UIView *page) {
    // The wash goes whether or not the header has its title yet: a podcast's page showed its dark wash and bar
    // gradient until the header's own pass had found the title row.
    applyWash(page);
    UIView *header = SGRFindByIdentifier(page, @"CreativeWorkPlatform.Components.UI.CreativeWorkHeader", &kHeaderKey);
    if (!header) return;
    objc_setAssociatedObject(page, &kMissKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    applyHeader(header, page);
    glassAlbumToolbar(page);
    if (SGRAlbumIsShow(page)) SGRShowDressPage(page);
    // The header lays itself out again whenever its cover, its artist or its buttons arrive, which the
    // page's own pass does not hear about. It is a plain UIView, so its pass can be watched.
    watch(header, &kHeaderWatchedKey, ^(UIView *view) {
        UIView *owner = SGRAlbumPageOf(view);
        if (owner) applyHeader(view, owner);
    });
    // A new width (a turn, an iPhone Duo opened) lays the page out before the header in it, and once Spotify observes the
    // header its own pass goes unheard: the page gets one more.
    static char kWidthKey;
    NSNumber *was = objc_getAssociatedObject(page, &kWidthKey), *now = @(page.bounds.size.width);
    if ([now isEqual:was]) return;
    objc_setAssociatedObject(page, &kWidthKey, now, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!was && header.bounds.size.width == page.bounds.size.width) return;
    SGRLayOutAgain(page);
}

%hook _TtC28CreativeWorkPlatform_PageKit24CreativeWorkTemplateView
- (void)layoutSubviews {
    %orig;
    applyPage((UIView *)self);
}

- (void)safeAreaInsetsDidChange {
    %orig;
    SGRLayOutAgain((UIView *)self);
}
%end

// The play button arrives in the page after the row that replaces it has been laid out, so a page opening
// showed Spotify's green disc in the corner until something else laid the page out. Its own pass is where
// it goes, and the class is Spotify's own so nothing else pays for the check.
%hook _TtC28EncoreConsumerMobile_BaseKit14PlayButtonView
- (void)layoutSubviews {
    %orig;
    UIView *button = (UIView *)self;
    if (button.layer.hidden || ![button.accessibilityIdentifier isEqualToString:@"header-play-button"]) return;
    // An episode's row has a play button of the same name, which stays.
    for (UIView *v = button.superview; v; v = v.superview) {
        if ([v isKindOfClass:UICollectionViewCell.class]) return;
    }
    UIView *page = SGRAlbumPageOf(button);
    if (!page) return;
    conceal(wrapperFor(button, page));
    applyPage(page);
}
%end

// The navigation bar's gradient is masked from the bar's own passes as well as the header's (applyWash): Spotify
// adds it as the page scrolls, between two passes of the header.
%hook _TtC28EncoreConsumerMobile_BaseKit19HeaderNavigationBar
- (void)layoutSubviews {
    %orig;
    UIView *bar = (UIView *)self;
    if (!SGRAlbumPageOf(bar)) return;
    SGRBarTitleReplace(bar);
    for (UIView *sub in bar.subviews) {
        if (SGClassNamed(sub.class, @"GradientView")) maskOut(sub);
    }
}

- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (SGRAlbumPageOf((UIView *)self) && SGClassNamed(subview.class, @"GradientView")) maskOut(subview);
}
%end

// The wash is a HeaderView of the page holding Spotify's GradientView, and Spotify adds the gradient to it, and
// fades it, between two passes of the page: masked as it is added and from the view's own passes.
%hook _TtCO19LegacyUI_ECMCoreKit5Views10HeaderView
- (void)layoutSubviews {
    %orig;
    UIView *header = (UIView *)self;
    if (!SGRAlbumPageOf(header)) return;
    for (UIView *sub in header.subviews) {
        if (SGClassNamed(sub.class, @"GradientView")) maskOut(sub);
    }
}

- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (SGRAlbumPageOf((UIView *)self) && SGClassNamed(subview.class, @"GradientView")) maskOut(subview);
}
%end

// An iPhone Duo turned gives the page another rest, and Spotify leaves the list where it was: upright the find row was under
// the clock and the title over the cover (9.2.10, 2026-12-24). A podcast's list that was at its rest goes to the new one. Spotify
// puts the old place back at every step of the turn and once more at its end, so this comes after that.
%hook _TtC28CreativeWorkPlatform_TabsKit27PCFFTabLayoutViewController
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    static char kListKey;
    UIView *page = SGRAlbumPageOf(((UIViewController *)self).view);
    UIScrollView *list = SGRAlbumIsShow(page) ? (UIScrollView *)SGRFindByIdentifier(page, @"PCFFTabLayoutViewController.overlayScrollView", &kListKey) : nil;
    CGFloat y = list.contentOffset.y;
    BOOL rested = list && fabs(y + aboveHeader(list, page)) < 1;
    %orig;
    if (!rested) return;
    [coordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        if (list.contentOffset.y != y) return;
        [list setContentOffset:CGPointMake(list.contentOffset.x, -aboveHeader(list, page)) animated:!UIAccessibilityIsReduceMotionEnabled()];
    }];
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[
        @"_TtCO19LegacyUI_ECMCoreKit5Views10HeaderView",
        @"_TtC28CreativeWorkPlatform_PageKit24CreativeWorkTemplateView",
        @"_TtC28CreativeWorkPlatform_TabsKit27PCFFTabLayoutViewController",
        @"_TtC28EncoreConsumerMobile_BaseKit14PlayButtonView",
        @"_TtC28EncoreConsumerMobile_BaseKit19HeaderNavigationBar",
    ]);
}
