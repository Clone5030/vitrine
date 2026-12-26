// Checks what Vitrine DJ picks (SGDJSets.m) and the Spotify messages it reads and edits (SGDJMessages.m).
#import "Shared/AdBlock/Protobuf.h"
#import "queue.h"
#import "match.h"
#import "order.h"
#import "phrases.h"
#import "talk.h"
#import "memory.h"
#import "learn.h"
#import "Shared/ListeningStats/SGPlayLog.h"
#import "Shared/VitrineDJ/SGDJMessages.h"
#import "Shared/VitrineDJ/SGDJRequest.h"
#import "Shared/VitrineDJ/SGDJLines.h"
#import "Shared/VitrineDJ/SGDJSeason.h"
#import "Shared/VitrineDJ/SGDJSets.h"
#import "Shared/VitrineDJ/SGDJTaste.h"
#import "Shared/SpotifyMetadata/SGExtendedMetadata.h"
NSString *SGLyricsRomanised(NSString *text, BOOL japanese) { return nil; }   // SongMatch.m's, for titles in another script

// SongMatch.m's ranking of catalog songs, which nothing here calls, asks for it.

static int sFailed;   // with those of queue.m and talk.m
#define CHECK(ok, ...) do { BOOL ok_ = (ok); if (!ok_) sFailed++; printf("%s  ", ok_ ? "ok  " : "FAIL"); printf(__VA_ARGS__); printf("\n"); } while (0)

static NSArray<NSString *> *songs(NSString *name, int count) {
    NSMutableArray *uris = [NSMutableArray array];
    for (int i = 0; i < count; i++) [uris addObject:[NSString stringWithFormat:@"spotify:track:%@%d", name, i]];
    return uris;
}

static SGDJSource *source(NSString *uri, SGDJKind kind) {
    SGDJSource *s = [SGDJSource source:uri kind:kind];
    s.tracks = songs(uri, 20);
    return s;
}

// A mix Spotify lists for everyone, `known` of its `count` songs by the artist "liked".
static SGDJSource *unproven(NSString *uri, NSUInteger known, NSUInteger count) {
    SGDJSource *s = source(uri, SGDJKindMix);
    s.tracks = songs(uri, (int)count);
    NSMutableArray *artists = [NSMutableArray array];
    for (NSUInteger i = 0; i < count; i++) [artists addObject:i < known ? @"liked" : @"other"];
    s.artists = artists;
    s.unproven = YES;
    return s;
}

// Where the set of the Mix turn comes from, chance taking the first source each time, as nextSet in VitrineDJ.x goes about it.
static NSString *mixTurn(NSMutableArray<SGDJSource *> *sources, BOOL complete, NSUInteger *looks) {
    SGDJSource *next;
    *looks = 0;
    for (SGDJSource *s in sources) s.missed = NO;
    while ((next = SGDJNextSource(sources, 4, nil, nil, ^{ return 0.0; })) && next.unproven) SGDJJudge(next, sources, complete, ++*looks);
    return next.uri;
}

static NSData *playRequest(NSString *context, NSString *prompt) {
    NSMutableArray *fields = [NSMutableArray arrayWithObject:SGPBBytes(2, SGPBSerialize(@[SGPBString(3, context)]))];
    if (prompt) {
        NSData *body = SGPBSerialize(@[SGPBString(1, prompt), SGPBVarint(2, 3)]);
        [fields addObject:SGPBBytes(7, SGPBSerialize(@[SGPBString(1, @"prompt"), SGPBString(3, [body base64EncodedStringWithOptions:0])]))];
    }
    return SGPBSerialize(fields);
}

static NSData *libraryRequest(NSArray<SGPBField *> *header) {
    return SGPBSerialize(@[SGPBBytes(1, SGPBSerialize([@[SGPBVarint(12, 200)] arrayByAddingObjectsFromArray:header]))]);
}

static SGPBField *filters(const char *bytes) {
    return SGPBBytes(14, SGPBSerialize(@[SGPBBytes(1, [NSData dataWithBytes:bytes length:strlen(bytes)])]));
}

static SGPBField *entity(NSString *name, NSString *uri, BOOL pinned) {
    NSMutableArray *info = [NSMutableArray arrayWithArray:@[SGPBString(2, name), SGPBString(3, uri)]];
    if (pinned) [info addObject:SGPBVarint(7, 1)];
    return SGPBBytes(2, SGPBSerialize(@[SGPBBytes(1, SGPBSerialize(info))]));
}

static NSData *library(NSArray<SGPBField *> *entities, uint64_t total) {
    NSArray *header = total ? @[SGPBVarint(17, total)] : @[];
    return SGPBSerialize([[@[SGPBBytes(1, SGPBSerialize(header))] arrayByAddingObjectsFromArray:entities] arrayByAddingObject:SGPBVarint(98, 200)]);
}

// "total: name, name" as the answer reads.
static NSString *told(NSData *answer) {
    NSMutableArray *names = [NSMutableArray array];
    uint64_t total = 0;
    for (SGPBField *field in SGPBParse(answer)) {
        if (field.number == 1) total = SGPBFirst(SGPBParse(field.payload), 17).varint;
        if (field.number == 2) [names addObject:SGPBText(SGPBFirst(SGPBParse(SGPBFirst(SGPBParse(field.payload), 1).payload), 2))];
    }
    return [NSString stringWithFormat:@"%llu: %@", total, [names componentsJoinedByString:@", "]];
}

static NSArray<SGDJFound *> *foundFrom(NSArray<NSDictionary *> *saved) {
    NSMutableArray *all = [NSMutableArray array];
    for (NSDictionary *one in saved) {
        SGDJFound *found = [SGDJFound new];
        [found setValuesForKeysWithDictionary:one];
        [all addObject:found];
    }
    return all;
}

// All that Spotify's search answered for a recorded request.
static NSArray<SGDJFound *> *everything(NSDictionary *one) {
    NSArray *all = [foundFrom(one[@"found"]) arrayByAddingObjectsFromArray:foundFrom(one[@"mixes"])];
    for (NSDictionary *search in one[@"searched"]) all = [all arrayByAddingObjectsFromArray:everything(search)];
    return all;
}

static NSString *listNames(SGDJChoice *choice, NSArray<SGDJFound *> *all) {
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *uri in choice.sources) for (SGDJFound *one in all) if ([one.uri isEqualToString:uri]) { [names addObject:one.name]; break; }
    return [names componentsJoinedByString:@" / "];
}

// A recorded request as VitrineDJ.x hears it, with what Apple's model read in it if that was recorded too.
static SGDJHearing *hearing(NSDictionary *one, SGDJRequest *request) {
    SGDJHearing *made = [SGDJHearing new];
    made.request = request;
    made.found = foundFrom(one[@"found"]);
    made.mixes = foundFrom(one[@"mixes"]);
    made.names = one[@"names"];
    NSString *named = SGDJNameSaid(made.names, one[@"ask"]);
    if (named) made.artist = SGDJArtistNamed(named, foundFrom(one[@"artists"][named]));
    NSMutableArray *searched = [NSMutableArray array];
    for (NSDictionary *search in one[@"searched"]) {
        SGDJRequest *other = [SGDJRequest new];
        other.words = search[@"ask"];
        [searched addObject:hearing(search, other)];
    }
    made.searched = searched;
    return made;
}

static SGDJChoice *chosen(NSDictionary *one, SGDJRequest *request) { return SGDJBest(hearing(one, request), NSSet.set); }

// What the DJ makes of a request, as one line: "artist Drake", "playlists Work Mix / Chill Work Mix".
static NSString *heard(NSDictionary *one, SGDJRequest *request) {
    NSArray<SGDJFound *> *found = foundFrom(one[@"found"]);
    if (request.kind) return [NSString stringWithFormat:@"kind %@", request.kind];
    if (request.playing) return @"like the song that plays";
    SGDJChoice *titled = request.title && !request.words ? SGDJTitled(request.title, found) : nil;
    if (titled) return [@"song " stringByAppendingString:titled.name];
    if (request.title && !request.words) return [@"without " stringByAppendingString:request.without];
    if (!request.words) return @"anything";
    SGDJChoice *choice = chosen(one, request);
    if (!choice) return @"nothing";
    NSString *what = @[@"playlists", @"artist", @"like", @"song", @"album"][(NSUInteger)choice.heard];
    NSString *line = [NSString stringWithFormat:@"%@ %@", what, choice.lists ? listNames(choice, everything(one)) : choice.name];
    return request.words && request.without ? [line stringByAppendingFormat:@" without %@", request.without] : line;
}

@interface Queued : NSObject <SGDJQueued>
@property (nonatomic, copy) NSString *UID, *provider;
@property (nonatomic, strong) id URI;
@property (nonatomic, strong) NSDictionary *metadata;
@end
@implementation Queued
@end

// What a model on a Mac answered (2026-12-24), names changed, and answers made up to be wrong.
static void writing(void) {
    NSString *line = @"Here are some of your most played songs. First up, {song} by {artist}.";
    NSDictionary *names = @{@"song": @"Blue Lamp", @"artist": @"The Paper Kites Club", @"decade": @"90"};
    NSString *(^of)(NSString *) = ^(NSString *answer) { return SGDJWritten(answer, line, names, @"en"); };
    CHECK([of(@"Hey there, let’s dive into a few of your favorite tracks—first up, **Blue Lamp** by **The Paper Kites Club**.") isEqualToString:@"Hey there, let’s dive into a few of your favorite tracks—first up, {song} by {artist}."], "an AI's words are used, with the names in their places");
    CHECK([of(@"\"Your favorites again.\n\nWe open with “Blue Lamp” by the Paper Kites Club!\"") isEqualToString:@"Your favorites again. We open with {song} by {artist}!"], "without quotation marks and lines");
    CHECK(!of(@"Some of your favorites are on the way.") && !of(@"First up, Blue Lamps by The Paper Kites Club.") && !of(@"Here is Blue Lamp."), "not when a name is missing or changed");
    CHECK(!of(@"Your own mix, starting with Blue Lamp by The Paper Kites Club."), "nor when it is called a mix");
    CHECK(!of(@"Blue Lamp by The Paper Kites Club, and then Red Door by Marta Quill.") && !of(@"Blue Lamp by The Paper Kites Club, and \"summer rain\".") && !of(@"Blue Lamp by The Paper Kites Club, from 1998."), "nor with another song, title or year in it");
    CHECK(!of([@"Blue Lamp by The Paper Kites Club. " stringByPaddingToLength:400 withString:@"And so on it goes. " startingAtIndex:0]) && !of(@"") && !of(@"{song} Blue Lamp by The Paper Kites Club"), "nor when it is long, empty or holds a place");
    CHECK([SGDJWritten(@"Zuerst Blue Lamp von The Paper Kites Club, deine meistgespielten Lieder.", @"Als Erstes {song} von {artist}.", names, @"de") hasPrefix:@"Zuerst {song} von {artist}"], "German nouns have capitals");
    CHECK([SGDJWritten(@"最初は青いランプ、雨の会の曲です。", @"最初は{artist}の{song}です。", @{@"song": @"青いランプ", @"artist": @"雨の会"}, @"ja") isEqualToString:@"最初は{song}、{artist}の曲です。"], "and names in a language without spaces are found");
    CHECK([SGDJWritten(@"Here we go: Hello by Hello.", @"{song} by {artist}.", @{@"song": @"Hello", @"artist": @"Hello"}, @"en") containsString:@"{song}"], "also a song named as its artist");
    NSDictionary *french = @{@"song": @"La Lampe", @"artist": @"Angèle", @"decade": @"90"};
    NSString *(^inFrench)(NSString *) = ^(NSString *answer) { return SGDJWritten(answer, @"Voici {song} de {artist}.", french, @"fr"); };
    CHECK([inFrench(@"On écoute un titre d'Angèle : « La Lampe ».") isEqualToString:@"On écoute un titre d'{artist} : {song}."], "an apostrophe before a name stays, French quotation marks do not");
    CHECK([inFrench(@"Voici d’abord ‘La Lampe’ d’Angèle.") isEqualToString:@"Voici d’abord {song} d’{artist}."], "nor single ones");
    CHECK([SGDJWritten(@"Back to the 90s with Blue Lamp by The Paper Kites Club.", @"From the {decade}s: {song} by {artist}.", names, @"en") isEqualToString:@"Back to the {decade}s with {song} by {artist}."]
        && !SGDJWritten(@"Back to 1990 with Blue Lamp by The Paper Kites Club.", @"From the {decade}s: {song} by {artist}.", names, @"en"), "a decade is found with its ending, and not in a year");
    CHECK([SGDJWritingAsked(@"X", @"French") containsString:@"in French"] && [SGDJWritingAsked(@"X", @"French") hasSuffix:@": X"], "it is asked in the listener's language");
}

static void playlists(void) {
    NSArray<SGPBField *> *change = SGPBParse(SGPBFirst(SGPBParse(SGDJPlaylistRequest(@"A set", @[@"spotify:track:a", @"spotify:track:b"])), 2).payload);
    NSMutableArray *songs = [NSMutableArray array];
    for (SGPBField *field in change) if (field.number == 7) [songs addObject:SGPBText(field)];
    CHECK(([SGPBText(SGPBFirst(change, 1)) isEqualToString:@"create"] && [SGPBText(SGPBFirst(change, 2)) isEqualToString:@"start"] && [SGPBText(SGPBFirst(change, 4)) isEqualToString:@"A set"] && SGPBFirst(change, 5).varint == 1 &&
          [songs isEqual:@[@"spotify:track:a", @"spotify:track:b"]]), "a playlist is asked for with its name and its songs in order");
    NSData *(^answer)(uint64_t) = ^(uint64_t worked) { return SGPBSerialize(@[SGPBBytes(2, SGPBSerialize(@[SGPBVarint(1, worked), SGPBString(2, @"spotify:playlist:x")]))]); };
    CHECK(SGDJPlaylistMade(answer(1)) && !SGDJPlaylistMade(answer(0)) && !SGDJPlaylistMade(NSData.data) && !SGDJPlaylistMade(nil) && !SGDJPlaylistMade((NSData *)NSNull.null), "and only an answer that says so counts as made");
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc > 2 && !strcmp(argv[1], "words")) {   // what is asked of Spotify's search for each line of a file
            for (NSString *line in [[NSString stringWithContentsOfFile:@(argv[2]) encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"]) {
                if (!line.length) continue;
                SGDJRequest *r = SGDJRead(line);
                printf("%s\t%s\t%s\t%s\t%s%s%s%s\n", line.UTF8String, (r.words ?: r.title).UTF8String ?: "", r.words ? SGDJMixWords(r.words).UTF8String : "", r.without.UTF8String ?: "", r.like ? "like " : "", r.artist ? "artist " : "", r.change ? "change " : "", r.kind ? [NSString stringWithFormat:@"kind%@", r.kind].UTF8String : "");
            }
            return 0;
        }
        if (argc > 2 && !strcmp(argv[1], "heard")) {   // what is made of recorded answers
            for (NSDictionary *one in [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[2])] options:0 error:nil]) {
                SGDJRequest *request = SGDJRead(one[@"ask"]);
                SGDJChoice *choice = chosen(one, request);
                printf("%s\t%s\t%s%s\n", [one[@"ask"] UTF8String], heard(one, request).UTF8String, choice.first ? [choice.first stringByAppendingString:@" "].UTF8String : "",
                       [choice.sources componentsJoinedByString:@" "].UTF8String ?: "");
            }
            return 0;
        }
        double (^first)(void) = ^{ return 0.0; };
        double (^last)(void) = ^{ return 0.999999; };

        NSArray *all = @[source(@"day", SGDJKindNow), source(@"repeat", SGDJKindFamiliar), source(@"rewind", SGDJKindFamiliar),
                         source(@"weekly", SGDJKindNew), source(@"mix", SGDJKindMix), source(@"hits", SGDJKindPopular), source(@"radio", SGDJKindRadio)];
        NSMutableArray *order = [NSMutableArray array];
        NSString *before;
        for (NSUInteger set = 0; set < 10; set++) {
            before = SGDJNextSource(all, set, before, nil, first).uri;
            [order addObject:before];
        }
        CHECK([[order componentsJoinedByString:@" "] isEqualToString:@"day repeat radio weekly mix repeat radio weekly mix hits"], "the kinds take turns: %s", [order componentsJoinedByString:@" "].UTF8String);
        CHECK([SGDJNextSource(all, 1, @"repeat", nil, first).uri isEqualToString:@"rewind"], "the last set's source is not taken again");
        CHECK([SGDJNextSource(@[all[1]], 0, @"repeat", nil, first).uri isEqualToString:@"repeat"], "unless it is the only one");
        [all[0] setSpent:YES];
        CHECK([SGDJNextSource(all, 0, nil, nil, first).uri isEqualToString:@"repeat"], "a spent kind is passed over");
        CHECK(!SGDJNextSource(@[all[0]], 0, nil, nil, first), "nothing when all are spent");
        CHECK([SGDJNextSource(all, 1, nil, @{@"repeat": @3, @"rewind": @-3}, ^{ return 0.9; }).uri isEqualToString:@"repeat"] &&
              [SGDJNextSource(all, 1, nil, nil, ^{ return 0.9; }).uri isEqualToString:@"rewind"], "taste weighs the choice");

        // Of ten lists for a mood, two that fit now.
        NSMutableArray *moods = [NSMutableArray array];
        for (int i = 0; i < 10; i++) {
            SGDJSource *mood = source([NSString stringWithFormat:@"mood%d", i], SGDJKindMix);
            mood.share = 0.1;
            mood.fits = i < 2;
            [moods addObject:mood];
        }
        [moods addObject:source(@"daily", SGDJKindMix)];
        double fitting = SGDJFitting(moods);
        NSUInteger fitted = 0;
        for (int i = 0; i < 4000; i++) fitted += [SGDJNextSource(moods, 4, nil, @{@"mood0": @(fitting), @"mood1": @(fitting)}, ^{ return drand48(); }) fits];
        CHECK(fitted > 1850 && fitted < 2150, "lists that fit the moment get half of the turns: %lu of 4000", (unsigned long)fitted);
        for (SGDJSource *mood in moods) mood.fits = NO;
        CHECK(!SGDJFitting(moods), "and without one nothing changes");
        [moods[0] setFits:YES];
        [moods[5] setLeaning:1];
        CHECK(!SGDJFitting(moods), "nor when the listener said what they want more of");
        // Holiday music: the days, who gets it, and how often.
        double (^on)(NSInteger, NSInteger, NSInteger) = ^(NSInteger month, NSInteger day, NSInteger hour) {
            NSDateComponents *date = [NSDateComponents new];
            date.year = 2026; date.month = month; date.day = day; date.hour = hour; date.timeZone = [NSTimeZone timeZoneWithName:@"America/New_York"];
            return [[NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian] dateFromComponents:date].timeIntervalSince1970;
        };
        SGDJAbout (^season)(NSInteger, NSInteger, NSInteger) = ^(NSInteger month, NSInteger day, NSInteger hour) { return SGDJSeasonAt(on(month, day, hour), [NSTimeZone timeZoneWithName:@"America/New_York"]); };
        CHECK(!season(11, 30, 23) && season(12, 1, 0) == SGDJAboutChristmas && season(12, 26, 23) == SGDJAboutChristmas && !season(12, 27, 0), "Christmas music is for the 1st to the 26th of December, where the listener is");
        CHECK(!season(10, 23, 23) && season(10, 24, 0) == SGDJAboutHalloween && season(10, 31, 23) == SGDJAboutHalloween && !season(11, 1, 0) && !season(7, 4, 12), "and Halloween's for the last week of October");
        BOOL asks = YES;
        for (NSString *words in @[@"Christmas music", @"holiday songs", @"música de Navidad", @"Weihnachtslieder", @"chansons de Noël", @"クリスマスソング", @"villancicos", @"kolędy", @"Święta Bożego Narodzenia", @"musica natalizia", @"Kerstmuziek", @"play some noel music", @"캐럴", @"圣诞歌"]) asks &= SGDJAsksForSeason(words, SGDJAboutChristmas);
        CHECK(asks && !SGDJAsksForSeason(@"holiday road trip", SGDJAboutChristmas) && !SGDJAsksForSeason(nil, SGDJAboutChristmas) && !SGDJAsksForSeason(@"Christmas music", SGDJAboutHalloween) && !SGDJAsksForSeason(@"Christmas music", SGDJAboutNothing) && SGDJAsksForSeason(@"Halloween party", SGDJAboutHalloween), "a request for it is known in more than one language");
        for (NSString *words in @[@"Halloweenmuziek", @"ハロウィン", @"할로윈", @"万圣节", @"Хэллоуин"]) asks &= SGDJAsksForSeason(words, SGDJAboutHalloween);
        for (NSString *words in @[@"Natalie Cole", @"play Natalia Lafourcade", @"Noel Gallagher", @"Kerstin Ott", @"stop playing Christmas music", @"don't play Christmas songs"]) asks &= !SGDJAsksForSeason(words, SGDJAboutChristmas);
        CHECK(asks, "and an artist's name, or a wish for none, is no such request");
        int64_t eve = (int64_t)on(12, 24, 12);
        NSArray *carols = @[@[@"spotify:track:c1", @"spotify:track:c2"], @[@"spotify:track:c3"]];
        SGPlay *(^heardAt_)(NSString *, int64_t) = ^(NSString *uri, int64_t end) { SGPlay *one = [SGPlay new]; one.uri = uri; one.end = end; one.ms = 200000; return one; };
        NSArray *twice_ = @[heardAt_(@"spotify:track:c1", eve - 100), heardAt_(@"spotify:track:c3", eve - 900), heardAt_(@"spotify:track:x", eve - 50), heardAt_(@"spotify:track:c2", eve - 40 * 86400)];
        CHECK(!SGDJPlaysSeason(twice_, carols, eve) && SGDJPlaysSeason([twice_ arrayByAddingObject:heardAt_(@"spotify:track:c1", eve - 5000)], carols, eve), "it plays by itself once the listener played three such songs in 30 days");
        CHECK([SGDJEditorial(@[@"spotify:playlist:622", @"spotify:playlist:37i9dQZF1DX1", @"spotify:playlist:37i9dQZF1EI2", @"spotify:playlist:37i9dQZF1DW3", @"spotify:playlist:37i9dQZF1DX4", @"spotify:playlist:37i9dQZF1DX5"]) isEqual:(@[@"spotify:playlist:37i9dQZF1DX1", @"spotify:playlist:37i9dQZF1DW3", @"spotify:playlist:37i9dQZF1DX4"])], "from three of the playlists that Spotify's editors make");
        SGDJSource *carol = source(@"carols", SGDJKindHoliday), *winter = source(@"winter", SGDJKindHoliday);
        NSArray *festive = [all arrayByAddingObjectsFromArray:@[carol, winter]];
        NSUInteger merry = 0, row_ = 0;
        NSString *previous;
        srand48(7);
        for (NSUInteger set = 0; set < 5000; set++) {
            SGDJSource *next = SGDJNextSource(festive, set, previous, nil, ^{ return drand48(); });
            merry += next.kind == SGDJKindHoliday;
            row_ += next.kind == SGDJKindHoliday && [@[@"carols", @"winter"] containsObject:previous ?: @""];
            previous = next.uri;
        }
        CHECK(merry > 850 && merry < 1150 && !row_, "about one set of five is of the season, never two in a row (%lu of 5000)", (unsigned long)merry);
        NSTimeZone *there = [NSTimeZone timeZoneWithName:@"America/New_York"];
        CHECK(!SGDJYearAt(on(11, 24, 23), there) && SGDJYearAt(on(11, 25, 0), there) == 2026 && SGDJYearAt(on(12, 31, 23), there) == 2026 && SGDJYearAt(on(1, 1, 0), there) == 2025 && SGDJYearAt(on(1, 31, 23), there) == 2025 && !SGDJYearAt(on(2, 1, 0), there),
              "the year is looked back on from the 25th of November to the end of January");
        NSDictionary *names_ = @{@"RapCaviar Presents: Best Hip-Hop Songs of 2026": @"Hip-Hop", @"Editors' Picks: Best Rock & Alt Songs of 2026": @"Rock", @"State of Jazz Presents: Best Jazz of 2026": @"Jazz", @"Kickass Metal presents Best Heavy Songs of 2026": @"Metal",
                                 @"Best R&B Songs of 2026": @"R&B", @"Editors' Picks: Best Songs of 2026": @"", @"Fresh Finds Rock Best of 2026": @"", @"Best of Frequency 2026": @"", @"Top Tracks of 2026 USA": @"", @"Editors' Picks: Best Albums of 2026": @"", @"TOP POP 2026": @""};
        BOOL reads = !SGDJBestOf(nil);
        for (NSString *name in names_) reads &= [SGDJBestOf(name) ?: @[@"", @"2026"] isEqual:(@[names_[name], @"2026"])];
        CHECK(reads, "the genre is read from the names that Spotify's editors gave their lists of 2026, and from no others");
        NSArray *heard_ = @[@{@"pop": @0.9, @"dance": @0.5}, @{@"pop": @0.6, @"rap": @0.9, @"calm": @1}, @{@"hip hop": @0.8}, @{@"trap": @0.8}, @{@"dance pop": @0.7}, @{@"jazz": @0.9}, @{@"calm": @0.9}, @{}, @{}, @{}];
        CHECK([SGDJGenresOf(heard_) isEqual:(@[@"Hip-Hop", @"Pop"])] && [SGDJGenresOf(@[]) isEqual:@[]], "the genres are those of a fifth of the songs or more");
        BOOL told_ = YES;
        NSDictionary *kinds_ = @{@"trap latino": @"Latin", @"pop rap": @"Hip-Hop", @"uk drill": @"Hip-Hop", @"indie rock": @"Indie", @"dance pop": @"Pop", @"deep house": @"Dance", @"heavy metal": @"Metal", @"r&b": @"R&B", @"alternative rock": @"Rock", @"folk rock": @"Rock", @"punk rock": @"Rock", @"soul": @"", @"k-pop": @"", @"calm": @"", @"synthpop": @""};
        for (NSString *word in kinds_) told_ &= [SGDJGenresOf(@[@{word: @0.5}]).firstObject ?: @"" isEqual:kinds_[word]];
        CHECK(told_, "by the words that Spotify's metadata has for them");
        CHECK([SGDJGenresOf(@[@{@"soul": @0.9, @"r&b": @0.8}]) isEqual:@[@"R&B"]] && [SGDJGenresOf(@[@{@"folk": @0.9, @"indie": @0.8}]) isEqual:@[@"Indie"]], "a genre without a list is passed over for the next one of the song");
        SGDJSource *bestOf = source(@"best", SGDJKindYear);
        bestOf.name = @"RapCaviar Presents: Best Hip-Hop Songs of 2026";
        NSMutableDictionary *said_ = [NSMutableDictionary dictionary];
        SGDJSource *over = [SGDJSource source:SGDJStation(@"spotify:album:a") kind:SGDJKindRadio];
        over.seed = @"spotify:album:a"; over.seedName = @"The Album"; over.cause = SGDJCauseEnded;
        NSMutableDictionary *ended = [NSMutableDictionary dictionary];
        CHECK(SGDJFactsOf(over, NO, @"spotify:track:a", nil, 2026, ended) == SGDJFactEnded && [SGDJFilled(SGDJReason(over, NO, ended), ended) isEqual:@"More like The Album"], "a set after an album that is over says which one that was");
        CHECK(SGDJFactsOf(bestOf, NO, @"spotify:track:a", nil, 2026, said_) == SGDJFactBest && [SGDJFilled(SGDJReason(bestOf, NO, said_), said_) isEqual:@"The best Hip-Hop songs of 2026"], "a set of them says what it is");
        NSUInteger bests = 0, both_ = 0;
        previous = nil;
        for (NSUInteger set = 0; set < 5000; set++) {
            SGDJSource *next = SGDJNextSource([festive arrayByAddingObject:bestOf], set, previous, nil, ^{ return drand48(); });
            bests += next == bestOf;
            both_ += next == bestOf && [previous isEqual:bestOf.uri];
            previous = next.uri;
        }
        CHECK(bests > 400 && bests < 700 && !both_, "with holiday music too, about one set of ten is of the year (%lu of 5000)", (unsigned long)bests);
        double (^always)(void) = ^{ return 0.0; };
        CHECK(SGDJNextSource(festive, 0, nil, nil, always).kind == SGDJKindHoliday && SGDJNextSource(festive, 0, @"carols", nil, always).kind != SGDJKindHoliday, "by chance, so not always at the same place in a session");
        carol.held = winter.held = YES;
        CHECK(SGDJNextSource(festive, 1, nil, nil, always).kind != SGDJKindHoliday, "none after \"Less like this\"");
        carol.held = winter.held = NO;
        __block int turn_ = 0;
        CHECK(SGDJNextSource(festive, 1, nil, @{SGDJKindSubject(SGDJKindHoliday): @0.3}, ^{ return turn_++ ? 0.0 : 0.9; }).kind != SGDJKindHoliday, "and fewer when the listener skips them");

        [all[0] setSpent:NO];
        [all[0] setMissed:YES];
        CHECK([SGDJNextSource(all, 0, nil, nil, first).uri isEqualToString:@"repeat"] && !SGDJNextSource(@[all[0]], 0, @"day", nil, first), "one that did not load is passed over");

        // Mixes Spotify lists whether or not the listener likes them. The familiar songs are by "liked" and "loved".
        SGDJSource *repeat = source(@"repeat", SGDJKindFamiliar), *dailyMix = source(@"daily", SGDJKindMix), *sixties = unproven(@"60s", 5, 50), *pop = unproven(@"pop", 30, 50);
        repeat.artists = @[@"liked", @"loved", @"liked"];
        NSUInteger looks = 0;
        NSMutableArray<SGDJSource *> *some = [NSMutableArray arrayWithArray:@[repeat, sixties, pop, dailyMix]];
        NSString *turn = mixTurn(some, YES, &looks);
        CHECK([turn isEqualToString:@"pop"] && ![some containsObject:sixties], "a 60s mix with 5 of 50 songs by a known artist is left out, and one with 30 plays: %s", turn.UTF8String);
        turn = mixTurn(some, YES, &looks);
        CHECK([turn isEqualToString:@"pop"] && !looks, "which is looked at once");
        CHECK(SGDJKnownSongs(sixties, @[repeat]) == 5 && SGDJKnownSongs(sixties, @[pop]) == 0, "only familiar sources say which artists are known");
        some = [NSMutableArray arrayWithArray:@[repeat, unproven(@"below", SGDJKnownPercent - 1, 100), unproven(@"enough", SGDJKnownPercent, 100)]];
        turn = mixTurn(some, YES, &looks);
        CHECK([turn isEqualToString:@"enough"] && some.count == 2, "%d songs of 100 are enough and %d are not", SGDJKnownPercent, SGDJKnownPercent - 1);
        turn = mixTurn([NSMutableArray arrayWithArray:@[dailyMix, pop]], YES, &looks);
        CHECK([turn isEqualToString:@"daily"] && !looks, "a Daily Mix plays without a look");
        // A new account, or one whose artists could not be read.
        SGDJSource *silent = source(@"repeat", SGDJKindFamiliar);
        some = [NSMutableArray arrayWithArray:@[silent, unproven(@"60s", 5, 50), unproven(@"pop", 30, 50), dailyMix]];
        turn = mixTurn(some, YES, &looks);
        CHECK([turn isEqualToString:@"daily"] && looks == 1 && some.count == 4, "no artist known: a Daily Mix plays, and the others wait: %s", turn.UTF8String);
        silent.artists = repeat.artists;
        turn = mixTurn(some, YES, &looks);
        CHECK([turn isEqualToString:@"pop"], "until the artists are known: %s", turn.UTF8String);
        some = [NSMutableArray arrayWithArray:@[repeat, unproven(@"60s", 5, 50), dailyMix]];
        turn = mixTurn(some, NO, &looks);
        CHECK([turn isEqualToString:@"daily"] && some.count == 3, "too few songs by some of the listener's artists leaves no mix out for good: %s", turn.UTF8String);
        some = [NSMutableArray arrayWithArray:@[repeat, source(@"rewind", SGDJKindFamiliar), unproven(@"60s", 5, 50), dailyMix]];
        turn = mixTurn(some, YES, &looks);
        CHECK([turn isEqualToString:@"daily"] && some.count == 4, "nor when one familiar source could not be read: %s", turn.UTF8String);
        turn = mixTurn([NSMutableArray arrayWithArray:@[repeat, unproven(@"pop", 30, 50), dailyMix]], NO, &looks);
        CHECK([turn isEqualToString:@"pop"], "enough songs by some of them are enough");
        SGDJSource *unread = unproven(@"unread", 0, 50);
        unread.artists = nil;
        some = [NSMutableArray arrayWithArray:@[repeat, unread, dailyMix]];
        turn = mixTurn(some, YES, &looks);
        CHECK([turn isEqualToString:@"daily"] && some.count == 3, "a mix whose own artists could not be read waits: %s", turn.UTF8String);
        some = [NSMutableArray arrayWithObject:repeat];
        for (int i = 0; i < 100; i++) [some addObject:unproven([NSString stringWithFormat:@"no%d", i], 0, 50)];
        turn = mixTurn(some, YES, &looks);
        CHECK([turn isEqualToString:@"repeat"] && looks == SGDJLooks && some.count == 101 - SGDJLooks, "with 100 mixes that do not fit, the turn goes to the next kind after %d: %s after %lu", SGDJLooks, turn.UTF8String, (unsigned long)looks);
        [some addObject:dailyMix];
        turn = mixTurn(some, YES, &looks);
        CHECK([turn isEqualToString:@"daily"] && some.count == 102 - 2 * SGDJLooks, "or to a Daily Mix, and the next set looks at others: %s", turn.UTF8String);

        SGDJSource *mix = all[4];
        NSArray *set = SGDJPickSongs(mix, NSSet.set, 5, last);
        CHECK(set.count == 5 && [NSSet setWithArray:set].count == 5, "five songs are five different songs");
        CHECK(![[NSSet setWithArray:SGDJPickSongs(mix, [NSSet setWithArray:set], 5, last)] intersectsSet:[NSSet setWithArray:set]], "songs played lately stay out");
        CHECK(SGDJPickSongs(mix, [NSSet setWithArray:songs(@"mix", 17)], 5, first).count == 3, "three songs left make a set");
        // How long a set is. Chance draws the shortest length, then the longest.
        NSDictionary *(^lasting)(NSUInteger, double) = ^(NSUInteger count, double seconds) {
            NSMutableDictionary *all = [NSMutableDictionary dictionary];
            for (NSString *song in songs(@"mix", count)) all[song] = @(seconds);
            return all;
        };
        struct { NSUInteger picked; double seconds; BOOL asked; NSUInteger least, most; const char *what; } lengths[] = {
            {7, 220, NO, 4, 5, "songs of 3:40"}, {7, 130, NO, 6, 7, "short songs of 2:10"}, {7, 100, NO, 7, 7, "very short songs"}, {7, 420, NO, 4, 4, "songs of 7 minutes"}, {3, 420, NO, 3, 3, "three songs left"},
            {7, 0, NO, 4, 6, "songs whose length is not known"}, {12, 220, YES, 8, 11, "a request, songs of 3:40"}, {12, 130, YES, 12, 12, "a request, short songs"}, {12, 420, YES, 8, 8, "a request, songs of 7 minutes"},
            {12, 0, YES, 9, 11, "a request, no length known"}, {5, 220, YES, 5, 5, "a request with five songs left"},
        };
        for (NSUInteger i = 0; i < sizeof lengths / sizeof lengths[0]; i++) {
            NSArray *picked = songs(@"mix", lengths[i].picked);
            NSDictionary *known = lengths[i].seconds ? lasting(lengths[i].picked, lengths[i].seconds) : @{};
            NSArray *fewest = SGDJSetOf(picked, known, lengths[i].asked, first), *most = SGDJSetOf(picked, known, lengths[i].asked, last);
            CHECK(fewest.count == lengths[i].least && most.count == lengths[i].most && [most isEqual:[picked subarrayWithRange:NSMakeRange(0, most.count)]], "%s: %lu to %lu songs, from the front", lengths[i].what, (unsigned long)fewest.count, (unsigned long)most.count);
        }
        NSArray *turns = SGDJTurns(@[@[@"a", @"b", @"c", @"d"], @[], @[@"e", @"a"]]);
        CHECK([[turns componentsJoinedByString:@" "] isEqualToString:@"a e b c d"] && !SGDJTurns(@[]).count, "the playlists of a request take turns from their top");
        CHECK(SGDJPickSongs(mix, [NSSet setWithArray:songs(@"mix", 18)], 5, first).count == 0, "two do not");

        // The DJ's songs in the queue: "m:1:a" is one of session m:1, the listener's are single letters.
        NSArray *(^queue)(NSString *) = ^(NSString *uids) {
            NSMutableArray *all = [NSMutableArray array];
            for (NSString *uid in uids.length ? [uids componentsSeparatedByString:@" "] : @[]) { Queued *song = [Queued new]; song.UID = uid; [all addObject:song]; }
            return all;
        };
        NSString *(^after)(NSString *, NSString *, NSString *, NSString *) = ^(NSString *next, NSString *added, NSString *context, NSString *waiting) {
            return [[SGDJQueue(queue(next), queue(added), @"m:", context, [NSSet setWithArray:[waiting componentsSeparatedByString:@" "]], [NSSet setWithObject:@"m:1:p"]) valueForKey:@"UID"] componentsJoinedByString:@" "];
        };
        CHECK([SGDJWaiting(queue(@"n m:1:c x y"), @"m:", nil) isEqual:([NSSet setWithObjects:@"x", @"y", nil])] && SGDJWaiting(queue(@"x y"), @"m:", nil).count == 2, "what the listener queued before the DJ is behind its songs");
        CHECK([after(@"x y m:1:b m:1:c", @"", @"m:1", @"x y") isEqualToString:@"m:1:b m:1:c x y"], "the first set comes before the listener's queue");
        CHECK([after(@"m:1:c x y", @"m:1:d m:1:e", @"m:1", @"x y") isEqualToString:@"m:1:c m:1:d m:1:e x y"], "so does a later one");
        CHECK([after(@"n m:1:c x y", @"m:1:d", @"m:1", @"x y") isEqualToString:@"n m:1:c m:1:d x y"], "a song queued while the DJ plays keeps its place");
        CHECK([after(@"m:1:c x m:1:d y", @"", nil, @"x y") isEqualToString:@"x y"], "the DJ's songs go when something else plays, and the queue is as before");
        CHECK([after(@"m:1:c x m:1:p m:1:c", @"m:1:d", @"m:1", @"x") isEqualToString:@"m:1:c m:1:d x"], "songs of the session that another device put in again go");
        CHECK(SGDJLeft(queue(@"q m:1:c m:1:p m:1:c m:1:d m:2:a x"), @"m:1", [NSSet setWithObject:@"m:1:p"]) == 2, "nor are they counted as songs to come");
        CHECK([SGDJWaiting(queue(@"n m:1:c x m:1:c"), @"m:", nil) isEqual:[NSSet setWithObject:@"x"]], "nor do they hide the listener's queue");
        CHECK([after(@"m:1:c m:2:a x", @"", @"m:2", @"x") isEqualToString:@"m:2:a x"], "those of an earlier session go at the next start");

        // What the DJ says.
        for (NSArray *one in @[@[@(SGDJAboutDecade), @"2000s Mix", @"2000"], @[@(SGDJAboutDecade), @"60s Mix", @"60"], @[@(SGDJAboutDecade), @"20s Mix", @""], @[@(SGDJAboutDecade), @"Mix 2000er", @""],
                               @[@(SGDJAboutGenre), @"Hip Hop Mix", @"Hip Hop"], @[@(SGDJAboutGenre), @"R&B Mix", @"R&B"], @[@(SGDJAboutGenre), @"Mix de rock", @""], @[@(SGDJAboutGenre), @"Rock-Mix", @""],
                               @[@(SGDJAboutArtist), @"Daft Punk Mix", @"Daft Punk"], @[@(SGDJAboutArtist), @"Mix", @""], @[@(SGDJAboutArtist), @"Mix Master Mike Mix", @""],
                               @[@(SGDJAboutMood), @"Calm Morning Mix", @"Calm Morning"], @[@(SGDJAboutMood), @"Walking Mix", @"Walking"], @[@(SGDJAboutMood), @"Songs to Sing in the Car Mix", @""],
                               @[@(SGDJAboutDaily), @"Daily Mix 1", @""], @[@(SGDJAboutDaily), @"Daily Mix", @""], @[@(SGDJAboutNothing), @"Mega Hit Mix", @""]]) {
            NSString *topic = SGDJTopic([one[0] integerValue], one[1]) ?: @"";
            CHECK([topic isEqualToString:one[2]], "%s is about: %s", [one[1] UTF8String], topic.length ? topic.UTF8String : "nothing that can be told");
        }
        NSMutableArray<SGPlay *> *plays = [NSMutableArray array];
        void (^played)(NSString *, NSString *, int, int) = ^(NSString *uri, NSString *artist, int times, int daysAgo) {
            for (int i = 0; i < times; i++) { SGPlay *play = [SGPlay new]; play.uri = uri; play.artist = artist; play.end = 100 * 86400 - daysAgo * 86400 - i; [plays addObject:play]; }
        };
        played(@"spotify:track:a", @"Often", 2, 1); played(@"spotify:track:b", @"Often", 1, 3); played(@"spotify:track:c", @"Twice", 2, 1); played(@"spotify:track:d", @"Before", 5, 8); played(@"spotify:track:e", @"", 3, 1);
        NSSet *listened = SGDJListened(plays, 100 * 86400);
        // Three plays by the DJ and three by the listener, and one song that both played.
        NSMutableArray<SGPlay *> *byDJ = [NSMutableArray array], *log = [NSMutableArray array];
        SGPlay *(^play)(NSString *, NSString *, int64_t, int64_t) = ^(NSString *uri, NSString *artist, int64_t end, int64_t ms) {
            SGPlay *one = [SGPlay new]; one.uri = one.title = uri; one.artist = artist; one.album = @""; one.end = end; one.ms = ms;
            return one;
        };
        const int64_t today = 100 * 86400;
        for (int i = 1; i <= 3; i++) {
            NSString *song = [NSString stringWithFormat:@"spotify:track:dj%d", i], *own = [NSString stringWithFormat:@"spotify:track:own%d", i];
            // The log has when the sound ended. The DJ knows when the song was left, here after a pause of 400 s.
            [log addObject:play(song, @"Chosen", today - i * 5000, 200000)];
            [byDJ addObject:play(song, @"", today - i * 5000 + 400, 600000)];
            [log addObject:play(own, @"Own", today - i * 7000, 200000)];
        }
        [log addObject:play(@"spotify:track:dj1", @"Chosen", today - 100, 200000)];   // the listener's own, later
        NSArray<SGPlay *> *owns = SGDJOwnPlays(log, byDJ);
        NSSet *lately = SGDJListened(owns, today);
        CHECK(![lately containsObject:@"Chosen"], "three plays of an artist by the DJ are not \"you've been listening to\"");
        CHECK([lately containsObject:@"Own"], "three plays of the listener's own are");
        NSArray *top = SGDJTopSongs(owns, today, 50);
        CHECK([[NSSet setWithArray:top] isEqual:([NSSet setWithObjects:@"spotify:track:own1", @"spotify:track:own2", @"spotify:track:own3", @"spotify:track:dj1", nil])],
              "the most played songs leave out the DJ's plays, but not a later one of the listener's (%lu songs)", (unsigned long)top.count);
        NSMutableArray<SGPlay *> *years = [NSMutableArray array];
        void (^ago)(NSString *, int, int) = ^(NSString *uri, int times, int daysAgo) {
            for (int i = 0; i < times; i++) [years addObject:play(uri, @"Old", today - (daysAgo + i) * 86400ll, 200000)];
        };
        ago(@"spotify:track:loved", 9, 700);
        ago(@"spotify:track:old", 5, 181);
        ago(@"spotify:track:few", 4, 400);
        ago(@"spotify:track:still", 20, 170);   // from 170 to 189 days ago
        ago(@"", 30, 400);                      // of a history without addresses
        ago(@"spotify:episode:e", 9, 400);
        CHECK([SGDJThrowbacks(years, years, today, 50) isEqual:(@[@"spotify:track:loved", @"spotify:track:old"])], "throwbacks were played five times or more, and not in 180 days, the most played first");
        CHECK([SGDJThrowbacks(years, years, today, 1) isEqual:@[@"spotify:track:loved"]], "and are not more than asked for");
        NSArray *byDJToo = [years arrayByAddingObject:play(@"spotify:track:loved", @"Old", today - 86400, 200000)];
        CHECK([SGDJThrowbacks(years, byDJToo, today, 50) isEqual:@[@"spotify:track:old"]], "one that the DJ played since is none for a while");
        SGPlay *(^titled)(NSString *, NSString *, int) = ^(NSString *uri, NSString *title, int daysAgo) { SGPlay *one = play(uri, @"Band", today - daysAgo * 86400ll, 200000); one.title = title; return one; };
        NSMutableArray<SGPlay *> *single_ = [NSMutableArray arrayWithObject:titled(@"", @"hit", 30)];
        for (int i = 0; i < 6; i++) [single_ addObjectsFromArray:@[titled(@"spotify:track:single", @"Hit", 400 + i), titled(@"spotify:track:gone", @"Gone", 400 + i)]];
        CHECK([SGDJThrowbacks(single_, single_, today, 50) isEqual:@[@"spotify:track:gone"]], "nor one that played lately under its name alone");
        CHECK(!SGDJThrowbacks(@[], @[], today, 50).count, "without plays there are none");
        NSMutableArray *thousand = [NSMutableArray array];
        for (int i = 0; i < 1000; i++) [thousand addObject:@(i).stringValue];
        NSArray *spread = SGDJSpread(thousand, 300);
        CHECK(spread.count == 300 && [spread[0] isEqual:@"0"] && [spread.lastObject intValue] > 990 && [NSSet setWithArray:spread].count == 300 && SGDJSpread(spread, 300) == spread, "300 of 1000 liked songs are old and new ones");
        CHECK([[NSSet setWithArray:SGDJShuffled(thousand, ^{ return drand48(); })] isEqual:[NSSet setWithArray:thousand]] && ![SGDJShuffled(thousand, ^{ return drand48(); }) isEqual:thousand] && [SGDJShuffled(@[], first) isEqual:@[]] && SGDJShuffled(thousand, last).count == 1000, "in any order they are still all there");
        SGDJSource *likes = [SGDJSource source:SGDJLiked kind:SGDJKindFamiliar];
        CHECK(SGDJFactsOf(likes, NO, @"spotify:track:old", nil, 2026, [NSMutableDictionary dictionary]) == (SGDJFactKnown | SGDJFactSaved), "a set of Liked Songs says so");
        SGDJSource *throwback = [SGDJSource source:SGDJThrowback kind:SGDJKindFamiliar];
        SGDJFacts ofBefore = SGDJFactsOf(throwback, NO, @"spotify:track:old", nil, 2026, [NSMutableDictionary dictionary]);
        CHECK(ofBefore == (SGDJFactKnown | SGDJFactBefore), "a set of them says so");
        BOOL sayLately = NO, saysBefore = NO;
        for (int i = 0; i < 200; i++) {
            NSString *line = SGDJIntroduction(ofBefore, nil, ^{ return i / 200.0; })[0];
            sayLately |= [line containsString:@"lately"] || [line containsString:@"the most"];
            saysBefore |= [line containsString:@"used to"];
        }
        CHECK(saysBefore && !sayLately, "and not that they were played lately");
        CHECK([SGDJOwnPlays(log, @[]) isEqual:log] && log.count == 7, "without a list of the DJ's all plays count, and the log keeps them all");
        CHECK([listened isEqual:([NSSet setWithObjects:@"Often", @"spotify:track:e", nil])], "listened to lately is three plays in 7 days: %s", [[listened.allObjects componentsJoinedByString:@", "] UTF8String]);

        SGDJSource *(^made)(NSString *, SGDJKind, SGDJAbout, NSString *) = ^(NSString *uri, SGDJKind kind, SGDJAbout about, NSString *name) {
            SGDJSource *s = [SGDJSource source:[@"spotify:playlist:" stringByAppendingString:uri] kind:kind];
            s.about = about; s.name = name;
            return s;
        };
        SGDJSource *ofArtist = [SGDJSource source:@"spotify:station:artist:o" kind:SGDJKindRadio], *ofSong = [SGDJSource source:@"spotify:station:track:e" kind:SGDJKindRadio], *most = [SGDJSource source:SGDJMostPlayed kind:SGDJKindFamiliar];
        ofArtist.seed = @"spotify:artist:o"; ofArtist.seedName = @"Often";
        ofSong.seed = @"spotify:track:e"; ofSong.seedName = @"Before";
        SGDJSource *wanted = [SGDJSource source:@"vitrine:request" kind:SGDJKindNow];
        wanted.name = @"rainy day jazz";
        NSArray *facts = @[
            @[made(@"1", SGDJKindMix, SGDJAboutDecade, @"2000s Mix"), @(SGDJFactDecade | SGDJFactPast)], @[made(@"2", SGDJKindMix, SGDJAboutDecade, @"2020s Mix"), @(SGDJFactDecade)],
            @[made(@"3", SGDJKindMix, SGDJAboutGenre, @"Rock Mix"), @(SGDJFactGenre)], @[made(@"4", SGDJKindMix, SGDJAboutMood, @"Road Trip Mix"), @(SGDJFactMood)],
            @[made(@"5", SGDJKindMix, SGDJAboutArtist, @"Often Mix"), @(SGDJFactLike | SGDJFactListening)], @[made(@"6", SGDJKindMix, SGDJAboutArtist, @"Before Mix"), @(SGDJFactLike)],
            @[made(@"7", SGDJKindMix, SGDJAboutDaily, @"Daily Mix 3"), @(SGDJFactUsual)], @[made(@"8", SGDJKindMix, SGDJAboutGenre, @"Mix de rock"), @(SGDJFactUsual)], @[made(@"8b", SGDJKindMix, SGDJAboutGenre, nil), @(SGDJFactUsual)],
            @[made(@"9", SGDJKindPopular, SGDJAboutNothing, @"Mega Hit Mix"), @(SGDJFactPopular)], @[made(@"10", SGDJKindPopular, SGDJAboutNothing, @"Today’s Top Hits"), @(SGDJFactPopular | SGDJFactListed)],
            @[made(@"11", SGDJKindNew, SGDJAboutNothing, @"Discover Weekly"), @(SGDJFactNew | SGDJFactListed)], @[made(@"12", SGDJKindNew, SGDJAboutNothing, @"Dein Mix der Woche"), @(SGDJFactNew)],
            @[made(@"13", SGDJKindFamiliar, SGDJAboutNothing, @"On Repeat"), @(SGDJFactKnown | SGDJFactListed)], @[most, @(SGDJFactKnown | SGDJFactMostPlayed)],
            @[ofArtist, @(SGDJFactLike | SGDJFactListening)], @[ofSong, @(SGDJFactLike | SGDJFactListening)], @[wanted, @(SGDJFactAsked)],
            @[made(@"37i9dQZF1DXc", SGDJKindHoliday, SGDJAboutChristmas, @"Christmas Hits"), @(SGDJFactChristmas)], @[made(@"37i9dQZF1DXh", SGDJKindHoliday, SGDJAboutHalloween, nil), @(SGDJFactHalloween)],
        ];
        NSArray *setLines = SGDJSetLines(), *firstLines = SGDJFirstSongLines();
        NSMutableSet<NSString *> *starts = [NSMutableSet set], *alike = [NSMutableSet set];
        for (NSString *line in setLines) [starts addObject:[line componentsSeparatedByString:@" "][0]];
        for (int lead = 0; lead < SGDJLeads; lead++) {
            NSArray<NSString *> *lines = SGDJLeadLines(lead);
            for (NSString *line in lines) if ([starts containsObject:[line componentsSeparatedByString:@" "][0]]) [alike addObject:line];
            NSString *last;
            BOOL twice = NO;
            for (int i = 0; i < 200; i++) { NSString *line = SGDJLeadLine(lead, NO, last ? @[last] : nil, ^double { return drand48(); }); twice |= [line isEqualToString:last]; last = line; }
            CHECK(!twice && lines.count >= 6, "%lu lines to say first, and none twice in a row", (unsigned long)lines.count);
        }
        for (NSString *line in SGDJNamedLines()) if ([starts containsObject:[line componentsSeparatedByString:@" "][0]] || ![line containsString:@"{name}"]) [alike addObject:line];
        NSUInteger named_ = 0;
        for (int i = 0; i < 400; i++) if ([SGDJLeadLine(SGDJLeadGreeting, YES, nil, ^double { return drand48(); }) containsString:@"{name}"]) named_++;
        CHECK(named_ > 100 && named_ < 300 && ![SGDJLeadLine(SGDJLeadChange, YES, nil, ^double { return 0; }) containsString:@"{"], "with a name, about half of the greetings say it (%lu of 400), and no other line", (unsigned long)named_);
        CHECK([SGDJNameOf(@"  Ana \n Maria ") isEqualToString:@"Ana Maria"] && !SGDJNameOf(@"  ") && !SGDJNameOf(nil) && !SGDJNameOf(@7) && [SGDJNameOf([@"" stringByPaddingToLength:90 withString:@"ab" startingAtIndex:0]) length] == 40, "a name is one short line");
        writing();
        CHECK(!alike.count, "none of those begins as a line about the set does (%s)", [[alike.allObjects componentsJoinedByString:@" "] UTF8String]);
        BOOL mixes_ = NO, holes = NO, repeats = NO, unlike = YES, shaped = YES;
        NSArray *said = nil;
        for (NSArray *one in facts) {
            NSMutableDictionary *names = [NSMutableDictionary dictionaryWithDictionary:@{@"song": @"S", @"artist": @"A"}];
            SGDJFacts found = SGDJFactsOf(one[0], one[0] == wanted, @"spotify:track:x", listened, 2026, names);
            CHECK(found == [one[1] unsignedIntegerValue], "what is true of %s: %lu", [[one[0] name] ?: [one[0] uri] UTF8String], (unsigned long)found);
            for (int i = 0; i < 400; i++) {
                __block int turn = i;
                NSArray *parts = SGDJIntroduction(found, said, ^{ return (turn++ * 37 % 100) / 100.0; });
                repeats |= [said firstObjectCommonWithArray:parts] != nil;
                NSString *text = [SGDJPieces([parts componentsJoinedByString:@" "], names, @"en")[0] firstObject];
                mixes_ |= [text rangeOfString:@"mix" options:NSCaseInsensitiveSearch].location != NSNotFound;
                NSArray *words = [[parts componentsJoinedByString:@" "] componentsSeparatedByString:@"{"];
                for (NSString *word in words) if (word != words[0]) holes |= !names[[word componentsSeparatedByString:@"}"][0]];
                NSString *(^start)(NSString *) = ^(NSString *line) { return [line componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" '"]][0]; };
                unlike &= ![start([parts[0] componentsSeparatedByString:@". "].lastObject) isEqualToString:start(parts[1])];
                shaped &= parts.count == 2 && [setLines containsObject:parts[0]] && [firstLines containsObject:parts[1]];
                said = parts;
            }
        }
        CHECK(!mixes_, "the DJ never says Mix");
        CHECK(!holes, "nor a line whose name is not known");
        CHECK(shaped, "it says what the set is, then the first song");
        CHECK(!repeats, "no line twice in a row");
        CHECK(unlike, "and the two do not start with the same word");
        SGDJFacts around = SGDJFactsOf(ofSong, NO, @"spotify:track:e", listened, 2026, [NSMutableDictionary dictionary]);
        CHECK(around == SGDJFactAround, "a radio that starts with its own song is said to: %lu", (unsigned long)around);
        BOOL kept = YES;
        for (NSString *line in setLines) kept &= ![line containsString:@"{song}"] && ![line containsString:@"{artist}"] && [@".?" containsString:[line substringFromIndex:line.length - 1]];
        for (NSString *line in firstLines) kept &= [line containsString:@"{song}"] && [line containsString:@"{artist}"] && [line hasSuffix:@"."];
        BOOL find = YES;
        for (int i = 0; i < 200; i++) find &= [@[@"I played you", @"One from an earlier", @"You heard this", @"Let's start with one"] indexOfObjectPassingTest:^BOOL(NSString *start, NSUInteger at, BOOL *stop) { return [SGDJIntroduction(SGDJFactFind, nil, ^{ return i / 200.0; })[0] hasPrefix:start]; }] != NSNotFound;
        CHECK(find, "a set that starts with a good find says so");
        CHECK(kept, "%lu lines say what a set is and %lu name its first song, and each ends as a sentence", (unsigned long)setLines.count, (unsigned long)firstLines.count);
        // Another set of what was asked for.
        SGDJSource *newer = made(@"n", SGDJKindNew, SGDJAboutNothing, @"Discover Weekly"), *nameless = [SGDJSource source:@"vitrine:request" kind:SGDJKindNow];
        NSArray *more = @[@[wanted, @YES, @(SGDJFactGoesOn | SGDJFactAsked)], @[nameless, @YES, @(SGDJFactGoesOn)], @[newer, @NO, @(SGDJFactGoesOn | SGDJFactNew)], @[most, @NO, @(SGDJFactGoesOn | SGDJFactKnown)], @[made(@"p", SGDJKindPopular, SGDJAboutNothing, @"Top"), @NO, @(SGDJFactGoesOn | SGDJFactPopular)]];
        SGDJSource *close = made(SGDJRequested, SGDJKindNow, SGDJAboutNothing, @"rainy day jazz"), *closeTo = made(SGDJRequested, SGDJKindNow, SGDJAboutNothing, nil);
        close.uri = closeTo.uri = SGDJRequested;
        close.near = closeTo.near = YES;
        NSMutableSet *nearby = [NSMutableSet set];
        for (SGDJSource *one in @[close, closeTo]) for (int i = 0; i < 400; i++) [nearby addObject:SGDJIntroduction(SGDJFactsOfMore(one, YES, [NSMutableDictionary dictionary]), nil, ^{ return drand48(); })[0]];
        CHECK([nearby isEqual:([NSSet setWithObjects:@"More songs close to what you asked for.", @"These go well with what you asked for.", @"Staying close to {request}.", @"Here's more that goes with {request}.", nil])], "a radio after a request is said to be close to it, and not to be it");
        SGDJSource *closeLike = made(SGDJRequested, SGDJKindNow, SGDJAboutNothing, nil);
        closeLike.uri = SGDJRequested; closeLike.seedName = @"Queen"; closeLike.near = YES;
        NSMutableDictionary *none = [NSMutableDictionary dictionary];
        CHECK([SGDJReason(close, YES, none) isEqual:@"Close to {request}"] && [SGDJReason(closeTo, YES, none) isEqual:@"Close to what you asked for"] && [SGDJReason(closeLike, YES, none) isEqual:@"Close to what you asked for"], "and so does the reason");
        BOOL wrong = NO, repeated = NO;
        NSMutableSet *onward = [NSMutableSet set];
        NSUInteger alone = 0;
        for (NSArray *one in more) {
            NSMutableDictionary *names = [NSMutableDictionary dictionary];
            SGDJFacts found = SGDJFactsOfMore(one[0], [one[1] boolValue], names);
            wrong |= found != [one[2] unsignedIntegerValue];
            for (int i = 0; i < 400; i++) {
                NSArray *parts = SGDJIntroduction(found, said, ^{ return drand48(); });
                repeated |= [said firstObjectCommonWithArray:parts] != nil;
                alone += parts.count == 1;
                NSString *line = parts[0];
                [onward addObject:line];
                wrong |= [line containsString:@"{request}"] && !names[@"request"];
                wrong |= [line containsString:@"new"] && found != (SGDJFactGoesOn | SGDJFactNew);
                wrong |= [line containsString:@"hits"] && found != (SGDJFactGoesOn | SGDJFactPopular);
                wrong |= [line containsString:@"You asked"] || [line containsString:@"coming right up"];
                said = parts;
            }
        }
        CHECK(!wrong && !repeated && onward.count == 13, "a request that goes on has %lu lines of its own, each only when it is true", (unsigned long)onward.count);
        CHECK(alone > 800 && alone < 1200, "about half of them without the first song: %lu of 2000", (unsigned long)alone);
        BOOL first_ = NO;
        for (NSUInteger bit = 0; bit < 14; bit++) for (int i = 0; i < 200; i++) first_ |= [onward containsObject:SGDJIntroduction(1ul << bit, nil, ^{ return i / 200.0; })[0]];
        CHECK(!first_, "and no first set has them");
        NSArray *anySet = [setLines subarrayWithRange:NSMakeRange(0, 8)];
        BOOL plain = NO, untrue = NO;
        for (NSUInteger bit = 0; bit < 14; bit++) for (int i = 0; i < 200; i++) {
            NSString *line = SGDJIntroduction(1ul << bit, nil, ^{ return i / 200.0; })[0];
            plain |= [anySet containsObject:line];
            for (NSArray *named in @[@[@"{request}", @(SGDJFactAsked)], @[@"{playlist}", @(SGDJFactListed)], @[@"{decade}", @(SGDJFactDecade | SGDJFactPast)], @[@"go back", @(SGDJFactPast)], @[@"back to the", @(SGDJFactPast)],
                                     @[@"{genre}", @(SGDJFactGenre)], @[@"{mood}", @(SGDJFactMood)], @[@"{seed}", @(SGDJFactLike | SGDJFactListening)], @[@"listening", @(SGDJFactListening)], @[@"lately", @(SGDJFactListening | SGDJFactMostPlayed)],
                                     @[@"most", @(SGDJFactMostPlayed)], @[@"you know", @(SGDJFactKnown)], @[@"new", @(SGDJFactNew)], @[@"one song", @(SGDJFactAround)]])
                untrue |= [line containsString:named[0]] && !([named[1] unsignedIntegerValue] & 1ul << bit);
        }
        CHECK(!plain && [anySet containsObject:SGDJIntroduction(0, nil, first)[0]], "what is known of a set is said, and only then");
        CHECK(!untrue, "a line is used only when it is true");
        NSArray *pieces = SGDJPieces(@"Next up, {song} by {artist}.", @{@"song": @"Déjà Vu", @"artist": @"Björk"}, @"en");
        CHECK(pieces.count == 1 && [pieces[0][0] isEqualToString:@"Next up, Déjà Vu by Björk."], "names in Latin letters stay in the sentence");
        pieces = SGDJPieces(@"Next up, {song} by {artist}.", @{@"song": @"热恋冰淇淋", @"artist": @"Queen"}, @"en");
        CHECK(pieces.count == 3 && [pieces[1][0] isEqualToString:@"热恋冰淇淋"] && [pieces[1][1] hasPrefix:@"zh"] && [pieces[2] count] == 1, "a name in another script gets a voice of its own");
        pieces = SGDJPieces(@"{song}, {artist}.", @{@"song": @"Группа крови", @"artist": @"Кино"}, @"ru");
        CHECK(pieces.count == 1 && [pieces[0] count] == 1, "but not in the language it belongs to");
        CHECK(([SGDJSpokenTitle(@"Creep - 2017 Remaster") isEqualToString:@"Creep"] && [SGDJSpokenTitle(@"Stay (feat. Mikky Ekko)") isEqualToString:@"Stay"] &&
               [SGDJSpokenTitle(@"(I Can't Get No) Satisfaction - Mono Version") isEqualToString:@"(I Can't Get No) Satisfaction"] &&
               [SGDJSpokenTitle(@"Live and Let Die") isEqualToString:@"Live and Let Die"] && [SGDJSpokenTitle(@"Alive (Forever)") isEqualToString:@"Alive (Forever)"]), "a title is said without its version and guests");
        NSDictionary *(^lyrics)(NSString *) = ^(NSString *sync) {
            return @{@"lyrics": @{@"syncType": sync, @"lines": @[@{@"words": @"♪", @"startTimeMs": @"0"}, @{@"words": @"Hello", @"startTimeMs": @"9320"}]}};
        };
        CHECK(SGDJSingingStart(lyrics(@"LINE_SYNCED")) == 9.32 && SGDJSingingStart(lyrics(@"UNSYNCED")) == -1 && SGDJSingingStart(@"404 NOT FOUND") == -1, "the singing starts at the first line with words");
        CHECK(SGDJSingingStart(@{@"lyrics": @{@"syncType": @"LINE_SYNCED", @"lines": @[@{@"words": @"Hello", @"startTimeMs": NSNull.null}]}}) == -1, "and is not known when that line has no time");
        NSTimeZone *berlin = [NSTimeZone timeZoneWithName:@"Europe/Berlin"];
        double seven = 1798092000;   // 2026-12-24 07:00 in Berlin
        CHECK(SGDJSamePart(seven, seven + 3600, berlin) && !SGDJSamePart(seven, seven + 2 * 3600, berlin), "daylist is read again once its part of the day is over");
        CHECK(!SGDJSamePart(seven, seven + 24 * 3600, berlin), "and on the next day at the same time");
        CHECK([SGDJNameIn(@{@"metadata": @{@"context_description": @"RapCaviar"}}) isEqualToString:@"RapCaviar"] && !SGDJNameIn(@[]), "a playlist's name is read");

        SGDJSource *asked = [SGDJSource source:@"asked" kind:SGDJKindNow];
        asked.tracks = songs(@"mix", 8);
        asked.first = asked.tracks[7];
        NSArray *opening = SGDJPickSongs(asked, [NSSet setWithArray:asked.tracks], 5, first);
        CHECK([opening isEqual:@[asked.tracks[7]]] && !asked.first, "the song asked for comes first and once, played lately or not");
        asked.ordered = YES;
        opening = SGDJPickSongs(asked, [NSSet setWithArray:asked.tracks], 5, last);
        CHECK([opening isEqual:[songs(@"mix", 8) subarrayWithRange:NSMakeRange(0, 5)]] && SGDJPickSongs(asked, NSSet.set, 5, last).count == 3 && !SGDJPickSongs(asked, NSSet.set, 5, last).count,
              "an album plays to its end in its order");
        NSMutableArray *mixes = [NSMutableArray arrayWithObject:source(@"daily", SGDJKindMix)];
        for (int i = 0; i < 50; i++) { SGDJSource *mood = source([NSString stringWithFormat:@"mood%d", i], SGDJKindMix); mood.share = 1 / 50.0; [mixes addObject:mood]; }
        NSUInteger daily = 0;
        for (int i = 0; i < 100; i++) if ([SGDJNextSource(mixes, 0, nil, nil, ^{ return i / 100.0; }).uri hasSuffix:@"daily"]) daily++;
        CHECK(daily >= 49 && daily <= 51, "a section of 50 mixes gets as many turns as a section of one: %lu of 100", (unsigned long)daily);
        NSCountedSet *artists = [NSCountedSet setWithArray:@[@"spotify:artist:a", @"spotify:artist:a", @"spotify:artist:a", @"spotify:artist:b", @"spotify:artist:b", @"spotify:artist:once"]];
        NSUInteger often = 0, once = 0;
        double (^even)(NSString *) = ^double(NSString *artist) { return 1; };
        for (int i = 0; i < 100; i++) {
            SGDJSource *radio = SGDJArtistRadio(artists, nil, even, ^{ return i / 100.0; });
            often += [radio.uri isEqualToString:@"spotify:station:artist:a"] && [radio.seed isEqualToString:@"spotify:artist:a"] && radio.kind == SGDJKindRadio && radio.share == 1;
            once += [radio.seed hasSuffix:@"once"];
        }
        CHECK(often == 60 && !once, "an artist of three known songs gets its radio more often than one of two, and one of a single song never: %lu of 100", (unsigned long)often);
        CHECK([SGDJArtistRadio(artists, @"spotify:artist:a", even, first).seed hasSuffix:@":b"] && !SGDJArtistRadio([NSCountedSet setWithArray:@[@"spotify:artist:b", @"spotify:artist:b"]], @"spotify:artist:b", even, first),
              "no artist gets two radios in a row");
        const uint8_t radiohead[] = {0xa3,0xd4,0xa9,0xbe,0x89,0x17,0x44,0x57,0xbd,0xd1,0x1d,0x2e,0xbd,0x9a,0xaf,0x39}, zeros[] = {0x00,0x07,0xad,0x33,0xdd,0x90,0x41,0x69,0x8f,0x57,0x49,0xda,0x79,0xd3,0x10,0xbd};
        CHECK([SGMetadataURI(@"artist", [NSData dataWithBytes:radiohead length:16]) isEqualToString:@"spotify:artist:4Z8W4fKeB5YxbusRsdQVPb"] &&
              [SGMetadataURI(@"artist", [NSData dataWithBytes:zeros length:16]) isEqualToString:@"spotify:artist:003vvx7Niy0yvhvHt4a68B"] && !SGMetadataURI(@"artist", [NSData data]), "an artist's address is made from Spotify's id");
        SGDJSource *known = source(@"known", SGDJKindFamiliar), *radio = SGDJRadio(known, [NSSet setWithArray:songs(@"known", 19)], nil, first);
        CHECK([radio.uri isEqualToString:@"spotify:station:track:known19"] && [radio.first isEqualToString:@"spotify:track:known19"] && radio.kind == SGDJKindRadio,
              "a radio opens with the known song it was made from, one not played lately");
        radio = SGDJRadio(known, NSSet.set, @"spotify:track:heard", first);
        CHECK([radio.uri isEqualToString:@"spotify:station:track:heard"] && !radio.first, "a radio of a song just heard to its end does not play it again");
        CHECK([SGDJRadio(known, NSSet.set, @"spotify:track:heard", last).first isEqualToString:@"spotify:track:known19"], "half of them open with a known song all the same");
        CHECK([SGDJRadio(known, [NSSet setWithArray:known.tracks], @"spotify:track:heard", last).uri hasSuffix:@"heard"] && !SGDJRadio(known, [NSSet setWithArray:known.tracks], nil, first),
              "with every known song played lately only the heard one is left, or none");
        // The same request made four times over, as nextSet goes about it: 15 songs, as an AI names them.
        NSArray *heard4 = @[], *times = @[];
        for (int time = 0; time < 4; time++) {
            SGDJSource *again = source(SGDJRequested, SGDJKindNow);
            again.tracks = songs(@"again", 15);
            NSArray *one = SGDJPickAsked(again, heard4, NSSet.set, SGDJAskedMost);
            heard4 = [heard4 arrayByAddingObjectsFromArray:one];
            times = [times arrayByAddingObject:@(one.count)];
        }
        CHECK(![times containsObject:@0], "a request made again and again has songs each time: %s", [times componentsJoinedByString:@", "].UTF8String);
        SGDJSource *twice = source(SGDJRequested, SGDJKindNow);
        twice.tracks = songs(@"again", 15);
        NSArray *playedBefore = [[songs(@"again", 15) subarrayWithRange:NSMakeRange(2, 12)] arrayByAddingObject:@"spotify:track:again2"];
        NSArray *filled = SGDJPickAsked(twice, playedBefore, NSSet.set, SGDJAskedMost);
        CHECK(filled.count == SGDJAskedLeast && [[filled subarrayWithRange:NSMakeRange(0, 4)] isEqual:(@[@"spotify:track:again0", @"spotify:track:again1", @"spotify:track:again14", @"spotify:track:again3"])],
              "the songs not played lately come first, then those of longest ago");
        CHECK(!SGDJPickAsked(twice, playedBefore, [NSSet setWithArray:songs(@"again", 13)], SGDJAskedMost).count, "one request does not bring a song twice");
        twice.first = @"spotify:track:again3";
        filled = SGDJPickAsked(twice, songs(@"again", 15), NSSet.set, SGDJAskedMost);
        CHECK(filled.count == SGDJAskedLeast && [filled[0] isEqual:@"spotify:track:again3"] && !twice.first, "a song asked for again is not left alone with its artist's others played lately");
        twice.tracks = songs(@"again", 2);
        CHECK(SGDJPickAsked(twice, @[], NSSet.set, SGDJAskedMost).count == 2, "a request that has two songs plays both");
        // An album that has played.
        SGDJChoice *record = [SGDJChoice new], *mood = [SGDJChoice new], *like = [SGDJChoice new];
        record.heard = SGDJHeardAlbum; record.sources = @[@"spotify:album:x"];
        CHECK([SGDJFollowing(record, songs(@"on", 12)) isEqual:(@[@"spotify:station:album:x", @"spotify:station:track:on0", @"spotify:station:track:on1", @"spotify:station:track:on2"])], "after an album comes its radio, then those of its first songs");
        mood.heard = SGDJHeardPlaylists; mood.sources = @[@"spotify:playlist:a"]; mood.more = @[@"spotify:playlist:b"];
        CHECK([SGDJFollowing(mood, songs(@"on", 1)) isEqual:(@[@"spotify:playlist:b", @"spotify:station:track:on0"])], "after a mood come other playlists for it");
        like.heard = SGDJHeardLike; like.sources = @[@"spotify:station:track:on0"];
        CHECK([SGDJFollowing(like, songs(@"on", 2)) isEqual:@[@"spotify:station:track:on1"]] && SGDJFollowing(nil, songs(@"on", 9)).count == 3, "never what it was played from, and what an AI named goes on too");
        SGDJSource *asked_ = source(SGDJRequested, SGDJKindNow);
        asked_.name = @"rainy"; asked_.following = SGDJFollowing(mood, songs(@"on", 1));
        SGDJSource *second = SGDJFollow(asked_, songs(@"b", 9)), *third = SGDJFollow(second, songs(@"c", 9));
        CHECK(!second.near && third.near && !third.following.count && [third.name isEqual:@"rainy"] && third.tracks.count == 9, "another playlist is what was asked for, and a radio is close to it");
        SGDJSource *failed = SGDJFollow(asked_, nil);
        CHECK(failed.tracks && !failed.tracks.count && [failed.following isEqual:(@[@"spotify:station:track:on0", @"spotify:playlist:b"])], "what does not load is tried again after the others");

        id resolved = @{@"pages": @[@{@"tracks": @[@{@"uri": @"spotify:track:a"}, @{@"uri": @"spotify:episode:b"}, @{@"uri": NSNull.null}]}, NSNull.null, @{@"tracks": @[@{@"uri": @"spotify:track:c"}]}]};
        CHECK([SGDJTracksIn(resolved) isEqual:(@[@"spotify:track:a", @"spotify:track:c"])], "songs read from every page");
        CHECK(SGDJTracksIn(@{@"pages": @[@{@"tracks": @[@{@"uri": @"spotify:track:a"}, @{@"uri": @"spotify:track:a"}]}]}).count == 1, "a song listed twice counts once");
        CHECK([SGDJPlaylistsIn(@{@"contents": @{@"items": @[@{@"uri": @"spotify:playlist:a"}, @{@"uri": @"spotify:section:b"}]}}) isEqual:@[@"spotify:playlist:a"]], "playlists read from a section");
        CHECK(!SGDJTracksIn(nil).count && !SGDJTracksIn(@[]).count && !SGDJPlaylistsIn(@{@"contents": @"x"}).count, "another shape reads as nothing");

        NSData *found = [@"\n{\x01spotify:playlist:37i9dQZEVXcXHWVVT0lfDqYour Top Songs 2025\x12spotify:playlist:37i9dQZF1DX8XZ6AUo9R4R\x12"
                          @"spotify:playlist:6u7xQ7KDcURddoWKcYCHPx\x12spotify:playlist:37i9dQZEVXgvuLLK4005a0\x12spotify:playlist:37i9dQZEVXcXHWVVT0lfDq" dataUsingEncoding:NSUTF8StringEncoding];
        CHECK([SGDJOwnPlaylistsIn(found) isEqual:(@[@"spotify:playlist:37i9dQZEVXcXHWVVT0lfDq", @"spotify:playlist:37i9dQZEVXgvuLLK4005a0"])] &&
              !SGDJOwnPlaylistsIn(nil).count, "only the listener's own playlists are taken from a search");

        NSString *prompt;
        CHECK(SGDJPlayRequest(playRequest(SGDJPlaylistURI, nil), &prompt) && !prompt, "a play of the DJ is known");
        CHECK(SGDJPlayRequest(playRequest(SGDJPlaylistURI, @"Late morning pop"), &prompt) && [prompt isEqualToString:@"Late morning pop"], "with what it was asked for");
        CHECK(!SGDJPlayRequest(playRequest(@"spotify:playlist:other", @"x"), &prompt), "a play of another playlist is not");
        playlists();
        CHECK(!SGDJPlayRequest([@"nonsense" dataUsingEncoding:NSUTF8StringEncoding], &prompt), "nor are other bytes");

        CHECK(SGDJLibraryPartOf(libraryRequest(@[])) == SGDJLibraryFirst && SGDJLibraryPartOf(libraryRequest(@[SGPBBytes(14, nil)])) == SGDJLibraryFirst, "the library's start");
        CHECK(SGDJLibraryPartOf(libraryRequest(@[SGPBVarint(11, 200)])) == SGDJLibraryLater, "a later stretch");
        CHECK(SGDJLibraryPartOf(libraryRequest(@[filters("\x02")])) == SGDJLibraryFirst, "the Playlists filter has it");
        CHECK(SGDJLibraryPartOf(libraryRequest(@[filters("\x01")])) == SGDJLibraryOther && SGDJLibraryPartOf(libraryRequest(@[filters("\x02\x66")])) == SGDJLibraryOther, "other filters do not");
        CHECK(SGDJLibraryPartOf(libraryRequest(@[SGPBVarint(16, 7)])) == SGDJLibraryOther, "nor does a folder");
        CHECK(SGDJLibraryPartOf(libraryRequest(@[SGPBString(13, @"vitr")])) == SGDJLibraryFirst && SGDJLibraryPartOf(libraryRequest(@[SGPBString(13, @"abba")])) == SGDJLibraryOther, "a search finds it by its name");
        CHECK([SGDJLibraryShifted(libraryRequest(@[SGPBVarint(11, 200)])) isEqual:libraryRequest(@[SGPBVarint(11, 199)])], "a later stretch is asked one row earlier");

        BOOL held;
        SGPBField *liked = entity(@"Liked Songs", @"spotify:playlist:liked", YES), *album = entity(@"Album", @"spotify:album:a", NO);
        CHECK([told(SGDJLibraryAnswer(library(@[liked, album], 2), SGDJLibraryFirst, &held)) isEqualToString:@"3: Liked Songs, Vitrine DJ, Album"], "the row goes under the pinned ones");
        CHECK([told(SGDJLibraryAnswer(library(@[liked], 1), SGDJLibraryFirst, &held)) isEqualToString:@"2: Liked Songs, Vitrine DJ"], "also when all are pinned");
        CHECK([told(SGDJLibraryAnswer(library(@[], 0), SGDJLibraryFirst, &held)) isEqualToString:@"1: Vitrine DJ"], "and in an empty library");
        CHECK([told(SGDJLibraryAnswer(library(@[album], 300), SGDJLibraryLater, &held)) isEqualToString:@"301: Album"], "a later stretch only counts it");
        CHECK([told(SGDJLibraryAnswer(library(@[album, entity(@"DJ", SGDJPlaylistURI, NO)], 2), SGDJLibraryFirst, &held)) isEqualToString:@"2: Album, Vitrine DJ"], "Spotify's own DJ is renamed in its place");
        CHECK(held, "and told of");
        SGPBField *bare = SGPBBytes(2, SGPBSerialize(@[SGPBBytes(1, SGPBSerialize(@[SGPBString(3, SGDJPlaylistURI)]))]));
        NSData *named = SGDJLibraryAnswer(library(@[album, bare], 2), SGDJLibraryFirst, &held);
        CHECK([told(named) isEqualToString:@"2: Album, Vitrine DJ"] && SGPBFirst(SGPBParse(SGPBFirst(SGPBParse(SGPBParse(named)[2].payload), 1).payload), 6).payload.length, "it gets a name and a cover when it comes without, as in the first answer after a launch");
        CHECK([told(SGDJLibraryAnswer(library(@[album, entity(@"DJ", SGDJPlaylistURI, NO)], 300), SGDJLibraryLater, &held)) isEqualToString:@"300: Album"] && held, "in a later stretch it is taken out, as the row at the start stands for it");
        CHECK([SGDJLibraryList(libraryRequest(@[SGPBVarint(11, 200)])) isEqual:SGDJLibraryList(libraryRequest(@[]))] &&
              ![SGDJLibraryList(libraryRequest(@[filters("\x02")])) isEqual:SGDJLibraryList(libraryRequest(@[]))], "stretches of one list are known as one, another filter as another");
        CHECK(!SGDJLibraryAnswer([@"nonsense" dataUsingEncoding:NSUTF8StringEncoding], SGDJLibraryFirst, &held), "other bytes are left alone");
        SGDJFound *robyn = foundFrom(@[@{@"uri": @"spotify:track:1", @"name": @"Dancing On My Own - Radio Edit", @"artists": @[@"Robyn"]}])[0];
        CHECK(SGDJSongNamed(@"Dancing on My Own Robyn", @[robyn]) == robyn, "a song an AI named is known by its title and artist");
        CHECK(!SGDJSongNamed(@"Dancing on My Own Calum Scott", @[robyn]) && !SGDJSongNamed(@"Dancing Queen Robyn", @[robyn]), "another artist's or another title is not it");

        for (NSString *title in @[@"Ain't No Sunshine", @"Like a Prayer", @"Let's Dance", @"With or Without You"]) CHECK([SGDJRead(title).title isEqualToString:title], "\"%s\" may be a title", title.UTF8String);
        for (NSString *plain in @[@"music for work", @"something new", @"more upbeat", @"more like this", @"play something new"]) CHECK(!SGDJRead(plain).title, "\"%s\" is not looked for as one", plain.UTF8String);
        CHECK(!SGDJRead(@"summer").change && SGDJRead(@"something slower").change, "\"summer\" does not change the request before, \"something slower\" does");
        CHECK([SGDJRead(@"jazz with no lyrics").words isEqualToString:@"jazz instrumental"] && !SGDJRead(@"jazz without words").without, "no lyrics is not an artist");

        // "Queue Hello" was read as "play Hello", which cut off the song that played.
        for (NSString *ask in @[@"Queue Hello", @"queue up Hello", @"please queue Hello", @"can you queue Hello, please", @"I want to queue Hello", @"add Hello to the queue", @"put Hello in my queue please", @"Add Hello to queue", @"add Hello to the end of the queue", @"play Hello after this song", @"play Hello next", @"add Hello next", @"add Hello to the queue next", @"Can you add Hello to the queue, thanks", @"queue Hello next", @"queue Hello after this song"])
            CHECK(SGDJRead(ask).queue && [SGDJRead(ask).words isEqualToString:@"Hello"], "\"%s\" puts Hello in the queue: %s", ask.UTF8String, SGDJRead(ask).words.UTF8String);
        for (NSString *ask in @[@"play Hello", @"Hello", @"queue", @"put on Hello", @"Add It Up", @"music for a queue", @"play next", @"play the next song"]) CHECK(!SGDJRead(ask).queue, "\"%s\" is no request for the queue", ask.UTF8String);
        CHECK([SGDJRead(@"play thank u, next").orTitle isEqualToString:@"thank u, next"] && !SGDJRead(@"thank u, next").queue && !SGDJRead(@"queue Hello").orTitle, "\"next\" at the end may belong to a title");
        CHECK([SGDJRead(@"queue thank u, next").title isEqualToString:@"thank u, next"] && !SGDJRead(@"queue thank u, next").orTitle, "and is looked for as one when it is queued");
        for (NSString *ask in @[@"queue this song", @"add this to my queue", @"queue this again"]) CHECK(SGDJRead(ask).queue && SGDJRead(ask).again, "\"%s\" is about the song that plays", ask.UTF8String);
        CHECK(!SGDJRead(@"queue this is america").again && !SGDJRead(@"play this song").again, "a title that begins so is not");
        for (NSString *any in @[@"queue some songs", @"play some music", @"queue something"]) CHECK(!SGDJRead(any).words && !SGDJRead(any).title && !SGDJRead(any).kind, "\"%s\" leaves it to the DJ", any.UTF8String);
        CHECK(!SGDJRead(@"queue songs but no Drake").words && SGDJRead(@"queue songs but no Drake").without, "but no Drake counts there too");
        CHECK([SGDJRead(@"queue Ain't No Sunshine").title isEqualToString:@"Ain't No Sunshine"], "a title keeps its words behind \"queue\"");
        CHECK(SGDJRead(@"queue jazz but no Drake").queue && [SGDJRead(@"queue jazz but no Drake").without isEqualToString:@"Drake"] && SGDJRead(@"queue more like this").playing && SGDJRead(@"queue something new").kind, "what is queued can leave an artist out, be like the song that plays, or be new");
        NSDictionary *(^thing)(NSString *, NSString *) = ^(NSString *kind, NSString *name) { return @{@"uri": [NSString stringWithFormat:@"spotify:%@:%@", kind, name], @"name": name, @"artists": @[@"Someone"]}; };
        SGDJChoice *(^queued)(NSString *, NSArray *) = ^(NSString *ask, NSArray *answer) { return SGDJBestToQueue(hearing(@{@"found": answer}, SGDJRead(ask))); };
        CHECK([queued(@"queue Hello", @[thing(@"album", @"Hello"), thing(@"track", @"Hello"), thing(@"artist", @"Hello")]).first isEqualToString:@"spotify:track:Hello"], "a name on its own is the song's before the single's and an artist's");
        CHECK(queued(@"queue Drake", @[thing(@"artist", @"Drake"), thing(@"track", @"Drake")]).heard == SGDJHeardArtist, "but the artist's when Spotify puts them first");
        CHECK(queued(@"queue songs like Rumours", @[thing(@"album", @"Rumours")]).heard == SGDJHeardLike, "songs like an album are not queued as the album is");
        CHECK(queued(@"queue Rumours", @[thing(@"track", @"Rumours of Rain"), thing(@"album", @"Rumours")]).heard == SGDJHeardAlbum && !queued(@"queue Hello", @[]), "an album is found, and nothing where nothing is");
        NSDictionary *(^by)(NSString *, NSString *, NSString *) = ^(NSString *uri, NSString *name, NSString *artist) { return @{@"uri": uri, @"name": name, @"artists": @[artist]}; };
        NSArray<SGDJFound *> *hellos = hearing(@{@"found": @[by(@"spotify:artist:h", @"Hello", @""), by(@"spotify:track:one", @"Hello", @"One"), by(@"spotify:album:two", @"Hello", @"Two"), by(@"spotify:track:other", @"Hello Again", @"Two"), by(@"spotify:track:two", @"Hello (feat. Three)", @"Two")]}, SGDJRead(@"queue Hello")).found;
        NSString *(^firstOf)(NSString *) = ^(NSString *artist) { return [[SGDJPlayedFirst(hellos, @"hello", ^BOOL(SGDJFound *song) { return [song.artists containsObject:artist]; }) valueForKey:@"uri"] componentsJoinedByString:@" "]; };
        CHECK([firstOf(@"Two") isEqualToString:@"spotify:artist:h spotify:track:two spotify:track:one spotify:album:two spotify:track:other"], "of two songs called Hello that of an artist the listener plays goes first: %s", firstOf(@"Two").UTF8String);
        CHECK([firstOf(@"One") isEqualToString:firstOf(@"Nobody")] && [firstOf(@"One") hasPrefix:@"spotify:artist:h spotify:track:one"], "and Spotify's first one when none or that one is");
        BOOL likes_ = YES;
        for (NSString *ask in @[@"liked songs", @"play my liked songs", @"Shuffle my Liked Songs", @"my likes", @"some liked songs", @"queue some of my liked songs", @"songs from my liked songs", @"songs I've liked", @"play the songs I liked", @"my saved songs", @"my liked songs but no Drake"]) {
            SGDJRequest *read = SGDJRead(ask);
            if (!read.liked || read.words || read.title || read.kind) { likes_ = NO; printf("  \"%s\"\n", ask.UTF8String); }
        }
        CHECK(likes_ && SGDJRead(@"queue my likes").queue && [SGDJRead(@"my liked songs but no Drake").without isEqualToString:@"Drake"], "Liked Songs are known in more than one way of asking for them");
        CHECK(!SGDJRead(@"songs I like").liked && !SGDJRead(@"Likes").liked && !SGDJRead(@"songs like Hello").liked && !SGDJRead(@"I Liked You").liked, "songs I like are any that they know, and a title is a title");
        NSArray *ten = songs(@"q", 10);
        SGDJChoice *wish = [SGDJChoice new];
        wish.heard = SGDJHeardArtist;
        CHECK([SGDJSongsToQueue(wish, ten, @[ten[0]]) isEqual:[ten subarrayWithRange:NSMakeRange(1, SGDJQueuedMost)]], "five of an artist's songs are queued from the top, without one that was just played");
        wish.heard = SGDJHeardAlbum;
        CHECK([SGDJSongsToQueue(wish, ten, ten) isEqual:ten], "an album is queued whole and in its order");
        wish.heard = SGDJHeardSong;
        wish.first = @"spotify:track:Hello";
        CHECK([SGDJSongsToQueue(wish, ten, @[@"spotify:track:Hello"]) isEqual:@[@"spotify:track:Hello"]] && !SGDJSongsToQueue(nil, @[], @[]).count, "of a song only that one is, also when it was just played");

        CHECK([SGDJNameSaid(@[@"Drake", @"Rosé"], @"energy boost with ROSÉ") isEqualToString:@"Rosé"], "a name the model read counts when the listener wrote it");
        CHECK(!SGDJNameSaid(@[@"Drake"], @"music for work") && !SGDJNameSaid(@[@"chill pop"], @"some chill pop"), "not one it made up, nor a mood or a genre");

        // Requests with what Spotify's search answered to them on 2026-12-22, addresses made up. "playlists sad": each
        // playlist picked, or what Spotify says it is about, matches "sad". Those with "searched" also hold what Apple's
        // model on the Mac read in them ("names", "searched") and what Spotify's search answered to that.
        NSArray *requests = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@"requests.json"] options:0 error:nil];
        NSUInteger right = 0;
        for (NSDictionary *one in requests) {
            SGDJRequest *request = SGDJRead(one[@"ask"]);
            NSString *got = heard(one, request), *want = one[@"want"];
            BOOL ok = [got isEqualToString:want];
            if ([want hasPrefix:@"playlists "] && [got hasPrefix:@"playlists "]) {
                NSArray *parts = [[want substringFromIndex:10] componentsSeparatedByString:@" without "];
                ok = parts.count == 1 ? !request.without : [got hasSuffix:[@" without " stringByAppendingString:parts[1]]];
                for (NSString *uri in chosen(one, request).sources) for (SGDJFound *list in everything(one)) {
                    NSString *about = [[@[list.name] arrayByAddingObjectsFromArray:list.tags ?: @[]] componentsJoinedByString:@" / "];
                    if ([list.uri isEqualToString:uri]) ok = ok && [about rangeOfString:parts[0] options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].length;
                }
            }
            if (ok) right++;
            else printf("      \"%s\" wants %s, got %s\n", [one[@"ask"] UTF8String], want.UTF8String, got.UTF8String);
        }
        NSUInteger others = 0, again = 0, goOn = 0;
        for (NSDictionary *one in requests) {
            SGDJRequest *request = SGDJRead(one[@"ask"]);
            if (![one[@"want"] hasPrefix:@"playlists "] || !request.words) continue;
            NSSet *tried = [NSSet setWithArray:chosen(one, request).sources];
            SGDJChoice *next = SGDJBest(hearing(one, request), tried);
            if (next) others++;
            NSArray *more = SGDJBestAndMore(hearing(one, request), nil).more;
            goOn += more.count > 0;
            again += [tried intersectsSet:[NSSet setWithArray:more ?: @[]]];
            if ([tried intersectsSet:[NSSet setWithArray:next.sources ?: @[]]]) again++;
        }
        CHECK(others && !again, "after two skips %lu of them have something else that fits, never what was skipped", (unsigned long)others);
        CHECK(goOn, "%lu of them have other playlists to go on with", (unsigned long)goOn);
        CHECK(requests.count && right == requests.count, "%lu of %lu requests are understood", (unsigned long)right, (unsigned long)requests.count);
        sFailed += DJPhraseChecks();
        sFailed += DJTalkChecks();
        sFailed += DJMemoryChecks();
        sFailed += DJLearnChecks();
        sFailed += DJMatchChecks();
        sFailed += DJOrderChecks();
        sFailed += DJQueueChecks();
        printf(sFailed ? "%d FAILED\n" : "all passed\n", sFailed);
    }
    return sFailed ? 1 : 0;
}
