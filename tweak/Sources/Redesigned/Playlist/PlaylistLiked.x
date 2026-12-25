// Playlist redesign: the covers of Liked Songs, Local Files and the songs liked by one artist. Spotify's headers for
// them have no artwork, so they are short and the pages stood black under a bare title. Here each header is given the room a playlist's
// cover takes, and the picture Spotify shows for the page elsewhere, so PlaylistHeader.x can draw it as it draws
// any playlist's.
//
// The height is added where Spotify counts it. The header controller's -headerHeight is what
// SPTFreeTierPlaylistEncoreHeaderViewController's -update builds fullHeaderHeight and the header's constraints
// from, and what the list is inset by, so the collapse and the scroll position follow (read from the 9.2.4
// binary, 2026-12-13).
#import "Core/SGCore.h"
#import "Core/SGFolderLimit.h"
#import "Settings/SGPageStyle.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Settings/SGModPage.h"
#import "Playlist.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>

// How much further down a playlist's title sits than Liked Songs' on a 402pt screen (screenshots,
// 2026-12-13: 344pt and 129pt). The cover's square grows with the screen's width, and this with it.
static const CGFloat kCoverRoom = 215, kCoverRoomWidth = 402;

// The artist page's title sits this much higher in its header than Liked Songs' does (block at 115 against 123), and
// the count under the name, which Spotify's own header has no line for, takes 18 more.
static const CGFloat kArtistRoom = 26;

static BOOL modelIsOfType(id model, NSString *wanted) {
    SEL sel = NSSelectorFromString(@"formatListType");
    if (![model respondsToSelector:sel]) return NO;
    id type = ((id (*)(id, SEL))objc_msgSend)(model, sel);
    return [type isKindOfClass:NSString.class] && [type isEqualToString:wanted];
}

BOOL SGRPlaylistModelIsLiked(id model) {
    return modelIsOfType(model, @"liked-songs");
}

static BOOL modelIsLocalFiles(id model) {
    return modelIsOfType(model, @"local-list");
}

BOOL SGRPlaylistModelHasDrawnCover(id model) {
    return SGRPlaylistModelIsLiked(model) || modelIsLocalFiles(model);
}

#pragma mark - the artwork

// Spotify's own picture for Liked Songs. The app bundles it only in the widget extension, 192px at most.
static NSString *const kArtworkURL = @"https://misc.scdn.co/liked-songs/liked-songs-640.png";

static UIImage *sArtwork;
static NSDate *sAsked;
// The headers without their picture, or with one whose color is still to be read, each laid out again when one arrives or its colors change.
static NSHashTable<UIView *> *sWaiting;

static void waitForPicture(UIView *layout) {
    if (!sWaiting) sWaiting = [NSHashTable weakObjectsHashTable];
    [sWaiting addObject:layout];
}

void SGRLikedSongsCoverChanged(void) {
    NSArray<UIView *> *waiting = sWaiting.allObjects;
    sWaiting = nil;
    for (UIView *layout in waiting) [layout setNeedsLayout];
}

static NSString *cachePath(NSString *name) {
    return [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:name];
}

// The picture at `url`, nil when there is none to be had; `done` runs on the main thread.
static void download(NSURL *url, void (^done)(UIImage *image, NSData *data)) {
    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        UIImage *image = data.length && data.length < 8 * 1024 * 1024 ? [UIImage imageWithData:data] : nil;
        if (!image) SGLog(@"redesign playlist: no picture from %@, %@", url.host, SGErrorCode(error) ?: @"not a picture");
        dispatch_async(dispatch_get_main_queue(), ^{ done(image, data); });
    }] resume];
}

static void store(NSData *data, NSString *path, dispatch_block_t then) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
        [data writeToFile:path atomically:YES];
        if (then) then();
    });
}

// The colors of the cover drawn here, top left to bottom right, by the value of SGRKeyLikedColors: Spotify's own two
// (its picture is one diagonal gradient, its pixels, 2026-12-22), then ours, each dark enough for the white heart to
// stand at 3:1 or more over all of it. The accent's follows them.
static const uint32_t kGradients[][2] = {
    {0x4100F5, 0xC3F0D9},   // Spotify
    {0xE0482E, 0x6D1B7B},   // Sunset
    {0x0A84C6, 0x0B2A6F},   // Ocean
    {0x2E8B57, 0x0B3D2E},   // Forest
    {0xD6336C, 0x4A1259},   // Berry
    {0x6E7480, 0x1C1E24},   // Graphite
};
static const NSInteger kGradientCount = sizeof(kGradients) / sizeof(kGradients[0]);   // and the accent's index

// `rgb` darkened until its luminance is at most `most`: white on any accent, a white one included.
static UIColor *dimmed(NSInteger rgb, CGFloat most) {
    for (double keep = 1;; keep -= 0.02) {
        NSInteger r = lround(((rgb >> 16) & 0xFF) * keep), g = lround(((rgb >> 8) & 0xFF) * keep), b = lround((rgb & 0xFF) * keep);
        UIColor *color = SGColorRGB((r << 16) | (g << 8) | b);
        if (SGLuminance(color) <= most) return color;
    }
}

// The colors of `choice` over a square of `side`.
static void drawGradient(CGContextRef context, NSInteger choice, CGFloat side) {
    BOOL accent = choice == kGradientCount;
    UIColor *from = accent ? dimmed(SGRAccentRGB(), 0.25) : SGColorRGB(kGradients[choice][0]);
    UIColor *to = accent ? dimmed(SGRAccentRGB(), 0.04) : SGColorRGB(kGradients[choice][1]);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)@[(id)from.CGColor, (id)to.CGColor], NULL);
    CGContextDrawLinearGradient(context, gradient, CGPointZero, CGPointMake(side, side), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
}

// Spotify's heart, 201 of its 640px picture wide; nil when it drew nothing, which is tried again a few times.
static UIImage *heart(void) {
    static UIImage *glyph;
    static NSUInteger tries;
    if (!glyph && tries++ < 5) glyph = SGRCoverGlyph(@"heartActive", @"heart.fill", UIColor.whiteColor, 201.0 / 640);
    return glyph;
}

// The same image for the same colors, as the header's hero and the field go by that.
static UIImage *gradientCover(NSInteger choice) {
    if (choice < 0 || choice > kGradientCount) choice = 0;   // a stored value of another version's
    // Not an NSCache, which the system empties in the background: an open page would take the redrawn one for a new cover.
    static UIImage *art;
    static NSInteger drawn;
    NSInteger key = choice == kGradientCount ? kGradientCount + SGRAccentRGB() : choice;
    if (art && drawn == key) return art;
    if (!heart()) return nil;
    drawn = key;
    return art = SGRGlyphCover(heart(), ^(CGContextRef context) { drawGradient(context, choice, SGRGlyphCoverSide); });
}

UIImage *SGRLikedSongsPicture(NSInteger index, CGFloat side) {
    UIImage *glyph = heart();
    CGFloat across = glyph.size.width * side / SGRGlyphCoverSide;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        drawGradient(context.CGContext, index, side);
        [glyph drawInRect:CGRectMake((side - across) / 2, (side - across) / 2, across, across)];
    }];
}

UIImage *SGRLikedSongsCover(void) {
    return gradientCover(SGInt(SGRKeyLikedColors, 0));
}

// Until Spotify's picture is in, and for as long as there is no network, the same thing is drawn here.
static UIImage *likedArtwork(UIView *layout) {
    waitForPicture(layout);
    NSInteger choice = SGInt(SGRKeyLikedColors, 0);
    if (choice) return gradientCover(choice);
    if (sArtwork) return sArtwork;
    NSString *path = cachePath(@"SGR-liked-songs-640.png");
    // The file is read once, before the first download: it is written only after sArtwork is set.
    if (!sAsked) sArtwork = [UIImage imageWithContentsOfFile:path];
    if (sArtwork) return sArtwork;
    if (sAsked && -sAsked.timeIntervalSinceNow < 60) return gradientCover(0);
    sAsked = [NSDate date];
    download([NSURL URLWithString:kArtworkURL], ^(UIImage *image, NSData *data) {
        if (!image) return;
        sArtwork = image;
        store(data, path, nil);
        SGRLikedSongsCoverChanged();
    });
    return gradientCover(0);
}

#pragma mark - an artist's photo

// The songs liked by one artist show the photo of the artist's own page. This page has neither the photo nor its
// address, only the artist's id in its link (spotify:user:<name>:collection:artist:<id>, on the page's host; simulator,
// 9.2.10, 2026-12-22), and Spotify's public oEmbed answers an artist's link with the photo's address, with no login.
static NSCache<NSString *, UIImage *> *sPhotos;
static NSMutableSet<NSString *> *sPhotosAsked;                   // being read or downloaded
static NSMutableDictionary<NSString *, NSDate *> *sPhotosFailed;
static const NSTimeInterval kPhotoAge = 7 * 24 * 60 * 60;        // then the kept one is shown and a new one asked for
static const unsigned long long kPhotoBytes = 20 * 1000 * 1000;  // of the files; one was 58 KB

static NSString *artistIDOf(UIView *root) {
    static char kIDKey;
    NSString *known = objc_getAssociatedObject(root, &kIDKey);
    if (known) return known;
    static NSString *const kMark = @":collection:artist:";
    SEL sel = NSSelectorFromString(@"URI");
    for (UIResponder *r = root; r; r = r.nextResponder) {
        if (![r isKindOfClass:UIViewController.class] || ![r respondsToSelector:sel]) continue;
        id uri = ((id (*)(id, SEL))objc_msgSend)(r, sel);
        NSString *link = [uri isKindOfClass:NSURL.class] ? [uri absoluteString] : nil;
        NSRange mark = [link rangeOfString:kMark];
        if (!link || mark.location == NSNotFound) continue;
        NSString *artist = SGRPlainID([link substringFromIndex:NSMaxRange(mark)]);
        if (artist) objc_setAssociatedObject(root, &kIDKey, artist, OBJC_ASSOCIATION_COPY_NONATOMIC);
        return artist;
    }
    return nil;
}

// The address of a photo at 640px from the one oEmbed gives, which is the same photo's at 320: the two differ in the
// size's part of the name only.
static NSURL *photoURL(NSData *json) {
    NSDictionary *answer = json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:NULL] : nil;
    NSString *address = [answer isKindOfClass:NSDictionary.class] ? answer[@"thumbnail_url"] : nil;
    if (![address isKindOfClass:NSString.class]) return nil;
    NSURL *url = [NSURL URLWithString:[address stringByReplacingOccurrencesOfString:@"ab67616100005174" withString:@"ab6761610000e5eb"]];
    BOOL spotifys = [url.host hasSuffix:@".spotifycdn.com"] || [url.host hasSuffix:@".scdn.co"];
    return [url.scheme isEqualToString:@"https"] && spotifys ? url : nil;
}

static void askForPhoto(NSString *artist, NSString *path) {
    void (^done)(UIImage *, NSData *) = ^(UIImage *image, NSData *data) {
        [sPhotosAsked removeObject:artist];
        sPhotosFailed[artist] = image ? nil : [NSDate date];
        if (image) {
            [sPhotos setObject:image forKey:artist];
            store(data, path, ^{ SGFolderTrim([NSURL fileURLWithPath:path.stringByDeletingLastPathComponent], kPhotoBytes, nil); });
        }
        SGRLikedSongsCoverChanged();
    };
    NSURL *url = [NSURL URLWithString:[@"https://open.spotify.com/oembed?url=spotify:artist:" stringByAppendingString:artist]];
    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *json, NSURLResponse *response, NSError *error) {
        NSURL *photo = photoURL(json);
        if (photo) {
            download(photo, done);
            return;
        }
        SGLog(@"redesign playlist: no photo for an artist, %@", SGErrorCode(error) ?: @"none in the answer");
        dispatch_async(dispatch_get_main_queue(), ^{ done(nil, nil); });
    }] resume];
}

// The photo kept from another time, read and decoded off the main thread; one there is none of, or an old one, is asked for.
static void readPhoto(NSString *artist) {
    [sPhotosAsked addObject:artist];
    NSString *path = cachePath([NSString stringWithFormat:@"SGR-artists/%@.jpg", artist]);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *photo = [[UIImage imageWithContentsOfFile:path] imageByPreparingForDisplay];
        NSDate *written = photo ? [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL].fileModificationDate : nil;
        if (photo) SGFileUsed([NSURL fileURLWithPath:path]);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (photo) {
                [sPhotos setObject:photo forKey:artist];
                SGRLikedSongsCoverChanged();
            }
            if (photo && -written.timeIntervalSinceNow <= kPhotoAge) [sPhotosAsked removeObject:artist];
            else askForPhoto(artist, path);
        });
    });
}

// nil while the photo is on its way. Without one to be had, Liked Songs' picture.
UIImage *SGRPlaylistArtistPhoto(UIView *root, UIView *layout) {
    waitForPicture(layout);
    NSString *artist = artistIDOf(root);
    if (!artist) return likedArtwork(layout);
    if (!sPhotos) {
        sPhotos = [NSCache new];
        sPhotos.countLimit = 8;   // 1.6 MB each
        sPhotosAsked = [NSMutableSet set];
        sPhotosFailed = [NSMutableDictionary dictionary];
    }
    UIImage *photo = [sPhotos objectForKey:artist];
    if (photo) return photo;
    NSDate *failed = sPhotosFailed[artist];
    if (![sPhotosAsked containsObject:artist] && (!failed || -failed.timeIntervalSinceNow > 60)) {
        readPhoto(artist);
    }
    return failed ? likedArtwork(layout) : nil;
}

UIImage *SGRPlaylistDrawnCover(id model, UIView *layout) {
    return modelIsLocalFiles(model) ? SGRLocalFilesCover() : likedArtwork(layout);
}

#pragma mark - the header's height

// Liked Songs' header controller is PlaylistHeaderController<CollectionSongs_PlaylistImpl.CSHeaderProviderConfig>,
// a Swift generic whose -headerHeight replaces the one of SPTFreeTierPlaylistEncoreBaseHeaderControllerImplementation,
// so a hook on the base class never ran (device, 2026-12-13). A generic's class is only certain to exist once an
// instance does, so it is hooked as the first one is made: before Spotify builds the header's fixed heights from
// it, which it does before the page's model says "liked-songs". So the class alone says it is Liked Songs.
// Local Files' is the same generic over LocalFiles_LocalFilesHeaderImpl.LocalFilesHeader (simulator, 2026-12-14),
// with a method of its own, so each is hooked with its own original.
static CGFloat (*sOrigLikedHeight)(id, SEL), (*sOrigLocalHeight)(id, SEL), (*sOrigEpisodesHeight)(id, SEL);
// What Spotify made the header's content, and what is added to it.
static CGFloat sBaseHeight, sRoom;

// Your Episodes' is taken to be the same generic over CollectionEpisodes_PlaylistImpl.CEHeaderProviderConfig: that class is
// in 9.2.10's binary, and its header has not been seen to be made with it.
static const char *const kLikedImpl = "CollectionSongs_PlaylistImpl", *const kLocalImpl = "LocalFiles_LocalFilesHeaderImpl";
static const char *const kEpisodesImpl = "CollectionEpisodes_PlaylistImpl";

static BOOL isImpl(Class cls, const char *impl) {
    return strstr(class_getName(cls), impl) != NULL;
}

// `disc` is whether the page takes the CD beside its square, which is then the smaller: every one but Your Episodes.
static CGFloat coverRoom(BOOL disc) {
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGFloat width = MIN(screen.width, screen.height), room = kCoverRoom - SGRSpotifyCoverSide(kCoverRoomWidth);
    if (SGRFullBleedCovers()) return room + SGRSpotifyCoverSide(width);
    // 4pt less than the square's own place asks for: the title stands over the block by 12, not by the 16 Spotify has under its
    // square, which put the square 16pt low and the title 4pt under it (Liked Songs, simulator, 2026-12-25).
    return room + (disc ? SGRPlaylistSquareSide(width, nil) : SGRSquareCoverSide(width)) + SGRSquareCoverTop(width) - 68 - 4;
}

static CGFloat roomierHeight(CGFloat height, BOOL disc) {
    CGFloat room = coverRoom(disc);
    static BOOL logged;
    if (!logged) {
        logged = YES;
        SGLog(@"redesign playlist: a header with no cover %.0f -> %.0f for one", height, height + room);
    }
    sBaseHeight = height;
    sRoom = room;
    return height + room;
}

// A hook reaches every playlist's controller, not only the class it was put on (device, 2026-12-13: a playlist of
// the user's own grew by the room too), so each asks whose controller it is.
static CGFloat likedHeaderHeight(id self, SEL _cmd) {
    CGFloat height = sOrigLikedHeight(self, _cmd);
    return isImpl(object_getClass(self), kLikedImpl) ? roomierHeight(height, YES) : height;
}

static CGFloat localHeaderHeight(id self, SEL _cmd) {
    CGFloat height = sOrigLocalHeight(self, _cmd);
    return isImpl(object_getClass(self), kLocalImpl) ? roomierHeight(height, YES) : height;
}

static CGFloat episodesHeaderHeight(id self, SEL _cmd) {
    CGFloat height = sOrigEpisodesHeight(self, _cmd);
    return isImpl(object_getClass(self), kEpisodesImpl) ? roomierHeight(height, NO) : height;
}

// Only a header that is given the room, so the cover is never drawn over the title.
BOOL SGRPlaylistIsYourEpisodes(id controller) {
    return sOrigEpisodesHeight && controller && isImpl(object_getClass(controller), kEpisodesImpl);
}

#pragma mark - what Spotify counts without asking

// Swift in the header builds fixed height constraints from the old number without asking -headerHeight: on
// HeaderLayout the content's and the content's plus the find bar's, and on HeaderContentLayout the content's
// (device, 2026-12-13: 238, 310, 238). Left alone the header's content stops 72pt short and the find bar shows
// at rest. Each is given the same room; one already raised matches neither number.
static void addRoom(UIView *view, CGFloat height, CGFloat bar, CGFloat room) {
    for (NSLayoutConstraint *c in view.constraints) {
        if (c.firstAttribute != NSLayoutAttributeHeight || c.secondItem) continue;
        if (fabs(c.constant - height) < 0.5 || fabs(c.constant - (height + bar)) < 0.5) c.constant += room;
    }
}

void SGRPlaylistRaiseFixed(UIView *layout, CGFloat height, CGFloat bar, CGFloat room) {
    addRoom(layout, height, bar, room);
    for (UIView *v = layout.superview; v; v = v.superview) {
        if (!SGClassNamed(v.class, @"HeaderLayout")) continue;
        addRoom(v, height, bar, room);
        break;
    }
}

static char kBarKey;

// Spotify shows the find bar by the old height too, so here it follows the list: hidden at rest, in as the page
// is pulled down. Its holder's alpha, which Spotify does not write.
void SGRPlaylistLikedScrolled(UIScrollView *list) {
    NSHashTable *holder = objc_getAssociatedObject(list, &kBarKey);
    UIView *bar = holder.anyObject;
    if (!bar) return;
    CGFloat height = bar.bounds.size.height;
    if (height < 1) return;
    CGFloat pulled = SGRPlaylistLikedPull(list, height);
    CGFloat alpha = round(MIN(1, pulled / height) * 50) / 50;
    if (bar.alpha != alpha) bar.alpha = alpha;
    SGRPlaylistCoverScrolled(list, height);
}

// How far the list is pulled down past its rest, where the header's find bar is still above the screen.
CGFloat SGRPlaylistLikedPull(UIScrollView *list, CGFloat bar) {
    return MAX(0, -list.contentOffset.y - (list.adjustedContentInset.top - bar));
}

void SGRPlaylistLikedFit(UIView *layout, UIScrollView *list, UIView *bar) {
    if (!sRoom) return;
    SGRPlaylistRaiseFixed(layout, sBaseHeight, bar.bounds.size.height, sRoom);
    if (!list || !bar) return;
    NSHashTable *holder = objc_getAssociatedObject(list, &kBarKey);
    if (holder.anyObject != bar) {
        holder = [NSHashTable weakObjectsHashTable];
        [holder addObject:bar];
        objc_setAssociatedObject(list, &kBarKey, holder, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    SGRPlaylistLikedScrolled(list);
}

#pragma mark - the songs liked by one artist

// The list is a grouped table, over whose first section UIKit leaves 35pt; a table header of any height takes the
// place of that. This one leaves Play as far above the first song as an album's is.
static const CGFloat kArtistListTop = 9;

static char kListedHeaderKey;

void SGRPlaylistArtistTighten(UITableView *list, UIView *layout) {
    if (![list isKindOfClass:UITableView.class]) return;
    NSHashTable *header = objc_getAssociatedObject(list, &kListedHeaderKey);
    if (header.anyObject != layout) {
        header = [NSHashTable weakObjectsHashTable];
        [header addObject:layout];
        objc_setAssociatedObject(list, &kListedHeaderKey, header, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (list.tableHeaderView) return;
    UIView *strip = [[UIView alloc] initWithFrame:CGRectMake(0, 0, list.bounds.size.width, kArtistListTop)];
    strip.userInteractionEnabled = NO;
    list.tableHeaderView = strip;
}

// Spotify's words for it on the artist's own page ("You liked", 119 songs, 3 releases), counted from the list: the page
// is also opened from places that do not say. The releases are a section with a heading, the songs one without.
NSString *SGRPlaylistArtistCount(UITableView *list) {
    if (![list isKindOfClass:UITableView.class]) return nil;
    static const CGFloat kHeading = 40;
    NSUInteger songs = 0, releases = 0;
    for (NSInteger i = 0; i < list.numberOfSections; i++) {
        NSUInteger rows = (NSUInteger)[list numberOfRowsInSection:i];
        if ([list rectForHeaderInSection:i].size.height < kHeading) songs += rows;
        else releases += rows;
    }
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (songs) [parts addObject:[NSString stringWithFormat:songs == 1 ? SGL(@"%lu song") : SGL(@"%lu songs"), (unsigned long)songs]];
    if (releases) [parts addObject:[NSString stringWithFormat:releases == 1 ? SGL(@"%lu release") : SGL(@"%lu releases"), (unsigned long)releases]];
    return parts.count ? [parts componentsJoinedByString:@" • "] : nil;
}

// The list's own pass: songs loaded or unliked since the header was last laid out have it laid out again.
// A liked release's row is painted the base surface, which sat on the field as a black box.
void SGRPlaylistArtistListed(UITableView *list) {
    static char kRowsKey;
    static Class release;
    if (!release) release = NSClassFromString(@"SPTEncoreTableViewCell");
    for (UITableViewCell *cell in list.visibleCells) {
        if (cell.class == release) SGRClearCellPaint(cell);
    }
    UIView *layout = ((NSHashTable *)objc_getAssociatedObject(list, &kListedHeaderKey)).anyObject;
    if (!layout) return;
    NSInteger rows = 0;
    for (NSInteger i = 0; i < list.numberOfSections; i++) rows = rows * 10007 + [list numberOfRowsInSection:i];
    if ([objc_getAssociatedObject(list, &kRowsKey) integerValue] == rows) return;
    objc_setAssociatedObject(list, &kRowsKey, @(rows), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [layout setNeedsLayout];
}

// That page's header is no playlist's: an SPTEntityHeaderViewController sizes it, and insets the list, from one height
// constraint on a layout guide of the content's view, and its HeaderLayout holds the same number twice more
// (lldb on 9.2.4 in the simulator, 2026-12-21: 214 each). All three are given the room, and -forceLayoutUpdate has the
// controller read them again. Spotify writes its own number back when the header's text changes, which is raised again.
// On a phone on its side the number is the sideways header's, and Spotify's own is kept for the turn back.
static char kSpotifysKey, kRaisedKey, kRaisedAtKey;

void SGRPlaylistArtistFit(UIView *root, UIView *layout, UIScrollView *list) {
    NSLayoutConstraint *height = nil;
    for (NSLayoutConstraint *c in root.constraints) {
        if (c.firstAttribute != NSLayoutAttributeHeight || c.secondItem || c.relation != NSLayoutRelationEqual) continue;
        if ([c.firstItem isKindOfClass:UILayoutGuide.class]) height = c;
    }
    CGFloat was = height.constant;
    if (was < 1) return;
    BOOL ours = fabs([objc_getAssociatedObject(root, &kRaisedKey) doubleValue] - was) < 0.5;
    CGFloat base = ours ? [objc_getAssociatedObject(root, &kSpotifysKey) doubleValue] : was;
    CGFloat raised = SGRSideways(root) ? SGRSidewaysHeaderHeight() : base + coverRoom(YES) + kArtistRoom;
    if (ours && fabs(raised - was) < 0.5) return;
    UIViewController *entity = nil;
    for (UIResponder *r = root; r && !entity; r = r.nextResponder) {
        if (SGClassNamed(r.class, @"SPTEntityHeaderViewController")) entity = (UIViewController *)r;
    }
    SEL update = NSSelectorFromString(@"forceLayoutUpdate");
    if (![entity respondsToSelector:update]) return;
    objc_setAssociatedObject(root, &kSpotifysKey, @(base), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(root, &kRaisedKey, @(raised), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // A turn moves a page at its rest off it as opening one does.
    BOOL turned = ours && list.contentOffset.y <= 1 - was;
    if (turned || !objc_getAssociatedObject(root, &kRaisedAtKey))
        objc_setAssociatedObject(root, &kRaisedAtKey, @(CACurrentMediaTime()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (UIView *v = layout.superview; v && v != root; v = v.superview) {
        if (!SGClassNamed(v.class, @"HeaderLayout")) continue;
        for (NSLayoutConstraint *c in v.constraints) {
            if (c.firstAttribute == NSLayoutAttributeHeight && !c.secondItem && fabs(c.constant - was) < 0.5) c.constant = raised;
        }
    }
    height.constant = raised;
    SGLog(@"redesign playlist: the header of an artist's liked songs %.0f -> %.0f", was, raised);
    // Not from inside the header's own layout pass, which this one lays out again.
    __weak UIViewController *weakEntity = entity;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (weakEntity) ((void (*)(id, SEL))objc_msgSend)(weakEntity, update);
    });
}

// The room comes in as an inset over a list already on the page, and the list does not always move up into it: a page
// opened at Spotify's own 214pt with 455 of header, its title under the bar (iPhone, 9.2.10, 2026-12-22). It is taken to
// its rest while it is opening, and not once it has been touched.
void SGRPlaylistArtistSettle(UIScrollView *list, UIView *root) {
    static const CFTimeInterval kOpening = 2;
    CFTimeInterval raisedAt = [objc_getAssociatedObject(root, &kRaisedAtKey) doubleValue];
    if (!list || raisedAt <= 0) return;
    if (CACurrentMediaTime() - raisedAt > kOpening || list.tracking || list.decelerating) {
        objc_setAssociatedObject(root, &kRaisedAtKey, @(-1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    CGFloat rest = -list.adjustedContentInset.top;
    if (-rest < [objc_getAssociatedObject(root, &kRaisedKey) doubleValue] - 0.5 || list.contentOffset.y < rest + 0.5) return;
    SGLog(@"redesign playlist: an artist's liked songs opened at %.0f, taken to %.0f", list.contentOffset.y, rest);
    list.contentOffset = CGPointMake(list.contentOffset.x, rest);
}

%hook SPTFreeTierPlaylistEncoreBaseHeaderControllerImplementation
- (id)initWithRootUIElements:(id)elements imageLoader:(id)loader contentComponent:(long long)component
               hasCreatorRow:(BOOL)creator shouldSnapToGrid:(BOOL)snap useEditIconPlaceholder:(BOOL)placeholder {
    Class cls = [(id)self class];
    SEL sel = NSSelectorFromString(@"headerHeight");
    if (!sOrigLikedHeight && isImpl(cls, kLikedImpl) && class_getInstanceMethod(cls, sel))
        MSHookMessageEx(cls, sel, (IMP)likedHeaderHeight, (IMP *)&sOrigLikedHeight);
    if (!sOrigLocalHeight && isImpl(cls, kLocalImpl) && class_getInstanceMethod(cls, sel))
        MSHookMessageEx(cls, sel, (IMP)localHeaderHeight, (IMP *)&sOrigLocalHeight);
    if (!sOrigEpisodesHeight && isImpl(cls, kEpisodesImpl) && class_getInstanceMethod(cls, sel))
        MSHookMessageEx(cls, sel, (IMP)episodesHeaderHeight, (IMP *)&sOrigEpisodesHeight);
    return %orig;
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[@"SPTFreeTierPlaylistEncoreBaseHeaderControllerImplementation"]);
    // The Play capsule's ink is the field's color, read as the header is laid out, and a new cover's color comes after
    // that: the header is laid out once more, or a change of colors left the old cover's ink on the new one.
    [NSNotificationCenter.defaultCenter addObserverForName:SGRFieldColorChangedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        // Every field posts, the player's too.
        for (UIView *layout in sWaiting.allObjects) if (SGRPlaylistFieldOn(layout) == note.object) [layout setNeedsLayout];
    }];   // posted on main: SGRArtworkField
}
