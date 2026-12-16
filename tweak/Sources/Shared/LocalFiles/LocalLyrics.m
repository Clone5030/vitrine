// Threading: the lyrics engine and the sources ask on the main queue, the native look's metadata hook
// on whatever thread Spotify reads a track on, so the links are swapped whole under a lock and the read
// files are kept under one; the files are written on the main thread. The index of the folder is built on a
// serial queue of its own and swapped whole under a lock, so a lookup never waits for it.
#import <os/lock.h>
#import "Core/SGCore.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Headers/SPTPlayer.h"
#import "LocalFiles.h"
#import "LocalLyrics.h"

NSString *const SGImportedLRCKey = @"importedLRC";
NSNotificationName const SGImportedLRCDidChangeNotification = @"spotifyglass.localFiles.lrcDidChange";

static NSString *const kErrorDomain = @"spotifyglass.lrc";
static NSString *const kCredit = @"Imported lyrics";
static NSString *const kTrackPrefix = @"spotify:track:";
// A sheet of lyrics is a few kilobytes; anything near this is not one.
static const NSUInteger kMostBytes = 1024 * 1024;

#pragma mark - the files

static NSString *directory(void) {
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Documents, which the app's backups keep, beside the audio effects' libraries.
        NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        path = [documents stringByAppendingPathComponent:@"Vitrine/Lyrics"];
    });
    return path;
}

static BOOL isTTML(NSString *name) {
    return [name.pathExtension.lowercaseString isEqualToString:@"ttml"];
}

NSArray<NSString *> *SGImportedLRCFiles(void) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory() error:nil]) {
        if ([name.pathExtension.lowercaseString isEqualToString:@"lrc"] || isTTML(name)) [names addObject:name];
    }
    return [names sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}

#pragma mark - the links

static NSDictionary<NSString *, NSString *> *sg_links;
static os_unfair_lock sg_linksLock = OS_UNFAIR_LOCK_INIT;

static NSDictionary<NSString *, NSString *> *allLinks(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        id stored = [NSUserDefaults.standardUserDefaults dictionaryForKey:SGKeyImportedLRCLinks];
        os_unfair_lock_lock(&sg_linksLock);
        sg_links = [stored isKindOfClass:NSDictionary.class] ? stored : @{};
        os_unfair_lock_unlock(&sg_linksLock);
    });
    os_unfair_lock_lock(&sg_linksLock);
    NSDictionary *links = sg_links;
    os_unfair_lock_unlock(&sg_linksLock);
    return links;
}

static void storeLinks(NSDictionary<NSString *, NSString *> *links) {
    os_unfair_lock_lock(&sg_linksLock);
    sg_links = [links copy];
    os_unfair_lock_unlock(&sg_linksLock);
    if (links.count) [NSUserDefaults.standardUserDefaults setObject:links forKey:SGKeyImportedLRCLinks];
    else [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeyImportedLRCLinks];
}

// A lyrics key carries "#<number>" after the URI once the file's names are edited (LocalFiles.h); the
// link is to the file, so it holds through a rename.
static NSString *bareURI(NSString *uri) {
    if (!SGLocalFileIs(uri)) return nil;
    NSRange mark = [uri rangeOfString:@"#" options:NSBackwardsSearch];
    return mark.location == NSNotFound ? uri : [uri substringToIndex:mark.location];
}

NSString *SGImportedLRCLinkedTo(NSString *uri) {
    NSString *bare = bareURI(uri);
    if (!bare) return nil;
    id name = allLinks()[bare];
    return [name isKindOfClass:NSString.class] ? name : nil;
}

// A Spotify track's base62 id, from the id or its spotify:track: URI; nil for anything else.
static NSString *spotifyID(NSString *track) {
    if (![track isKindOfClass:NSString.class]) return nil;
    NSString *bare62 = [track hasPrefix:kTrackPrefix] ? [track substringFromIndex:kTrackPrefix.length] : track;
    if (bare62.length != 22) return nil;
    static NSCharacterSet *other;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        other = [NSCharacterSet characterSetWithCharactersInString:@"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"].invertedSet;
    });
    return [bare62 rangeOfCharacterFromSet:other].location == NSNotFound ? bare62 : nil;
}

// What a link is stored under: a local file's bare URI, or a Spotify track's spotify:track: URI.
static NSString *linkKey(NSString *track) {
    NSString *bare = bareURI(track);
    if (bare) return bare;
    NSString *spotify = spotifyID(track);
    return spotify ? [kTrackPrefix stringByAppendingString:spotify] : nil;
}

static NSString *linkedName(NSString *track) {
    NSString *key = linkKey(track);
    id name = key ? allLinks()[key] : nil;
    return [name isKindOfClass:NSString.class] ? name : nil;
}

#pragma mark - reading LRC

@interface SGLRCSheet : NSObject
// [ti:] and [ar:], or a TTML's musicName and artists; empty without them.
@property (nonatomic, copy) NSArray<NSString *> *titles, *artists;
@property (nonatomic, copy) NSArray<NSString *> *spotifyIDs;   // a TTML's spotifyId
@property (nonatomic, copy) NSArray<SGKaraokeLine *> *lines;
@property (nonatomic, copy) NSArray<NSNumber *> *starts;   // as Spotify's own page takes them
@property (nonatomic, copy) NSArray<NSString *> *texts;
@property (nonatomic) BOOL synced, wordTimed;
// A TTML's translation is taken in the Lyrics page's language as it was read: the tag, "" for any.
@property (nonatomic, copy) NSString *language;
// The file's modification date when it was read, so a file changed through Files is read again.
@property (nonatomic, strong) NSDate *modified;
@end

@implementation SGLRCSheet
@end

static NSString *trimmed(NSString *text) {
    return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

// [01:02], [01:02.3], [01:02.34], [01:02.345], [101:02:34]: minutes of one to three digits, and a ":"
// before the fraction as some editors write it. A line sung more than once carries a stamp per time.
static SGLRCSheet *sheetFrom(NSString *lrc) {
    static NSRegularExpression *stamp, *tag;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        stamp = [NSRegularExpression regularExpressionWithPattern:@"\\[(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?\\]" options:0 error:nil];
        tag = [NSRegularExpression regularExpressionWithPattern:@"^\\[(ti|ar|offset)\\s*:([^\\]]*)\\]" options:NSRegularExpressionCaseInsensitive error:nil];
    });
    SGLRCSheet *sheet = [SGLRCSheet new];
    NSString *title = nil, *artist = nil;
    NSInteger offset = 0;
    NSMutableArray<NSArray *> *stamped = [NSMutableArray array];   // [ms, text]
    NSMutableArray<NSString *> *plain = [NSMutableArray array];
    for (NSString *raw in [lrc componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *row = trimmed([raw stringByReplacingOccurrencesOfString:@"﻿" withString:@""]);
        NSTextCheckingResult *named = [tag firstMatchInString:row options:0 range:NSMakeRange(0, row.length)];
        if (named) {
            NSString *which = [row substringWithRange:[named rangeAtIndex:1]].lowercaseString;
            NSString *value = trimmed([row substringWithRange:[named rangeAtIndex:2]]);
            if ([which isEqualToString:@"ti"] && value.length) title = value;
            else if ([which isEqualToString:@"ar"] && value.length) artist = value;
            else if ([which isEqualToString:@"offset"]) offset = value.integerValue;   // "+250" and "-250" both read
            continue;
        }
        NSArray<NSTextCheckingResult *> *found = [stamp matchesInString:row options:0 range:NSMakeRange(0, row.length)];
        if (!found.count) {
            if (row.length && ![row hasPrefix:@"["]) [plain addObject:row];
            continue;
        }
        NSString *text = trimmed([stamp stringByReplacingMatchesInString:row options:0 range:NSMakeRange(0, row.length) withTemplate:@""]);
        if (!text.length) continue;
        for (NSTextCheckingResult *match in found) {
            NSInteger minutes = [row substringWithRange:[match rangeAtIndex:1]].integerValue;
            NSInteger seconds = [row substringWithRange:[match rangeAtIndex:2]].integerValue;
            NSInteger fraction = 0;
            NSRange part = [match rangeAtIndex:3];
            if (part.location != NSNotFound) {
                NSString *digits = [row substringWithRange:part];
                fraction = digits.integerValue * (digits.length == 1 ? 100 : digits.length == 2 ? 10 : 1);
            }
            [stamped addObject:@[@((minutes * 60 + seconds) * 1000 + fraction), text]];
        }
    }
    sheet.titles = title ? @[title] : @[];
    sheet.artists = artist ? @[artist] : @[];
    if (stamped.count) {
        [stamped sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
            return [a[0] compare:b[0]];
        }];
        NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
        NSMutableArray<NSString *> *texts = [NSMutableArray array];
        // A positive offset brings the lyrics in sooner.
        for (NSArray *line in stamped) {
            [starts addObject:@(MAX([line[0] integerValue] - offset, 0))];
            [texts addObject:line[1]];
        }
        sheet.lines = SGKaraokeEstimatedLines(starts, texts);
        sheet.synced = YES;
        NSArray<NSNumber *> *pageStarts;
        NSArray<NSString *> *pageTexts;
        SGLyricsPageLines(sheet.lines, &pageStarts, &pageTexts);
        sheet.starts = pageStarts;
        sheet.texts = pageTexts;
    } else if (plain.count) {
        sheet.lines = SGKaraokeStaticLines(plain);
        NSMutableArray<NSNumber *> *zeros = [NSMutableArray array];
        for (NSUInteger i = 0; i < plain.count; i++) [zeros addObject:@0];
        sheet.starts = zeros;
        sheet.texts = plain;
    }
    return sheet;
}

// A TTML read as the lyrics sources read Apple Music's (BiniLyrics.m), its AMLL metadata naming the song.
// A file that holds no line the page could show has no lines, and is passed over.
static NSString *translationTag(void) {
    return SGLyricsTranslationLanguage() ?: @"";
}

static SGLRCSheet *sheetFromTTML(NSString *ttml) {
    SGLRCSheet *sheet = [SGLRCSheet new];
    sheet.language = translationTag();
    NSDictionary<NSString *, NSArray<NSString *> *> *meta = nil;
    NSArray<SGKaraokeLine *> *lines = SGTTMLLinesWithMeta(ttml, &meta);
    NSArray *(^values)(NSString *) = ^NSArray *(NSString *key) {
        id found = meta[key];
        return [found isKindOfClass:NSArray.class] ? found : @[];
    };
    sheet.titles = values(@"musicName");
    sheet.artists = values(@"artists");
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (NSString *one in values(@"spotifyId")) {
        NSString *checked = spotifyID([one stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
        if (checked) [ids addObject:checked];
    }
    sheet.spotifyIDs = ids;
    if (!lines.count) return sheet;
    sheet.lines = lines;
    sheet.synced = YES;
    sheet.wordTimed = SGKaraokeLinesTiming(lines) == SGKaraokeTimingWords;
    NSArray<NSNumber *> *pageStarts;
    NSArray<NSString *> *pageTexts;
    SGLyricsPageLines(lines, &pageStarts, &pageTexts);
    sheet.starts = pageStarts;
    sheet.texts = pageTexts;
    return sheet;
}

// Read once each, and kept until the file goes or changes (buildIndex): an import or a delete parses the one
// file it is about, not the whole folder again.
static NSMutableDictionary<NSString *, SGLRCSheet *> *sg_sheets;

static NSDate *modifiedDate(NSString *name) {
    return [NSFileManager.defaultManager attributesOfItemAtPath:[directory() stringByAppendingPathComponent:name] error:nil].fileModificationDate;
}

static SGLRCSheet *sheetNamed(NSString *name) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sg_sheets = [NSMutableDictionary dictionary]; });
    @synchronized (sg_sheets) {
        SGLRCSheet *kept = sg_sheets[name];
        // A TTML kept from before the translation language changed is read again in the new one.
        if (kept && (!kept.language || [kept.language isEqualToString:translationTag()])) return kept;
    }
    NSString *path = [directory() stringByAppendingPathComponent:name];
    NSDictionary<NSFileAttributeKey, id> *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if (!attributes) return nil;
    // A file put in through Files that is too large or not UTF-8 is kept as a sheet with no lines, so it is
    // passed over without being read again at every lookup.
    NSString *text = attributes.fileSize > kMostBytes ? nil : [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    SGLRCSheet *sheet = !text ? [SGLRCSheet new] : isTTML(name) ? sheetFromTTML(text) : sheetFrom(text);
    if (!sheet) sheet = [SGLRCSheet new];
    sheet.modified = attributes.fileModificationDate;
    @synchronized (sg_sheets) { sg_sheets[name] = sheet; }
    return sheet;
}

#pragma mark - matching

// Case, diacritics and width ignored, and anything but letters and digits: "Beyoncé – Halo (Live)"
// and "beyonce halo live" fold the same.
static NSString *folded(NSString *text) {
    if (![text isKindOfClass:NSString.class]) return @"";
    NSString *plain = [text stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch locale:nil].lowercaseString;
    return [[plain componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet] componentsJoinedByString:@""];
}

static NSString *nonEmpty(id value) {
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}

// The sides of a file named "Artist - Title" or "Title - Artist" (a hyphen, en dash or em dash between spaces),
// nil for a name without one.
static NSArray<NSString *> *nameSides(NSString *name) {
    NSString *base = name.stringByDeletingPathExtension;
    for (NSString *dash in @[@" - ", @" – ", @" — "]) {
        NSRange split = [base rangeOfString:dash];
        if (split.location != NSNotFound) return @[[base substringToIndex:split.location], [base substringFromIndex:NSMaxRange(split)]];
    }
    return nil;
}

// A file with no [ti:] or musicName goes by its name: with sides, the one equal to the track's title is the
// title and the other the artist. Of several artists the file names, any one of the track's will do. `wanted`
// and `artists` come folded, once for all the files.
static BOOL sheetMatches(SGLRCSheet *sheet, NSString *name, NSString *wanted, NSArray<NSString *> *artists) {
    if (!wanted.length) return NO;
    NSArray<NSString *> *fileTitles = sheet.titles, *fileArtists = sheet.artists;
    if (!fileTitles.count) {
        fileTitles = @[name.stringByDeletingPathExtension];
        NSArray<NSString *> *sides = nameSides(name);
        if (sides) {
            BOOL right = [folded(sides[1]) isEqualToString:wanted], left = !right && [folded(sides[0]) isEqualToString:wanted];
            if (right || left) {
                fileTitles = @[sides[right ? 1 : 0]];
                if (!fileArtists.count) fileArtists = @[sides[right ? 0 : 1]];
            }
        }
    }
    BOOL titled = NO;
    for (NSString *title in fileTitles) titled = titled || [folded(title) isEqualToString:wanted];
    if (!titled) return NO;
    BOOL anyArtist = NO;
    for (NSString *artist in fileArtists) {
        NSString *one = folded(artist);
        if ([artists containsObject:one]) return YES;
        anyArtist = anyArtist || artist.length;
    }
    return !anyArtist;
}

#pragma mark - the index

// Which files may be a track's, so a lookup reads only those: by the Spotify ids the files name, and by every
// title a file may go by, folded. Built from the files' sheets, which the build reads and keeps, at
// QOS_CLASS_UTILITY; built again when the folder's modification date moves, which an import, a delete or a
// file put in through Files does.
@interface SGLyricsIndex : NSObject
@property (nonatomic, strong) NSDate *stamp;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *bySpotifyID;
@property (nonatomic, copy) NSDictionary<NSString *, NSArray<NSString *> *> *byTitle;
@end

@implementation SGLyricsIndex
@end

// All three under sg_indexLock. sg_pending: the tracks asked for before the first index was there, with the
// names they were asked by, folded (the title first, then the artists), asked again once it is.
static SGLyricsIndex *sg_index;
static BOOL sg_indexBuilding;
static NSMutableDictionary<NSString *, NSArray<NSString *> *> *sg_pending;
static os_unfair_lock sg_indexLock = OS_UNFAIR_LOCK_INIT;

static NSDate *folderStamp(void) {
    return [NSFileManager.defaultManager attributesOfItemAtPath:directory() error:nil].fileModificationDate;
}

static dispatch_queue_t indexQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("spotifyglass.lyrics.index", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    });
    return queue;
}

static SGLyricsIndex *buildIndex(void) {
    SGLyricsIndex *index = [SGLyricsIndex new];
    // Read before the listing: a change made while it runs leaves the index stale, to be built again.
    index.stamp = folderStamp();
    NSMutableDictionary<NSString *, NSString *> *byID = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *byTitle = [NSMutableDictionary dictionary];
    NSArray<NSString *> *names = SGImportedLRCFiles();
    // A file deleted or changed leaves its kept sheet behind; it goes with the build that sees it gone or
    // newer, and every other file's sheet is kept, so a build reads only what is new.
    if (sg_sheets) {
        NSSet<NSString *> *listed = [NSSet setWithArray:names];
        NSDictionary<NSString *, SGLRCSheet *> *kept;
        @synchronized (sg_sheets) { kept = [sg_sheets copy]; }
        NSMutableArray<NSString *> *stale = [NSMutableArray array];
        for (NSString *name in kept) {
            if (![listed containsObject:name] || ![kept[name].modified isEqualToDate:modifiedDate(name) ?: NSDate.distantPast]) [stale addObject:name];
        }
        if (stale.count) {
            @synchronized (sg_sheets) { [sg_sheets removeObjectsForKeys:stale]; }
        }
    }
    for (NSString *name in names) {
        SGLRCSheet *sheet = sheetNamed(name);
        if (!sheet.lines.count) continue;
        for (NSString *one in sheet.spotifyIDs) {
            if (!byID[one]) byID[one] = name;
        }
        NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithArray:sheet.titles];
        if (!titles.count) {
            [titles addObject:name.stringByDeletingPathExtension];
            [titles addObjectsFromArray:nameSides(name) ?: @[]];
        }
        for (NSString *title in titles) {
            NSString *key = folded(title);
            if (!key.length) continue;
            if (!byTitle[key]) byTitle[key] = [NSMutableArray array];
            if (![byTitle[key] containsObject:name]) [byTitle[key] addObject:name];
        }
    }
    index.bySpotifyID = byID;
    index.byTitle = byTitle;
    return index;
}

// The file the index finds for a track by its names, folded, as the lookup matches them; nil for none.
static NSString *matchIn(SGLyricsIndex *index, NSString *wanted, NSArray<NSString *> *artists) {
    for (NSString *name in wanted.length ? index.byTitle[wanted] : nil) {
        SGLRCSheet *sheet = sheetNamed(name);
        if (sheet.lines.count && sheetMatches(sheet, name, wanted, artists)) return name;
    }
    return nil;
}

// A Spotify track's lyrics kept in memory are forgotten and, while it plays, asked for again. Its saved lyrics
// and any pick stay: the walk asks the user's files before it reads saved lyrics. Main queue.
static void reask(NSString *spotify) {
    // A look still out puts its answer away whatever is forgotten here, and SGKaraokeAskAgain leaves it alone: the
    // song playing at launch is asked for before the folder is read. The track is asked again once that look is over,
    // which SGKaraokeLinesKeptNotification says.
    static NSMutableSet<NSString *> *after;
    if (SGKaraokeLooking(spotify)) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            after = [NSMutableSet set];
            [NSNotificationCenter.defaultCenter addObserverForName:SGKaraokeLinesKeptNotification object:nil queue:nil
                                                        usingBlock:^(NSNotification *note) {
                NSString *track = note.object;
                // Not from inside the look's end, which still has its answer to put away.
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!track || ![after containsObject:track] || SGKaraokeLooking(track)) return;
                    [after removeObject:track];
                    reask(track);
                });
            }];
        });
        [after addObject:spotify];
        return;
    }
    SGLyricsRestoreKept(spotify, nil);
    SGKaraokeAskAgain(spotify);
    [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsSourceChosenNotification object:spotify];
}

// The tracks asked for while the index was first built that it has a file for, by the same match as the
// lookup: a Spotify track is asked again, and the engine asks again for the local files. Main queue.
static void askAgain(NSDictionary<NSString *, NSArray<NSString *> *> *pending, SGLyricsIndex *index) {
    BOOL local = NO;
    for (NSString *track in pending) {
        NSArray<NSString *> *names = pending[track];
        NSString *spotify = spotifyID(track);
        BOOL has = (spotify && index.bySpotifyID[spotify])
            || matchIn(index, names.firstObject, [names subarrayWithRange:NSMakeRange(1, names.count - 1)]);
        if (has && spotify) reask(spotify);
        local = local || (has && SGLocalFileIs(track));
    }
    if (local) [NSNotificationCenter.defaultCenter postNotificationName:SGImportedLRCDidChangeNotification object:nil];
}

// Queued behind any build already running, so it lists the folder as it is now; `done` on the main queue.
// Builds run one at a time in the order they were asked for, so a later one always lands last.
static void rebuildIndex(void (^done)(void)) {
    os_unfair_lock_lock(&sg_indexLock);
    sg_indexBuilding = YES;
    os_unfair_lock_unlock(&sg_indexLock);
    dispatch_async(indexQueue(), ^{
        SGLyricsIndex *index = buildIndex();
        os_unfair_lock_lock(&sg_indexLock);
        sg_index = index;
        sg_indexBuilding = NO;
        NSDictionary<NSString *, NSArray<NSString *> *> *pending = sg_pending;
        sg_pending = nil;
        os_unfair_lock_unlock(&sg_indexLock);
        SGLog(@"lrc: indexed %lu titles, %lu Spotify ids", (unsigned long)index.byTitle.count, (unsigned long)index.bySpotifyID.count);
        if (!done && !pending.count) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (pending.count) askAgain(pending, index);
            if (done) done();
        });
    });
}

// The index, checked against the folder's date (one stat) and built again when that moved. nil with no folder,
// and before the first build is done, when `track` is noted to be asked for again once it is. A stale one is
// still answered with, a file added since missing from it, while the build it starts runs.
static SGLyricsIndex *currentIndex(NSString *track, NSArray<NSString *> *names, BOOL *pending) {
    *pending = NO;
    NSDate *stamp = folderStamp();
    if (!stamp) return nil;
    os_unfair_lock_lock(&sg_indexLock);
    SGLyricsIndex *index = sg_index;
    BOOL start = ![index.stamp isEqualToDate:stamp] && !sg_indexBuilding;
    if (!index && track) {
        if (!sg_pending) sg_pending = [NSMutableDictionary dictionary];
        sg_pending[track] = names.count ? names : @[@""];
    }
    os_unfair_lock_unlock(&sg_indexLock);
    if (start) rebuildIndex(nil);
    *pending = !index;
    return index;
}

// Built a second after launch, at QOS_CLASS_UTILITY, so it is there when Spotify asks for the first song's
// lyrics; it touches nothing of Spotify's. No folder, no work beyond one stat.
__attribute__((constructor)) static void indexAtLaunch(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_SEC), indexQueue(), ^{
        BOOL pending;
        currentIndex(nil, nil, &pending);
    });
}

NSString *SGImportedLyricsLinkFor(NSString *track) {
    NSString *linked = linkedName(track);
    if (linked) return linked;
    NSString *spotify = spotifyID(track);
    if (!spotify) return nil;
    // The index as it is, with no stat: the walk asks this for every track.
    os_unfair_lock_lock(&sg_indexLock);
    NSString *named = sg_index.bySpotifyID[spotify];
    os_unfair_lock_unlock(&sg_indexLock);
    return named;
}

// What a local file is called when no names were given: the player's track model, the tags its metadata
// may carry under other keys when the model's are empty, and last the parts of its URI.
static void localNames(NSString *trackID, NSString **title, NSMutableArray<NSString *> *artists) {
    SPTPlayerTrack *track = SGKaraokeTrackFor(trackID);
    NSDictionary *metadata = [track.metadata isKindOfClass:NSDictionary.class] ? track.metadata : nil;
    NSString *named = nonEmpty(track.trackTitle);
    for (NSString *key in @[@"track_title", @"title", @"name"]) named = named ?: nonEmpty(metadata[key]);
    *title = named ?: SGLocalFileInfo(trackID)[@"title"];

    NSString *artist = nonEmpty(track.artistName);
    for (NSString *key in @[@"artist_name", @"artist"]) artist = artist ?: nonEmpty(metadata[key]);
    if (artist) [artists addObject:artist];
    id listed = metadata[@"artists"];
    for (id one in [listed isKindOfClass:NSArray.class] ? listed : @[]) {
        NSString *each = nonEmpty(one) ?: ([one isKindOfClass:NSDictionary.class] ? nonEmpty(one[@"name"]) : nil);
        if (each) [artists addObject:each];
    }
    for (NSUInteger i = 1; nonEmpty(metadata[[NSString stringWithFormat:@"artist_name:%lu", (unsigned long)i]]); i++) {
        [artists addObject:metadata[[NSString stringWithFormat:@"artist_name:%lu", (unsigned long)i]]];
    }
    NSString *tagged = SGLocalFileInfo(trackID)[@"artist"];
    if (!artists.count && tagged) [artists addObject:tagged];
}

static SGLyricsResult *resultOf(SGLRCSheet *sheet, NSString *title, NSString *artist, BOOL linked) {
    if (!sheet.lines.count) return nil;
    SGLyricsResult *result = [SGLyricsResult new];
    result.provider = kCredit;
    result.synced = sheet.synced;
    result.wordTimed = sheet.wordTimed;
    result.karaokeLines = sheet.lines;
    result.starts = sheet.starts;
    result.texts = sheet.texts;
    result.title = sheet.titles.firstObject ?: title;
    result.artist = sheet.artists.firstObject ?: artist;
    result.linked = linked;
    return result;
}

SGLyricsResult *SGImportedLRCFor(NSString *trackID, NSString *title, NSString *artist) {
    NSString *linked = linkedName(trackID);
    NSMutableArray<NSString *> *artists = [NSMutableArray array];
    if (SGLocalFileIs(trackID) && !title.length) localNames(trackID, &title, artists);
    else if (artist.length) [artists addObject:artist];
    // A linked file deleted through Files is passed over, and the track is matched as any other.
    SGLyricsResult *own = linked ? resultOf(sheetNamed(linked), title, artists.firstObject, YES) : nil;
    if (own) return own;
    NSString *wanted = folded(title);
    NSMutableArray<NSString *> *foldedArtists = [NSMutableArray arrayWithCapacity:artists.count];
    for (NSString *one in artists) [foldedArtists addObject:folded(one)];
    BOOL pending = NO;
    SGLyricsIndex *index = currentIndex(trackID, [@[wanted] arrayByAddingObjectsFromArray:foldedArtists], &pending);
    // No file yet, and the track is asked for again once the index is built, if it has one (askAgain).
    if (pending) {
        SGLog(@"lrc: %@ asked before the folder was indexed", trackID);
        return nil;
    }
    NSString *spotify = spotifyID(trackID);
    NSString *named = spotify ? index.bySpotifyID[spotify] : nil;
    SGLyricsResult *exact = named ? resultOf(sheetNamed(named), nil, nil, YES) : nil;
    if (exact) return exact;
    NSString *name = matchIn(index, wanted, foldedArtists);
    return name ? resultOf(sheetNamed(name), nil, nil, NO) : nil;
}

SGLyricsAsk SGImportedLRCAsk = ^(SGLyricsQuery *query, void (^done)(SGLyricsResult *result)) {
    done(SGImportedLRCFor(query.trackID, query.title, query.artist));
};

#pragma mark - importing and deleting

static NSError *refusal(NSString *reason) {
    return [NSError errorWithDomain:kErrorDomain code:1 userInfo:@{NSLocalizedDescriptionKey: reason}];
}

static void moveToTop(void) {
    if (!SGLyricsProviderFor(SGImportedLRCKey)) return;
    NSMutableArray<NSString *> *order = [SGLyricsOrder() mutableCopy];
    [order removeObject:SGImportedLRCKey];
    [order insertObject:SGImportedLRCKey atIndex:0];
    SGLyricsSetOrder(order);
}

static NSDictionary<NSString *, NSString *> *indexedIDs(void) {
    os_unfair_lock_lock(&sg_indexLock);
    NSDictionary<NSString *, NSString *> *ids = sg_index.bySpotifyID ?: @{};
    os_unfair_lock_unlock(&sg_indexLock);
    return ids;
}

// After an import or a delete, once the index has it, the Spotify tracks whose own file came or went are asked
// again: the ones linked or unlinked (`touched`, spotify:track: keys), the ones a spotifyId named before or names
// now, and the song playing when the user's file answered it or a file now matches it by name. Other songs a
// file matches by name show it once their kept lyrics go. The notification waits for the index too, so whoever
// asks again on it finds the file.
static void changed(NSArray<NSString *> *touched) {
    NSDictionary<NSString *, NSString *> *before = indexedIDs();
    rebuildIndex(^{
        NSDictionary<NSString *, NSString *> *after = indexedIDs();
        NSMutableSet<NSString *> *tracks = [NSMutableSet set];
        for (NSString *key in touched) {
            NSString *spotify = [key hasPrefix:kTrackPrefix] ? spotifyID(key) : nil;
            if (spotify) [tracks addObject:spotify];
        }
        for (NSString *spotify in [before.allKeys arrayByAddingObjectsFromArray:after.allKeys]) {
            if (![before[spotify] isEqual:after[spotify]]) [tracks addObject:spotify];
        }
        NSString *playing = spotifyID(SGKaraokePlayingTrack());
        if (playing && ![tracks containsObject:playing]) {
            id kept = SGLyricsKeptAnswer(playing);
            BOOL showsOwn = [kept isKindOfClass:SGLyricsResult.class] && [((SGLyricsResult *)kept).provider isEqualToString:kCredit];
            SGLyricsQuery *query = SGLyricsQueryFor(playing);
            if (showsOwn || SGImportedLRCFor(playing, query.title, query.artist)) [tracks addObject:playing];
        }
        for (NSString *spotify in tracks) reask(spotify);
        [NSNotificationCenter.defaultCenter postNotificationName:SGImportedLRCDidChangeNotification object:nil];
    });
}

// The name it came with, "/" made safe, and " (2)", " (3)" and on when one by that name is kept.
static NSString *freeName(NSString *given) {
    NSString *name = [given stringByReplacingOccurrencesOfString:@"/" withString:@"-"];
    NSString *base = name.stringByDeletingPathExtension, *extension = name.pathExtension;
    if (!base.length || [base hasPrefix:@"."]) base = [@"Lyrics" stringByAppendingString:base];
    name = [base stringByAppendingPathExtension:extension];
    for (NSUInteger n = 2; [NSFileManager.defaultManager fileExistsAtPath:[directory() stringByAppendingPathComponent:name]]; n++) {
        name = [[NSString stringWithFormat:@"%@ (%lu)", base, (unsigned long)n] stringByAppendingPathExtension:extension];
    }
    return name;
}

NSString *SGImportLRC(NSURL *url, NSString *uri, NSError **error) {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSError *readError = nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&readError];
    if (scoped) [url stopAccessingSecurityScopedResource];
    static NSRegularExpression *root;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // <tt …> or <tt>, with or without a namespace prefix ("<tt:tt").
        root = [NSRegularExpression regularExpressionWithPattern:@"<(?:[A-Za-z0-9_]+:)?tt[\\s>]" options:0 error:nil];
    });
    BOOL ttml = isTTML(url.lastPathComponent);
    NSString *reason = nil, *text = nil;
    if (!data) reason = readError.localizedDescription ?: @"The file could not be read.";
    else if (!data.length) reason = @"The file is empty.";
    else if (data.length > kMostBytes) reason = @"The file is over 1 MB, too large for lyrics.";
    else {
        text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
            ?: [[NSString alloc] initWithData:data encoding:NSUTF16StringEncoding];
        if (!text) reason = @"The file is not UTF-8 or UTF-16 text.";
        else if (ttml && ![root firstMatchInString:text options:0 range:NSMakeRange(0, text.length)]) reason = @"The file has no <tt> element, so it is not TTML.";
        else if (ttml && !SGTTMLLines(text).count) reason = @"The file has no timed lines.";
        else if (!ttml && ![text containsString:@"]"]) reason = @"The file has no LRC tags or timestamps.";
    }
    if (reason) {
        if (error) *error = refusal(reason);
        return nil;
    }
    BOOL first = SGImportedLRCFiles().count == 0;
    NSString *name = freeName(url.lastPathComponent);
    NSError *writeError = nil;
    [NSFileManager.defaultManager createDirectoryAtPath:directory() withIntermediateDirectories:YES attributes:nil error:&writeError];
    if (![text writeToFile:[directory() stringByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:&writeError]) {
        SGLog(@"lrc: %@ not written: %@", name, writeError);
        if (error) *error = writeError;
        return nil;
    }
    NSString *key = linkKey(uri);
    if (key) {
        NSMutableDictionary *links = [allLinks() mutableCopy];
        links[key] = name;
        storeLinks(links);
    }
    if (first || key) moveToTop();
    SGLog(@"lrc: imported %@%@", name, key ? [@" for " stringByAppendingString:key] : @"");
    // A file linked to the song now stands over a source picked for it before.
    NSString *spotify = spotifyID(key);
    if (spotify) SGLyricsDropChoice(spotify, SGLyricsChosenSource(spotify));
    changed(key ? @[key] : @[]);
    return name;
}

BOOL SGDeleteImportedLRC(NSString *name) {
    if (!name.length || name.pathComponents.count != 1) return NO;
    NSError *error = nil;
    if (![NSFileManager.defaultManager removeItemAtPath:[directory() stringByAppendingPathComponent:name] error:&error]) {
        SGLog(@"lrc: %@ not deleted: %@", name, error);
        return NO;
    }
    NSMutableDictionary *links = [allLinks() mutableCopy];
    NSArray<NSString *> *unlinked = [links allKeysForObject:name];
    [links removeObjectsForKeys:unlinked];
    if (unlinked.count) storeLinks(links);
    changed(unlinked);
    return YES;
}
