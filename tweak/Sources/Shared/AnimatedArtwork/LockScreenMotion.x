// The lock screen's artwork moves: the track's Canvas, else Apple Music's animated album cover, and with
// Every song chosen, failing both, the cover over a moving blur of itself (SGFluidClip.h). iOS 26 takes a
// local video through MPMediaItemAnimatedArtwork under one of two now playing keys, 1:1 or 3:4, of those
// the system lists. It rides on Spotify's now playing info as an extra (Shared/Player/NowPlayingExtras.h).
//
// The system turns down a clip of another shape than its key's, and a preview still of another shape with
// it, so a clip that does not fit (a Canvas is mostly 9:16) is cut to the key's shape about its middle, and
// the still is filled to the size the system asks for. The cut, like the cover's clip, is made only when the
// lock screen asks for the video, and kept: the cut by the clip and shape, the cover's clip by the picture
// the track names and how it looks, so an album's songs share one and a placeholder's is never taken for the cover's.
//
// The next track's clip, once fetched ahead, is made ready to hand over: its still, and the cut where its shape needs one.
// On the skip it goes out in the turn the player tells of the new song. Two songs with one clip share one artwork, under
// one ID: Apple asks for a new ID only when the still or the video is another, and with the same one nothing has to be
// asked for again. A clip that is not ready leaves the song's still cover up until it is, never the last song's clip.
//
// The choice is read on every track, and a change applies at once: Off takes the clip away, Moving artwork
// and Every song look the playing track up. Lyrics is LyricsArtwork.x's, which reads it the same way, so the
// lock screen widget's star (LockScreenStar.x) can swap the two without a restart. Moving artwork with
// lyrics looks the track up too and hands its clip to LyricsArtwork.x, which draws the lines over it.
#import <MediaPlayer/MediaPlayer.h>
#import <stdatomic.h>
#import "Core/SGCore.h"
#import "AnimatedArtwork.h"
#import "SGFluidClip.h"
#import "SGMotionClip.h"
#import "Shared/LockScreenLyrics/LockScreenLyrics.h"
#import "Shared/LockScreenLyrics/SGLyricsClip.h"
#import "Shared/Player/NowPlayingExtras.h"
#import "Shared/Player/PlayerState.h"

// How far a clip's width over height may be from its key's and still be taken as it is.
static const CGFloat kSameShape = 0.02;

// A clip as the lock screen takes it.
@interface SGLockClip : NSObject
@property (nonatomic) NSURL *file;        // the clip found, nil for the cover's
@property (nonatomic) UIImage *poster;    // its first frame
@property (nonatomic, copy) NSString *picture, *mark;   // for the cover's: the picture the track names, and its look (SGNowPlayingCover)
@property (nonatomic) CGFloat ratio;
@property (nonatomic) NSURL *shaped;      // what the lock screen is given: `file`, its cut, or the cover's clip
@property (nonatomic, copy) NSString *key;
@property (nonatomic) id artwork;         // nil until the system lists a key (dress)
@property (atomic) BOOL dropped;          // neither shown nor next: a cut made ahead stops
@end

@implementation SGLockClip
@end

static NSString *sg_uri;       // the track walked last, and when it came
static CFAbsoluteTime sg_changedAt;
static NSString *sg_title;
static NSString *sg_picture;   // the picture the track names, for the cover's clip
static BOOL sg_coverWanted;    // the track has no moving artwork, so its cover's clip shows
static SGLockClip *sg_shown;   // the clip handed over, nil for none, and the title it is for
static NSString *sg_shownTitle;
static SGLockClip *sg_ready;   // the next track's, and that track; the clip is nil until its still is made
static NSString *sg_readyURI;
static NSUInteger sg_walk;   // counts the tracks walked, so a poster that comes late is told from the newest
static SGLockArtwork sg_choice;
static dispatch_queue_t sg_queue;   // cuts clips and makes the cover's, one at a time
static SGMotionFollower *sg_follower;

static BOOL motionOn(SGLockArtwork choice) {
    return choice == SGLockArtworkMotion || choice == SGLockArtworkEverySong || choice == SGLockArtworkMotionLyrics;
}

// The key a clip shown at `shown` goes under, and the shape it is cut to (width over height): 1:1 for a
// square clip, else 3:4, each where the system lists it, else the other. nil while it lists neither, before
// MediaPlayer has started: the next track asks again.
API_AVAILABLE(ios(26.0))
static NSString *keyFor(CGSize shown, CGFloat *ratio) {
    NSArray<NSString *> *keys = MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys;
    BOOL square = shown.height > 0 && fabs(shown.width / shown.height - 1) <= kSameShape;
    BOOL tall = [keys containsObject:MPNowPlayingInfoProperty3x4AnimatedArtwork];
    if ([keys containsObject:MPNowPlayingInfoProperty1x1AnimatedArtwork] && (square || !tall)) {
        *ratio = 1;
        return MPNowPlayingInfoProperty1x1AnimatedArtwork;
    }
    *ratio = 0.75;
    return tall ? MPNowPlayingInfoProperty3x4AnimatedArtwork : nil;
}

// `image` filled into `size` about its middle, at scale 1 and opaque, as the preview the system asked for.
static UIImage *filled(UIImage *image, CGSize size) {
    size = CGSizeMake(round(size.width), round(size.height));
    if (!image || size.width < 1 || size.height < 1 || image.size.width <= 0 || image.size.height <= 0) return image;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = 1;
    format.opaque = YES;
    CGFloat scale = MAX(size.width / image.size.width, size.height / image.size.height);
    CGSize drawn = CGSizeMake(image.size.width * scale, image.size.height * scale);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [image drawInRect:CGRectMake((size.width - drawn.width) / 2, (size.height - drawn.height) / 2, drawn.width, drawn.height)];
    }];
}

// Under Moving artwork with lyrics: the clip found for the track, and whether LyricsArtwork.x asked for it
// plain (the track has no synced lines) and it shows so.
static NSURL *sg_lyricsFile;
static BOOL sg_plain, sg_plainShown;

// The files the lock screen waits for, in the order it asked. A cut made ahead gives way to them.
static NSMutableArray<NSURL *> *sg_asked;

static void onAsk(NSURL *shaped, dispatch_block_t work) {
    // Queued under the lock, so the queue goes in the list's order and the first is the one at work.
    @synchronized (sg_asked) {
        [sg_asked addObject:shaped];
        dispatch_async(sg_queue, ^{
            work();
            @synchronized (sg_asked) { [sg_asked removeObjectAtIndex:0]; }
        });
    }
}

static BOOL inTheWay(NSURL *shaped) {
    @synchronized (sg_asked) { return sg_asked.count && ![sg_asked.firstObject isEqual:shaped]; }
}

// On sg_queue: the clip's cut is there, or is made now. `stop` as SGMotionClipShapeUnless's.
static BOOL cut(NSURL *file, CGFloat ratio, NSURL *shaped, NSString *when, BOOL (^stop)(void)) {
    if ([NSFileManager.defaultManager fileExistsAtPath:shaped.path]) return YES;
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    BOOL ok = SGMotionClipShapeUnless(file, ratio, shaped, stop);
    SGLog(@"lock motion: %@ cut to %@ %@, %@ in %.0f ms", file.lastPathComponent, ratio == 1 ? @"1:1" : @"3:4", when,
          ok ? @"ready" : stop() ? @"stopped" : @"not written", (CFAbsoluteTimeGetCurrent() - start) * 1000);
    return ok;
}

// Gives a clip found its key and artwork; NO while the system lists no key.
API_AVAILABLE(ios(26.0))
static BOOL dress(SGLockClip *clip) {
    if (clip.artwork) return YES;
    UIImage *poster = clip.poster;
    CGFloat ratio;
    NSString *key = keyFor(poster.size, &ratio);
    if (!key) return NO;
    NSURL *file = clip.file;
    BOOL fits = fabs(poster.size.width / poster.size.height - ratio) <= kSameShape;
    NSURL *shaped = fits ? file : SGMotionMadeFile([NSString stringWithFormat:@"cut 2\n%@\n%g", file.lastPathComponent, ratio]);
    clip.key = key;
    clip.ratio = ratio;
    clip.shaped = shaped;
    clip.artwork = [[MPMediaItemAnimatedArtwork alloc] initWithArtworkID:shaped.lastPathComponent
        previewImageRequestHandler:^(CGSize wanted, void (^completion)(UIImage *)) { completion(filled(poster, wanted)); }
        videoAssetFileURLRequestHandler:^(CGSize wanted, void (^completion)(NSURL *)) {
            if (fits) {
                completion(file);
                return;
            }
            onAsk(shaped, ^{ completion(cut(file, ratio, shaped, @"as asked", ^{ return NO; }) ? shaped : nil); });
        }];
    SGMotionHold(clip.artwork, shaped);
    return YES;
}

static SGLockClip *clipOf(NSURL *file, UIImage *poster) {
    if (!poster || poster.size.height <= 0) return nil;
    SGLockClip *clip = [SGLockClip new];
    clip.file = file;
    clip.poster = poster;
    SGMotionHold(clip, file);
    return clip;
}

static void setShown(SGLockClip *clip) {
    if (sg_shown != clip && sg_shown != sg_ready) sg_shown.dropped = YES;
    sg_shown = clip;
    sg_shownTitle = clip ? sg_title : nil;
}

// At once from the playing song's info. The last song's keeps its clip until Spotify sends the playing one's: without it
// the lock screen goes to the still cover, half a second before it shows the new song.
static void clear(void) {
    if (!sg_shown) return;
    setShown(nil);
    SGNowPlayingSetExtras(@"motion", nil, sg_title);
}

// Hands `clip` over for the playing track, in place of the last one's.
API_AVAILABLE(ios(26.0))
static void offer(SGLockClip *clip) {
    if (clip == sg_shown && [sg_shownTitle isEqualToString:sg_title]) return;
    if (!dress(clip)) {
        SGLog(@"lock motion: the system lists no key yet (%@)", MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys);
        clear();
        return;
    }
    NSString *from = clip == sg_shown ? @"the last song's too" : clip == sg_ready ? @"made ready ahead" : @"not ready ahead";
    // Whether the song's info was out before its clip, or takes it along.
    BOOL out = [MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo[MPMediaItemPropertyTitle] isEqual:sg_title];
    setShown(clip);
    SGNowPlayingSetExtras(@"motion", @{clip.key: clip.artwork}, sg_title);
    SGLog(@"lock motion: %@ handed over %.0f ms after the song changed, %@, %@, as %@%@", clip.shaped.lastPathComponent,
          (CFAbsoluteTimeGetCurrent() - sg_changedAt) * 1000, out ? @"on its info" : @"before its info", from,
          clip.ratio == 1 ? @"1:1" : @"3:4", clip.picture ? @", the cover's clip" : [clip.shaped isEqual:clip.file] ? @"" : @", cut to fit");
}

API_AVAILABLE(ios(26.0))
static void show(NSURL *file) {
    SGLockClip *known = [sg_shown.file isEqual:file] ? sg_shown : [sg_ready.file isEqual:file] ? sg_ready : nil;
    if (known) {
        offer(known);
        return;
    }
    clear();
    NSUInteger walk = sg_walk;
    SGMotionPoster(file, ^(UIImage *poster) {
        if (walk != sg_walk) return;
        // Taken off for the lyrics while the poster was made.
        if (sg_choice == SGLockArtworkMotionLyrics && !sg_plainShown) return;
        SGLockClip *clip = clipOf(file, poster);
        if (clip) offer(clip);
    });
}

// The walk has no clip, or none yet: the last song's goes. Under Every song the clip of the same picture, an album's,
// is this song's too.
API_AVAILABLE(ios(26.0))
static void withoutClip(void) {
    if (sg_choice == SGLockArtworkEverySong && [sg_shown.picture isEqualToString:sg_picture]) offer(sg_shown);
    else clear();
}

// Once what the lock screen waits for is done. A request for this one on the same queue lifts it to its own QoS.
static void cutAhead(SGLockClip *clip) {
    dispatch_async(sg_queue, dispatch_block_create_with_qos_class(0, QOS_CLASS_UTILITY, 0, ^{
        if (clip.dropped) return;
        BOOL gaveWay = inTheWay(clip.shaped);
        if (!gaveWay && cut(clip.file, clip.ratio, clip.shaped, @"ahead", ^{ return (BOOL)(clip.dropped || inTheWay(clip.shaped)); })) return;
        if (gaveWay || inTheWay(clip.shaped)) cutAhead(clip);
    }));
}

static void dropReady(void) {
    if (sg_ready != sg_shown) sg_ready.dropped = YES;
}

// The next track's clip is in the store: its still is made now, and its cut, once and kept. The cut decodes and encodes the
// whole clip, so neither is made on a hot phone or in Low Power Mode, as in LyricsArtwork.x, nor the cut for the lyrics,
// which draw over the clip itself.
API_AVAILABLE(ios(26.0))
static void makeReady(NSString *uri, NSURL *file) {
    dropReady();
    sg_ready = nil;
    sg_readyURI = uri;
    NSProcessInfo *phone = NSProcessInfo.processInfo;
    if (!file || !motionOn(sg_choice) || phone.lowPowerModeEnabled || phone.thermalState >= NSProcessInfoThermalStateSerious) return;
    if ([sg_shown.file isEqual:file]) {
        sg_ready = sg_shown;
        return;
    }
    SGMotionPoster(file, ^(UIImage *poster) {
        if (![uri isEqualToString:sg_readyURI] || sg_ready) return;
        SGLockClip *clip = sg_ready = clipOf(file, poster);
        if (clip && dress(clip) && ![clip.shaped isEqual:file] && sg_choice != SGLockArtworkMotionLyrics) cutAhead(clip);
    });
}

void SGLockMotionShowPlain(BOOL plain) {
    if (@available(iOS 26.0, *)) {
        sg_plain = plain;
        BOOL want = plain && sg_choice == SGLockArtworkMotionLyrics && sg_lyricsFile;
        if (want == sg_plainShown) return;
        sg_plainShown = want;
        if (want) show(sg_lyricsFile);
        else clear();
        SGLog(@"lock motion: %@", want ? [NSString stringWithFormat:@"%@ shown plain, the track has no synced lines", sg_lyricsFile.lastPathComponent]
                                       : @"the plain clip taken off for the lyrics");
    }
}

// The picture the track names, so the songs of an album share a clip; the track itself when it names none.
static NSString *pictureOf(SPTPlayerTrack *track, NSDictionary *metadata) {
    for (NSString *field in @[@"image_xlarge_url", @"image_large_url", @"image_url"]) {
        id value = metadata[field];
        if ([value isKindOfClass:NSString.class] && [value length]) return value;
    }
    return SGURIString(track.URI);
}

// The cover's clip is 3:4 (SGLyricsClipSize), so it goes only where the system lists that key. Asked again each time
// Spotify hands over another cover; before it has one there is nothing to offer.
API_AVAILABLE(ios(26.0))
static void showCover(void) {
    NSString *mark;
    UIImage *cover = SGNowPlayingCover(sg_title, &mark);
    if (!cover || [sg_shown.mark isEqualToString:mark]) return;
    if (![MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys containsObject:MPNowPlayingInfoProperty3x4AnimatedArtwork]) return;
    NSURL *file = SGMotionMadeFile([NSString stringWithFormat:@"fluid 2\n%@\n%@", sg_picture, mark]);
    CGSize size = SGLyricsClipSize(SGMotionPixels());
    SGLockClip *clip = [SGLockClip new];
    clip.picture = sg_picture;
    clip.mark = mark;
    clip.ratio = 0.75;
    clip.shaped = file;
    clip.key = MPNowPlayingInfoProperty3x4AnimatedArtwork;
    clip.artwork = [[MPMediaItemAnimatedArtwork alloc] initWithArtworkID:file.lastPathComponent
        previewImageRequestHandler:^(CGSize wanted, void (^completion)(UIImage *)) {
            onAsk(file, ^{
                CGImageRef frame = SGFluidClipFrame(cover.CGImage, size);
                completion(frame ? filled([UIImage imageWithCGImage:frame], wanted) : nil);
                CGImageRelease(frame);
            });
        }
        videoAssetFileURLRequestHandler:^(CGSize wanted, void (^completion)(NSURL *)) {
            onAsk(file, ^{
                CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
                BOOL ok = [NSFileManager.defaultManager fileExistsAtPath:file.path] || SGFluidClipWrite(file, cover.CGImage, size);
                SGLog(@"lock motion: the cover's clip %@ %@ in %.0f ms", file.lastPathComponent, ok ? @"ready" : @"not written",
                      (CFAbsoluteTimeGetCurrent() - start) * 1000);
                completion(ok ? file : nil);
            });
        }];
    SGMotionHold(clip.artwork, file);
    offer(clip);
}

%ctor {
    if (@available(iOS 26.0, *)) {
        sg_choice = SGLockScreenArtwork();
        sg_queue = dispatch_queue_create("spotifyglass.lockscreen.motion", DISPATCH_QUEUE_SERIAL);
        sg_asked = [NSMutableArray array];
        // The last song's clip is taken off by what the walk says before its turn ends: found, or waiting. The lyrics fill the
        // same key (LyricsArtwork.x), so with them it goes here.
        sg_follower = [[SGMotionFollower alloc] initWithBegin:^BOOL(NSString *uri, SPTPlayerState *state) {
            sg_walk++;
            if (![uri isEqualToString:sg_uri]) {
                sg_uri = uri;
                sg_changedAt = CFAbsoluteTimeGetCurrent();
                // Another song than the one made ready: its cut must not hold this one's up.
                if (![uri isEqualToString:sg_readyURI]) dropReady();
            }
            sg_lyricsFile = nil;
            sg_plainShown = NO;
            sg_coverWanted = NO;
            NSDictionary *metadata = [state.track.metadata isKindOfClass:NSDictionary.class] ? state.track.metadata : nil;
            sg_title = state.track.trackTitle;
            sg_picture = pictureOf(state.track, metadata);
            sg_choice = SGLockScreenArtwork();
            if (!motionOn(sg_choice)) {
                dropReady();
                sg_ready = nil;
                sg_readyURI = nil;
            }
            if (!motionOn(sg_choice) || sg_choice == SGLockArtworkMotionLyrics) clear();
            return motionOn(sg_choice);
        } found:^(NSString *uri, NSURL *file) {
            // Under the lyrics instead, and never as this file's extra too: both would fill the same 3:4 key.
            if (sg_choice == SGLockArtworkMotionLyrics) {
                if (file) SGLyricsArtworkSetMotion(uri, file);
                // A track with no synced lines shows it plain, as Moving artwork would; LyricsArtwork.x says which.
                sg_lyricsFile = file;
                SGLockMotionShowPlain(sg_plain);
                SGLog(@"lock motion: %@ for the lyrics of %@", file ? file.lastPathComponent : @"no clip", uri);
            } else if (file) show(file);
            else {
                withoutClip();
                if (sg_choice != SGLockArtworkEverySong) return;
                sg_coverWanted = YES;
                showCover();
            }
        }];
        sg_follower.waiting = ^(NSString *uri) {
            if (sg_choice == SGLockArtworkMotionLyrics) return;
            if (sg_ready && [uri isEqualToString:sg_readyURI]) offer(sg_ready);
            else withoutClip();
        };
        sg_follower.fetchedAhead = ^(NSString *uri, NSURL *file) { makeReady(uri, file); };
        [NSNotificationCenter.defaultCenter addObserverForName:SGNowPlayingCoverDidChangeNotification object:nil queue:nil
                                                    usingBlock:^(NSNotification *note) {
            if (sg_coverWanted) showCover();
        }];
        // Heard on the writing thread and handed to main without waiting: a main-queue observer makes every
        // background defaults write wait for main, which deadlocks launch while main waits on Spotify's CoreThread.
        // The choice is compared there first, against its own copy as main owns sg_choice, so other writes stay there.
        static _Atomic int seen;
        seen = (int)sg_choice;
        [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:nil queue:nil
                                                    usingBlock:^(NSNotification *note) {
            SGPrefsChanged();
            int now = (int)SGLockScreenArtwork();
            if (atomic_exchange(&seen, now) == now) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                SGLockArtwork choice = SGLockScreenArtwork();
                if (choice == sg_choice) return;
                SGLog(@"lock motion: the choice changed to %ld, the playing track looked up again", (long)choice);
                sg_choice = choice;
                [sg_follower restart];
            });
        }];
        SGLog(@"lock motion: %@, the lock screen takes %@", motionOn(sg_choice) ? (sg_choice == SGLockArtworkEverySong ? @"on for every song" : @"on") : @"off",
              MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys);
    }
}
