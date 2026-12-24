// Checks LocalLyrics.m as the tweak compiles it: an .lrc file imported (the refusals, the name kept, a
// taken name numbered), read into lines (several stamps on a line, the fraction's forms, the offset,
// untimed text), linked to a local file and matched by title and artist, folded, with the sides of an
// "Artist - Title" name worked out from the track. Then .ttml files read by SGTTML.m: Apple's, with its
// head's translation, and AMLL's, with its translation and pronunciation spans kept out of the sung text and
// its metadata naming the song and its Spotify id; and a file linked to a Spotify track. Runs in its own
// home, so nothing of the Mac's is touched. Exits non-zero on the first wrong answer.
#import <UIKit/UIKit.h>
#import "Shared/LocalFiles/LocalFiles.h"
#import "Shared/LocalFiles/LocalLyrics.h"

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

// What LyricsSources.m and KaraokeSource.x give the tweak, here as little as the file needs.
@implementation SGLyricsResult
@end
@implementation SGLyricsQuery
@end
@implementation SGLyricsProvider
@end
static NSArray<NSString *> *sg_order;
NSArray<NSString *> *SGLyricsOrder(void) { return sg_order ?: @[]; }
void SGLyricsSetOrder(NSArray<NSString *> *keys) { sg_order = keys; }
SGLyricsProvider *SGLyricsProviderFor(NSString *key) {
    SGLyricsProvider *provider = [SGLyricsProvider new];
    provider.key = key;
    return provider;
}
void SGLyricsPageLines(NSArray<SGKaraokeLine *> *lines, NSArray<NSNumber *> **starts, NSArray<NSString *> **texts) {
    NSMutableArray *at = [NSMutableArray array], *said = [NSMutableArray array];
    for (SGKaraokeLine *line in lines) {
        [at addObject:@(line.start)];
        [said addObject:SGKaraokeLineText(line)];
    }
    *starts = at;
    *texts = said;
}
SPTPlayerTrack *SGKaraokeTrackFor(NSString *trackID) { return nil; }
static NSString *sg_language;
NSString *SGLyricsTranslationLanguage(void) { return sg_language; }
// The tracks asked for again after an import or a delete, as the engine is told to.
static NSMutableArray<NSString *> *sg_refetched;
void SGKaraokeAskAgain(NSString *trackID) { [sg_refetched addObject:trackID]; }
void SGLyricsRestoreKept(NSString *trackID, id kept) {}
NSNotificationName const SGLyricsSourceChosenNotification = @"harness.sourceChosen";
NSString *SGKaraokePlayingTrack(void) { return nil; }
id SGLyricsKeptAnswer(NSString *trackID) { return nil; }
SGLyricsQuery *SGLyricsQueryFor(NSString *trackID) { return [SGLyricsQuery new]; }
void SGLyricsForgetChoice(NSString *trackID) {}

// The index is built off the main thread and the change is posted after it: every import and delete is waited
// for, as the lyrics engine waits for the notification.
static NSUInteger sg_changes, sg_posted;

static void settle(void) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:5];
    while (sg_posted < sg_changes && until.timeIntervalSinceNow > 0) {
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    CHECK(sg_posted >= sg_changes);
}

static NSString *import(NSURL *url, NSString *uri, NSError **error) {
    NSString *name = SGImportLRC(url, uri, error);
    if (name) sg_changes++;
    settle();
    return name;
}

static BOOL delete(NSString *name) {
    BOOL deleted = SGDeleteImportedLRC(name);
    if (deleted) sg_changes++;
    settle();
    return deleted;
}

static NSURL *fileNamed(NSString *name, NSData *data) {
    NSURL *url = [[NSURL fileURLWithPath:NSHomeDirectory()] URLByAppendingPathComponent:name];   // a home of its own (build.sh)
    [data writeToURL:url atomically:YES];
    return url;
}

static NSURL *lrc(NSString *name, NSString *text) {
    return fileNamed(name, [text dataUsingEncoding:NSUTF8StringEncoding]);
}

int main(void) {
    @autoreleasepool {
        NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        [NSFileManager.defaultManager removeItemAtPath:[documents stringByAppendingPathComponent:@"Vitrine/Lyrics"] error:nil];
        // A link from a settings file made by hand, to a file outside the folder, is no link.
        NSString *crafted = @"spotify:local:A:B:C:1";
        [NSUserDefaults.standardUserDefaults setObject:@{crafted: @"../outside.lrc"} forKey:SGKeyImportedLRCLinks];
        CHECK(!SGImportedLRCLinkedTo(crafted) && !SGDeleteImportedLRC(@"..") && !SGDeleteImportedLRC(@"../outside.lrc"));
        sg_order = @[@"lrclib"];
        sg_refetched = [NSMutableArray array];
        [NSNotificationCenter.defaultCenter addObserverForName:SGImportedLRCDidChangeNotification object:nil queue:nil
                                                    usingBlock:^(NSNotification *note) { sg_posted++; }];
        NSError *error = nil;

        // Refusals: empty, too large, no "]".
        CHECK(!import(lrc(@"empty.lrc", @""), nil, &error) && error);
        CHECK(!import(fileNamed(@"big.lrc", [NSMutableData dataWithLength:1024 * 1024 + 1]), nil, &error) && [error.localizedDescription containsString:@"1 MB"]);
        CHECK(!import(lrc(@"words.lrc", @"just some words"), nil, &error));
        CHECK(SGImportedLRCFiles().count == 0);

        // Several stamps on a line, every fraction form, an offset, a line with no text skipped.
        NSString *sheet = @"﻿[ti:Halo]\n[ar:Beyoncé]\n[offset:+500]\n[00:10.5][01:00:250]Remember\n[00:20.25]those walls\n[00:30]\n[1:05.123]I built\n";
        NSString *name = import(lrc(@"halo.lrc", sheet), nil, &error);
        CHECK([name isEqualToString:@"halo.lrc"]);
        CHECK([SGLyricsOrder().firstObject isEqualToString:SGImportedLRCKey]);   // the first import goes on top
        SGLyricsResult *found = SGImportedLRCFor(@"spotify:track:x", @"HALO", @"beyonce");
        CHECK(found.synced && found.karaokeLines.count == 4);
        NSArray<NSNumber *> *starts = [found.karaokeLines valueForKey:@"start"];
        CHECK([starts isEqualToArray:(@[@10000, @19750, @59750, @64623])]);
        CHECK([SGKaraokeLineText(found.karaokeLines[2]) isEqualToString:@"Remember"]);
        CHECK([found.title isEqualToString:@"Halo"] && [found.provider isEqualToString:@"Imported lyrics"] && !found.linked);
        CHECK(!SGImportedLRCFor(@"spotify:track:x", @"Halo", @"Someone else"));
        CHECK(!SGImportedLRCFor(@"spotify:track:x", nil, @"Beyoncé"));   // never without a title

        CHECK([import(lrc(@"halo.lrc", sheet), nil, &error) isEqualToString:@"halo (2).lrc"]);
        CHECK(delete(@"halo (2).lrc"));

        // "Artist - Title" and "Title – Artist" with no tags: the sides come from the track.
        import(lrc(@"Daft Punk - One More Time.lrc", @"[00:01.00]One more time"), nil, &error);
        import(lrc(@"Around the World – Daft Punk.lrc", @"[00:01.00]Around the world"), nil, &error);
        CHECK(SGImportedLRCFor(@"spotify:track:y", @"one more time!", @"DAFT PUNK"));
        CHECK(SGImportedLRCFor(@"spotify:track:y", @"Around The World", @"Daft Punk"));
        CHECK(!SGImportedLRCFor(@"spotify:track:y", @"One More Time", @"Justice"));
        CHECK(!SGImportedLRCFor(@"spotify:track:y", @"Discovery", @"Daft Punk"));

        // A local file named by its URI; one linked has its file whatever the names say, and keeps it
        // through a rename's lyrics key. Untimed text drops the lines that open with "[".
        NSString *uri = @"spotify:local:Daft+Punk:Discovery:One+More+Time:320";
        CHECK(SGImportedLRCFor(uri, nil, nil));
        NSString *other = @"spotify:local:::Track+01:200";
        CHECK(!SGImportedLRCFor(other, nil, nil));
        sg_order = @[@"lrclib", SGImportedLRCKey];
        NSString *plain = import(lrc(@"notes.lrc", @"[by:me]\nFirst line\n\nSecond line\n[x] dropped"), other, &error);
        CHECK([SGLyricsOrder().firstObject isEqualToString:SGImportedLRCKey]);   // a link goes on top
        CHECK([SGImportedLRCLinkedTo([other stringByAppendingString:@"#123"]) isEqualToString:plain]);
        found = SGImportedLRCFor(other, nil, nil);
        CHECK(found && !found.synced && found.karaokeLines.count == 2 && [found.title isEqualToString:@"Track 01"]);
        CHECK(!import(lrc(@"skip.lrc", @"[00:01]x"), @"spotify:track:z", &error) || !SGImportedLRCLinkedTo(@"spotify:track:z"));

        CHECK(delete(plain));
        CHECK(!SGImportedLRCLinkedTo(other) && !SGImportedLRCFor(other, nil, nil));
        CHECK([[NSUserDefaults.standardUserDefaults dictionaryForKey:SGKeyImportedLRCLinks].allKeys isEqual:@[crafted]]);

        NSString *utf16 = import(fileNamed(@"wide.lrc", [@"[ti:Wide]\n[00:02.00]wide" dataUsingEncoding:NSUTF16StringEncoding]), nil, &error);
        NSString *kept = [NSString stringWithContentsOfFile:[documents stringByAppendingPathComponent:[@"Vitrine/Lyrics" stringByAppendingPathComponent:utf16]]
                                                   encoding:NSUTF8StringEncoding error:nil];
        CHECK([kept hasPrefix:@"[ti:Wide]"]);

        // TTML refused: no <tt> element, or no line the page could show.
        CHECK(!import(lrc(@"page.ttml", @"<html><body>Hi</body></html>"), nil, &error) && error);
        CHECK(!import(lrc(@"bare.ttml", @"<tt xmlns=\"http://www.w3.org/ns/ttml\"><body><div></div></body></tt>"), nil, &error) && error);

        // A file saved as UTF-16 that says so in its declaration: kept as UTF-8, and still read after that.
        NSString *wide = @"<?xml version=\"1.0\" encoding=\"UTF-16\"?><tt xmlns=\"http://www.w3.org/ns/ttml\"><body><div>"
            "<p begin=\"1s\" end=\"2s\">Wide line</p></div></body></tt>";
        NSString *wideName = import(fileNamed(@"wide.ttml", [wide dataUsingEncoding:NSUTF16StringEncoding]), nil, &error);
        CHECK([wideName isEqualToString:@"wide.ttml"]);
        CHECK(SGTTMLLines([NSString stringWithContentsOfFile:[documents stringByAppendingPathComponent:@"Vitrine/Lyrics/wide.ttml"]
                                                    encoding:NSUTF8StringEncoding error:nil]).count == 1);
        CHECK(delete(wideName));

        // Apple's TTML, word timed, its translation in the head; no metadata, so matched by its name.
        NSString *apple = @"<tt xmlns=\"http://www.w3.org/ns/ttml\" xmlns:itunes=\"http://music.apple.com/lyric-ttml-internal\" "
            "xmlns:ttm=\"http://www.w3.org/ns/ttml#metadata\" itunes:timing=\"Word\"><head><metadata>"
            "<iTunesMetadata xmlns=\"http://music.apple.com/lyric-ttml-internal\"><translations><translation xml:lang=\"fr\">"
            "<text for=\"L1\">Bonjour le monde</text></translation></translations></iTunesMetadata></metadata></head>"
            "<body><div><p begin=\"0:10.000\" end=\"0:12.000\" itunes:key=\"L1\" ttm:agent=\"v1\">"
            "<span begin=\"0:10.000\" end=\"0:10.800\">Hello</span> <span begin=\"0:10.800\" end=\"0:12.000\">world</span>"
            "</p></div></body></tt>";
        CHECK([import(lrc(@"Someone - Hello World.ttml", apple), nil, &error) isEqualToString:@"Someone - Hello World.ttml"]);
        CHECK([SGImportedLRCFiles() containsObject:@"Someone - Hello World.ttml"]);
        found = SGImportedLRCFor(@"spotify:track:x", @"hello world", @"SOMEONE");
        CHECK(found.synced && found.wordTimed && !found.linked && found.karaokeLines.count == 1);
        CHECK([SGKaraokeLineText(found.karaokeLines[0]) isEqualToString:@"Hello world"]);
        CHECK([found.karaokeLines[0].translation isEqualToString:@"Bonjour le monde"]);
        CHECK(!SGImportedLRCFor(@"spotify:track:x", @"Hello World", @"Nobody"));
        // Read again in the language asked for once it changes: the head has French only.
        sg_language = @"de";
        CHECK(!SGImportedLRCFor(@"spotify:track:x", @"hello world", @"SOMEONE").karaokeLines[0].translation);
        sg_language = nil;
        CHECK([SGImportedLRCFor(@"spotify:track:x", @"hello world", @"SOMEONE").karaokeLines[0].translation isEqualToString:@"Bonjour le monde"]);

        // AMLL's TTML: the song named in its metadata, a translation and a pronunciation inside the line and the
        // backing, kept out of the sung text, and a line timed by the line alone.
        NSString *amll = @"<tt xmlns=\"http://www.w3.org/ns/ttml\" xmlns:ttm=\"http://www.w3.org/ns/ttml#metadata\" "
            "xmlns:amll=\"http://www.example.com/ns/amll\"><head><metadata><ttm:agent type=\"person\" xml:id=\"v1\"/>"
            "<amll:meta key=\"musicName\" value=\"FENCES\"/><amll:meta key=\"artists\" value=\"Someone Else\"/>"
            "<amll:meta key=\"artists\" value=\"Oblé Reed\"/><amll:meta key=\"spotifyId\" value=\"4uLU6hMCjMI75M1A2tKUQC\"/>"
            "</metadata></head><body><div>"
            "<p begin=\"00:01.000\" end=\"00:03.000\" ttm:agent=\"v1\"><span begin=\"00:01.000\" end=\"00:02.000\">Ich</span> "
            "<span begin=\"00:02.000\" end=\"00:03.000\">bin</span><span ttm:role=\"x-bg\"><span begin=\"00:02.500\" end=\"00:03.000\">(ja)</span>"
            "<span ttm:role=\"x-translation\" xml:lang=\"en\">(yes)</span></span>"
            "<span ttm:role=\"x-translation\" xml:lang=\"en\">I am</span><span ttm:role=\"x-roman\">ikh bin</span></p>"
            "<p begin=\"00:04.000\" end=\"00:06.000\">Zeile ohne Wörter<span ttm:role=\"x-translation\" xml:lang=\"en\">A line without words</span></p>"
            "</div></body></tt>";
        [sg_refetched removeAllObjects];
        NSString *fences = import(lrc(@"fences.ttml", amll), nil, &error);
        CHECK(fences);
        CHECK([sg_refetched isEqualToArray:@[@"4uLU6hMCjMI75M1A2tKUQC"]]);   // the track it names is asked again
        [sg_refetched removeAllObjects];
        found = SGImportedLRCFor(@"spotify:track:x", @"Fences", @"oble reed");
        CHECK(found && !found.linked && found.karaokeLines.count == 2 && [found.title isEqualToString:@"FENCES"]);
        SGKaraokeLine *sung = found.karaokeLines[0], *spoken = found.karaokeLines[1];
        CHECK([SGKaraokeLineText(sung) isEqualToString:@"Ich bin"] && [SGKaraokeLineText(sung.backing) isEqualToString:@"(ja)"]);
        CHECK([sung.translation isEqualToString:@"I am (yes)"]);
        CHECK([SGKaraokeLineText(sung.pronunciation) isEqualToString:@"ikh bin"]);
        CHECK([SGKaraokeLineText(spoken) isEqualToString:@"Zeile ohne Wörter"] && [spoken.translation isEqualToString:@"A line without words"]);
        CHECK(!SGImportedLRCFor(@"spotify:track:x", @"Fences", @"Nobody"));
        // Its spotifyId makes it that track's whatever names are asked with, as a link does.
        found = SGImportedLRCFor(@"4uLU6hMCjMI75M1A2tKUQC", nil, nil);
        CHECK(found.linked && found.karaokeLines.count == 2);
        CHECK([SGImportedLyricsLinkFor(@"spotify:track:4uLU6hMCjMI75M1A2tKUQC") isEqualToString:fences]);
        CHECK(!SGImportedLRCLinkedTo(@"spotify:track:4uLU6hMCjMI75M1A2tKUQC"));

        // A file linked to a Spotify track: that track's, not a local file's link, asked for again at the link and the delete.
        NSString *spotify = @"0VjIjW4GlUZAMYd2vXMi3b";
        NSString *mine = import(lrc(@"mine.lrc", @"[00:05.00]My own words"), [@"spotify:track:" stringByAppendingString:spotify], &error);
        CHECK(mine && [SGImportedLyricsLinkFor(spotify) isEqualToString:mine]);
        CHECK(!SGImportedLRCLinkedTo([@"spotify:track:" stringByAppendingString:spotify]));
        found = SGImportedLRCFor(spotify, @"Blinding Lights", @"The Weeknd");
        CHECK(found.linked && [SGKaraokeLineText(found.karaokeLines[0]) isEqualToString:@"My own words"]);
        CHECK([sg_refetched isEqualToArray:@[spotify]]);
        CHECK(delete(mine));
        CHECK(!SGImportedLyricsLinkFor(spotify) && !SGImportedLRCFor(spotify, @"Blinding Lights", @"The Weeknd"));
        CHECK([sg_refetched isEqualToArray:(@[spotify, spotify])]);
        printf("lrc: all checks passed\n");
    }
    return 0;
}
