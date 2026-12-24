// Translations kept on disk, whichever way they were made: one small JSON file a song and language in
// Caches/Vitrine/Translations, each line's text to its translation under "lines" with who made it ("by",
// "model") and when ("made", seconds since 1970), so a song comes back translated after
// a relaunch and lyrics from another source still find their lines. Past kMostBytes the oldest files go; iOS may
// clear Caches when it runs low, which costs a translation again.
#import <objc/runtime.h>
#import <stdatomic.h>
#import "Core/SGCore.h"
#import "Core/SGFileName.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Lyrics/Lyrics.h"
#import "LyricsTranslation.h"

// A song takes about 6 KB, and up to three times that in scripts of more bytes a letter: playlists of thousands of songs fit.
static const long long kMostBytes = 64LL << 20;

static NSURL *folder(void) {
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return [[caches URLByAppendingPathComponent:@"Vitrine" isDirectory:YES] URLByAppendingPathComponent:@"Translations" isDirectory:YES];
}

static NSURL *fileFor(NSString *track, NSString *language) {
    static NSCharacterSet *unsafe;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        unsafe = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-"].invertedSet;
    });
    NSString *tag = [[language componentsSeparatedByCharactersInSet:unsafe] componentsJoinedByString:@"_"];
    return [folder() URLByAppendingPathComponent:SGFileNameFor(track, [NSString stringWithFormat:@".%@.json", tag], SGFileNameBytes)];
}

static NSArray<NSURL *> *files(NSURL *directory) {
    return [NSFileManager.defaultManager contentsOfDirectoryAtURL:directory includingPropertiesForKeys:@[NSURLContentModificationDateKey, NSURLFileSizeKey]
                                                          options:NSDirectoryEnumerationSkipsHiddenFiles error:nil] ?: @[];
}

static long long bytesOf(NSArray<NSURL *> *all) {
    long long bytes = 0;
    for (NSURL *file in all) {
        NSNumber *size = nil;
        [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        bytes += size.longLongValue;
    }
    return bytes;
}

long long SGLyricsKeepNewestFiles(NSURL *directory, long long most) {
    NSArray<NSURL *> *all = files(directory);
    long long bytes = bytesOf(all);
    NSMutableArray<NSArray *> *dated = [NSMutableArray arrayWithCapacity:all.count];
    for (NSURL *file in all) {
        NSDate *changed = nil;
        [file getResourceValue:&changed forKey:NSURLContentModificationDateKey error:nil];
        [dated addObject:@[changed ?: NSDate.distantPast, file]];
    }
    [dated sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
    for (NSArray *each in dated) {
        if (bytes <= most) break;
        long long size = bytesOf(@[each[1]]);
        if ([NSFileManager.defaultManager removeItemAtURL:each[1] error:nil]) bytes -= size;
    }
    return bytes;
}

NSDictionary<NSString *, NSString *> *SGSavedTranslationLines(id json, SGTranslationSource **source) {
    if (![json isKindOfClass:NSDictionary.class]) return nil;
    id lines = json[@"lines"];
    if (![lines isKindOfClass:NSDictionary.class]) {
        *source = [SGTranslationSource by:nil model:nil made:nil];   // saved before sources were kept
        return json;
    }
    id by = json[@"by"], model = json[@"model"], made = json[@"made"];
    *source = [SGTranslationSource by:[by isKindOfClass:NSString.class] ? by : nil model:[model isKindOfClass:NSString.class] ? model : nil
                                 made:[made isKindOfClass:NSNumber.class] ? [NSDate dateWithTimeIntervalSince1970:[made doubleValue]] : nil];
    return lines;
}

SGTranslationSource *SGLyricsSyncSavedTranslation(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines) {
    if (!track.length || !language.length || !lines.count) return nil;
    NSData *data = [NSData dataWithContentsOfURL:fileFor(track, language)];
    SGTranslationSource *source = nil;
    NSDictionary *saved = SGSavedTranslationLines(data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil, &source);
    BOOL shown = NO;
    for (SGKaraokeLine *line in lines) {
        id translation = saved[SGKaraokeLineText(line) ?: @""] ?: saved[line.givenText ?: @""];
        BOOL has = [translation isKindOfClass:NSString.class] && [translation length];
        if (line.translationMade && !has) {
            line.translation = nil;
            line.translationMade = NO;
        } else if (has && (line.translationMade || !line.translation.length)) {
            line.translation = translation;
            line.translationMade = YES;
        }
        shown |= line.translationMade;
    }
    // A file none of these lines matched (lyrics from another source) made nothing that shows.
    return shown ? source : nil;
}

// Counts the saved files deleted, and for each track the ones written, so lines synced before one of them are
// synced again. A save counts for its own track alone: a playlist translated song by song does not make the
// playing song's file be read again at every one. Main thread.
static NSUInteger sg_filesChanged;
static NSMutableDictionary<NSString *, NSNumber *> *sg_savedFor;

static NSUInteger changesFor(NSString *track) {
    return sg_filesChanged + (track ? sg_savedFor[track].unsignedIntegerValue : 0);
}
// Saves asked and not yet on disk. A sync while one is out would read the file without the lines just translated,
// and take their translations off.
static atomic_uint sg_saving;
static char kSyncedKey;

void SGLyricsSyncSavedTranslationOnce(NSString *track, NSArray<SGKaraokeLine *> *lines) {
    // The lines are Karaoke's, kept and changed on main only.
    if (!lines.count || !NSThread.isMainThread || atomic_load(&sg_saving)) return;
    NSArray *synced = objc_getAssociatedObject(lines, &kSyncedKey);
    NSString *language = SGLyricsTranslationTarget();
    NSUInteger changes = changesFor(track);
    if ([synced.lastObject unsignedIntegerValue] == changes && [synced.firstObject isEqual:language]) return;
    objc_setAssociatedObject(lines, &kSyncedKey, @[language, @(changes)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SGLyricsSyncSavedTranslation(track, language, lines);
}

// One at a time, in the order asked: a song is saved after every batch, and an older write must not land last.
// Nothing waits on a write, so the queue runs in the background.
static dispatch_queue_t writes(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("vitrine.translations", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    });
    return queue;
}

static NSString *sg_summary;
// The size of the saved files together, counted once and then kept up by each save. Negative: not counted. On writes() only.
static long long sg_keptBytes = -1;

SGTranslationSource *SGLyricsSaveTranslation(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines, SGTranslationSource *source,
                                             void (^saved)(BOOL written)) {
    if (!track.length || !language.length) return nil;
    NSMutableDictionary<NSString *, NSString *> *made = [NSMutableDictionary dictionary];
    for (SGKaraokeLine *line in lines) {
        NSString *text = SGKaraokeLineText(line);
        if (text.length && line.translation.length) made[text] = line.translation;
        // Under the starred text too, so the switch for censored words takes no translation away.
        if (line.givenText.length && line.translation.length) made[line.givenText] = line.translation;
    }
    if (!made.count) return nil;
    // The source of the last translation asked: a song finished by a second translator names the second.
    NSDate *now = [NSDate date];
    NSMutableDictionary *file = [@{@"lines": made, @"made": @(floor(now.timeIntervalSince1970))} mutableCopy];
    if (source.by) file[@"by"] = source.by;
    if (source.model) file[@"model"] = source.model;
    atomic_fetch_add(&sg_saving, 1);
    dispatch_async(writes(), ^{
        NSData *data = [NSJSONSerialization dataWithJSONObject:file options:0 error:nil];
        NSURL *url = fileFor(track, language);
        NSNumber *before = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:nil][NSFileSize];
        [NSFileManager.defaultManager createDirectoryAtURL:folder() withIntermediateDirectories:YES attributes:nil error:nil];
        NSError *error = nil;
        BOOL written = [data writeToURL:url options:NSDataWritingAtomic error:&error];
        if (!written) SGLog(@"translation: %@ in %@ not saved: %@", track, language, SGErrorCode(error));
        atomic_fetch_sub(&sg_saving, 1);
        dispatch_async(dispatch_get_main_queue(), ^{
            // A failed one is no file to read again: that would take the translation off the lines that show it.
            if (written) {
                if (!sg_savedFor) sg_savedFor = [NSMutableDictionary dictionary];
                sg_savedFor[track] = @(sg_savedFor[track].unsignedIntegerValue + 1);
                sg_summary = nil;
            }
            if (saved) saved(written);
        });
        if (sg_keptBytes < 0) sg_keptBytes = bytesOf(files(folder()));
        else if (written) sg_keptBytes += (long long)data.length - before.longLongValue;
        if (sg_keptBytes <= kMostBytes) return;
        // Down to nine tenths, so the dates are read once in thousands of saves and not at each.
        sg_keptBytes = SGLyricsKeepNewestFiles(folder(), kMostBytes / 10 * 9);
        dispatch_async(dispatch_get_main_queue(), ^{ sg_summary = nil; });
    });
    return [SGTranslationSource by:source.by model:source.model made:now];
}

BOOL SGLyricsHasSavedTranslation(NSString *track, NSString *language) {
    if (!track.length || !language.length) return NO;
    return [NSFileManager.defaultManager fileExistsAtPath:fileFor(track, language).path];
}

// After any write still queued, so it cannot bring a file back.
static void deleteQueued(NSURL *url, NSString *what) {
    dispatch_async(writes(), ^{
        [NSFileManager.defaultManager removeItemAtURL:url error:nil];
        sg_keptBytes = -1;
        dispatch_async(dispatch_get_main_queue(), ^{
            sg_filesChanged++;
            sg_summary = nil;
            SGLog(@"translation: %@ deleted", what);
            [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsTranslationsDidChangeNotification object:nil];
        });
    });
}

void SGLyricsDeleteSavedTranslation(NSString *track, NSString *language) {
    if (!track.length || !language.length) return;
    SGLyricsForgetAITranslation(track, language);
    deleteQueued(fileFor(track, language), [NSString stringWithFormat:@"%@ in %@", track, language]);
}

void SGLyricsWhenTranslationsSaved(void (^done)(void)) {
    dispatch_async(writes(), ^{ dispatch_async(dispatch_get_main_queue(), done); });
}

static NSString *summary(void) {
    if (sg_summary) return sg_summary;
    NSArray<NSURL *> *all = files(folder());
    if (!all.count) return sg_summary = @"None";
    return sg_summary = [NSString stringWithFormat:@"%lu · %@", (unsigned long)all.count,
            [NSByteCountFormatter stringFromByteCount:bytesOf(all) countStyle:NSByteCountFormatterCountStyleFile]];
}

SGModRow *SGSavedTranslationsRow(void) {
    SGModRow *row = SGStatActionRow(@"Delete saved translations", @"Songs translated on this iPhone or by an AI translator come back translated",
                           ^NSString *{ return summary(); }, ^{
        if (!files(folder()).count) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Delete saved translations?")
            message:SGL(@"Songs translated before are translated again the next time you ask.") preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            SGLyricsForgetAITranslation(nil, nil);
            deleteQueued(folder(), @"saved translations");
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    });
    return SGWithStyle(SGFormerly(row, @"Saved translations"), SGActionStyleErase);
}
