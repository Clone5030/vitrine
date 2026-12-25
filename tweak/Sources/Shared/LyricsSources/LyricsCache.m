// The walk's answers kept on disk: one binary plist a track in Caches/Vitrine/Lyrics, so a song played before
// shows its lyrics after a relaunch without a source being asked, and offline. LyricsSources.m decides what is
// saved and when a file is read; this is the files.
//
// A file's modification date is when its lyrics were fetched: lyrics not timed by the word are asked for again
// kFresh later, since a source may have timed them since. Its access date is when they were last read, set
// here on every read because the system does not keep it on its own, and the kKept read last stay. iOS may
// clear Caches when it runs low, which costs a walk again.
//
// A song that no source has lyrics for has a small file in the folder None, so that it is not asked for at every
// launch and never takes the place of saved lyrics. It counts for a week, in the version of the mod that wrote it.
//
// The folder Picked says which source the user picked for a song, with that source's lyrics in it, so they show at once
// and offline too. A source that no longer has the song is asked once more a week later before its pick goes.
//
// The folder Translations has Musixmatch's community translations of a song's lines, in the last language asked for.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "LyricsSources.h"
#import "Shared/Lyrics/Lyrics.h"

static const NSUInteger kKept = 500;
static const NSTimeInterval kFresh = 30 * 24 * 3600;
static const NSUInteger kKeptNone = 1000;
static const NSTimeInterval kFreshNone = 7 * 24 * 3600;

// Another folder, for harness/lyrics-walk/ to keep its files out of the Mac's Caches.
static NSURL *sg_folder;
void SGLyricsCacheUseFolder(NSURL *folder);
void SGLyricsCacheUseFolder(NSURL *folder) { sg_folder = folder; }

static NSURL *folder(void) {
    if (sg_folder) return sg_folder;
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return [[caches URLByAppendingPathComponent:@"Vitrine" isDirectory:YES] URLByAppendingPathComponent:@"Lyrics" isDirectory:YES];
}

static NSURL *noneFolder(void) { return [folder() URLByAppendingPathComponent:@"None" isDirectory:YES]; }

// nil for anything but one of Spotify's ids: a local file is named by its URI, and its names can be edited.
static NSURL *fileIn(NSURL *folder, NSString *trackID) {
    static NSCharacterSet *unsafe;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        unsafe = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"].invertedSet;
    });
    if (!trackID.length || [trackID rangeOfCharacterFromSet:unsafe].location != NSNotFound) return nil;
    return [folder URLByAppendingPathComponent:[trackID stringByAppendingPathExtension:@"plist"]];
}

static NSURL *fileFor(NSString *trackID) { return fileIn(folder(), trackID); }

static NSURL *pickedFolder(void) { return [folder() URLByAppendingPathComponent:@"Picked" isDirectory:YES]; }
static NSURL *translationsFolder(void) { return [folder() URLByAppendingPathComponent:@"Translations" isDirectory:YES]; }

// The plists alone: the lock screen's lyric clips were once written here too, and are not saved lyrics to count or prune.
static NSArray<NSURL *> *files(NSURL *folder) {
    NSArray<NSURL *> *all = [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:@[NSURLContentAccessDateKey, NSURLFileSizeKey]
                                                                          options:NSDirectoryEnumerationSkipsHiddenFiles error:nil] ?: @[];
    return [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSURL *file, NSDictionary *bindings) {
        return [file.pathExtension isEqualToString:@"plist"];
    }]];
}

// Reads and writes one at a time, in the order asked: a read after a save finds it, and a delete lands last.
static dispatch_queue_t queue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("vitrine.lyrics.cache", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

#define kTexts @[@"provider", @"pageProvider", @"title", @"artist", @"album"]

// The Saved lyrics row's value, which its page reads every second while it shows: counted once off the main queue, and
// again after a save or a delete, the old value standing until then. Main queue.
static NSString *sg_summary;
static BOOL sg_counted;

static void changed(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ sg_counted = NO; });
}

// What is known of the starred words, as it stands in a file.
static NSDictionary *wordsOf(SGLyricsResult *result) {
    NSMutableDictionary *words = [NSMutableDictionary dictionary];
    words[@"starsAskAgain"] = result.starsAskAgain;
    if (result.starsAskAgain) words[@"starsMatcher"] = @(SGLyricsMatcherForms);
    if (result.fullLines) words[@"fullLines"] = SGKaraokeLinesPlist(result.fullLines);
    if (result.fullTexts) words[@"fullTexts"] = result.fullTexts;
    return words;
}

static NSDictionary *plistOf(SGLyricsResult *result, NSString *trackID, NSString *order) {
    NSMutableDictionary *plist = [@{@"track": trackID, @"order": order, @"language": SGLyricsTranslationLanguage() ?: @"", @"lines": SGKaraokeLinesPlist(result.givenLines ?: result.karaokeLines),
                                    @"synced": @(result.synced), @"wordTimed": @(result.wordTimed),
                                    @"creditRequired": @(result.creditRequired), @"seconds": @(result.seconds)} mutableCopy];
    for (NSString *key in kTexts) plist[key] = [result valueForKey:key];
    NSArray<NSString *> *texts = result.givenTexts ?: result.texts;
    if (result.agreed) plist[@"agreed"] = @YES;
    if (!result.unspaced) plist[@"spaced"] = @YES;
    plist[@"askAgain"] = result.askAgain;
    if (result.starts.count == texts.count && texts.count) {
        plist[@"starts"] = result.starts;
        plist[@"texts"] = texts;
    }
    [plist addEntriesFromDictionary:wordsOf(result)];
    NSMutableArray *links = [NSMutableArray array];
    for (SGLyricsLink *link in result.creditLinks) {
        if (link.title && link.url) [links addObject:@[link.title, link.url.absoluteString]];
    }
    if (links.count) plist[@"links"] = links;
    return plist;
}

// The array when every value in it is of `kind`: iOS may hand back anything it finds in Caches.
static NSArray *arrayOf(id value, Class kind) {
    if (![value isKindOfClass:NSArray.class]) return nil;
    for (id entry in value) {
        if (![entry isKindOfClass:kind]) return nil;
    }
    return value;
}

// nil for a file that does not read, is another track's (ids differing only by case share a file on the
// Simulator's disk) or was made under another order.
static SGLyricsResult *resultFrom(id plist, NSString *trackID, NSString *order) {
    if (![plist isKindOfClass:NSDictionary.class] || ![trackID isEqual:plist[@"track"]] || ![order isEqual:plist[@"order"]]) return nil;
    SGLyricsResult *result = [SGLyricsResult new];
    result.karaokeLines = SGKaraokeLinesFromPlist(plist[@"lines"]);
    NSArray *starts = arrayOf(plist[@"starts"], NSNumber.class), *texts = arrayOf(plist[@"texts"], NSString.class);
    if (starts.count == texts.count) {
        result.starts = starts;
        result.texts = texts;
    }
    if (!result.karaokeLines.count && !result.texts.count) return nil;
    for (NSString *key in kTexts) {
        if ([plist[key] isKindOfClass:NSString.class]) [result setValue:plist[key] forKey:key];
    }
    for (NSString *key in @[@"synced", @"wordTimed", @"creditRequired", @"seconds", @"agreed"]) {
        if ([plist[key] isKindOfClass:NSNumber.class]) [result setValue:plist[key] forKey:key];
    }
    if ([plist[@"askAgain"] isKindOfClass:NSDate.class]) result.askAgain = plist[@"askAgain"];
    result.unspaced = [result.provider hasSuffix:@"NetEase"] && !plist[@"spaced"];
    NSMutableArray<SGLyricsLink *> *links = [NSMutableArray array];
    for (NSArray *pair in arrayOf(plist[@"links"], NSArray.class)) {
        NSArray<NSString *> *fields = arrayOf(pair, NSString.class);
        NSURL *url = fields.count == 2 ? [NSURL URLWithString:fields[1]] : nil;
        // A file in Caches is not the source's word: only a web link is opened from a credit.
        if (![url.scheme isEqualToString:@"https"] && ![url.scheme isEqualToString:@"http"]) continue;
        SGLyricsLink *link = [SGLyricsLink new];
        link.title = fields[0];
        link.url = url;
        [links addObject:link];
    }
    if (links.count) result.creditLinks = links;
    NSArray<SGKaraokeLine *> *fullLines = SGKaraokeLinesFromPlist(plist[@"fullLines"]);
    NSArray<NSString *> *fullTexts = arrayOf(plist[@"fullTexts"], NSString.class);
    // Filled words of other lines than the file's (a pick made over them) say nothing about its stars.
    BOOL filled = fullLines || fullTexts, fitting = fullLines.count == result.karaokeLines.count && fullTexts.count == result.texts.count;
    if (filled && fitting) {
        result.givenLines = result.karaokeLines;
        result.givenTexts = result.texts;
        result.fullLines = fullLines;
        result.fullTexts = fullTexts;
    }
    // Nor does a date from a matcher that knew fewer forms.
    NSNumber *matcher = plist[@"starsMatcher"];
    BOOL current = [matcher isKindOfClass:NSNumber.class] && matcher.integerValue >= SGLyricsMatcherForms;
    if ((!filled || fitting) && current && [plist[@"starsAskAgain"] isKindOfClass:NSDate.class]) result.starsAskAgain = plist[@"starsAskAgain"];
    return result;
}

// Whether lyrics read from the file are due to be asked for again.
// Files saved while "Any" took the first translation can hold one in a language the iPhone is not set to.
static void dropForeignTranslations(SGLyricsResult *result) {
    SGKaraokeDropForeignTranslations(result.karaokeLines);
    SGKaraokeDropForeignTranslations(result.fullLines);
}

static BOOL expiredIn(NSURL *file, NSDictionary *plist, SGLyricsResult *result, NSString *language) {
    // The lines carry the translation of the language they were fetched in. Expired rather than unread on another, so they
    // still show offline; a file that names none is taken as it is.
    if (plist[@"language"] && ![language isEqual:plist[@"language"]]) return YES;
    // One of two sources that are joined was missing, or one above the lyrics' could not say.
    NSDate *askAgain = plist[@"askAgain"];
    if ([askAgain isKindOfClass:NSDate.class]) return askAgain.timeIntervalSinceNow < 0;
    NSDate *fetched;
    [file getResourceValue:&fetched forKey:NSURLContentModificationDateKey error:nil];
    return SGKaraokeLinesTiming(result.karaokeLines) != SGKaraokeTimingWords && -fetched.timeIntervalSinceNow > kFresh;
}

static id plistIn(NSURL *file) {
    NSData *data = [NSData dataWithContentsOfURL:file];
    return data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
}

static BOOL writePlist(NSDictionary *plist, NSURL *file) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    [NSFileManager.defaultManager createDirectoryAtURL:file.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    return [data writeToURL:file atomically:YES];
}

// A file written again with more in it: when its lyrics were fetched stays.
static void rewritePlist(NSDictionary *plist, NSURL *file) {
    NSDate *fetched;
    [file getResourceValue:&fetched forKey:NSURLContentModificationDateKey error:nil];
    if (!writePlist(plist, file)) return;
    [file setResourceValue:fetched forKey:NSURLContentModificationDateKey error:nil];
    changed();
}

// The names the song was asked for under, when its file says that no source has it and still counts.
static SGLyricsResult *noneIn(NSURL *file, NSString *trackID, NSString *order) {
    NSDictionary *plist = plistIn(file);
    if (![plist isKindOfClass:NSDictionary.class] || ![trackID isEqual:plist[@"track"]] || ![order isEqual:plist[@"order"]]
        || ![@SG_VERSION isEqual:plist[@"version"]]) return nil;
    NSDate *asked;
    [file getResourceValue:&asked forKey:NSURLContentModificationDateKey error:nil];
    if (!asked || fabs(asked.timeIntervalSinceNow) > kFreshNone) return nil;
    if (![@NO isEqual:plist[@"leftToSpotify"]] && SGLyricsSpotifyHas(trackID) != 1) return nil;
    SGLyricsResult *none = [SGLyricsResult new];
    if ([plist[@"title"] isKindOfClass:NSString.class]) none.title = plist[@"title"];
    if ([plist[@"artist"] isKindOfClass:NSString.class]) none.artist = plist[@"artist"];
    if ([plist[@"seconds"] isKindOfClass:NSNumber.class]) none.seconds = [plist[@"seconds"] integerValue];
    [file setResourceValue:[NSDate date] forKey:NSURLContentAccessDateKey error:nil];
    return none;
}

// Deletes the files read longest ago, all but `kept` of them.
static void trim(NSURL *folder, NSUInteger kept) {
    NSArray<NSURL *> *all = files(folder);
    if (all.count <= kept) return;
    NSMutableArray<NSArray *> *dated = [NSMutableArray arrayWithCapacity:all.count];
    for (NSURL *candidate in all) {
        NSDate *d = nil;
        [candidate getResourceValue:&d forKey:NSURLContentAccessDateKey error:nil];
        [dated addObject:@[d ?: NSDate.distantPast, candidate]];
    }
    [dated sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
        return [a[0] compare:b[0]];
    }];
    for (NSUInteger i = 0; i < dated.count - kept; i++) [NSFileManager.defaultManager removeItemAtURL:dated[i][1] error:nil];
}

void SGLyricsCacheRead(NSString *trackID, NSString *order, void (^done)(SGLyricsResult *result, BOOL expired)) {
    NSURL *file = fileFor(trackID);
    if (!file) {
        done(nil, NO);
        return;
    }
    NSString *language = SGLyricsTranslationLanguage() ?: @"";
    dispatch_async(queue(), ^{
        id plist = plistIn(file);
        SGLyricsResult *result = resultFrom(plist, trackID, order);
        if (!language.length) dropForeignTranslations(result);
        BOOL expired = NO;
        if (result) {
            expired = expiredIn(file, plist, result, language);
            [file setResourceValue:[NSDate date] forKey:NSURLContentAccessDateKey error:nil];
        } else {
            result = noneIn(fileIn(noneFolder(), trackID), trackID, order);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (result.fullLines || result.fullTexts) SGLyricsUseWords(trackID, result);
            done(result, expired);
        });
    });
}

void SGLyricsCacheSave(NSString *trackID, NSString *order, SGLyricsResult *result) {
    NSURL *file = fileFor(trackID);
    if (!file) return;
    NSDictionary *plist = plistOf(result, trackID, order);
    // Saves and deletes run in the background, as nothing waits on them; reads keep the QoS of who asks.
    dispatch_async(queue(), dispatch_block_create_with_qos_class(0, QOS_CLASS_UTILITY, 0, ^{
        writePlist(plist, file);
        // The sources have it now, whatever they said before.
        [NSFileManager.defaultManager removeItemAtURL:fileIn(noneFolder(), trackID) error:nil];
        trim(folder(), kKept);
        changed();
    }));
}

void SGLyricsCacheAskLater(NSString *trackID, NSString *order, NSDate *date) {
    NSURL *file = fileFor(trackID);
    if (!file) return;
    dispatch_async(queue(), dispatch_block_create_with_qos_class(0, QOS_CLASS_UTILITY, 0, ^{
        NSDictionary *saved = plistIn(file);
        if (![saved isKindOfClass:NSDictionary.class] || ![trackID isEqual:saved[@"track"]] || ![order isEqual:saved[@"order"]] || !saved[@"askAgain"]) return;
        NSMutableDictionary *plist = [saved mutableCopy];
        plist[@"askAgain"] = date;
        rewritePlist(plist, file);
    }));
}

void SGLyricsCacheSaveNone(NSString *trackID, NSString *order, SGLyricsResult *asked, BOOL leftToSpotify) {
    NSURL *file = fileIn(noneFolder(), trackID);
    if (!file) return;
    NSMutableDictionary *plist = [@{@"track": trackID, @"order": order, @"version": @SG_VERSION, @"seconds": @(asked.seconds),
                                    @"leftToSpotify": @(leftToSpotify)} mutableCopy];
    plist[@"title"] = asked.title;
    plist[@"artist"] = asked.artist;
    dispatch_async(queue(), dispatch_block_create_with_qos_class(0, QOS_CLASS_UTILITY, 0, ^{
        writePlist(plist, file);
        trim(noneFolder(), kKeptNone);
        changed();
    }));
}

// Counts the picks taken off the disk, so a read that was under way does not bring one back.
static _Atomic NSUInteger sg_picksDropped;

void SGLyricsCacheReadPick(NSString *trackID, void (^done)(NSString *source, SGLyricsResult *result, BOOL expired, BOOL missing)) {
    NSURL *file = fileIn(pickedFolder(), trackID);
    if (!file) {
        done(nil, nil, NO, NO);
        return;
    }
    NSString *language = SGLyricsTranslationLanguage() ?: @"";
    NSUInteger dropped = sg_picksDropped;
    dispatch_async(queue(), ^{
        NSDictionary *plist = plistIn(file);
        NSString *source = [plist isKindOfClass:NSDictionary.class] && [trackID isEqual:plist[@"track"]] ? plist[@"order"] : nil;
        if (![source isKindOfClass:NSString.class]) source = nil;
        SGLyricsResult *result = source ? resultFrom(plist, trackID, source) : nil;
        result.picked = YES;
        if (!language.length) dropForeignTranslations(result);
        BOOL expired = result && expiredIn(file, plist, result, language);
        NSDate *missed = source ? plist[@"missed"] : nil;
        BOOL missing = [missed isKindOfClass:NSDate.class] && fabs(missed.timeIntervalSinceNow) < kFreshNone;
        if (source) [file setResourceValue:[NSDate date] forKey:NSURLContentAccessDateKey error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (dropped != sg_picksDropped) {
                SGLyricsCacheReadPick(trackID, done);
                return;
            }
            if (result.fullLines || result.fullTexts) SGLyricsUseWords(trackID, result);
            done(source, result, expired, missing);
        });
    });
}

void SGLyricsCacheSavePick(NSString *trackID, NSString *source, SGLyricsResult *result, SGLyricsResult *asked) {
    NSURL *file = fileIn(pickedFolder(), trackID);
    if (!file) return;
    // The user's own file is on the phone already, and is read again as it is then.
    NSMutableDictionary *plist = result.own ? [@{@"track": trackID, @"order": source} mutableCopy] : [plistOf(result, trackID, source) mutableCopy];
    plist[@"title"] = asked.title;
    plist[@"artist"] = asked.artist;
    plist[@"seconds"] = @(asked.seconds);
    dispatch_async(queue(), dispatch_block_create_with_qos_class(0, QOS_CLASS_UTILITY, 0, ^{
        writePlist(plist, file);
        trim(pickedFolder(), kKept);
        changed();
    }));
}

void SGLyricsCachePickMissed(NSString *trackID, NSString *source) {
    NSURL *file = fileIn(pickedFolder(), trackID);
    if (!file) return;
    dispatch_async(queue(), dispatch_block_create_with_qos_class(0, QOS_CLASS_UTILITY, 0, ^{
        NSDictionary *plist = plistIn(file);
        if (![plist isKindOfClass:NSDictionary.class] || ![source isEqual:plist[@"order"]]) return;
        NSDate *missed = plist[@"missed"];
        if (![missed isKindOfClass:NSDate.class]) {
            NSMutableDictionary *noted = [plist mutableCopy];
            noted[@"missed"] = [NSDate date];
            rewritePlist(noted, file);
        } else if (fabs(missed.timeIntervalSinceNow) >= kFreshNone) {
            [NSFileManager.defaultManager removeItemAtURL:file error:nil];
            changed();
        }
    }));
}

void SGLyricsCacheDropPick(NSString *trackID) {
    NSURL *file = fileIn(pickedFolder(), trackID);
    sg_picksDropped++;
    if (file) dispatch_async(queue(), ^{ if ([NSFileManager.defaultManager removeItemAtURL:file error:nil]) changed(); });
}

void SGLyricsCacheReadTranslations(NSString *trackID, NSString *language, void (^done)(NSDictionary<NSString *, NSString *> *byLine, BOOL expired)) {
    NSURL *file = fileIn(translationsFolder(), trackID);
    if (!file) {
        done(nil, NO);
        return;
    }
    dispatch_async(queue(), ^{
        NSDictionary *plist = plistIn(file), *byLine = nil;
        if ([plist isKindOfClass:NSDictionary.class] && [trackID isEqual:plist[@"track"]] && [language isEqual:plist[@"language"]]
            && [plist[@"byLine"] isKindOfClass:NSDictionary.class] && arrayOf([plist[@"byLine"] allValues], NSString.class)) byLine = plist[@"byLine"];
        NSDate *asked;
        [file getResourceValue:&asked forKey:NSURLContentModificationDateKey error:nil];
        BOOL expired = byLine && fabs(asked.timeIntervalSinceNow) > (byLine.count ? kFresh : kFreshNone);
        if (byLine) [file setResourceValue:[NSDate date] forKey:NSURLContentAccessDateKey error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{ done(byLine, expired); });
    });
}

void SGLyricsCacheSaveTranslations(NSString *trackID, NSString *language, NSDictionary<NSString *, NSString *> *byLine) {
    NSURL *file = fileIn(translationsFolder(), trackID);
    if (!file) return;
    NSDictionary *plist = @{@"track": trackID, @"language": language, @"byLine": byLine};
    dispatch_async(queue(), dispatch_block_create_with_qos_class(0, QOS_CLASS_UTILITY, 0, ^{
        writePlist(plist, file);
        trim(translationsFolder(), kKept);
        changed();
    }));
}

static NSArray<NSString *> *textsOf(NSArray<SGKaraokeLine *> *lines) {
    NSMutableArray<NSString *> *texts = [NSMutableArray arrayWithCapacity:lines.count];
    for (SGKaraokeLine *line in lines) [texts addObject:SGKaraokeLineText(line)];
    return texts;
}

// The lines with the translations the file's own have, which the lines read can have been shown without.
static NSArray<NSDictionary *> *keepingTranslations(NSArray<SGKaraokeLine *> *lines, NSArray<NSDictionary *> *saved) {
    NSMutableArray<NSDictionary *> *into = [NSMutableArray array];
    [SGKaraokeLinesPlist(lines) enumerateObjectsUsingBlock:^(NSDictionary *line, NSUInteger i, BOOL *stop) {
        NSMutableDictionary *kept = [line mutableCopy];
        kept[@"tr"] = saved[i][@"tr"];
        kept[@"tm"] = saved[i][@"tm"];
        [into addObject:kept];
    }];
    return into;
}

void SGLyricsCacheSaveWords(NSString *trackID, SGLyricsResult *result) {
    if (!fileFor(trackID)) return;
    NSURL *file = fileFor(trackID), *picked = fileIn(pickedFolder(), trackID);
    NSArray<NSString *> *given = textsOf(result.givenLines ?: result.karaokeLines);
    NSDictionary *words = wordsOf(result);
    dispatch_async(queue(), dispatch_block_create_with_qos_class(0, QOS_CLASS_UTILITY, 0, ^{
        for (NSURL *each in @[file, picked]) {
            NSDictionary *saved = plistIn(each);
            // No file for lyrics that are not saved (untimed text found while a request failed), and other lyrics in the
            // order's file than in the pick's.
            if (![saved isKindOfClass:NSDictionary.class] || ![textsOf(SGKaraokeLinesFromPlist(saved[@"lines"])) isEqualToArray:given]) continue;
            NSMutableDictionary *plist = [saved mutableCopy];
            [plist addEntriesFromDictionary:words];
            rewritePlist(plist, each);
        }
    }));
}

void SGLyricsCacheSaveSpaces(NSString *trackID, NSArray<SGKaraokeLine *> *lines, SGLyricsResult *result) {
    if (!fileFor(trackID)) return;
    NSURL *file = fileFor(trackID), *picked = fileIn(pickedFolder(), trackID);
    NSArray<NSString *> *given = textsOf(lines), *texts = result.givenTexts ?: result.texts, *fullTexts = result.fullTexts;
    NSArray<SGKaraokeLine *> *spaced = result.givenLines ?: result.karaokeLines, *full = result.fullLines;
    NSArray<NSNumber *> *starts = result.starts;
    BOOL done = !result.unspaced;
    dispatch_async(queue(), dispatch_block_create_with_qos_class(0, QOS_CLASS_UTILITY, 0, ^{
        for (NSURL *each in @[file, picked]) {
            NSDictionary *saved = plistIn(each);
            if (![saved isKindOfClass:NSDictionary.class] || ![textsOf(SGKaraokeLinesFromPlist(saved[@"lines"])) isEqualToArray:given]) continue;
            NSMutableDictionary *plist = [saved mutableCopy];
            plist[@"lines"] = keepingTranslations(spaced, saved[@"lines"]);
            if (full && [arrayOf(saved[@"fullLines"], NSDictionary.class) count] == full.count) plist[@"fullLines"] = keepingTranslations(full, saved[@"fullLines"]);
            if (starts.count && starts.count == texts.count) {
                plist[@"starts"] = starts;
                plist[@"texts"] = texts;
            }
            if (saved[@"fullTexts"] && fullTexts) plist[@"fullTexts"] = fullTexts;
            if (done) plist[@"spaced"] = @YES;
            rewritePlist(plist, each);
        }
    }));
}

void SGLyricsCacheCutLines(NSString *trackID, NSArray<SGKaraokeLine *> *lines, NSRange range, SGLyricsResult *result) {
    if (!fileFor(trackID)) return;
    NSURL *file = fileFor(trackID), *picked = fileIn(pickedFolder(), trackID);
    NSArray<NSString *> *given = textsOf(lines), *texts = result.givenTexts ?: result.texts, *fullTexts = result.fullTexts;
    NSArray<NSNumber *> *starts = result.starts;
    dispatch_async(queue(), dispatch_block_create_with_qos_class(0, QOS_CLASS_UTILITY, 0, ^{
        for (NSURL *each in @[file, picked]) {
            NSDictionary *saved = plistIn(each);
            if (![saved isKindOfClass:NSDictionary.class] || ![textsOf(SGKaraokeLinesFromPlist(saved[@"lines"])) isEqualToArray:given]) continue;
            // The file's own lines, which can have a translation the ones read were shown without.
            NSMutableDictionary *plist = [saved mutableCopy];
            for (NSString *key in @[@"lines", @"fullLines"]) {
                if ([arrayOf(saved[key], NSDictionary.class) count] == given.count) plist[key] = [saved[key] subarrayWithRange:range];
            }
            if (starts.count && starts.count == texts.count) {
                plist[@"starts"] = starts;
                plist[@"texts"] = texts;
            }
            if (saved[@"fullTexts"]) plist[@"fullTexts"] = fullTexts;
            rewritePlist(plist, each);
        }
    }));
}

void SGLyricsCacheSaveClean(NSString *trackID, NSArray<SGKaraokeLine *> *lines, SGLyricsResult *result) {
    NSURL *file = fileFor(trackID);
    if (!file) return;
    NSArray<NSString *> *given = textsOf(lines), *texts = result.texts;
    NSArray<SGKaraokeLine *> *clean = result.karaokeLines;
    NSArray<NSNumber *> *starts = result.starts;
    dispatch_async(queue(), dispatch_block_create_with_qos_class(0, QOS_CLASS_UTILITY, 0, ^{
        NSDictionary *saved = plistIn(file);
        if (![saved isKindOfClass:NSDictionary.class] || ![textsOf(SGKaraokeLinesFromPlist(saved[@"lines"])) isEqualToArray:given]) return;
        NSMutableDictionary *plist = [saved mutableCopy];
        plist[@"lines"] = keepingTranslations(clean, saved[@"lines"]);
        if (starts.count && starts.count == texts.count) {
            plist[@"starts"] = starts;
            plist[@"texts"] = texts;
        }
        [plist removeObjectsForKeys:@[@"fullLines", @"fullTexts", @"starsAskAgain", @"starsMatcher"]];
        rewritePlist(plist, file);
    }));
}

void SGLyricsCacheDelete(NSString *trackID) {
    NSURL *url = trackID ? fileFor(trackID) : folder();
    if (!url) return;
    sg_picksDropped++;
    dispatch_async(queue(), dispatch_block_create_with_qos_class(0, QOS_CLASS_UTILITY, 0, ^{
        [NSFileManager.defaultManager removeItemAtURL:url error:nil];
        for (NSURL *each in trackID ? @[noneFolder(), pickedFolder(), translationsFolder()] : @[]) {
            [NSFileManager.defaultManager removeItemAtURL:fileIn(each, trackID) error:nil];
        }
        changed();
    }));
}

void SGLyricsCacheDropNone(NSString *trackID) {
    NSURL *file = fileIn(noneFolder(), trackID);
    if (file) dispatch_async(queue(), ^{ if ([NSFileManager.defaultManager removeItemAtURL:file error:nil]) changed(); });
}

// The songs with lyrics are counted; the size is of every file the row deletes.
static NSString *count(void) {
    NSArray<NSURL *> *lyrics = [files(folder()) arrayByAddingObjectsFromArray:files(pickedFolder())];
    NSArray<NSURL *> *all = [[lyrics arrayByAddingObjectsFromArray:files(noneFolder())] arrayByAddingObjectsFromArray:files(translationsFolder())];
    if (!all.count) return @"None";
    NSSet<NSString *> *songs = [NSSet setWithArray:[lyrics valueForKey:@"lastPathComponent"]];
    long long bytes = 0;
    for (NSURL *file in all) {
        NSNumber *size;
        [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        bytes += size.longLongValue;
    }
    return [NSString stringWithFormat:@"%lu · %@", (unsigned long)songs.count,
            [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile]];
}

static NSString *summary(void) {
    if (!sg_counted) {
        sg_counted = YES;
        dispatch_async(queue(), ^{
            NSString *counted = count();
            dispatch_async(dispatch_get_main_queue(), ^{ sg_summary = counted; });
        });
    }
    return sg_summary ?: @"";
}

SGModRow *SGSavedLyricsRow(void) {
    SGModRow *row = SGStatActionRow(@"Delete saved lyrics", @"Songs played before show their lyrics without asking a source",
                           ^NSString *{ return summary(); }, ^{
        if ([summary() isEqualToString:@"None"]) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Delete saved lyrics?")
            message:SGL(@"Songs played before ask the sources for their lyrics again, and the sources you picked for songs are forgotten.") preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            SGLyricsCacheDelete(nil);
            SGLyricsForgetChoices();
            SGLog(@"lyrics: saved lyrics deleted");
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    });
    return SGWithStyle(SGFormerly(row, @"Saved lyrics"), SGActionStyleErase);
}
