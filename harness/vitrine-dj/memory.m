// What the DJ keeps: SGDJMemory.m, with what SGDJLines.m and SGDJSets.m make of it. A relaunch is a trip through a property list.
#import <Foundation/Foundation.h>
#import "Shared/ListeningStats/SGPlayLog.h"
#import "Shared/VitrineDJ/SGDJLines.h"
#import "Shared/VitrineDJ/SGDJMemory.h"
#import "Shared/VitrineDJ/SGDJShow.h"
#import "memory.h"

static int sFailed;
#define CHECK(ok, ...) do { BOOL ok_ = (ok); if (!ok_) sFailed++; printf("%s  ", ok_ ? "ok  " : "FAIL"); printf(__VA_ARGS__); printf("\n"); } while (0)

static id relaunched(id kept) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:kept format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    return data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil] : nil;
}

static SGDJSource *made(NSString *uri, SGDJKind kind, SGDJAbout about, NSString *name, NSString *seed) {
    SGDJSource *source = [SGDJSource source:uri kind:kind];
    source.about = about;
    source.name = name;
    source.seedName = seed;
    return source;
}

static SGDJSource *fitting(NSString *name) {
    SGDJSource *source = made(@"m", SGDJKindMix, SGDJAboutMood, name, nil);
    source.fits = YES;
    return source;
}

static void reasons(void) {
    printf("Why a set was picked:\n");
    NSArray *cases = @[
        @[made(SGDJMostPlayed, SGDJKindFamiliar, SGDJAboutNothing, nil, nil), @NO, @"Songs you played the most lately"],
        @[made(SGDJThrowback, SGDJKindFamiliar, SGDJAboutNothing, nil, nil), @NO, @"Songs you used to play a lot"],
        @[made(SGDJLiked, SGDJKindFamiliar, SGDJAboutNothing, nil, nil), @NO, @"From your Liked Songs"],
        @[made(@"r", SGDJKindRadio, SGDJAboutNothing, nil, @"Queen"), @NO, @"More like Queen"],
        @[made(@"r", SGDJKindRadio, SGDJAboutNothing, nil, @"{song}"), @NO, @"More like {song}"],
        @[made(@"r", SGDJKindRadio, SGDJAboutNothing, nil, nil), @NO, @"More like a song you know"],
        @[made(@"n", SGDJKindNew, SGDJAboutNothing, @"Discover Weekly", nil), @NO, @"New picks for you, from Discover Weekly"],
        @[made(@"n", SGDJKindNew, SGDJAboutNothing, @"Dein Mix der Woche", nil), @NO, @"New picks for you"],
        @[made(@"n", SGDJKindNew, SGDJAboutNothing, @"Discover Weekly", nil), @YES, @"You asked for something new"],
        @[made(@"p", SGDJKindPopular, SGDJAboutNothing, @"Mega Hit Mix", nil), @NO, @"Popular songs"],
        @[made(@"d", SGDJKindMix, SGDJAboutDecade, @"2000s Mix", nil), @NO, @"The 2000s, made for you"],
        @[made(@"g", SGDJKindMix, SGDJAboutGenre, @"Rock Mix", nil), @NO, @"Rock, made for you"],
        @[fitting(@"Evening Mix"), @NO, @"Evening, made for you"],
        @[fitting(@"Gentle Quiet Morning Mix"), @NO, @"Picked for right now"],
        @[made(@"a", SGDJKindMix, SGDJAboutArtist, @"Queen Mix", nil), @NO, @"More like Queen"],
        @[made(@"u", SGDJKindMix, SGDJAboutDaily, @"Daily Mix 3", nil), @NO, @"Close to what you usually play"],
        @[made(SGDJRequested, SGDJKindNow, SGDJAboutNothing, @"rainy day jazz", nil), @YES, @"You asked for rainy day jazz"],
        @[made(SGDJRequested, SGDJKindNow, SGDJAboutNothing, nil, nil), @YES, @"What you asked for"],
    ];
    for (NSArray *one in cases) {
        NSMutableDictionary *names = [NSMutableDictionary dictionary];
        NSString *reason = SGDJFilled(SGDJReason(one[0], [one[1] boolValue], names), names);
        CHECK([reason isEqualToString:one[2]], "%s", reason.UTF8String);
    }
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    CHECK(SGDJFactsOf(fitting(@"Gentle Quiet Morning Mix"), NO, @"s", nil, 2026, names) == SGDJFactMoment && SGDJFactsOf(fitting(@"Evening Mix"), NO, @"s", nil, 2026, names) == (SGDJFactMoment | SGDJFactMood), "a set that fits the moment says so");
}

static void lines(void) {
    printf("What it said:\n");
    // The kinds with the fewest lines of their own, over and over, with a greeting or a request's words before each.
    SGDJFacts facts[] = {SGDJFactDecade, SGDJFactGenre, SGDJFactUsual, SGDJFactAround, SGDJFactAsked, SGDJFactGoesOn, 0};
    for (int kind = 0; kind < 7; kind++) {
        NSArray *said = nil;
        NSMutableArray<NSArray *> *sets = [NSMutableArray array];
        BOOL again = NO, nothing = NO;
        for (int set = 0; set < 300; set++) {
            NSMutableArray *words = [NSMutableArray array];
            NSString *lead = SGDJLeadLine(set % 2 ? SGDJLeadGreeting : SGDJLeadRequest, NO, SGDJSaidLines(said), ^{ return drand48(); });
            if (lead) { [words addObject:lead]; said = SGDJSaidAlso(said, @[lead]); }
            NSArray *lines = SGDJIntroduction(facts[kind], SGDJSaidLines(said), ^{ return drand48(); });
            nothing |= !lines.count;
            [words addObjectsFromArray:lines];
            said = relaunched(SGDJSaidOfSet(said, lines));
            if (set % 5 == 0) said = SGDJSaidOfSet(said, nil);   // one without a word in between
            for (NSUInteger i = sets.count > SGDJSaidSets - 1 ? sets.count - (SGDJSaidSets - 1) : 0; i < sets.count; i++) again |= [sets[i] firstObjectCommonWithArray:words] != nil;
            [sets addObject:words];
        }
        CHECK(!again && !nothing && [said count] == SGDJSaidSets + 1, "no line twice within 10 sets in 300 of one kind, with a relaunch after each");
    }
}

static void taps(void) {
    printf("More and less:\n");
    SGDJSource *radio = made(@"radio", SGDJKindRadio, SGDJAboutNothing, nil, @"Queen");
    radio.from = @"mix";
    NSMutableArray<SGDJSource *> *sources = [@[
        made(@"now", SGDJKindNow, SGDJAboutNothing, nil, nil), made(@"known", SGDJKindFamiliar, SGDJAboutNothing, nil, nil), made(@"known 2", SGDJKindFamiliar, SGDJAboutNothing, nil, nil), made(@"mix", SGDJKindMix, SGDJAboutGenre, nil, nil),
        made(@"mix 2", SGDJKindMix, SGDJAboutGenre, nil, nil), made(@"new", SGDJKindNew, SGDJAboutNothing, nil, nil), made(@"popular", SGDJKindPopular, SGDJAboutNothing, nil, nil), radio,
    ] mutableCopy];
    NSDictionary *taste = @{@"mix": @3, @"new": @-2};
    BOOL alike = NO;
    for (SGDJSource *source in sources) for (NSUInteger set = 0; set < 12; set++) {
        SGDJSteer(sources, relaunched(SGDJTapped(nil, NO, source, NO, 1000)), @[], NO, 1010);
        SGDJSource *next = SGDJNextSource(sources, set, source.uri, taste, ^{ return drand48(); });
        alike |= !next || next.kind == source.kind || [next.from isEqualToString:source.uri];
    }
    CHECK(!alike, "after \"less\" comes a set of another kind, and no radio made from that one, also after a relaunch");

    SGDJSource *mix = sources[3];
    NSArray *less = SGDJTapped(nil, NO, mix, NO, 1000);
    BOOL held = NO;
    SGDJSteer(sources, less, @[], NO, 1000 + SGDJTapHolds - 1);
    for (NSUInteger set = 0; set < 60; set++) held |= SGDJNextSource(sources, set, nil, nil, ^{ return drand48(); }).kind == SGDJKindMix;
    SGDJSteer(sources, less, @[], NO, 1000 + SGDJTapHolds + 1);
    CHECK(!held && !mix.held, "that kind is held back for two hours, and no longer");
    SGDJSteer(sources, less, @[], NO, 1010);
    CHECK(SGDJNextSource(@[mix], 0, @"mix", nil, ^{ return 0.5; }) == mix, "and plays when there is nothing else");

    NSArray *more = SGDJTapped(less, YES, mix, NO, 2000);
    SGDJSteer(sources, more, @[@1500, @2100, @2200], NO, 2300);
    CHECK(SGDJNextSource(sources, 1, @"mix", nil, ^{ return 0.5; }) == mix, "after \"more\" the same source plays on, and the \"less\" before it is over");
    mix.spent = YES;
    CHECK(SGDJNextSource(sources, 1, @"mix", nil, ^{ return 0.5; }) == radio, "then the radio made from it");
    radio.spent = YES;
    CHECK([SGDJNextSource(sources, 1, @"mix", nil, ^{ return 0.5; }).uri isEqualToString:@"mix 2"], "then another of its kind");
    mix.spent = radio.spent = NO;
    SGDJSteer(sources, more, @[@2100, @2200, @2300], NO, 2400);
    CHECK(!mix.leaning && !mix.held, "for three sets");
    SGDJSteer(sources, SGDJTapped(more, NO, radio, NO, 2050), @[], NO, 2100);
    CHECK(radio.held && !radio.leaning && mix.leaning, "\"less\" of the radio since then holds it back, and the rest still leans");
    SGDJSteer(sources, SGDJTapped(nil, NO, mix, YES, 1000), @[], YES, 1010);
    BOOL during = mix.held;
    SGDJSteer(sources, SGDJTapped(nil, NO, mix, YES, 1000), @[], NO, 1010);
    CHECK(during && !mix.held, "a tap of a night that was not the listener's ends with it");
    SGDJSteer(sources, SGDJTapped(nil, NO, made(SGDJRequested, SGDJKindNow, SGDJAboutNothing, nil, nil), NO, 1000), @[], NO, 1010);
    CHECK(!sources[0].held, "less of a request holds back no kind");
    SGDJSource *like = made(SGDJRequested, SGDJKindNow, SGDJAboutNothing, @"songs like Abba", @"Abba");
    like.seed = @"spotify:artist:abba";
    NSMutableArray<SGDJSource *> *others = [sources mutableCopy];
    NSArray *liked = relaunched(SGDJTapped(nil, YES, like, NO, 1000));
    SGDJSteer(others, liked, @[], NO, 1010);
    SGDJSteer(others, liked, @[], NO, 1020);
    SGDJSource *abba = SGDJNextSource(others, 0, SGDJRequested, nil, ^{ return 0.5; });
    CHECK([abba.uri isEqualToString:@"spotify:station:artist:abba"] && [abba.seedName isEqualToString:@"Abba"] && others.count == sources.count + 1, "more of songs like an artist leans to that artist's radio, which is added once");
    SGDJSteer(others, SGDJTapped(liked, NO, like, NO, 1015), @[], NO, 1020);
    CHECK(abba.held && !abba.leaning && !radio.held, "and less of them since then takes that back, and holds back no other radio");
    SGDJSteer(sources, SGDJTapped(SGDJTapped(nil, NO, mix, NO, 5000), YES, sources[5], NO, 5001), @[], NO, 1010);
    CHECK(!mix.held && !sources[5].leaning, "taps from before the clock was set back do nothing");
    CHECK([taste isEqual:(@{@"mix": @3, @"new": @-2})] && !SGDJTapped(nil, NO, radio, NO, 1000)[0][@"song"], "a tap has no song in it");
    NSArray *many = nil;
    for (int i = 0; i < 500; i++) many = SGDJTapped(many, i % 2, mix, NO, i);
    CHECK(many.count == SGDJKeptTaps && [many.lastObject[@"at"] isEqual:@499], "the last %lu are kept", (unsigned long)many.count);

    SGDJSet *set = [SGDJSet new];
    set.source = radio; set.songs = @[@"a", @"b"]; set.account = @"me"; set.began = 5; set.reason = @"More like {seed}"; set.names = @{@"seed": @"Queen"};
    SGDJSet *back = SGDJSetsIn(relaunched(SGDJKeptOf(@[set])))[0];
    CHECK([back.songs isEqual:set.songs] && [back.source.uri isEqualToString:@"radio"] && back.source.kind == SGDJKindRadio && [back.source.from isEqualToString:@"mix"] && back.began == 5 && [SGDJFilled(back.reason, back.names) isEqualToString:@"More like Queen"],
          "a set and its reason survive a relaunch");

    set.source.named = @[set.songs[0], @"else"];
    CHECK([SGDJSetsIn(relaunched(SGDJKeptOf(@[set])))[0].source.named isEqual:@[set.songs[0]]], "and which of its songs was asked for by name");

    SGDJSource *asked = [SGDJSource source:SGDJRequested kind:SGDJKindNow];
    asked.tracks = @[@"a", @"b", @"c", @"d"]; asked.name = @"rain"; asked.ordered = YES; asked.following = @[@"spotify:station:album:x"];
    NSDictionary *request = relaunched(@[SGDJRequestKept(asked, [NSSet setWithObjects:@"a", @"b", nil], nil, @"Abba", @"me", 1000)])[0];
    SGDJSource *later = SGDJRequestIn(request);
    CHECK([later.tracks isEqual:(@[@"c", @"d"])] && [later.name isEqual:@"rain"] && later.ordered && [later.named isEqual:later.tracks] && !later.near && [later.following isEqual:asked.following] && [request[@"without"] isEqual:@"Abba"], "a request survives a relaunch, without the songs it has brought");
    CHECK(SGDJRequestStands(request, @"me", 1000 + 3600) && !SGDJRequestStands(request, @"me", 1000 + 7 * 3600) && !SGDJRequestStands(request, @"other", 1001) && !SGDJRequestStands(request, @"me", 900) && !SGDJRequestStands(nil, @"me", 1),
          "for the evening, and for the account that asked");
    NSDictionary *kind = SGDJRequestKept(nil, nil, @(SGDJKindNew), nil, @"me", 1000);
    CHECK([kind[@"kind"] isEqual:@(SGDJKindNew)] && !SGDJRequestIn(kind) && !SGDJRequestKept(nil, nil, nil, nil, @"me", 1) && !SGDJRequestKept(asked, nil, nil, nil, nil, 1), "one for something new does too, and nothing is kept when nothing was asked for");
    NSDictionary *without = relaunched(@[SGDJRequestKept(nil, nil, nil, @"Abba", @"me", 1000) ?: @{}])[0];
    CHECK([without[@"without"] isEqual:@"Abba"] && !without[@"kind"] && !SGDJRequestIn(without) && SGDJRequestStands(without, @"me", 1001), "and so does one that only leaves an artist out");
}

static double at(NSString *time) {
    NSISO8601DateFormatter *reader = [NSISO8601DateFormatter new];
    return [reader dateFromString:time].timeIntervalSince1970;
}

static void nights(void) {
    printf("Not me tonight:\n");
    NSTimeZone *berlin = [NSTimeZone timeZoneWithName:@"Europe/Berlin"], *newYork = [NSTimeZone timeZoneWithName:@"America/New_York"], *tokyo = [NSTimeZone timeZoneWithName:@"Asia/Tokyo"];
    double evening = at(@"2026-12-20T22:00:00+01:00"), morning = at(@"2026-12-21T06:00:00+01:00");
    NSArray *on = relaunched(SGDJNightBegins(nil, evening, berlin));
    CHECK(SGDJNightEnds(on, berlin) == morning && SGDJNightEnds(SGDJNightsAt(on, morning - 1, berlin, NO), berlin) == morning, "it is on until 6:00, also after a relaunch");
    NSArray *over = relaunched(SGDJNightsAt(on, morning, berlin, NO));
    CHECK(!SGDJNightEnds(over, berlin), "and ends by itself then");
    CHECK([over isEqual:SGDJNightsAt(on, morning + 5 * 86400, berlin, NO)], "at 6:00 too when the app is opened days later");
    CHECK(SGDJNightEnds(SGDJNightBegins(nil, at(@"2026-12-21T02:00:00+01:00"), berlin), berlin) == morning, "after midnight it is the same morning");
    CHECK(SGDJNightEnds(SGDJNightBegins(nil, at(@"2026-10-24T22:00:00+02:00"), berlin), berlin) == at(@"2026-10-25T06:00:00+01:00"), "also in the night the clocks change");
    double west = at(@"2026-12-21T06:00:00-05:00");
    CHECK(SGDJNightEnds(on, newYork) == west && SGDJNightEnds(SGDJNightsAt(on, west - 1, newYork, NO), newYork) && !SGDJNightEnds(SGDJNightsAt(on, west, newYork, NO), newYork), "flown west, it ends at 6:00 there");
    CHECK(!SGDJNightEnds(SGDJNightsAt(on, at(@"2026-12-21T06:00:00+09:00"), tokyo, NO), tokyo), "and flown east at 6:00 there");
    CHECK(SGDJNightEnds(on, [NSTimeZone timeZoneForSecondsFromGMT:-11 * 3600]) <= evening + 86400, "but after a day at the latest");

    SGPlay *(^play)(NSString *, double) = ^(NSString *uri, double end) { SGPlay *one = [SGPlay new]; one.uri = uri; one.end = (int64_t)end; one.ms = 180000; return one; };
    NSArray *plays = @[play(@"before", evening - 1), play(@"over its start", evening + 60), play(@"in it", evening + 3600), play(@"over its end", morning + 60), play(@"after", morning + 3600)];
    CHECK([[SGDJPlaysWithout(over, plays) valueForKey:@"uri"] isEqual:(@[@"before", @"after"])], "the songs of the night do not count, those before and after do");
    CHECK([[SGDJPlaysWithout(on, plays) valueForKey:@"uri"] isEqual:@[@"before"]], "nor while it is on");
    CHECK([SGDJTopSongs(SGDJPlaysWithout(over, @[play(@"spotify:track:n", evening + 3600), play(@"spotify:track:n", evening + 4000), play(@"spotify:track:l", morning + 3600)]), (int64_t)morning + 7200, 50) isEqual:@[@"spotify:track:l"]], "a song played over and over in it is not one of the most played");
    NSArray *stopped = SGDJNightsAt(on, evening + 600, berlin, YES);
    CHECK(!SGDJNightEnds(stopped, berlin) && [[SGDJPlaysWithout(stopped, plays) valueForKey:@"uri"] isEqual:(@[@"before", @"in it", @"over its end", @"after"])], "ended by hand, the songs after that count");
    NSArray *back = SGDJNightsAt(on, evening - 3600, berlin, NO);
    CHECK(!SGDJNightEnds(back, berlin) && [[SGDJPlaysWithout(back, plays) valueForKey:@"uri"] isEqual:(@[@"before", @"in it", @"over its end", @"after"])], "a clock set back to before its start ends it, and later songs count");
    NSArray *all = nil;
    for (int day = 0; day < 100; day++) all = SGDJNightBegins(all, evening + day * 86400, berlin);
    CHECK(all.count <= 33 && all.count >= 31, "the nights of a month are kept (%lu)", (unsigned long)all.count);
}

int DJMemoryChecks(void) {
    reasons();
    lines();
    taps();
    nights();
    return sFailed;
}
