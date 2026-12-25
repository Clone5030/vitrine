#import <dlfcn.h>
#if __has_feature(ptrauth_calls)
#import <ptrauth.h>
#endif
#import <mach-o/dyld.h>
#import <mach-o/getsect.h>
#import <mach-o/loader.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <string.h>
#import <MediaPlayer/MediaPlayer.h>
#import "Core/SGCore.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/Player/NowPlayingExtras.h"

// Read on whatever thread Spotify sets the info from, written on the main one.
static NSObject *sg_lock;
static NSMutableDictionary<NSString *, NSDictionary *> *sg_extras;  // by owner
static NSMutableDictionary<NSString *, NSString *> *sg_titles;    // by owner
// By owner, the last song's extras and its title, when the next song's were set, or it has none, before Spotify sent that
// song's info. They stay on the last song's, which Spotify writes afresh some 20 ms after a skip, half a second before the
// next one's.
static NSMutableDictionary<NSString *, NSDictionary *> *sg_left;
static NSMutableDictionary<NSString *, NSString *> *sg_leftTitles;
static double sg_elapsed, sg_rate;
static CFAbsoluteTime sg_clockAt;

static void updateCenterClient(MPNowPlayingInfoCenter *center) {
    if (!SGIsLiveContainer()) return;
    NSBundle *host = SGHostBundle();
    NSString *hostID = host.bundleIdentifier;
    if (!hostID.length) return;

    id client = nil;
    if ([center respondsToSelector:@selector(playerPath)]) {
        id playerPath = ((id (*)(id, SEL))objc_msgSend)(center, @selector(playerPath));
        if ([playerPath respondsToSelector:@selector(client)]) {
            client = ((id (*)(id, SEL))objc_msgSend)(playerPath, @selector(client));
        }
    }
    if (!client && [center respondsToSelector:@selector(client)]) {
        client = ((id (*)(id, SEL))objc_msgSend)(center, @selector(client));
    }
    if (client && [client respondsToSelector:@selector(setBundleIdentifier:)]) {
        ((void (*)(id, SEL, id))objc_msgSend)(client, @selector(setBundleIdentifier:), hostID);
    }
}

// `stale` are an owner's old keys: the info the getter gives back can still carry them, and the hook puts
// back only the extras that are current. `rate` is a new one from now on, or nil.
static void resend(NSArray *stale, NSNumber *rate) {
    MPNowPlayingInfoCenter *center = MPNowPlayingInfoCenter.defaultCenter;
    NSMutableDictionary *info = [center.nowPlayingInfo mutableCopy];
    if (!info) return;
    [info removeObjectsForKeys:stale];
    @synchronized (sg_lock) {
        if (sg_clockAt > 0) info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(sg_elapsed + sg_rate * (CFAbsoluteTimeGetCurrent() - sg_clockAt));
    }
    if (rate) info[MPNowPlayingInfoPropertyPlaybackRate] = rate;
    center.nowPlayingInfo = info;
}

void SGNowPlayingSetExtras(NSString *owner, NSDictionary *extras, NSString *title) {
    NSDictionary *old;
    id shown = MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo[MPMediaItemPropertyTitle];
    BOOL early = NO;
    @synchronized (sg_lock) {
        old = sg_extras[owner];
        // The info is still the last song's: it keeps what it has, and Spotify's next one gets these.
        if (title && ![shown isEqual:title]) {
            if ([shown isEqual:sg_titles[owner]]) {
                sg_left[owner] = old;
                sg_leftTitles[owner] = shown;
            }
            early = [shown isEqual:sg_leftTitles[owner]];
        }
        if (!early && sg_left[owner]) {
            old = sg_left[owner];
            [sg_left removeObjectForKey:owner];
            [sg_leftTitles removeObjectForKey:owner];
        }
        sg_extras[owner] = extras.count ? extras : nil;
        sg_titles[owner] = extras.count ? title : nil;
    }
    if (early) return;
    if (extras.count) {
        resend(old.allKeys ?: @[], nil);
        return;
    }
    // Cleared, they are taken off if they are still on: the next track can have the same title, and then
    // the last track's artwork or ISRC rode on its info.
    NSDictionary *info = MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo;
    for (id key in old) {
        if (![info[key] isEqual:old[key]]) continue;
        resend(old.allKeys, nil);
        return;
    }
}

void SGNowPlayingSetElapsed(double seconds) {
    @synchronized (sg_lock) {
        if (!sg_clockAt) return;    // Spotify has sent no clock yet
        sg_elapsed = seconds;
        sg_clockAt = CFAbsoluteTimeGetCurrent();
    }
    resend(@[], nil);
}

void SGNowPlayingSetRate(double rate) {
    @synchronized (sg_lock) {
        if (!sg_clockAt || sg_rate <= 0 || fabs(rate - sg_rate) < 0.001) return;
    }
    resend(@[], @(rate));
}

NSNotificationName const SGNowPlayingCoverDidChangeNotification = @"SGNowPlayingCoverDidChange";

// Eight by eight pixels of the picture, as one number.
static NSString *markOf(CGImageRef image) {
    uint32_t pixels[64] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, 8, 8, 8, 32, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return @"";
    CGContextSetInterpolationQuality(context, kCGInterpolationMedium);
    CGContextDrawImage(context, CGRectMake(0, 0, 8, 8), image);
    CGContextRelease(context);
    uint64_t hash = 14695981039346656037ull;
    for (int i = 0; i < 64; i++) hash = (hash ^ pixels[i]) * 1099511628211ull;
    return [NSString stringWithFormat:@"%016llx", hash];
}

UIImage *SGNowPlayingCover(NSString *title, NSString **mark) {
    static __weak MPMediaItemArtwork *read;
    static UIImage *cover;
    static NSString *coverMark;
    NSDictionary *info = MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo;
    MPMediaItemArtwork *artwork = info[MPMediaItemPropertyArtwork];
    if (![info[MPMediaItemPropertyTitle] isEqual:title] || ![artwork isKindOfClass:MPMediaItemArtwork.class]) return nil;
    if (artwork != read) {
        UIImage *image = [artwork imageWithSize:CGSizeMake(600, 600)];
        if (!image.CGImage) return nil;
        read = artwork;
        cover = image;
        coverMark = markOf(image.CGImage);
    }
    if (mark) *mark = coverMark;
    return cover;
}

// Under sg_lock: whether `info` has another artwork or title than the one before it.
static BOOL coverMoved(NSDictionary *info) {
    static __weak id last;
    static NSString *lastTitle;
    id artwork = info[MPMediaItemPropertyArtwork];
    NSString *title = info[MPMediaItemPropertyTitle];
    if (!artwork || (artwork == last && [title isEqual:lastTitle])) return NO;
    last = artwork;
    lastTitle = title;
    return YES;
}

%hook MPNowPlayingInfoCenter
- (void)setNowPlayingInfo:(NSDictionary *)info {
    updateCenterClient(self);
    NSMutableDictionary *added = nil;
    BOOL moved;
    @synchronized (sg_lock) {
        if (info[MPNowPlayingInfoPropertyElapsedPlaybackTime]) {
            sg_elapsed = [info[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue];
            // A rate left out runs at 1, as LockScreenLyrics.x reads it.
            NSNumber *rate = info[MPNowPlayingInfoPropertyPlaybackRate];
            sg_rate = rate ? rate.doubleValue : 1;
            sg_clockAt = CFAbsoluteTimeGetCurrent();
        }
        id title = info[MPMediaItemPropertyTitle];
        for (NSString *owner in sg_left.allKeys) {
            NSDictionary *left = sg_left[owner];
            if ([title isEqual:sg_leftTitles[owner]]) {
                if (!added) added = [NSMutableDictionary dictionary];
                [added addEntriesFromDictionary:left];
                continue;
            }
            // Another song's info: what was left on the last one's does not come along if Spotify copied it.
            for (id key in left) {
                if (info[key] != left[key]) continue;
                NSMutableDictionary *without = [info mutableCopy];
                [without removeObjectForKey:key];
                info = without;
            }
            [sg_left removeObjectForKey:owner];
            [sg_leftTitles removeObjectForKey:owner];
        }
        for (NSString *owner in sg_extras) {
            if (![title isEqual:sg_titles[owner]]) continue;
            if (!added) added = [NSMutableDictionary dictionary];
            [added addEntriesFromDictionary:sg_extras[owner]];
        }
        if (added) {
            NSMutableDictionary *withExtras = [info mutableCopy];
            [withExtras addEntriesFromDictionary:added];
            info = withExtras;
        }
        moved = coverMoved(info);
    }
    %orig(info);
    if (moved) dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:SGNowPlayingCoverDidChangeNotification object:nil];
    });
}
%end

typedef struct {
    uintptr_t start, end;
} SGTextRange;

static BOOL isMediaCaller(void *returnAddress) {
#if __has_feature(ptrauth_calls)
    returnAddress = ptrauth_strip(returnAddress, ptrauth_key_return_address);
#endif
    uintptr_t addr = (uintptr_t)returnAddress;

    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    static SGTextRange *ranges;
    static uint32_t rangeCount, rangeCap, scannedImages;

    os_unfair_lock_lock(&lock);
    uint32_t count = _dyld_image_count();
    if (count < scannedImages) {
        rangeCount = 0;
        scannedImages = 0;
    }
    if (count != scannedImages) {
        for (uint32_t i = scannedImages; i < count; i++) {
            const char *name = _dyld_get_image_name(i);
            if (!name || !(strstr(name, "MediaRemote") ||
                           strstr(name, "MediaPlayer") ||
                           strstr(name, "MediaAccessibility") ||
                           strstr(name, "AVFAudio") ||
                           strstr(name, "AudioToolbox"))) continue;
            const struct mach_header *hdr = _dyld_get_image_header(i);
            if (!hdr || hdr->magic != MH_MAGIC_64) continue;
            unsigned long size = 0;
            uintptr_t start = (uintptr_t)getsegmentdata((const struct mach_header_64 *)hdr, SEG_TEXT, &size);
            if (!start || !size) continue;
            if (rangeCount == rangeCap) {
                uint32_t nextCap = rangeCap ? rangeCap * 2 : 8;
                SGTextRange *next = realloc(ranges, nextCap * sizeof(*ranges));
                if (!next) continue;
                ranges = next;
                rangeCap = nextCap;
            }
            ranges[rangeCount++] = (SGTextRange){start, start + size};
        }
        scannedImages = count;
    }
    BOOL hit = NO;
    for (uint32_t i = 0; i < rangeCount; i++) {
        if (addr >= ranges[i].start && addr < ranges[i].end) {
            hit = YES;
            break;
        }
    }
    os_unfair_lock_unlock(&lock);
    return hit;
}

// Installed only under LiveContainer (%ctor): every other install keeps NSBundle and MediaRemote's clients as they are.
%group SGLiveContainerHooks
%hook NSBundle
- (NSString *)bundleIdentifier {
    if (self == NSBundle.mainBundle && isMediaCaller(__builtin_return_address(0))) {
        NSString *hostID = SGHostBundle().bundleIdentifier;
        if (hostID.length) return hostID;
    }
    return %orig;
}
%end
%end

%group SGMRClientHooks
%hook MRClient
- (NSString *)bundleIdentifier {
    NSBundle *host = SGHostBundle();
    if (host.bundleIdentifier.length) return host.bundleIdentifier;
    return %orig;
}
%end
%end

%group SGMRNowPlayingClientHooks
%hook MRNowPlayingClient
- (NSString *)bundleIdentifier {
    NSBundle *host = SGHostBundle();
    if (host.bundleIdentifier.length) return host.bundleIdentifier;
    return %orig;
}
%end
%end

%ctor {
    sg_lock = [NSObject new];
    sg_extras = [NSMutableDictionary dictionary];
    sg_titles = [NSMutableDictionary dictionary];
    sg_left = [NSMutableDictionary dictionary];
    sg_leftTitles = [NSMutableDictionary dictionary];
    %init;
    if (!SGIsLiveContainer()) return;
    %init(SGLiveContainerHooks);
    if (objc_getClass("MRClient")) %init(SGMRClientHooks);
    if (objc_getClass("MRNowPlayingClient")) %init(SGMRNowPlayingClientHooks);
}
