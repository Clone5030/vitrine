// A local file's own cover for where Spotify's player shows its placeholder (LocalFiles.h). The lock
// screen and the queue show the cover of such a file, so it is there to find: first in the image fields
// of the track's metadata, read as a picture or a readable file, then in the system's now playing info,
// taken only while its title and artist agree with the track's.
//
// Threading: main thread. The pictures used last are kept, and on a memory warning the playing track's alone; a miss
// is tried again after a second, since the now playing info may not have caught up with the track yet.
#import <MediaPlayer/MediaPlayer.h>
#import "Core/SGCore.h"
#import "Core/SGLRU.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Player/PlayerState.h"
#import "LocalFiles.h"

static const NSUInteger kKept = 8;
static const NSTimeInterval kRetry = 1;
static const CGFloat kSide = 1200;

// By the key that the playing track is known by, so the table does not let go of its cover.
static SGLRU<NSString *, UIImage *> *sg_found;
static NSMutableDictionary<NSString *, NSDate *> *sg_missed;

// Only local paths and Spotify's local-image URI carry a file to read. In 9.1.90,
// spt_localFileImagePath blindly indexes spotifyURIComponents[2]; NSURL answering
// that selector does not make an arbitrary metadata URL safe to pass to it.
// Decode the known URI here, without entering that unchecked Spotify parser.
static NSString *pathIn(id value) {
    NSString *string = [value isKindOfClass:NSURL.class] ? [value absoluteString] : value;
    if (![string isKindOfClass:NSString.class]) return nil;
    if ([string hasPrefix:@"/"]) return string;
    NSURL *url = [NSURL URLWithString:string];
    if (url.isFileURL) return url.path;
    // The string, not the URL: iOS 16's URLWithString: gives nil for an unescaped character.
    NSString *prefix = @"spotify:localfileimage:";
    if (![string hasPrefix:prefix]) return nil;
    NSString *encoded = [string substringFromIndex:prefix.length];
    // The path is one URI component: any ':' belonging to it must be escaped.
    if (!encoded.length || [encoded containsString:@":"]) return nil;
    NSString *path = encoded.stringByRemovingPercentEncoding;
    return [path hasPrefix:@"/"] ? path : nil;
}

static UIImage *fromMetadata(NSDictionary *metadata) {
    for (NSString *field in @[@"image_xlarge_url", @"image_large_url", @"image_url", @"image_small_url"]) {
        id value = metadata[field];
        if ([value isKindOfClass:UIImage.class]) return value;
        NSString *path = pathIn(value);
        if (!path || ![NSFileManager.defaultManager isReadableFileAtPath:path]) continue;
        UIImage *image = [UIImage imageWithContentsOfFile:path];
        if (image) return image;
    }
    return nil;
}

// Case, diacritics and width ignored; a side with no value agrees with anything.
static BOOL agrees(id mine, id theirs) {
    if (![mine isKindOfClass:NSString.class] || ![theirs isKindOfClass:NSString.class] || ![mine length] || ![theirs length]) return YES;
    return [mine compare:theirs options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch] == NSOrderedSame;
}

static UIImage *fromNowPlaying(SPTPlayerTrack *track) {
    NSDictionary *info = MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo;
    MPMediaItemArtwork *artwork = info[MPMediaItemPropertyArtwork];
    if (![artwork isKindOfClass:MPMediaItemArtwork.class]) return nil;
    if (!agrees(track.trackTitle, info[MPMediaItemPropertyTitle]) || !agrees(track.artistName, info[MPMediaItemPropertyArtist])) return nil;
    return [artwork imageWithSize:CGSizeMake(kSide, kSide)];
}

UIImage *SGLocalFileFallbackCover(SPTPlayerTrack *track) {
    NSString *uri = SGURIString(track.URI);
    // A cover picked in Edit info comes through Spotify's own loader and wins.
    if (!SGLocalFileIs(uri) || SGLocalFileCoverPath(SGLocalFileEditFor(uri))) return nil;
    if (!sg_found) {
        sg_found = [[SGLRU alloc] initWithLimit:kKept];
        sg_missed = [NSMutableDictionary dictionary];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:nil
                                                    usingBlock:^(NSNotification *note) {
            for (NSString *key in sg_found.allKeys) if (![key isEqualToString:SGLRUPlaying()]) [sg_found removeObjectForKey:key];
        }];
    }
    NSString *key = SGLocalFileLyricsKey(uri);
    UIImage *image = sg_found[key];
    if (image) return image;
    NSDate *missed = sg_missed[uri];
    if (missed && -missed.timeIntervalSinceNow < kRetry) return nil;
    NSDictionary *metadata = [track.metadata isKindOfClass:NSDictionary.class] ? track.metadata : nil;
    image = fromMetadata(metadata);
    NSString *source = @"its metadata";
    if (!image) {
        image = fromNowPlaying(track);
        source = @"the system's now playing";
    }
    if (!image.CGImage && !image.CIImage) {
        if (sg_missed.count >= kKept * 4) [sg_missed removeAllObjects];
        sg_missed[uri] = NSDate.date;
        return nil;
    }
    sg_found[key] = image;
    [sg_missed removeObjectForKey:uri];
    SGLog(@"local files: %@ has its cover from %@", uri, source);
    return image;
}
