// How a set reaches the player (measured on Spotify 9.1.90, simulator, 2026-12-22):
//  - The first set is a context of the mod's own, spotify:internal:vitrine-dj:<id>, with the songs in it. Under a playlist's
//    address the core asks the server for the songs instead, and a context made by +contextForURI: carries a url that
//    does the same, so only the uri is set. Its id is new at each start: under the address already playing, the core
//    starts the song that is on again and leaves out the new songs.
//  - Later sets are written into the queue as songs of the context. -updateWithContext: answers yes and adds nothing.
//    The core keeps them as it keeps hand-queued songs, in whatever is played next, so they are taken out there.
// Both of Spotify's messages (SGDJMessages.h) pass SPTEsperantoCosmosTransport, the core's one door for them.
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Core/SGLanguage.h"
#import "Headers/SPTPlayer.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/AlbumQueue/AlbumQueue.h"
#import "Shared/ArtistBlock/ArtistBlock.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/ListeningStats/ListeningStats.h"
#import "Shared/ListeningStats/SGPlayLog.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/LyricsTranslation/LyricsTranslation.h"
#import "Shared/Navigation/Links.h"
#import "Shared/Player/EpisodeStep.h"
#import "Shared/Player/PlayerEvents.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/PlayerVoice.h"
#import "Shared/Player/SGAlbumPlaces.h"
#import "Shared/Player/SleepTimer.h"
#import "Shared/Player/SpeedPitch.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"
#import "Shared/SpotifyPrefs/SpotifyPrefs.h"
#import "PlayerQueue.h"
#import "SGDJOrder.h"
#import "SGDJMatches.h"
#import "SGDJMessages.h"
#import "SGDJMoment.h"
#import "SGDJRefusal.h"
#import "SGDJRequest.h"
#import "SGDJLearning.h"
#import "SGDJLines.h"
#import "SGDJMemory.h"
#import "SGDJSeason.h"
#import "SGDJSets.h"
#import "SGDJShow.h"
#import "SGDJSinging.h"
#import "SGDJVoice.h"
#import "VitrineDJ.h"

static NSString *const kDaylist = @"spotify:playlist:37i9dQZF1EP6YuccBxUcC1";
static NSString *const kSearch = @"spotify:search:";
#define kRequest SGDJRequested
enum { kRecent = 300, kMostPlayed = 50, kGiveUpAfter = 3, kAISongs = 15, kMatchedOfList = 50, kCrossfade = 15, kYearSongs = 60, kTrackName = 2, kTrackArtist = 4, kTrackDuration = 7, kArtistID = 1, kArtistName = 2 };

@interface SGDJReading : NSObject   // SGDJReading.swift
@property (class, nonatomic, readonly) BOOL available;
+ (void (^)(void))of:(NSString *)request done:(void (^)(SGDJReading *reading))done;
@property (nonatomic, copy) NSArray<NSString *> *names, *avoid, *searches;
@end

@interface SGDJWriting : NSObject   // SGDJWriting.swift
+ (BOOL)knows:(NSString *)language;
@end
@interface SPTEsperantoCosmosTransport : NSObject
- (id)callSingle:(NSString *)service method:(NSString *)method payload:(NSData *)payload onResponse:(void (^)(NSData *answer))done;
@end

@interface SPTPlayerContextPage : NSObject
@property (nonatomic, copy) NSArray *tracks;
@end
@interface SPTPlayerContext : NSObject
@property (nonatomic, copy) NSURL *URI;
@property (nonatomic, copy) NSArray *pages;
@property (nonatomic, copy) NSDictionary *metadata;
@end
@interface SPTPlayerOptionOverrides : NSObject
@property (nonatomic, copy) NSNumber *repeatingContext, *repeatingTrack, *shufflingContext;
@end
@interface SPTPlayOptions : NSObject
@property (nonatomic, copy) SPTPlayerOptionOverrides *playerOptionsOverride;
@end
@protocol SGVitrineDJPlayer <SPTPlayer>
- (id)playContext:(SPTPlayerContext *)context options:(SPTPlayOptions *)options;
@end
@interface SPTEsperantoLifetimeImpl : NSObject
- (instancetype)initWithCancelBlock:(void (^)(void))block;
@end

@interface SGVitrineDJ : NSObject <SGPlayerStateObserver, SGDJStudio>
@end

static SGVitrineDJ *sDJ;                              // set where the hooks are installed
static SGDJShow *sShow;                               // decides when sets are made, played and introduced
static NSMutableArray<SGDJSource *> *sSources;        // nil until the first set
static NSMutableDictionary<NSString *, NSNumber *> *sLists;   // sections and searches still to be read for playlists, and their kinds
static SGDJSource *sRequest;                          // what the user asked for, first until it runs out
static NSNumber *sKind;                               // or one of the DJ's own kinds
static NSString *sAsked;                              // the words of that request, for "more upbeat" after it
static NSString *sSaid;                               // what the listener typed
static NSMutableSet<NSString *> *sTried;              // what it was played from, left out when the listener skips on
static void (^sNext)(void);                           // plays the next thing that fits it; nil when there is none
static NSUInteger sSkips, sMisses;                    // songs skipped in a row, and matches given up for that
static NSString *sWithout;                            // the artist the user does not want, until they ask for music again
static NSUInteger sSet, sStart, sPicks;               // sets picked since launch, starts asked for, and times a set was to be picked
static NSSet<NSString *> *sNamed;                     // the songs that the listener asked for by name, or by their album or artist
static SGDJChoice *sChoice;                           // what the request was understood as, nil for songs that an AI named
static BOOL sGoesOn;                                  // a set of what was asked for was picked
static NSMutableSet<NSString *> *sGiven;              // the songs of its sets
static NSString *sTitle, *sDetail;                    // what was understood of a request, for the banner when it plays
static NSString *sHeard;                              // the last song of an ordinary set that played to its end, this session
static SGDJSource *sRadio;                            // the radio made from it, from another familiar song or from an artist
static NSMutableDictionary<NSString *, NSString *> *sNames, *sBy;   // of songs and artists, by address; and the name of a song's artist
static NSSet<NSString *> *sListened;                  // SGDJListened's, of when the sources were found
static NSSet<NSString *> *sFound;                     // good finds (SGDJTaste.h) that the listener has played by themselves, before the DJ or after; nil when that is not known
static NSMutableSet<NSString *> *sBrought;            // those picked in this launch: their set may not have played, and one by a blocked artist never does
static NSUInteger sLooks;                             // mixes judged for the set being picked
static NSString *sArtist;                             // whose radio came last
static NSString *sLast;                               // the source of the last set
static NSMutableDictionary<NSString *, NSString *> *sFrom;   // a song's source
static SPTPlayerState *sPlaying;                      // the last state of a session of ours
static SPTPlayerState *sOn;                           // and of whatever plays
static NSInteger sAlone;                              // songs that ended by themselves since the listener last touched anything
static SGPlace *sBack;                                // what the DJ cut off, nil when nothing can go back to it
static NSString *sBackTo;                             // the album or playlist, nil when its name is not known
static __weak SPTPlayerState *sLeft;                  // the player's last report for the account before
static double sBackUntil;                             // when it is offered no longer, in Unix seconds
static const double kBackFor = 5 * 60;                // the DJ can start by accident, by a hold on a tab or the mini player
static SGDJSource *sGrows;                            // the radio of a song that the listener showed they want more of: the next set, until it plays

static NSString *sEnding;                             // the last song of the listener's album or playlist, which the DJ is ready to go on after
static NSString *sComes;                              // the song of autoplay's that is listed after it
static NSSet<NSString *> *sEnded;                     // the songs of it that were played
static BOOL sTakes;                                   // the DJ takes over from Spotify's autoplay, and the player was not told yet
static const double kBlends = 1.5;                    // seconds of a song that are left when it was not played to its end
static NSString *sTakesFrom;                          // which song of autoplay's, and since when
static double sTakesSince;
static const double kTakesWithin = 2;                 // the song is silent for 3.5 s (kHush and kHolds in SGDJShow.m), in which the DJ's has to begin

static __weak SPTEsperantoCosmosTransport *sTransport;   // the one that Spotify's own calls about playlists take. Any thread.

static double (^const chance)(void) = ^double { return arc4random_uniform(1u << 30) / (double)(1u << 30); };

static BOOL isOurs(SPTPlayerState *state) { return [SGURIString(state.contextURI) hasPrefix:SGDJMark]; }

NSDictionary *SGDJKept(void) { return [NSUserDefaults.standardUserDefaults dictionaryForKey:SGKeyVitrineDJMemory] ?: @{}; }

void SGDJKeep(NSDictionary<NSString *, id> *changes) {
    NSMutableDictionary *kept = [SGDJKept() mutableCopy];
    [kept addEntriesFromDictionary:changes];
    [kept removeObjectsForKeys:[changes allKeysForObject:NSNull.null]];
    SGPrefsWriteUnmemoized(^{ [NSUserDefaults.standardUserDefaults setObject:kept forKey:SGKeyVitrineDJMemory]; });
    if (changes[@"accounts"]) [sShow look];   // a set that is ready can have an artist who was just left out (stands:)
}
static void remember(NSArray *recent) {
    SGDJKeep(@{@"recent": recent.count > kRecent ? [recent subarrayWithRange:NSMakeRange(recent.count - kRecent, kRecent)] : recent});
}

NSArray<NSString *> *SGDJSaid(void) { return SGDJSaidLines(SGDJKept()[@"said"]); }
void SGDJSay(NSArray<NSString *> *lines) { SGDJKeep(@{@"said": SGDJSaidAlso(SGDJKept()[@"said"], lines)}); }

static double unixNow(void) { return NSDate.date.timeIntervalSince1970; }

// The nights that were not the listener's. One that is over is stored with its end.
static NSArray<NSDictionary *> *nights(void) {
    NSArray *kept = SGDJKept()[@"nights"], *now = SGDJNightsAt(kept, unixNow(), NSTimeZone.localTimeZone, NO);
    if (now != kept) SGDJKeep(@{@"nights": now});
    return now;
}
// When the one that is on ends, 0 for none.
static double nightEnds(void) { return SGDJNightEnds(nights(), NSTimeZone.localTimeZone); }

static NSUInteger sWaits;                             // the start that songs are looked for, 0 for none
static NSString *sWaiting;                            // the title of the notice that says so

// While songs are looked for. The notice stays until one of the two below.
static const NSUInteger kQuoted = 28;   // characters of a request that a banner quotes while the DJ looks
static void waiting(NSString *title, NSString *detail) {
    title = [title stringByAppendingString:@"…"];
    sWaiting = title;
    [SGAlbumQueueNotice showIn:nil title:title detail:detail symbol:SGNoticeWorking persistent:YES];
}
static void waitsNoMore(void) {
    sWaits = 0;
    if (sWaiting) [SGAlbumQueueNotice hideTitled:sWaiting];
    sWaiting = nil;
}
static NSString *const kFails = @"exclamationmark.circle", *const kPlays = @"checkmark.circle";
static NSDictionary<NSString *, NSString *> *sOutcome;   // of what the last shortcut asked for, nil until it is known
static void tell(NSString *title, NSString *detail, NSString *symbol) {
    // What plays is told of just before it does, and -began:again:sets: comes after.
    if (![symbol isEqualToString:kPlays]) sOutcome = @{[symbol isEqualToString:kFails] ? @"failed" : @"said": title};
    sWaits = 0;
    sWaiting = nil;
    [SGAlbumQueueNotice showIn:nil title:title detail:detail symbol:symbol];
}
static void notice(NSString *title) { tell(SGL(title), nil, kFails); }

// What a shortcut asked for does not come any more, because the listener chose something else. That is no failure.
static void dropsOutcome(void) { sOutcome = sOutcome ?: @{@"said": @""}; }

static NSString *filled(NSString *format, NSString *name) { return [SGL(format) stringByReplacingOccurrencesOfString:@"%@" withString:name]; }

#pragma mark - Sources

// Nil when it is there already.
static SGDJSource *addSource(NSString *uri, SGDJKind kind, double share) {
    if ([uri isEqualToString:SGDJPlaylistURI] || [[sSources valueForKey:@"uri"] containsObject:uri]) return nil;
    SGDJSource *source = [SGDJSource source:uri kind:kind];
    source.share = share;
    [sSources addObject:source];
    return source;
}

// `ask` for each of `items` at once, then `done` with the answers there are, in the order of the items. Main queue.
static void each(NSArray *items, void (^ask)(id item, void (^answer)(id)), void (^done)(NSArray *answers)) {
    NSMutableArray *answers = [NSMutableArray array];
    dispatch_group_t group = dispatch_group_create();
    [items enumerateObjectsUsingBlock:^(id item, NSUInteger i, BOOL *stop) {
        [answers addObject:NSNull.null];
        dispatch_group_enter(group);
        ask(item, ^(id answer) {
            if (answer) answers[i] = answer;
            dispatch_group_leave(group);
        });
    }];
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        [answers removeObject:NSNull.null];
        done(answers);
    });
}

// Before each set: a list that did not load is asked again, and all of them when they were read a day ago.
static const double kListsLife = 24 * 3600, kListsAgain = 3600;
static void findSources(void (^done)(void)) {
    dispatch_group_t group = dispatch_group_create();
    // The mixes are one account's own, and another can sign in without Spotify being closed.
    static NSString *whose;
    NSString *account = SGDJAccount();
    if (account && whose && ![account isEqualToString:whose]) {
        sSources = nil;
        sRadio = nil;
        sHeard = sArtist = nil;
        sGrows = nil;
    }
    whose = account ?: whose;
    static double listsRead;
    double now = unixNow();
    // The old ones stand when most of the new do not load, as offline, and are tried again an hour later.
    NSMutableArray<SGDJSource *> *old = nil;
    NSMutableDictionary<NSString *, NSNumber *> *oldLists = sLists;
    SGDJSource *oldRadio = sRadio;
    if (sSources && fabs(now - listsRead) > kListsLife) {
        SGLog(@"vitrine dj: the lists are a day old, read again");
        old = sSources;
        sSources = nil;
        sRadio = nil;
    }
    for (SGDJSource *source in sSources) {
        if (![source.uri isEqualToString:kDaylist] || !source.tracks || SGDJSamePart(source.loaded, now, NSTimeZone.localTimeZone)) continue;
        source.tracks = source.artists = nil;
        source.spent = NO;
    }
    NSDictionary<NSString *, NSNumber *> *mixes = @{
        @"0JQ5DACFo5h0jxzOyHOsIo": @(SGDJAboutDaily),
        @"0JQ5DACFo5h0jxzOyHOsIc": @(SGDJAboutMood),
        @"0JQ5DACFo5h0jxzOyHOsI9": @(SGDJAboutGenre),
        @"0JQ5DACFo5h0jxzOyHOsIa": @(SGDJAboutArtist),
        @"0JQ5DACFo5h0jxzOyHOsIb": @(SGDJAboutDecade),
        @"0JQ5DATaxswzruE2nWp3Lr": @(SGDJAboutMood),   // 50 more moods and activities: Cooking Mix, Road Trip Mix
    };
    if (!sSources) {
        listsRead = now;
        sSources = [NSMutableArray array];
        addSource(kDaylist, SGDJKindNow, 1);
        addSource(SGDJLiked, SGDJKindFamiliar, 2);
        addSource(@"spotify:playlist:37i9dQZF1DXcBWIGoYBM5M", SGDJKindPopular, 1);   // Today's Top Hits
        addSource(@"spotify:playlist:37i9dQZF1DXbYM3nMM0oPk", SGDJKindPopular, 1);   // Mega Hit Mix
        dispatch_group_enter(group);
        NSArray<NSDictionary *> *others = nights();
        NSMutableArray<SGDJSource *> *sources = sSources;
        NSSet<NSString *> *finds = SGDJTasteNow().finds;
        [SGListeningLog() read:^(NSArray<SGPlay *> *all) {
            [SGListeningChosenLog() read:^(NSArray<SGPlay *> *chosen) {
                // An imported history can hold years of plays.
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    NSArray<SGPlay *> *log = SGDJPlaysWithout(others, SGDJOwnPlays(all, chosen));
                    int64_t now = (int64_t)NSDate.date.timeIntervalSince1970;
                    NSSet<NSString *> *listened = SGDJListened(log, now);
                    NSArray<NSString *> *played = SGDJTopSongs(log, now, kMostPlayed);
                    NSArray<NSString *> *before = SGDJThrowbacks(log, all, now, kMostPlayed);
                    NSMutableSet<NSString *> *found = [NSMutableSet set];
                    if (finds.count) for (SGPlay *play in log) if (play.uri && [finds containsObject:play.uri]) [found addObject:play.uri];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        sListened = listened;
                        if (sSources == sources) sFound = finds ? found : nil;
                        if (sSources == sources && played.count >= SGDJSetMinimum) addSource(SGDJMostPlayed, SGDJKindFamiliar, 1).tracks = played;
                        if (sSources == sources && before.count >= SGDJSetMinimum && SGEnabled(SGKeyListeningStats)) addSource(SGDJThrowback, SGDJKindFamiliar, 1).tracks = before;
                        dispatch_group_leave(group);
                    });
                });
            }];
        }];
        // Made For You's sections are listed at /playlist/v2/genre/0JQ5DAt0tbjZptfcdMSKl3, without names, and "2026 in
        // Music"'s at /playlist/v2/genre/0JQ5DAqbMKFC7do0jUgBzi.
        sLists = [@{
            @"0JQ5DACFo5h0jxzOyHOsIe": @(SGDJKindFamiliar),   // On Repeat, Repeat Rewind, daylist, Spotify's DJ
            @"0JQ5DACFo5h0jxzOyHOsIf": @(SGDJKindNew),        // Discover Weekly, Release Radar
            @"0JQ5IMCbQBLmgKhjXC6vSz": @(SGDJKindPopular),    // 2026 Most Streamed: Top Tracks and Top Artists of 2026
            // No page lists these, and their ids differ for each listener.
            [kSearch stringByAppendingString:@"Your Top Songs"]: @(SGDJKindFamiliar),   // one for each year
            [kSearch stringByAppendingString:@"Your All-Time Top Songs"]: @(SGDJKindFamiliar),
        } mutableCopy];
        for (NSString *list in mixes) sLists[list] = @(SGDJKindMix);
    }
    NSMutableDictionary<NSString *, NSNumber *> *lists = sLists;
    NSMutableArray<SGDJSource *> *into = sSources;
    NSUInteger asked = lists.count;
    [[sLists copy] enumerateKeysAndObjectsUsingBlock:^(NSString *list, NSNumber *kind, BOOL *stop) {
        dispatch_group_enter(group);
        void (^read)(NSArray<NSString *> *, BOOL) = ^(NSArray<NSString *> *playlists, BOOL answered) {
            if (sSources != into) { dispatch_group_leave(group); return; }   // another account's by now
            if (answered) [sLists removeObjectForKey:list];
            // The mixes of one section count as one together: a section of 50 would leave the six Daily Mixes no turn.
            SGDJAbout about = mixes[list].integerValue;
            for (NSString *uri in playlists) {
                SGDJSource *source = addSource(uri, kind.integerValue, about ? 1.0 / playlists.count : 1);
                source.about = about;
                // Daily Mixes are made from what the listener plays. The other lists hold every decade, genre and mood there is.
                source.unproven = about && about != SGDJAboutDaily;
            }
            dispatch_group_leave(group);
        };
        if ([list hasPrefix:kSearch]) {
            SGSpotifySearch(@"playlist", [list substringFromIndex:kSearch.length], ^(NSData *answer) { read(SGDJOwnPlaylistsIn(answer), answer != nil); });
        } else {
            SGSpotifyJSON([@"playlist/v2/section/" stringByAppendingString:list], ^(id json, NSInteger status) { read(SGDJPlaylistsIn(json), json || status == 404); });
        }
    }];
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        SGLog(@"vitrine dj: %lu sources, %lu lists did not load", (unsigned long)sSources.count, (unsigned long)sLists.count);
        if (old && sLists == lists && lists.count * 2 > asked) {   // another account can have come meanwhile
            sSources = old;
            sLists = oldLists;
            sRadio = oldRadio;
            listsRead = now - kListsLife + kListsAgain;
        }
        done();
    });
}

// How the DJ weighs its sources, kinds and playlists. Until 2026-12 a playlist had one number, up to 3 either way, which counts on a little.
static NSDictionary<NSString *, NSNumber *> *weights(void) {
    NSMutableDictionary *weights = [NSMutableDictionary dictionaryWithDictionary:[SGDJTasteNow() weightsAt:unixNow()]];
    NSDictionary *own = SGDJOwn();
    NSDictionary<NSString *, NSNumber *> *before = own[@"taste"];
    for (NSString *source in before) if (!own[@"told"][source] && !own[@"forgot"][source]) weights[source] = @([weights[source] doubleValue] + 0.3 * before[source].doubleValue);
    // And by how its songs sound, for those that were looked at.
    SGDJTaste *taste = SGDJTasteNow();
    double at = unixNow();
    BOOL late = !SGDJWanted(sSources);   // the hour does not change what they asked for
    for (SGDJSource *source in sKind ? @[] : sSources) if (source.traits.count) {   // not for a kind that was asked for
        double lean = 0;
        for (NSArray<NSString *> *song in source.traits) lean += [taste leanTo:song late:late at:at];
        if (taste) weights[source.uri] = @([weights[source.uri] doubleValue] + MIN(1.6, MAX(-1.6, lean / source.traits.count)));
    }
    double fitting = sKind ? 0 : SGDJFitting(sSources);
    if (fitting) for (SGDJSource *source in sSources) if (source.fits) weights[source.uri] = @([weights[source.uri] doubleValue] + fitting);
    return weights;
}

#pragma mark - The moment

enum { kMoodsAtOnce = 4, kMoodsMost = 300 };
// The names of the mood and activity lists by address, which only a list itself says. They are kept, as it takes a request each.
static NSDictionary<NSString *, NSString *> *moods(void) { return SGDJKept()[@"moods"] ?: @{}; }

static NSInteger fitsNow(NSString *name) { return SGDJFitsMoment(name, unixNow(), NSTimeZone.localTimeZone, [SGDJOutput() isEqualToString:AVAudioSessionPortCarAudio]); }

// Marks the lists that go with the hour, the day or the car, and leaves out of this set those that do not. What the listener wants more of stays.
static void markMoment(void) {
    NSDictionary<NSString *, NSString *> *names = moods();
    NSUInteger fit = 0, not = 0;
    for (SGDJSource *source in sSources) if (source.about == SGDJAboutMood) {
        NSInteger fits = fitsNow(source.name ?: names[source.uri]);
        source.fits = fits > 0;
        if (fits < 0 && !source.leaning) source.missed = YES;
        fit += fits > 0;
        not += fits < 0;
    }
    SGLog(@"vitrine dj: %lu mood lists fit now and %lu do not", (unsigned long)fit, (unsigned long)not);
}

// Reads some of the names that are not known yet, once the set that is picked has its songs.
static void learnMoods(void) {
    NSMutableDictionary<NSString *, NSString *> *names = [NSMutableDictionary dictionaryWithDictionary:moods()];
    NSMutableArray<SGDJSource *> *unknown = [NSMutableArray array];
    for (SGDJSource *source in sSources) if (source.about == SGDJAboutMood && !names[source.uri]) {
        if (source.name) names[source.uri] = source.name;
        else if (unknown.count < kMoodsAtOnce) [unknown addObject:source];
    }
    void (^keep)(void) = ^{ if (![names isEqual:moods()]) SGDJKeep(@{@"moods": names.count > kMoodsMost ? NSNull.null : names}); };
    if (!unknown.count) { keep(); return; }
    each(unknown, ^(SGDJSource *source, void (^answer)(id)) {
        SGSpotifyJSON([@"context-resolve/v1/" stringByAppendingString:source.uri], ^(id json, NSInteger status) {
            if (json || status == 404) names[source.uri] = SGDJNameIn(json) ?: @"";
            answer(nil);
        });
    }, ^(NSArray *none) { keep(); });
}

typedef void (^SetDone)(NSArray<NSString *> *songs, SGDJSource *source);   // nil for no songs
// `then`, unless a set is to be picked anew meanwhile: it would take songs of the request that asked for that.
static dispatch_block_t unlessAnew(dispatch_block_t then) {
    NSUInteger pick = sPicks;
    return ^{ if (pick == sPicks) then(); };
}
static void (^unlessAnewWith(void (^then)(id)))(id) {
    NSUInteger pick = sPicks;
    return ^(id answer) { if (pick == sPicks) then(answer); };
}
static void nextSet(NSUInteger failures, SetDone done);
static void newSet(SetDone done);

// A source as the log names it: without the words of a request.
static NSString *logged(SGDJSource *source) {
    return [source.uri isEqualToString:kRequest] ? @"a request" : source.uri;
}

// The addresses of the artists that are skipped as they come up (ArtistSkip.x), nil for none.
static NSSet<NSString *> *blockedArtists(void) {
    NSArray<NSDictionary *> *blocked = SGFlag(SGKeyArtistBlock, NO) ? SGBlockedArtists() : nil;
    return blocked.count ? [NSSet setWithArray:[blocked valueForKey:SGArtistURI]] : nil;
}

// `songs` without those the listener hid.
static NSArray<NSString *> *shown(NSArray<NSString *> *songs) {
    NSSet<NSString *> *hidden = SGDJTasteNow().hidden;
    return hidden.count ? [songs filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"NOT SELF IN %@", hidden]] : songs;
}

static NSMutableDictionary<NSString *, NSArray<NSString *> *> *sTraits;   // what songs sound like (SGDJOrder.h), as far as it was looked up

static void readSound(NSMutableDictionary<NSString *, SGDJSound *> *sounds, NSString *song, uint64_t kind, NSArray<SGPBField *> *message) {
    if (kind != SGDJMetadataTempo && kind != SGDJMetadataWords) return;
    if (!sounds[song]) sounds[song] = [SGDJSound new];
    [sounds[song] read:message kind:kind];
}

static NSDictionary<NSString *, NSArray<NSString *> *> *traitsIn(NSDictionary<NSString *, SGDJSound *> *sounds) {
    NSMutableDictionary *traits = [NSMutableDictionary dictionary];
    for (NSString *song in sounds) traits[song] = sounds[song].traits;
    return traits;
}

static void keepTraits(NSDictionary<NSString *, NSArray<NSString *> *> *traits) {
    if (!sTraits) sTraits = [NSMutableDictionary dictionary];
    for (NSString *song in traits) if (traits[song].count >= sTraits[song].count) sTraits[song] = traits[song];   // an answer can lack the words
}

// Looks up those of `songs` that are not known, for what the DJ learns of them.
static void askTraits(NSArray<NSString *> *songs) {
    static NSMutableSet<NSString *> *asked;
    if (!asked) asked = [NSMutableSet set];
    songs = [songs filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *song, NSDictionary *bindings) { return !sTraits[song] && ![asked containsObject:song]; }]];
    if (!songs.count || !SGEnabled(SGKeyVitrineDJLearns)) return;
    [asked addObjectsFromArray:songs];
    SGSpotifyMetadata(SGMetadataRequest(songs, @[@(SGDJMetadataTempo), @(SGDJMetadataWords)]), ^(NSData *data, NSInteger status, NSError *error) {
        NSMutableDictionary<NSString *, SGDJSound *> *sounds = [NSMutableDictionary dictionary];
        SGMetadataEach(data, ^(NSString *uri, uint64_t kind, NSArray<SGPBField *> *message) { readSound(sounds, uri, kind, message); });
        NSDictionary *traits = traitsIn(sounds);
        dispatch_async(dispatch_get_main_queue(), ^{
            keepTraits(traits);
            if (status != 200) [asked minusSet:[NSSet setWithArray:songs]];
        });
    });
}

// `songs` but the blocked ones and those of the artist the user does not want, nil when the artists of the latter could not be read, and
// the seconds of each as far as known. Artists that they told the DJ to leave out stay out as well, but for songs `asked` for by
// name, and so do those they mostly skip, in a set that nobody asked for and as long as enough songs are left.
// What was asked for is not taken apart: when most of it is by an artist who was left out, it was for them. One request, with the names that the voice says and, for a set that nobody asked for, how the songs sound. It is not made when nothing needs it.
static void lookUp(NSArray<NSString *> *songs, NSString *leftOut, BOOL asked, BOOL order, void (^done)(NSArray<NSString *> *songs, NSDictionary<NSString *, NSNumber *> *lengths, NSDictionary<NSString *, SGDJSound *> *sounds)) {
    NSString *name = SGLyricsFoldedText(leftOut);
    NSSet<NSString *> *blocked = blockedArtists();
    BOOL featured = SGFlag(SGKeyArtistBlockFeatured, NO);
    songs = [songs filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *song, NSDictionary *bindings) { return !SGSongBlocked(song); }]];
    SGDJTaste *taste = SGDJTasteNow();
    double at = unixNow();
    if (![taste leavesOutAnyAt:at]) taste = nil;
    BOOL strict = name.length || taste.neverPlaysAny;
    BOOL leans = order && !asked && [SGDJTasteNow() leansAt:at];
    if (!songs.count || (!name.length && !blocked && !taste && !leans && SGDJVoiceSilence())) {
        done(songs, @{}, nil);
        return;
    }
    __block BOOL over = NO;
    void (^once)(NSArray *, NSDictionary *, NSDictionary *) = ^(NSArray *kept, NSDictionary *lengths, NSDictionary *sounds) {
        if (over) return;
        over = YES;
        done(kept, lengths, sounds);
    };
    // A set can start without the lengths, but not with an unwanted artist. A blocked one is skipped when it plays.
    // Only for how its songs sound it waits less.
    double wait = !blocked && !taste && SGDJVoiceSilence() ? 0.5 : 2;
    if (!strict) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ once(songs, @{}, nil); });
    SGSpotifyMetadata(SGMetadataRequest(songs, order ? @[@(SGMetadataTrack), @(SGDJMetadataTempo), @(SGDJMetadataWords)] : @[@(SGMetadataTrack)]), ^(NSData *data, NSInteger status, NSError *error) {
        NSMutableDictionary<NSString *, SGDJSound *> *sounds = [NSMutableDictionary dictionary];
        NSMutableSet<NSString *> *wanted = [NSMutableSet set], *skipped = [NSMutableSet set];
        NSMutableDictionary<NSString *, NSString *> *artists = [NSMutableDictionary dictionary];   // the main one of each song
        NSMutableDictionary *lengths = [NSMutableDictionary dictionary], *names = [NSMutableDictionary dictionary], *by = [NSMutableDictionary dictionary];
        SGMetadataEach(data, ^(NSString *uri, uint64_t kind, NSArray<SGPBField *> *track) {
            if (kind != SGMetadataTrack) {
                readSound(sounds, uri, kind, track);
                return;
            }
            uint64_t length = SGPBFirst(track, kTrackDuration).varint >> 1;   // milliseconds as a signed number: the lowest bit is the sign
            if (length) lengths[uri] = @(length / 1000.0);
            names[uri] = SGDJSpokenTitle(SGPBText(SGPBFirst(track, kTrackName)));
            by[uri] = SGPBText(SGPBFirst(SGPBParse(SGPBFirst(track, kTrackArtist).payload), kArtistName));
            BOOL unwanted = NO, main = YES;
            for (SGPBField *field in track) {
                if (field.number != kTrackArtist) continue;
                NSArray<SGPBField *> *artist = SGPBParse(field.payload);
                if (name.length && [SGLyricsFoldedText(SGPBText(SGPBFirst(artist, kArtistName))) isEqualToString:name]) unwanted = YES;
                NSString *address = SGMetadataURI(@"artist", SGPBFirst(artist, kArtistID).payload);
                if ((main || featured) && [blocked containsObject:address ?: @""]) [skipped addObject:uri];
                if (main) artists[uri] = address;
                main = NO;
            }
            if (!unwanted) [wanted addObject:uri];
        });
        NSArray *kept = !name.length ? (strict && status != 200 && !artists.count ? nil : songs) : wanted.count || status == 200 ? [songs filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF IN %@", wanted]] : nil;
        kept = [kept filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"NOT SELF IN %@", skipped]];
        NSDictionary *traits = traitsIn(sounds);
        dispatch_async(dispatch_get_main_queue(), ^{
            [sNames addEntriesFromDictionary:names];
            [sBy addEntriesFromDictionary:by];
            keepTraits(traits);
            NSMutableSet<NSString *> *never = [NSMutableSet set], *mostly = [NSMutableSet set];   // artists, each asked about once
            for (NSString *artist in [NSSet setWithArray:artists.allValues]) if ([taste leavesOut:artist at:at random:chance]) [[taste neverPlays:artist] ? never : asked ? nil : mostly addObject:artist];
            NSArray *(^without)(NSArray *, NSSet *) = ^(NSArray *all, NSSet *some) {
                return [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *song, NSDictionary *bindings) { return (asked && [sNamed containsObject:song]) || ![some containsObject:artists[song] ?: @""]; }]];
            };
            NSArray *allowed = never.count ? without(kept, never) : kept;
            if (asked && allowed.count < MIN((NSUInteger)SGDJSetMinimum, kept.count)) allowed = kept;
            NSArray *liked = mostly.count ? without(allowed, mostly) : allowed;
            once(liked.count >= SGDJSetMinimum ? liked : allowed, lengths, sounds);
        });
    });
}

// Loads the source's songs, once. Without an answer it is missed, and a list that is gone or too short leaves sSources.
static void loadSongs(SGDJSource *source, void (^done)(void)) {
    if (source.tracks) { done(); return; }
    SGSpotifyJSON([@"context-resolve/v1/" stringByAppendingString:source.uri], ^(id json, NSInteger status) {
        NSArray *tracks = SGDJTracksIn(json);
        if ([source.uri isEqualToString:SGDJLiked]) SGLog(@"vitrine dj: %lu liked songs, status %ld", (unsigned long)tracks.count, (long)status);
        if (tracks.count < SGDJSetMinimum) {
            SGLog(@"vitrine dj: nothing from %@", logged(source));
            if (json || status == 404) [sSources removeObject:source];
            else source.missed = YES;   // it may load for a later set
            done();
            return;
        }
        source.tracks = tracks;
        source.loaded = unixNow();
        if (![source.uri isEqualToString:SGDJLiked]) source.name = SGDJNameIn(json);
        if (source.kind != SGDJKindRadio) { done(); return; }
        SGDJMatch(tracks, NO, ^(NSArray<NSString *> *nearest) {
            if (nearest) source.tracks = nearest;
            source.matched = nearest != nil;
            done();
        });
    });
}

enum { kArtistsOf = 300 };   // songs of a source: Liked Songs can have thousands
// Reads the artists of the source's songs, once. They stay nil when Spotify does not say them.
static void readArtists(SGDJSource *source, void (^done)(void)) {
    if (source.artists || !source.tracks) { done(); return; }
    SGSpotifyMetadata(SGMetadataRequest(SGDJSpread(source.tracks, kArtistsOf), @[@(SGMetadataTrack)]), ^(NSData *data, NSInteger status, NSError *error) {
        NSMutableDictionary<NSString *, NSString *> *names = [NSMutableDictionary dictionary], *by = [NSMutableDictionary dictionary];
        NSMutableArray<NSString *> *artists = [NSMutableArray array];
        SGMetadataEach(data, ^(NSString *uri, uint64_t kind, NSArray<SGPBField *> *track) {
            NSArray<SGPBField *> *artist = SGPBParse(SGPBFirst(track, kTrackArtist).payload);
            NSString *address = SGMetadataURI(@"artist", SGPBFirst(artist, kArtistID).payload);
            names[uri] = SGDJSpokenTitle(SGPBText(SGPBFirst(track, kTrackName)));
            by[uri] = SGPBText(SGPBFirst(artist, kArtistName));
            if (!address) return;
            names[address] = by[uri];
            [artists addObject:address];
        });
        dispatch_async(dispatch_get_main_queue(), ^{
            [sNames addEntriesFromDictionary:names];
            [sBy addEntriesFromDictionary:by];
            if (artists.count) source.artists = artists;
            done();
        });
    });
}

// The radio that comes after a set from `known`, of an artist or a song by chance.
static void newRadio(SGDJSource *known) {
    known.played = YES;
    readArtists(known, ^{
        if (![sSources containsObject:known]) return;   // another account signed in
        NSCountedSet<NSString *> *artists = [NSCountedSet set];
        NSSet<NSString *> *blocked = blockedArtists();
        SGDJTaste *taste = SGDJTasteNow();
        for (SGDJSource *source in sSources) if (source.played) for (NSString *artist in source.artists) if (![blocked containsObject:artist] && ![taste neverPlays:artist]) [artists addObject:artist];
        NSSet<NSString *> *out = [[NSSet setWithArray:SGDJKept()[@"recent"] ?: @[]] setByAddingObjectsFromSet:taste.hidden ?: NSSet.set];
        SGDJSource *song = SGDJRadio(known, out, sHeard, chance), *artist = SGDJArtistRadio(artists, sArtist, ^(NSString *one) { return taste ? [taste drawTo:one at:unixNow()] : 1; }, chance);
        SGDJSource *radio = artist && (!song || chance() < 0.5) ? artist : song;
        if (!radio) return;
        if (radio == artist) sArtist = radio.seed;
        radio.from = known.uri;
        radio.seedName = sNames[radio.seed];
        if (sRadio) [sSources removeObject:sRadio];
        [sSources addObject:sRadio = radio];
    });
}

// Whether a mix has enough of what the listener knows to play (SGDJJudge). The first one in a launch waits for the songs
// and artists of all the familiar sources, asked at once.
static void judgeMix(SGDJSource *mix, void (^done)(void)) {
    NSArray<SGDJSource *> *familiar = [sSources filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"kind == %d", (int)SGDJKindFamiliar]];
    each([familiar arrayByAddingObject:mix], ^(SGDJSource *source, void (^answer)(id)) {
        loadSongs(source, ^{ readArtists(source, ^{ answer(nil); }); });
    }, ^(NSArray *none) {
        NSUInteger known = SGDJKnownSongs(mix, sSources);
        SGDJJudge(mix, sSources, ![sLists.allValues containsObject:@(SGDJKindFamiliar)], ++sLooks);
        SGLog(@"vitrine dj: mix %@ has %lu of %lu songs by known artists, %s", mix.uri, (unsigned long)known, (unsigned long)mix.tracks.count,
              !mix.unproven ? "plays" : [sSources containsObject:mix] ? "waits, artists could not be read" : "left out");
        done();
    });
}

static void askSongs(NSString *source, void (^answer)(NSArray<NSString *> *songs));

// The songs of a request have all played: it goes on with what is close to it.
static void follow(NSUInteger failures, SetDone done) {
    SGDJSource *before = sRequest;
    NSString *next = before.following.firstObject;
    NSMutableSet<NSString *> *tried = sTried;   // a newer request has its own
    askSongs(next, unlessAnewWith(^(NSArray<NSString *> *songs) {
        if (!songs) {
            // When none of them loads, a set of the DJ's own is better than silence.
            BOOL more = failures + 1 < MIN(before.following.count, (NSUInteger)kGiveUpAfter);
            sRequest = more ? SGDJFollow(before, nil) : nil;
            if (more) nextSet(failures + 1, done);
            else newSet(done);
            return;
        }
        SGDJMatch(songs, YES, unlessAnewWith(^(NSArray<NSString *> *nearest) {
            sRequest = SGDJFollow(before, shown(nearest ? [NSOrderedSet orderedSetWithArray:[nearest arrayByAddingObjectsFromArray:songs]].array : songs));
            [tried addObject:next];   // two skips do not bring it again
            SGLog(@"vitrine dj: a request goes on with %@, %lu songs", sRequest.near ? @"a radio" : @"another playlist", (unsigned long)songs.count);
            nextSet(failures, done);
        }));
    }));
}

// For when Spotify is closed. The songs of `ahead` are in no queue, and still to come.
static NSDictionary *requestNow(SGDJSet *ahead) {
    NSMutableDictionary *kept = [SGDJRequestKept(sRequest, sGiven, sKind, sWithout, SGDJAccount(), unixNow()) mutableCopy];
    if (ahead && ahead.source == sRequest) kept[@"songs"] = [ahead.songs arrayByAddingObjectsFromArray:kept[@"songs"]];
    return kept;
}

// Spotify came back with a session of a request, and nobody asked for anything since.
static void resumeRequest(void) {
    static BOOL looked;
    if (looked || sStart || !SGDJAccount()) return;
    looked = YES;
    NSDictionary *kept = SGDJKept()[@"request"];
    if (!SGDJRequestStands(kept, SGDJAccount(), unixNow())) return;
    sRequest = SGDJRequestIn(kept);
    sKind = kept[@"kind"];
    sWithout = kept[@"without"];
    sGoesOn = YES;
    sGiven = [NSMutableSet set];
    for (SGDJSet *set in sShow.sets) if ([set.source.uri isEqualToString:kRequest]) [sGiven addObjectsFromArray:set.songs];
    SGLog(@"vitrine dj: a request goes on after a relaunch");
}

static NSArray<SGDJSource *> *unreadFamiliar(void) {
    return [sSources filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SGDJSource *source, NSDictionary *bindings) { return source.kind == SGDJKindFamiliar && !source.tracks; }]];
}

// A good find to start a set of songs that the listener knows, nil when none is due. Not with "Not me tonight" or without learning, as
// nothing would be written down of how it ended.
static NSString *findToBring(void) {
    if (!sFound || nightEnds() || !SGEnabled(SGKeyVitrineDJLearns)) return nil;
    NSArray<NSString *> *due = [SGDJTasteNow() findsDueAt:unixNow()];
    if (!due.count || unreadFamiliar().count || [sLists.allValues containsObject:@(SGDJKindFamiliar)]) return nil;
    NSMutableSet<NSString *> *known = [sFound mutableCopy];
    [known unionSet:sBrought ?: NSSet.set];
    for (SGDJSource *source in sSources) if (source.kind == SGDJKindFamiliar) [known addObjectsFromArray:source.tracks];
    for (NSString *song in due) if (![known containsObject:song]) return song;
    return nil;
}

// A set is made: the familiar lists are read for the next one, so that it can say which finds the listener knows. The first mix needs them too.
static void readForFinds(void) {
    if (![SGDJTasteNow() findsDueAt:unixNow()].count) return;
    for (SGDJSource *source in unreadFamiliar()) loadSongs(source, ^{});
}

// A set from `source`, or from the next one when it has too few songs left or did not load.
static void setFrom(SGDJSource *source, NSUInteger failures, SetDone done) {
    if (!source.tracks) {
        loadSongs(source, unlessAnew(^{
            if (source.tracks) setFrom(source, failures, done);
            else {
                if (source == sGrows) sGrows = nil;
                nextSet(failures + 1, done);
            }
        }));
        return;
    }
    if (source.unproven) {
        // A mix that is left out is no failure: the next one, or the next kind, has the turn.
        judgeMix(source, unlessAnew(^{
            if (source.unproven) nextSet(failures, done);
            else setFrom(source, failures, done);
        }));
        return;
    }
    NSDictionary *kept = SGDJKept();
    NSArray *recent = kept[@"recent"] ?: @[];
    // What was asked for says nothing about what the listener likes at other times, so it is not scored (learn).
    BOOL asked = source == sRequest || sKind;
    // A request plays from its top: the first songs of a playlist fit the words better than any others of it.
    NSString *first = source.first;
    NSMutableSet<NSString *> *out = [NSMutableSet setWithArray:recent];
    [out unionSet:SGDJTasteNow().hidden ?: NSSet.set];
    if (source == sGrows) [out addObject:source.seed];   // just heard
    if (source.cause == SGDJCauseEnded) [out unionSet:sEnded ?: NSSet.set];
    // Twice as many as a set has, to choose from by how they sound.
    SGDJTaste *taste = SGDJTasteNow();
    BOOL late = !source.leaning && source != sGrows && SGDJIsLate(unixNow(), NSTimeZone.localTimeZone);   // "More like this" is not bent by the hour
    BOOL leans = !asked && !source.ordered && (late || [taste leansAt:unixNow()]);
    NSArray *songs = source == sRequest ? SGDJPickAsked(source, recent, sGiven, SGDJAskedMost) : SGDJPickSongs(source, out, asked ? SGDJAskedMost : leans ? 2 * SGDJSetMost : SGDJSetMost, chance);
    if (!songs.count) {
        source.spent = YES;
        if (source == sGrows) sGrows = nil;
        if (source == sRequest) {
            if (sGoesOn && source.following.count) { follow(failures, done); return; }
            sRequest = nil;
            // Its songs have all played. When none did, as with an album by blocked artists, another set would pass for what was asked for.
            if (sGoesOn) newSet(done);
            else done(nil, nil);
        } else {
            nextSet(failures, done);
        }
        return;
    }
    NSString *find = source.kind == SGDJKindFamiliar && !asked && !first ? findToBring() : nil;
    if (find) {
        first = find;
        songs = [@[find] arrayByAddingObjectsFromArray:songs];   // none of a familiar source (findToBring)
    }
    NSUInteger pick = sPicks;
    lookUp(songs, sWithout, asked, !source.ordered, ^(NSArray<NSString *> *kept, NSDictionary<NSString *, NSNumber *> *lengths, NSDictionary<NSString *, SGDJSound *> *sounds) {
        if (pick != sPicks) return;
        if (!kept) {   // Spotify did not say whose songs they are: none of them plays, and all can play later
            if (source.ordered) source.tracks = [songs arrayByAddingObjectsFromArray:source.tracks];
            if (!find) source.first = first;
            nextSet(failures + 1, done);
            return;
        }
        NSArray<NSString *> *able = kept;
        if (sounds.count) source.traits = [sTraits objectsForKeys:[sounds.allKeys filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF != %@", find ?: @""]] notFoundMarker:@[]];
        if (leans) able = SGDJLeaned(able, first != nil && [able.firstObject isEqualToString:first], SGDJSetMost, ^double(NSString *song) { return [taste leanTo:sTraits[song] late:late at:unixNow()]; }, chance);
        // An album is not cut: what was taken off it would not come again.
        NSArray<NSString *> *set = (source.ordered ? able : SGDJSetOf(able, lengths, asked, chance)) ?: @[];
        // A request starts with what fits it best, and a song's radio with that song.
        if (!source.ordered) set = SGDJInOrder(set, sounds, source == sRequest || first);
        if (find) {
            [sBrought = sBrought ?: [NSMutableSet set] addObject:find];
            if ([set.firstObject isEqualToString:find]) SGLog(@"vitrine dj: a good find comes back");
        }
        // Those that the set has no room for were not heard, and can play later. Those of an unwanted artist cannot.
        NSArray *spare = [kept filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"NOT SELF IN %@", set]];
        NSArray *taken = [songs filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"NOT SELF IN %@", spare ?: @[]]];
        remember([SGDJKept()[@"recent"] ?: @[] arrayByAddingObjectsFromArray:taken]);
        if (source == sRequest) [sGiven addObjectsFromArray:taken];
        if (source == sRequest && !sGoesOn) source.following = SGDJFollowing(sChoice, set);
        for (NSString *song in set) sFrom[song] = asked ? kRequest : source.uri;
        sLast = source.uri;
        sSet++;
        if (source.kind == SGDJKindFamiliar && !asked) newRadio(source);
        double seconds = 0;
        for (NSString *song in set) seconds += [lengths[song] doubleValue];
        SGLog(@"vitrine dj: set %lu, %lu songs from %@, %lu not wanted, %.0f min of %lu whose length is known, %lu tempos for the order", (unsigned long)sSet, (unsigned long)set.count, logged(source), (unsigned long)(songs.count - kept.count), seconds / 60, (unsigned long)[[NSSet setWithArray:set] objectsPassingTest:^BOOL(NSString *song, BOOL *stop) { return lengths[song] != nil; }].count, source.ordered ? 0 : (unsigned long)[[sounds objectsForKeys:set notFoundMarker:SGDJSound.new] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"tempo > 0"]].count);
        readForFinds();
        if (set.count >= SGDJSetMinimum || (set.count && (source.ordered || kept.count == songs.count))) done(set, source);
        else nextSet(failures + 1, done);
    });
}

static void nextSet(NSUInteger failures, SetDone done) {
    if (failures >= kGiveUpAfter) { done(nil, nil); return; }
    NSDictionary *kept = SGDJKept(), *taste = weights();
    SGDJSource *source = sRequest;
    if (!source && sKind) {
        source = SGDJNextSource([sSources filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"kind == %@", sKind]], sSet, sLast, taste, chance);
        if (!source && !sGoesOn) {
            // Asked for again while all of its songs were played lately: they play again. Another kind would pass for what was asked for.
            NSArray<SGDJSource *> *spent = [sSources filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"kind == %@ AND spent == YES", sKind]];
            if (!spent.count) { sKind = nil; done(nil, nil); return; }
            NSMutableOrderedSet *recent = [NSMutableOrderedSet orderedSetWithArray:kept[@"recent"] ?: @[]];
            for (SGDJSource *one in spent) {
                [recent minusSet:[NSSet setWithArray:one.tracks ?: @[]]];
                one.spent = NO;
            }
            remember(recent.array);
            source = SGDJNextSource(spent, sSet, sLast, taste, chance);
        }
        if (!source) sKind = nil;
    }
    if (!source) source = sGrows ?: SGDJNextSource(sSources, sSet, sLast, taste, chance);
    if (!source && [[sSources valueForKey:@"spent"] containsObject:@YES]) {
        // Every song of every source was played lately: start over.
        remember(@[]);
        for (SGDJSource *spent in sSources) spent.spent = NO;
        source = SGDJNextSource(sSources, sSet, sLast, taste, chance);
    }
    if (source) setFrom(source, failures, done);
    else done(nil, nil);
}

enum { kTasters = 8 };
// Songs that are unlike each other, one from each of as many sources: the listener skips, and none of what plays is what they want.
static void tasters(SetDone done) {
    each(SGDJUnalike(sSources, sLast, kTasters, chance), ^(SGDJSource *source, void (^answer)(id)) {
        loadSongs(source, ^{ answer(source); });
    }, unlessAnewWith(^(NSArray<SGDJSource *> *sources) {
        NSMutableSet *out = [NSMutableSet setWithArray:SGDJKept()[@"recent"] ?: @[]];
        [out unionSet:SGDJTasteNow().hidden ?: NSSet.set];
        NSMutableArray<NSString *> *songs = [NSMutableArray array];
        for (SGDJSource *source in sources) {
            NSString *song = [SGDJPickSongs(source, out, 1, chance) firstObject];
            if (!song) continue;
            sFrom[song] = source.uri;
            [out addObject:song];
            [songs addObject:song];
        }
        NSUInteger pick = sPicks;
        lookUp(songs, sWithout, NO, NO, ^(NSArray<NSString *> *kept, NSDictionary<NSString *, NSNumber *> *lengths, NSDictionary<NSString *, SGDJSound *> *sounds) {
            if (pick != sPicks) return;
            if (kept.count < SGDJSetMinimum) { done(nil, nil); return; }
            remember([SGDJKept()[@"recent"] ?: @[] arrayByAddingObjectsFromArray:kept]);
            SGLog(@"vitrine dj: %lu songs from as many sources", (unsigned long)kept.count);
            done(kept, [SGDJSource source:SGDJTasters kind:SGDJKindMix]);
        });
    }));
}

static SGDJHoliday holidayStored(void) {
    NSInteger stored = [NSUserDefaults.standardUserDefaults integerForKey:SGKeyVitrineDJHoliday];
    return stored == SGDJHolidayOn || stored == SGDJHolidayOff ? stored : SGDJHolidayAutomatic;
}

// Gives the DJ the season's playlists, or takes them away. No set waits for it: they play once they are there.
static void findHoliday(void) {
    static NSString *looked;                       // for what, nil when that is to be asked again
    static NSMutableArray<SGDJSource *> *into;     // the sources of then
    double now = unixNow();
    SGDJHoliday wish = holidayStored();
    SGDJAbout season = wish == SGDJHolidayOff ? SGDJAboutNothing : SGDJSeasonAt(now, NSTimeZone.localTimeZone);
    // Asked for in the last 30 days, which is this season.
    double asked = [SGDJOwn()[@"holiday"] doubleValue];
    BOOL wanted = wish == SGDJHolidayOn || (asked <= now && now - asked < 30 * 86400);
    NSString *look = [NSString stringWithFormat:@"%ld %d", (long)season, wanted];
    if (looked && into == sSources && [looked isEqualToString:look]) return;
    looked = look;
    into = sSources;
    if (!season || !wanted) [sSources filterUsingPredicate:[NSPredicate predicateWithFormat:@"kind != %d", (int)SGDJKindHoliday]];
    if (!season) return;
    BOOL (^over)(void) = ^BOOL { return into != sSources || ![looked isEqualToString:look]; };
    void (^add)(NSArray<NSString *> *) = ^(NSArray<NSString *> *lists) {
        SGLog(@"vitrine dj: %lu playlists for the season", (unsigned long)lists.count);
        for (NSString *list in lists) addSource(list, SGDJKindHoliday, 1).about = season;
    };
    SGSpotifySearch(@"playlist", SGL(SGDJSeasonWord(season)), ^(NSData *answer) {
        if (over()) return;
        if (!answer) { looked = nil; return; }
        NSArray<NSString *> *lists = SGDJEditorial([SGDJFoundIn(answer) valueForKey:@"uri"]);
        if (wanted) { add(lists); return; }
        each(lists, ^(NSString *list, void (^songs)(id)) {
            SGSpotifyJSON([@"context-resolve/v1/" stringByAppendingString:list], ^(id json, NSInteger status) { songs(json ? SGDJTracksIn(json) : nil); });
        }, ^(NSArray<NSArray<NSString *> *> *tracks) {
            if (over()) return;
            if (tracks.count < lists.count) { looked = nil; return; }   // asked again before the next set
            NSArray<NSDictionary *> *others = nights();
            [SGListeningLog() read:^(NSArray<SGPlay *> *all) {
                [SGListeningChosenLog() read:^(NSArray<SGPlay *> *chosen) {
                    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                        BOOL plays = SGDJPlaysSeason(SGDJPlaysWithout(others, SGDJOwnPlays(all, chosen)), tracks, (int64_t)now);
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (over()) return;
                            if (plays) add(lists);
                            else SGLog(@"vitrine dj: no music of the season, as the listener plays none");
                        });
                    });
                }];
            }];
        });
    });
}

// Gives the DJ the best songs of the year in the genres of the listener's familiar songs, once some of those are loaded. No set waits for it.
static void findYear(void) {
    static NSMutableArray<SGDJSource *> *into;   // the sources that have them, or for which they are looked up
    NSInteger year = SGDJYearAt(unixNow(), NSTimeZone.localTimeZone);
    if (!year) {
        if (into) [sSources filterUsingPredicate:[NSPredicate predicateWithFormat:@"kind != %d", (int)SGDJKindYear]];
        into = nil;
    }
    if (!year || into == sSources) return;
    NSMutableOrderedSet<NSString *> *known = [NSMutableOrderedSet orderedSet];
    for (SGDJSource *source in sSources) if (source.kind == SGDJKindFamiliar && ![source.uri isEqualToString:SGDJThrowback]) [known addObjectsFromArray:source.tracks ?: @[]];
    if (known.count < kYearSongs / 2) return;
    NSMutableArray<SGDJSource *> *sources = into = sSources;
    NSArray *songs = [known.array subarrayWithRange:NSMakeRange(0, MIN(known.count, (NSUInteger)kYearSongs))];
    SGSpotifyMetadata(SGMetadataRequest(songs, @[@(SGDJMetadataWords)]), ^(NSData *data, NSInteger status, NSError *error) {
        NSMutableArray *words = [NSMutableArray array];
        SGMetadataEach(data, ^(NSString *uri, uint64_t kind, NSArray<SGPBField *> *message) { [words addObject:SGDJWordsIn(message)]; });
        NSArray<NSString *> *genres = SGDJGenresOf(words);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (sources != sSources) return;
            if (status != 200) { into = nil; return; }   // asked again before the next set
            SGLog(@"vitrine dj: %lu genres from %lu songs, for the best of %ld", (unsigned long)genres.count, (unsigned long)words.count, (long)year);
            for (NSString *genre in genres) SGSpotifySearch(@"playlist", [NSString stringWithFormat:@"Best %@ Songs of %ld", genre, (long)year], ^(NSData *answer) {
                if (sources != sSources) return;
                if (!answer) { into = nil; return; }
                for (SGDJFound *one in SGDJFoundIn(answer)) {
                    if (![SGDJBestOf(one.name) isEqual:(@[genre, @(year).stringValue])] || !SGDJEditorial(@[one.uri]).count) continue;
                    addSource(one.uri, SGDJKindYear, 1);
                    SGLog(@"vitrine dj: the best of %ld in one of the listener's genres is %@", (long)year, one.uri);
                    break;
                }
            });
        });
    });
}

static void newSet(SetDone done) {
    resumeRequest();
    // The songs of a request are known, and wait for no list.
    if (sRequest || sGrows.cause == SGDJCauseEnded) { nextSet(0, done); return; }
    findSources(unlessAnew(^{
        findHoliday();
        findYear();
        sLooks = 0;
        NSString *without = SGLyricsFoldedText(sWithout);
        for (SGDJSource *source in sSources) source.missed = without.length && source.seedName && [SGLyricsFoldedText(source.seedName) isEqualToString:without];
        SGDJSteer(sSources, SGDJOwn()[@"taps"], [sShow.sets valueForKey:@"began"], nightEnds() > 0, unixNow());
        markMoment();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ learnMoods(); });
        if (sShow.searching) tasters(done);
        else nextSet(0, done);
    }));
}

#pragma mark - Playing

// Songs of the session at `context`. Each uid starts with that address, by which the queue's keeper knows them, and is new
// each time: a session goes on after a relaunch, and the core tells songs apart by it.
static NSArray<SPTPlayerTrack *> *tracksFor(NSArray<NSString *> *songs, NSString *context) {
    NSMutableArray *tracks = [NSMutableArray array];
    for (NSString *song in songs) {
        SPTPlayerTrack *track = [NSClassFromString(@"SPTPlayerTrack") trackWithURI:[NSURL URLWithString:song] andUID:[NSString stringWithFormat:@"%@:%@", context, NSUUID.UUID.UUIDString]];
        if (track) [tracks addObject:track];
    }
    return tracks;
}

// A session that plays `songs` first. `done` runs with whether the player was told to.
static NSUInteger sBegins;
static BOOL inJam(SPTPlayerState *state) {
    NSString *jam = state.options.modes[@"jam"];
    return jam && ![jam isEqualToString:@"off"];
}
static BOOL takesOver(SPTPlayerState *state);
// Not a session of the DJ's: more sets in the first minutes leave the way back as it is.
static void keepPlace(SPTPlayerState *state) {
    if (isOurs(state)) return;
    // Not a Jam's, where others choose, nor what the account before played: the player keeps its last report.
    sBack = inJam(state) || (state && state == sLeft) ? nil : [SGPlace placeIn:state];
    sBackUntil = unixNow() + kBackFor;
    NSString *name = [state.contextMetadata isKindOfClass:NSDictionary.class] ? state.contextMetadata[@"context_description"] : nil;
    // A song of another album can play in an album, and would name that one.
    if (!name.length && [state.track.metadata[@"album_uri"] isEqual:sBack.context]) name = state.track.metadata[@"album_title"];
    sBackTo = name.length ? [name copy] : nil;
}

static void begin(NSArray<NSString *> *songs, void (^done)(BOOL starts)) {
    NSUInteger number = ++sBegins;
    BOOL takes = sTakes;
    sTakes = NO;
    NSUInteger asked = sStart;
    SGDJSource *grows = sGrows;
    void (^leaves)(void) = ^{   // the listener can have asked for something since, or another last song has a set picked for it
        if (sGrows == grows) sGrows = nil;
        if (sStart == asked) sTitle = sDetail = nil;
    };
    [SGDJQueueKeeper() start:songs.count play:^(NSString *address) {
        if (number != sBegins) { done(NO); return; }   // another one was asked for since, or other music
        // Nobody asked for this one: the listener can have paused meanwhile.
        if (takes && !(takesOver(SGPlayerState()) && [SGURIString(SGPlayerState().track.URI) isEqualToString:sTakesFrom] && CFAbsoluteTimeGetCurrent() - sTakesSince < kTakesWithin)) {
            SGLog(@"vitrine dj: does not take over after all, %.1f s after autoplay began", CFAbsoluteTimeGetCurrent() - sTakesSince);
            leaves();
            done(NO);
            return;
        }
        id<SGVitrineDJPlayer> player = SGPlayer();
        if (!address || !player) {
            SGLog(@"vitrine dj: does not start, %s", SGDJAccount() ? "the queue could not be read" : "Spotify has not said which account is signed in");
            if (takes) leaves();
            else {
                notice(@"Spotify did not answer. Try again.");
                sTitle = sDetail = nil;
            }
            done(NO);
            return;
        }
        SPTPlayerContextPage *page = [NSClassFromString(@"SPTPlayerContextPage") new];
        page.tracks = tracksFor(songs, address);
        SPTPlayerContext *context = [NSClassFromString(@"SPTPlayerContext") new];
        context.URI = [NSURL URLWithString:address];
        context.pages = @[page];
        context.metadata = @{@"context_description": SGDJName};
        // Repeat would play these songs over and over, and no set would follow.
        SPTPlayerOptionOverrides *plain = [NSClassFromString(@"SPTPlayerOptionOverrides") new];
        plain.repeatingContext = plain.repeatingTrack = plain.shufflingContext = @NO;
        SPTPlayOptions *options = [NSClassFromString(@"SPTPlayOptions") new];
        options.playerOptionsOverride = plain;
        keepPlace(SGPlayerState());
        sPlaying = nil;   // the song a new set cuts off was not skipped
        sSkips = 0;
        // Not when nothing of the kind asked for was left, and the set is another kind's.
        if (sTitle && (takes || sRequest || sKind || sWithout)) tell(sTitle, sDetail, kPlays);
        else waitsNoMore();
        sTitle = sDetail = nil;
        [player playContext:context options:options];
        done(YES);
    }];
}

// Start number `start`, unless another one was asked for since. `title` and `detail` say what was understood of a request,
// and `fresh` that a set picked before is not what the listener wants now.
static void play(NSUInteger start, BOOL fresh, NSString *title, NSString *detail) {
    if (start != sStart) return;
    sTitle = title;
    sDetail = detail;
    [sShow start:fresh];
}

// The AI provider that picks the songs for a request, nil unless the listener chose one.
static NSString *requestAI(void) {
    NSString *stored = [NSUserDefaults.standardUserDefaults stringForKey:SGKeyVitrineDJRequests];
    return [SGAIListProviders() containsObject:stored] ? stored : nil;
}

#pragma mark - Requests

// Songs for a request that were found, from now on. `asked` is the request as the DJ says it, nil when it says nothing of it.
static void playRequest(NSUInteger start, NSArray<NSString *> *songs, SGDJChoice *choice, NSString *asked, NSString *title, NSString *detail) {
    sRequest = [SGDJSource source:kRequest kind:SGDJKindNow];
    sRequest.tracks = choice.heard == SGDJHeardAlbum ? songs : shown(songs);   // an album that is asked for plays whole, as in queueChoice
    sRequest.name = asked;
    static NSUInteger given;   // the start that sGiven is of: another match for the same words does not bring its songs again
    if (given != start) sGiven = [NSMutableSet set];
    given = start;
    if (choice.heard == SGDJHeardLike) {
        sRequest.seed = [choice.sources.firstObject stringByReplacingOccurrencesOfString:@"spotify:station:" withString:@"spotify:"];
        sRequest.seedName = choice.name;
    }
    sRequest.first = choice.first;
    sRequest.ordered = choice.heard == SGDJHeardAlbum;
    sRequest.named = sRequest.ordered ? songs : choice.first ? @[choice.first] : nil;
    sChoice = choice;
    // Of a song's own request only that song: the rest is its artist's radio.
    BOOL all = choice.heard == SGDJHeardArtist || choice.heard == SGDJHeardAlbum;
    sNamed = [NSSet setWithArray:all ? songs : choice.first ? @[choice.first] : @[]];
    sKind = nil;
    sGoesOn = NO;
    play(start, YES, title, detail);
}

// The AI names songs, and Spotify's search finds each. `name` is the request for the banner.
static void askAI(NSString *provider, NSString *request, NSString *name, NSUInteger start) {
    NSString *prompt = [NSString stringWithFormat:@"You are a radio DJ. A listener asked for: \"%@\". Name %d songs that fit it best, "
        @"only real ones that are on Spotify. Stay with an artist, album or song the listener names "
        @"and what goes well with it; else use many artists. Never name a song twice. Write each as its title, a space and its main artist, with nothing else.",
        request, kAISongs];
    SGAIAskForList(provider, prompt, kAISongs, @"songs", ^(NSArray<NSString *> *names, NSString *problem) {
        if (start != sStart) return;
        // In the banner: a dialog would go away with the DJ's sheet, still closing when an answer is quick.
        if (!names) { notice(problem); return; }
        each(names, ^(NSString *name, void (^answer)(id)) {
            SGSpotifySearch(@"track", name, ^(NSData *found) { answer(SGDJSongNamed(name, SGDJFoundIn(found)).uri); });
        }, ^(NSArray<NSString *> *found) {
            if (start != sStart) return;
            NSOrderedSet<NSString *> *songs = [NSOrderedSet orderedSetWithArray:found];
            SGLog(@"vitrine dj: found %lu of the %lu songs an AI named", (unsigned long)songs.count, (unsigned long)names.count);
            if (songs.count < SGDJSetMinimum) { notice(@"Vitrine DJ found no songs. Try again."); return; }
            playRequest(start, songs.array, nil, name, filled(@"Playing %@", name), filled(@"Picked by %@", SGAIProviderName(provider)));
        });
    });
}

static void nothingElse(NSString *said) {
    sNext = nil;
    tell(filled(@"Nothing else fits “%@”", said), SGL(@"Ask for it in other words."), kFails);
}

// Plays the songs that `choice` was found to have.
static void playFound(SGDJChoice *choice, NSArray<NSString *> *songs, NSUInteger start) {
    [sTried addObjectsFromArray:choice.sources];
    if (choice.first) [sTried addObject:choice.first];
    NSMutableArray *details = [NSMutableArray array];
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *source in choice.sources) if (choice.lists[source]) [names addObject:choice.lists[source]];
    if (names.count) [details addObject:[names componentsJoinedByString:@", "]];
    if (sWithout) [details insertObject:filled(@"Without %@", sWithout) atIndex:0];
    // "You asked for Hello, so let's start with Hello" says it twice.
    NSString *asked = choice.heard == SGDJHeardSong || choice.heard == SGDJHeardLike ? nil : choice.name;
    playRequest(start, songs, choice, asked, filled(choice.heard == SGDJHeardLike ? @"Playing songs like %@" : @"Playing %@", choice.name),
                details.count ? [details componentsJoinedByString:@" · "] : nil);
}

// The songs Spotify lists for `source`, for a request, nil when it did not answer. The listener's Liked Songs come in any order.
static void askSongs(NSString *source, void (^answer)(NSArray<NSString *> *songs)) {
    SGSpotifyJSON([@"context-resolve/v1/" stringByAppendingString:source], ^(id json, NSInteger status) {
        NSArray<NSString *> *songs = json || status == 404 ? SGDJTracksIn(json) : nil;
        answer([source isEqualToString:SGDJLiked] ? SGDJShuffled(songs, chance) : songs);
    });
}

// Plays what `said` was understood as. A request for songs that Spotify does not list says so, and what plays goes on.
static void playChoice(SGDJChoice *choice, NSString *said, NSUInteger start) {
    each(choice.sources, ^(NSString *source, void (^answer)(id)) {
        askSongs(source, answer);
    }, ^(NSArray<NSArray<NSString *> *> *lists) {
        if (start != sStart) return;
        NSArray<NSString *> *songs = SGDJTurns(lists);
        SGLog(@"vitrine dj: a request heard as %ld, %lu songs", (long)choice.heard, (unsigned long)songs.count);
        if (!songs.count) {
            if (sTried.count) nothingElse(said);
            else if (choice.sources.count && !lists.count) notice(@"Vitrine DJ found no songs. Try again.");
            else if (choice.heard == SGDJHeardLiked) notice(@"You have no Liked Songs yet");
            else tell(filled(@"Nothing found for “%@”", said), SGL(@"Try an artist, a song, a mood or a genre."), kFails);
            return;
        }
        // An artist's songs, an album and a song's radio after it are what was asked for already.
        if (choice.heard != SGDJHeardPlaylists && choice.heard != SGDJHeardLike) { playFound(choice, songs, start); return; }
        // The same share of each list, or a long one alone would say what goes together.
        NSMutableArray<NSArray<NSString *> *> *tops = [NSMutableArray array];
        for (NSArray *list in lists) [tops addObject:lists.count > 1 ? [list subarrayWithRange:NSMakeRange(0, MIN(list.count, (NSUInteger)kMatchedOfList))] : list];
        SGDJMatch(SGDJTurns(tops), YES, ^(NSArray<NSString *> *nearest) {
            if (start != sStart) return;
            playFound(choice, nearest ? [NSOrderedSet orderedSetWithArray:[nearest arrayByAddingObjectsFromArray:songs]].array : songs, start);
        });
    });
}

// What a search for `title` found. Of songs with the same title, that of an artist the listener plays goes first, as far as the DJ knows their artists by now.
static NSArray<SGDJFound *> *foundFor(NSString *title, NSData *answer) {
    return SGDJPlayedFirst(SGDJFoundIn(answer), title, ^BOOL(SGDJFound *song) {
        for (NSString *artist in song.artists) if ([sListened containsObject:artist]) return YES;
        for (SGDJSource *source in sSources) if (source.kind == SGDJKindFamiliar && song.artist && [source.artists containsObject:song.artist]) return YES;
        return NO;
    });
}

static SGDJChoice *likedChoice(void) {
    SGDJChoice *liked = [SGDJChoice new];
    liked.heard = SGDJHeardLiked;
    liked.name = SGL(@"Liked Songs");
    liked.sources = @[SGDJLiked];
    return liked;
}

// What Spotify's search has for `request`, nil when it could not be asked.
static void hear(SGDJRequest *request, void (^done)(SGDJHearing *hearing)) {
    SGDJHearing *hearing = [SGDJHearing new];
    hearing.request = request;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);
    SGSpotifySearch(request.artist ? @"artist" : @"artist,track,album,playlist", request.words, ^(NSData *answer) {
        hearing.found = answer ? foundFor(request.words, answer) : nil;
        dispatch_group_leave(group);
    });
    if (!request.artist) {
        dispatch_group_enter(group);
        SGSpotifySearch(@"playlist", SGDJMixWords(request.words), ^(NSData *answer) { hearing.mixes = SGDJFoundIn(answer); dispatch_group_leave(group); });
    }
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{ done(hearing.found ? hearing : nil); });
}

// Looks up what Apple's model read in the request.
static void look(SGDJReading *reading, SGDJHearing *hearing, NSString *said, NSUInteger start, void (^done)(void)) {
    hearing.names = reading.names;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);
    each(reading.searches, ^(NSString *search, void (^answer)(id)) {
        SGDJRequest *other = [SGDJRequest new];
        other.words = search;
        hear(other, answer);
    }, ^(NSArray<SGDJHearing *> *heard) {
        hearing.searched = heard;
        dispatch_group_leave(group);
    });
    // Left out in a language that SGDJReadIn does not know: "reggaeton bez Bad Bunny".
    NSString *without = hearing.request.without ? nil : SGDJNameSaid(reading.avoid, said), *named = SGDJNameSaid(reading.names, said);
    if (without) {
        dispatch_group_enter(group);
        SGSpotifySearch(@"artist", without, ^(NSData *answer) {
            if (start == sStart) sWithout = SGDJArtistNamed(without, SGDJFoundIn(answer)).name;
            dispatch_group_leave(group);
        });
    }
    if (named) {
        dispatch_group_enter(group);
        SGSpotifySearch(@"artist", named, ^(NSData *answer) { hearing.artist = SGDJArtistNamed(named, SGDJFoundIn(answer)); dispatch_group_leave(group); });
    }
    dispatch_group_notify(group, dispatch_get_main_queue(), done);
}

// Plays what fits the request best, while Apple's model reads it. Its reading counts when the words themselves name
// nothing that Spotify has: it is slower, and no better at what they do name.
static void answer(SGDJRequest *request, NSString *said, NSUInteger start) {
    sNext = ^{ answer(request, said, start); };
    __block SGDJReading *reading;
    __block SGDJHearing *open;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);
    void (^stopReading)(void) = [SGDJReading of:said done:^(SGDJReading *read) { reading = read; dispatch_group_leave(group); }];
    dispatch_group_enter(group);
    hear(request, ^(SGDJHearing *hearing) {
        SGDJChoice *best = hearing ? SGDJBestAndMore(hearing, sTried) : nil;
        if (start == sStart && hearing && (!best || best.loose)) {
            open = hearing;
        } else {
            stopReading();
            if (start == sStart && best) playChoice(best, said, start);
            else if (start == sStart) notice(@"Vitrine DJ found no songs. Try again.");
        }
        dispatch_group_leave(group);
    });
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        if (start == sStart && open) look(reading, open, said, start, ^{ if (start == sStart) playChoice(SGDJBestAndMore(open, sTried), said, start); });
    });
}

// The DJ's own pick, and nothing of a request any more. `fresh`: what was picked before is not what they want now.
static void startOwn(NSUInteger number, BOOL fresh) {
    sRequest = nil;
    sKind = nil;
    sAsked = nil;
    waitsNoMore();
    if (fresh || !sShow.ready) {
        sWaits = number;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
            if (sWaits == number) waiting(SGL(@"Finding songs"), nil);
        });
    }
    play(number, fresh, nil, nil);
}

static void start(SGDJRequest *request, NSString *said, NSUInteger number) {
    if (request.playing) {
        SPTPlayerTrack *track = SGPlayerState().track;
        NSString *uri = SGURIString(track.URI);
        SGDJChoice *like = [SGDJChoice new];
        like.heard = SGDJHeardLike;
        like.name = track.trackTitle ?: @"";
        like.sources = [uri hasPrefix:@"spotify:track:"] ? @[SGDJStation(uri)] : @[];
        playChoice(like, said, number);
        return;
    }
    if (request.liked || request.kind) sAsked = nil;   // "more upbeat" after it is not about the request before
    if (request.liked) { playChoice(likedChoice(), said, number); return; }
    if (request.kind) {
        sKind = request.kind;
        sRequest = nil;
        NSString *title = request.kind.integerValue == SGDJKindNew ? @"Playing something new" : request.kind.integerValue == SGDJKindFamiliar ? @"Playing songs you know" : @"Playing what is popular";
        sGoesOn = NO;
        sNext = ^{ sGoesOn = NO; play(number, YES, nil, nil); };   // from another source of the kind
        play(number, YES, SGL(title), nil);
        return;
    }
    NSString *before = request.change ? sAsked : nil;
    sAsked = request.words;
    if (!before) { answer(request, said, number); return; }
    // With what was asked before, when something fits both: "jazz", then "more upbeat".
    SGDJRequest *both = [SGDJRequest new];
    both.words = [NSString stringWithFormat:@"%@ %@", before, request.words];
    NSString *together = [NSString stringWithFormat:@"%@, %@", before, said];
    hear(both, ^(SGDJHearing *hearing) {
        if (number != sStart) return;
        SGDJChoice *choice = hearing ? SGDJBestAndMore(hearing, sTried) : nil;
        if (choice && !choice.loose) {
            sAsked = both.words;
            sNext = ^{ answer(both, together, number); };
            playChoice(choice, both.words, number);
        } else {
            answer(request, together, number);
        }
    });
}

static NSString *sContext;   // what played when a start was asked for, or since

// A start that the listener asked for.
static NSUInteger newStart(void) {
    resumeRequest();
    sContext = SGURIString(SGPlayerState().contextURI) ?: @"";
    sTried = [NSMutableSet set];
    sNext = nil;
    sMisses = 0;
    sTakes = NO;
    sEnding = nil;
    if (sGrows.cause == SGDJCauseEnded) sGrows = nil;
    return ++sStart;
}

// What one account asked for, played and liked is not the next one's.
void SGDJAccountTurned(void) {
    static NSString *whose;   // the last one known
    NSString *account = SGDJAccount();
    BOOL another = whose && ![account isEqualToString:whose];   // signed out counts, and the first one of a launch does not
    whose = account ?: whose;
    SGDJLearningTurns();
    if (!another) return;
    sSources = nil;   // its mixes, Liked Songs and artists
    sOn = nil;
    sBack = nil;
    sLeft = SGPlayerState();
    sAlone = 0;
    sGrows = nil;
    newStart();
    sBegins++;   // nor does what was picked or looked up for it play
    dropsOutcome();
    sPicks++;
    waitsNoMore();
    sTitle = sDetail = nil;
    sRequest = nil;
    sKind = nil;
    sWithout = sAsked = sSaid = sHeard = sArtist = nil;
    sNamed = nil;
    sBrought = nil;
    sGoesOn = NO;
    [sShow leave];
}

// The listener chose other music. What is still looked up or loaded for the DJ would cut it off, so that is dropped.
static void dropsStart(void) {
    newStart();
    sBegins++;
    dropsOutcome();
    waitsNoMore();
    sTitle = sDetail = nil;
    [sShow drop];
}

// Other music than the DJ's started. Spotify's autoplay, which starts by itself when an album has ended, is nobody's
// choice: the DJ still comes.
static void otherMusic(SPTPlayerState *state) {
    if (!state.isPlaying || state.isPaused || [SGURIString(state.contextURI) ?: @"" isEqualToString:sContext]) return;
    sContext = SGURIString(state.contextURI) ?: @"";
    if (isOurs(state) || SGDJIsAutoplay((id<SGDJQueued>)state.track)) return;
    dropsStart();
    sGrows = nil;
    sBack = nil;
}

#pragma mark - After the listener's own music

// An album, a playlist, Liked Songs or an artist's songs. A song that was found by a search is over after a few minutes, and a radio never.
static BOOL isList(NSString *context) {
    for (NSString *kind in @[@"album", @"playlist", @"artist", @"collection"]) if ([context hasPrefix:[NSString stringWithFormat:@"spotify:%@:", kind]]) return YES;
    return [context hasPrefix:@"spotify:user:"] && [context containsString:@":collection"];
}

// Whether the DJ can come in by itself now: it is switched on, and no sleep timer, no Jam and no other device is.
static BOOL comesIn(SPTPlayerState *state) {
    return SGHidden(SGKeyVitrineDJAfter) && state.isPlaying && !state.isPaused && !inJam(state) && !SGPlaysElsewhere()
        && SGSleepTimerCurrentMode() == SGSleepTimerOff && !([state respondsToSelector:@selector(sleepTimer)] && state.sleepTimer.type)
        && !SGDJSoundTaken();   // autoplay's song could not be kept silent until the DJ's begins
}
static BOOL takesOver(SPTPlayerState *state) {
    SGSpotifyBlends blends = SGSpotifyKeptBlends();   // with Crossfade on the end of the last song still plays under autoplay's
    return !sWaiting && !sWaits && comesIn(state) && blends.known && !blends.crossfade && SGDJIsAutoplay((id<SGDJQueued>)state.track);
}

// The song of Spotify's autoplay that comes after the one that plays: nothing of the album or the listener's queue is left, and Autoplay is on in
// Spotify's settings. Nil otherwise: with it off Spotify names no such song, and the music stops as the listener wants.
static NSString *comesAfter(SPTPlayerState *state) {
    if (![SGURIString(state.track.URI) hasPrefix:@"spotify:track:"] || SGDJIsAutoplay((id<SGDJQueued>)state.track) || !isList(SGURIString(state.contextURI))) return nil;
    for (id<SGDJQueued> next in state.future) if (![SGURIString(next.URI) isEqualToString:@"spotify:delimiter"]) return SGDJIsAutoplay(next) ? SGURIString(next.URI) : nil;
    return nil;
}

// Picks a set during the last song, so that nothing is cut off later than at autoplay's first moment.
static void prepare(SPTPlayerState *state) {
    NSString *song = SGURIString(state.track.URI);
    if (!SGHidden(SGKeyVitrineDJAfter)) return;
    if ([song isEqualToString:sEnding]) { sComes = comesAfter(state); return; }
    NSString *comes = comesAfter(state);
    if (!comes || sWaiting || sWaits || sShow.starts || !comesIn(state)) return;   // or the listener has asked for something
    sEnding = song;
    sComes = comes;
    SGSpotifyReadBlends();
    if (SGSpotifyKeptBlends().crossfade) return;
    resumeRequest();   // or the first set of this launch would go on with it
    sRequest = nil;
    sKind = nil;
    sAsked = nil;
    NSString *context = SGURIString(state.contextURI);
    BOOL album = [context hasPrefix:@"spotify:album:"] && [state.track.metadata[@"album_uri"] isEqual:context];
    sGrows = [SGDJSource source:SGDJStation(album ? context : song) kind:SGDJKindRadio];
    sGrows.seed = album ? context : song;
    sGrows.seedName = SGDJSpokenTitle(album ? state.track.metadata[@"album_title"] : state.track.trackTitle);
    sGrows.cause = SGDJCauseEnded;
    NSMutableSet<NSString *> *played = [NSMutableSet setWithObject:song];
    for (SPTPlayerTrack *track in state.reverse) if (SGURIString(track.URI)) [played addObject:SGURIString(track.URI)];
    sEnded = played;
    SGLog(@"vitrine dj: the last song of %s plays, a set is made for after it", album ? "an album" : "a list");
    SGDJVoiceWake();
    [sShow prepare];
}

// Another song than the one it was made for plays. Autoplay's first song: the DJ's set in its place. Before the show hears of it.
// `left` seconds of the last one were to come. With Automix on Spotify may have blended the two, and its end is still heard; or the
// listener went on to the next song, which looks the same.
static void takeOver(SPTPlayerState *state, double left) {
    NSString *song = SGURIString(state.track.URI);
    if (!sEnding || [song isEqualToString:sEnding]) return;
    sEnding = nil;
    NSString *name = sGrows.seedName;
    BOOL ready = sShow.next.source && sShow.next.source == sGrows;
    BOOL blends = left > kBlends && SGSpotifyKeptBlends().automix;
    sTakes = ready && !blends && [song isEqualToString:sComes] && takesOver(state);
    sTakesFrom = song;
    sTakesSince = CFAbsoluteTimeGetCurrent();
    // A banner says so once it plays, and not later, when the app comes to the front.
    if (sTakes && name && UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
        sTitle = filled(@"Playing songs like %@", name);
        sDetail = SGDJName;
    }
    if (sTakes && [sShow takeOver:song]) {
        SGLog(@"vitrine dj: the listener's music is over, and the DJ goes on, %.1f s before its end", left);
        return;
    }
    if (sTakes) sTitle = sDetail = nil;
    sTakes = NO;
    SGLog(@"vitrine dj: does not go on after the last song, %s", !ready ? "no set was ready" : blends ? "Automix can have blended it" : "something else plays or a timer runs");
    if (sGrows.cause == SGDJCauseEnded) sGrows = nil;
}

// A long request would cover the player's two header buttons for as long as it is looked up.
static NSString *quoted(NSString *said) {
    return filled(@"“%@”", said.length > kQuoted ? [[said substringToIndex:[said rangeOfComposedCharacterSequenceAtIndex:kQuoted].location] stringByAppendingString:@"…"] : said);
}

#pragma mark - The listener's queue

// Whether another one signed in since they asked, who is shown nothing of it.
static BOOL gone(NSString *account) { return account != SGDJAccount() && ![account isEqualToString:SGDJAccount()]; }

static void addToQueue(NSArray<NSString *> *songs, NSString *name, NSString *account) {
    if (gone(account)) return;
    SGDJQueueSongs(songs, ^(NSUInteger added) {
        if (gone(account)) return;
        SGLog(@"vitrine dj: %lu of %lu songs asked for are in the queue", (unsigned long)added, (unsigned long)songs.count);
        if (!added) { notice(@"Spotify did not answer. Try again."); return; }
        remember([SGDJKept()[@"recent"] ?: @[] arrayByAddingObjectsFromArray:[songs subarrayWithRange:NSMakeRange(0, added)]]);   // the DJ does not play them again soon
        NSString *count = added > 1 ? [NSString stringWithFormat:SGL(@"%lu songs"), (unsigned long)added] : nil;
        tell(SGL(@"Added to the queue"), count && name ? [NSString stringWithFormat:@"%@ · %@", name, count] : name ?: count, @"text.line.last.and.arrowtriangle.forward");
    });
}

static void queueChoice(SGDJChoice *choice, NSString *without, NSString *said, NSString *account) {
    NSString *playing = SGURIString(SGPlayerState().track.URI) ?: @"";   // its radio can have it
    each(choice.first ? @[] : choice.sources, ^(NSString *source, void (^answer)(id)) {
        askSongs(source, answer);
    }, ^(NSArray<NSArray<NSString *> *> *lists) {
        NSArray<NSString *> *all = SGDJTurns(lists);
        if (choice.heard == SGDJHeardLiked) all = SGDJSpread(all, 50);   // they are all looked up below
        BOOL named = choice.first || choice.heard == SGDJHeardAlbum;
        lookUp(named ? all : [shown(all) filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF != %@", playing]], without, YES, NO, ^(NSArray<NSString *> *kept, NSDictionary *lengths, NSDictionary *sounds) {
            if (gone(account)) return;
            NSArray<NSString *> *songs = SGDJSongsToQueue(choice, kept ?: @[], SGDJKept()[@"recent"] ?: @[]);
            if (songs.count) addToQueue(songs, choice.name, account);
            else if (choice.sources.count && !choice.first && !lists.count) notice(@"Vitrine DJ found no songs. Try again.");
            else if (choice.heard == SGDJHeardLiked && !all.count) notice(@"You have no Liked Songs yet");
            else tell(filled(@"Nothing found for “%@”", said), SGL(@"Try an artist, a song, a mood or a genre."), kFails);
        });
    });
}

// "Queue something new", and "queue some songs", which leaves it to the DJ. The next source has the turn when one has no songs.
static void queueKind(NSNumber *kind, NSString *without, NSUInteger failures, NSString *account) {
    findSources(^{
        if (gone(account)) return;
        // Radios keep their first song for the DJ's own set.
        SGDJSource *source = failures >= kGiveUpAfter ? nil : SGDJNextSource([sSources filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SGDJSource *one, NSDictionary *b) {
            return !one.unproven && one.kind != SGDJKindRadio && (!kind || one.kind == kind.integerValue);
        }]], sSet, sLast, weights(), chance);
        if (!source) { notice(@"Vitrine DJ found no songs. Try again."); return; }
        loadSongs(source, ^{
            if (gone(account)) return;
            NSSet *out = [[NSSet setWithArray:SGDJKept()[@"recent"] ?: @[]] setByAddingObjectsFromSet:SGDJTasteNow().hidden ?: NSSet.set];
            NSArray<NSString *> *songs = SGDJPickSongs(source, out, SGDJQueuedMost, chance);
            if (source.tracks && !songs.count) source.spent = YES;
            lookUp(songs, without, NO, NO, ^(NSArray<NSString *> *kept, NSDictionary *lengths, NSDictionary *sounds) {
                if (kept.count) addToQueue(kept, nil, account);
                else queueKind(kind, without, failures + 1, account);
            });
        });
    });
}

// "Queue Hello": the songs go in the listener's own queue. What plays goes on, and so does the DJ with what it was asked for before.
static void queueUp(SGDJRequest *request, NSString *said) {
    sAlone = 0;
    NSString *account = SGDJAccount();
    NSUInteger number = sStart;
    if (request.again) {
        NSString *song = SGURIString(SGPlayerState().track.URI);
        if (song) addToQueue(@[song], SGPlayerState().track.trackTitle, account);
        return;
    }
    waiting(SGL(@"Finding songs"), quoted(said));
    if (request.playing) {
        SPTPlayerTrack *track = SGPlayerState().track;
        SGDJChoice *like = [SGDJChoice new];
        like.heard = SGDJHeardLike;
        like.name = track.trackTitle;
        like.sources = [SGURIString(track.URI) hasPrefix:@"spotify:track:"] ? @[SGDJStation(SGURIString(track.URI))] : @[];
        queueChoice(like, nil, said, account);
        return;
    }
    void (^find)(NSString *) = ^(NSString *without) {
        if (request.liked) { queueChoice(likedChoice(), without, said, account); return; }
        if (request.kind || !request.words) { queueKind(request.kind, without, 0, account); return; }
        hear(request, ^(SGDJHearing *hearing) {
            if (gone(account)) return;
            if (hearing) queueChoice(SGDJBestToQueue(hearing), without, said, account);
            else notice(@"Vitrine DJ found no songs. Try again.");
        });
    };
    void (^go)(void) = ^{
        if (!request.without) { find(nil); return; }
        SGSpotifySearch(@"artist", request.without, ^(NSData *answer) {
            if (gone(account)) return;
            NSString *artist = SGDJArtistNamed(request.without, SGDJFoundIn(answer)).name;
            if (artist) find(artist);
            else tell(filled(@"No artist called “%@”", request.without), SGL(@"The DJ can leave out artists only."), kFails);
        });
    };
    NSString *title = request.orTitle ?: request.title;
    if (!title) { go(); return; }
    SGSpotifySearch(@"artist,track,album,playlist", title, ^(NSData *answer) {
        if (gone(account)) return;
        SGDJChoice *titled = SGDJTitled(title, foundFor(title, answer));
        if (!titled) go();
        // The title of what is to play now, unless something newer was asked for.
        else if (request.orTitle) { if (number == sStart) SGVitrineDJStart(request.orTitle); }
        else queueChoice(titled, nil, said, account);
    });
}

void SGVitrineDJStart(NSString *said) {
    if (!sDJ) {
        BOOL lacks = SGHidden(SGKeyVitrineDJ) && !SGDJSpotifyFits();
        notice(lacks ? @"Vitrine DJ does not work with this version of Spotify." : @"Restart Spotify to turn on Vitrine DJ.");
        return;
    }
    said = [said stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSArray<NSString *> *languages = [@[SGLanguageInUse()] arrayByAddingObjectsFromArray:NSLocale.preferredLanguages];
    SGDJRequest *request = SGDJReadIn(said ?: @"", languages);
    if (!request.without && !nightEnds() && SGDJAsksForSeason(said, SGDJSeasonAt(unixNow(), NSTimeZone.localTimeZone))) SGDJKeepOwn(@{@"holiday": @(unixNow())});
    if (request.queue && SGPlayerState().track) { queueUp(request, said); return; }
    request.title = request.orTitle ?: request.title;   // with nothing to come after, it plays
    NSUInteger number = newStart();
    sSaid = said;
    SGDJVoiceWake();
    if (!request.words && !request.title && !request.playing && !request.kind && !request.liked) {
        startOwn(number, sRequest || sKind);
        return;
    }
    [sShow hear];
    NSString *provider = request.words ? requestAI() : nil;
    // An answer takes seconds, and what plays goes on until then.
    waiting(provider ? [NSString stringWithFormat:SGL(@"%@ is picking songs"), SGAIProviderName(provider)] : SGL(@"Finding songs"), quoted(said));
    if (provider) {
        if (request.change && sAsked) said = [NSString stringWithFormat:@"%@, %@", sAsked, said];
        sAsked = said;
        sWithout = nil;   // the AI reads that in the words
        askAI(provider, said, request.words, number);
        return;
    }
    if (!request.change) sWithout = nil;
    void (^go)(void) = ^{
        if (!request.without) { start(request, said, number); return; }
        SGSpotifySearch(@"artist", request.without, ^(NSData *answer) {
            if (number != sStart) return;
            sWithout = SGDJArtistNamed(request.without, SGDJFoundIn(answer)).name;
            if (!sWithout) tell(filled(@"No artist called “%@”", request.without), SGL(@"The DJ can leave out artists only."), kFails);
            else if (request.words || request.liked) start(request, said, number);
            else play(number, YES, filled(@"Without %@", sWithout), nil);   // goes on with what was asked before
        });
    };
    if (!request.title) { go(); return; }
    SGSpotifySearch(@"artist,track,album,playlist", request.title, ^(NSData *answer) {
        if (number != sStart) return;
        SGDJChoice *titled = SGDJTitled(request.title, foundFor(request.title, answer));
        sNext = go;
        if (titled) playChoice(titled, said, number);
        else go();
    });
}

void SGVitrineDJShortcut(NSString *ask, NSMutableDictionary *reply) {
    static NSMutableArray<NSString *> *asked;   // the last few, the newest last
    if (![asked containsObject:ask]) {
        if (sDJ && (!SGDJAccount() || !SGPlayer())) return;   // a launch in the background takes a moment for both
        asked = asked ?: [NSMutableArray array];
        [asked addObject:[ask copy]];
        enum { kAskers = 8 };   // each asks for 20 s at most
        if (asked.count > kAskers) [asked removeObjectAtIndex:0];
        sOutcome = nil;
        NSRange space = [ask rangeOfString:@" "];
        SGVitrineDJStart(space.length ? [ask substringFromIndex:NSMaxRange(space)] : nil);
    }
    // One that another came after has nothing left to wait for.
    [reply addEntriesFromDictionary:![ask isEqualToString:asked.lastObject] ? @{@"said": @""} : sOutcome ?: @{}];
}

#pragma mark - The set that plays

// The listener wants no more of the set that plays: nor the radio of a song they liked in it.
static void refuses(SGDJSet *set) {
    if (!sGrows || ![set.songs containsObject:sGrows.seed]) return;
    SGLog(@"vitrine dj: the radio of a song of the refused set does not come");
    sGrows = nil;
}

// "More like this" and "less like this". They change what is picked next, and no score of a song, an artist or a playlist.
static void tap(BOOL more) {
    SGDJSet *set = sShow.playing;
    if (!set || (more && !SGDJLeans(set.source))) return;
    if (!set.tasters) SGDJKeepOwn(@{@"taps": SGDJTapped(SGDJOwn()[@"taps"], more, set.source, nightEnds() > 0, unixNow())});
    SGLog(@"vitrine dj: %s like the set that plays", more ? "more" : "less");
    sAlone = 0;
    if (more) {
        [sShow end:NO];
        tell(SGL(@"More like this"), SGL(@"The next sets lean towards it"), @"hand.thumbsup.fill");
        return;
    }
    refuses(set);
    // Another set at once. It is picked now: the one that is ready, or being picked, can be of the same kind.
    startOwn(newStart(), YES);
}

static void goBack(void) {
    SGDJSet *set = sShow.before;
    if (!set) return;
    sTitle = sDetail = nil;
    newStart();   // what was still looked up for a request does not start any more, and its other matches do not play for skips in this set
    waitsNoMore();
    for (NSString *song in set.songs) sFrom[song] = set.asked ? kRequest : set.source.uri;
    [sShow back];
}

// The rows that go back: to the DJ's set before, and in the first minutes to what the DJ cut off.
static NSArray<UIAction *> *waysBack(UIAction *previous) {
    SGPlace *place = unixNow() < sBackUntil ? sBack : nil;
    if (!place) return @[previous];
    NSString *title = sBackTo ? SGDJFilled(SGL(@"Back to {name}"), @{@"name": sBackTo}) : SGPlaceTitle(place);
    UIAction *back = [UIAction actionWithTitle:title image:[UIImage systemImageNamed:@"arrow.uturn.backward"] identifier:nil handler:^(UIAction *action) {
        SGLog(@"vitrine dj: back to what it cut off");
        dropsStart();   // not only when it plays (otherMusic), which can take a while
        SGGoToPlace(place);
    }];
    back.subtitle = SGPlaceLine(place);
    return sShow.before ? @[back, previous] : @[back];
}

static void endAfterSet(void) {
    BOOL ends = !sShow.ends;
    [sShow end:ends];
    SGLog(@"vitrine dj: %s", ends ? "this set is the last one" : "this set is not the last one after all");
    if (ends) tell(SGL(@"This is the last set"), SGL(@"The DJ stops after it"), @"stop.circle");
    else tell(SGL(@"The DJ goes on"), nil, kPlays);
}

// An imported settings file can hold any number.
static SGDJTalks talksStored(void) {
    NSInteger talks = [NSUserDefaults.standardUserDefaults integerForKey:SGKeyVitrineDJTalks];
    return talks >= SGDJTalksAlways && talks <= SGDJTalksAsked ? talks : SGDJTalksAlways;
}

NSString *SGDJWriter(void) {
    NSString *stored = [NSUserDefaults.standardUserDefaults stringForKey:SGKeyVitrineDJWords];
    if ([stored isEqualToString:SGDJWordsApple]) return [SGDJWriting knows:SGLanguageInUse()] ? stored : nil;
    return [SGAIListProviders() containsObject:stored] ? stored : nil;
}

// One line of text, asked for in a dialog. `needed`: it cannot be left empty.
static void askText(NSString *title, NSString *message, NSString *button, NSString *text, NSString *placeholder, BOOL needed, void (^done)(NSString *text)) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(title) message:message preferredStyle:UIAlertControllerStyleAlert];
    __weak UIAlertController *shown = alert;
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    UIAlertAction *save = [UIAlertAction actionWithTitle:SGL(button) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        done([shown.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
    }];
    [alert addAction:save];
    alert.preferredAction = save;
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = text;
        field.placeholder = SGL(placeholder);
        field.autocapitalizationType = UITextAutocapitalizationTypeWords;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        if (needed) [field addAction:[UIAction actionWithHandler:^(UIAction *edited) {
            save.enabled = [shown.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
        }] forControlEvents:UIControlEventEditingChanged];
    }];
    SGPresentDark(alert);
    [SGTopController() presentViewController:alert animated:YES completion:nil];
}


// The set that plays as a playlist of the listener's, which nothing but their tap in the dialog makes.
static void savePlaylist(void) {
    SGDJSet *set = sShow.playing;
    SPTEsperantoCosmosTransport *transport = sTransport;
    NSString *account = SGDJAccount();
    if (!set || !transport) return;
    NSString *day = [NSDateFormatter localizedStringFromDate:NSDate.date dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterNoStyle];
    askText(@"Save This Set as a Playlist?", [NSString stringWithFormat:SGL(@"It adds a playlist with %lu songs to Your Library."), (unsigned long)set.songs.count], @"Save",
            [NSString stringWithFormat:@"%@, %@", SGDJName, day], @"Name", YES, ^(NSString *name) {
        if (gone(account)) return;
        id call = [transport callSingle:SGDJPlaylistService method:@"Modify" payload:SGDJPlaylistRequest(name, set.songs) onResponse:^(NSData *answer) {
            BOOL made = SGDJPlaylistMade(answer);
            dispatch_async(dispatch_get_main_queue(), ^{
                SGLog(@"vitrine dj: a playlist of %lu songs was %s", (unsigned long)set.songs.count, made ? "made" : "refused");
                if (gone(account)) return;
                if (made) tell(SGL(@"Saved to Your Library"), name, kPlays);
                else notice(@"Spotify did not make the playlist. Try again.");
            });
        }];
        // Spotify drops the answer to a call that is let go.
        static const void *const kCall = &kCall;
        objc_setAssociatedObject(transport, kCall, call, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    });
}

static void noHoliday(void) {
    [NSUserDefaults.standardUserDefaults setInteger:SGDJHolidayOff forKey:SGKeyVitrineDJHoliday];
    refuses(sShow.playing);
    startOwn(newStart(), YES);
    tell(SGL(@"No holiday music"), SGL(@"You can turn it on again in the DJ's settings"), @"checkmark.circle");
}

static NSString *nightShown(void) {
    double ends = nightEnds();
    return !ends ? SGL(@"Off") : filled(@"Until %@", [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:ends] dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterShortStyle]);
}

static void switchNight(void) {
    NSArray *kept = nights();
    NSTimeZone *zone = NSTimeZone.localTimeZone;
    SGDJKeep(@{@"nights": nightEnds() ? SGDJNightsAt(kept, unixNow(), zone, YES) : SGDJNightBegins(kept, unixNow(), zone)});
}

BOOL SGVitrineDJPlays(void) { return isOurs(SGPlayerState()); }

NSString *SGVitrineDJReason(void) {
    SGDJSet *set = sShow.playing;
    return set.reason ? SGDJFilled(SGL(set.reason), set.names) : nil;
}

NSArray<UIMenuElement *> *SGVitrineDJMenu(void) {
    UIAction *(^item)(NSString *, NSString *, BOOL, void (^)(void)) = ^(NSString *title, NSString *symbol, BOOL works, void (^does)(void)) {
        UIAction *action = [UIAction actionWithTitle:SGL(title) image:[UIImage systemImageNamed:symbol] identifier:nil handler:^(UIAction *chosen) { does(); }];
        if (!works) action.attributes = UIMenuElementAttributesDisabled;
        return action;
    };
    BOOL plays = sShow.playing != nil;
    UIAction *night = item(@"Not me tonight", @"moon", YES, ^{
        switchNight();
        if (nightEnds()) tell(SGL(@"Not me tonight"), nightShown(), @"moon.fill");
    });
    night.subtitle = SGL(@"No learning until morning");   // true before the tap and while it is on
    night.state = nightEnds() ? UIMenuElementStateOn : UIMenuElementStateOff;
    UIAction *last = item(@"Stop after this set", @"stop.circle", SGVitrineDJPlays(), ^{ endAfterSet(); });
    last.state = sShow.ends ? UIMenuElementStateOn : UIMenuElementStateOff;
    NSArray<UIAction *> *season = sShow.playing.source.kind == SGDJKindHoliday ? @[item(@"No holiday music", @"xmark.circle", YES, ^{ noHoliday(); })] : @[];
    NSMutableArray<UIAction *> *rows = [NSMutableArray arrayWithObjects:item(@"More like this", @"hand.thumbsup", plays && SGDJLeans(sShow.playing.source), ^{ tap(YES); }), item(@"Less like this", @"hand.thumbsdown", plays, ^{ tap(NO); }), nil];
    [rows addObjectsFromArray:waysBack(item(@"Previous set", @"backward.end", sShow.before != nil, ^{ goBack(); }))];
    [rows addObject:item(@"Save as playlist", @"music.note.list", plays && sTransport != nil, ^{ savePlaylist(); })];
    [rows addObjectsFromArray:season];
    // The only place on the screen that says why the set was picked.
    return @[[UIMenu menuWithTitle:SGVitrineDJReason() ?: @"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:rows],
             [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[last, night]]];
}

#pragma mark - What plays

// The last set of the DJ's with the song, for the account that is signed in.
static SGDJSet *setOf(NSString *song) {
    for (SGDJSet *set in sShow.sets.reverseObjectEnumerator) if ([set.account isEqualToString:SGDJAccount()] && [set.songs containsObject:song]) return set;
    return nil;
}

static SGDJNote *noteOf(SGDJNoteKind what, NSString *song, SPTPlayerTrack *track) {
    SGDJNote *note = [SGDJNote new];
    note.what = what;
    note.at = unixNow();
    note.song = song;
    note.artist = SGURIString(track.artistURI);
    note.artistName = track.artistName;
    note.alone = sAlone;
    note.output = SGDJOutput();
    note.traits = sTraits[song];
    return note;
}

// The next set is the radio of a song that the listener showed they want more of. Not while a request plays.
static void grow(NSString *song, NSString *title, SGDJCause cause) {
    if (sRequest || sKind || [sGrows.seed isEqualToString:song]) return;
    sGrows = [SGDJSource source:SGDJStation(song) kind:SGDJKindRadio];
    sGrows.seed = song;
    sGrows.seedName = SGDJSpokenTitle(title);
    sGrows.cause = cause;
    [sShow look];   // one that is ready gives way (stands:)
}

static NSString *sRefused;   // the song the X was tapped on, until it is left: that is no skip as well
static SGDJRefusal *sRefusal;   // the same, until that is undone
static NSMutableSet<NSString *> *sPassed;   // the uids of the session's songs that were left
static BOOL sameContext(SPTPlayerState *left, SPTPlayerState *now) { return [SGURIString(left.contextURI) isEqualToString:SGURIString(now.contextURI)]; }
static BOOL goesBack(SPTPlayerState *left, SPTPlayerState *now) { return now.track.UID && sameContext(left, now) && ([sPassed containsObject:now.track.UID] || [sRefusal isBack:now.track.UID]); }

// The player went on from one song to another, whoever chose them.
static void learn(SPTPlayerState *left, double position, double heardOf, SPTPlayerState *now) {
    BOOL same = sameContext(left, now);
    if (!same || !sPassed) sPassed = [NSMutableSet set];
    if (left.track.UID) [sPassed addObject:left.track.UID];
    if (sShow.unheard) return;   // Spotify did not play it
    NSString *song = SGURIString(left.track.URI);
    if (![song hasPrefix:@"spotify:track:"]) return;
    double length = left.duration, heard = length > 0 ? MIN(position, length) : position;
    SGDJEnd end = SGDJEndAt(heard, length);
    NSString *artist = SGURIString(left.track.artistURI);
    BOOL blocked = SGSongBlocked(song) || [blockedArtists() containsObject:artist ?: @""];
    if (end == SGDJEndSkipped && (!same || blocked || goesBack(left, now) || [song isEqualToString:sRefused])) end = SGDJEndOther;
    NSInteger alone = sAlone;
    sAlone = end == SGDJEndFinished ? sAlone + 1 : 0;
    BOOL ours = [left.track.UID hasPrefix:SGDJMark], own = !SGDJIsAutoplay((id<SGDJQueued>)left.track);
    if (isOurs(left) && isOurs(now) && !ours && own && end == SGDJEndFinished) grow(song, left.track.trackTitle, SGDJCauseQueued);
    if (nightEnds()) return;

    if (ours && ![sFrom[song] isEqualToString:kRequest]) {
        if (end == SGDJEndFinished) {
            sHeard = song;
            sNames[song] = SGDJSpokenTitle(left.track.trackTitle);
        }
        else if ([song isEqualToString:sHeard]) sHeard = nil;
    }
    if (!ours && (!own || (!isOurs(left) && ![SGDJTasteNow() hasPlayed:song]))) return;
    SGDJNote *note = noteOf(ours ? SGDJNotePlayed : isOurs(left) ? SGDJNoteQueued : SGDJNoteOwn, song, left.track);
    note.alone = alone;
    note.heard = length > 0 ? MIN(heardOf, length) : heardOf;
    note.length = length;
    note.end = end;
    if (ours) {
        SGDJSet *set = setOf(song);
        if (!set) return;   // another device's session: nothing says whether the song was asked for
        SGDJSource *source = set.source;
        if (!set.asked && source.kind == SGDJKindFamiliar && [SGDJTasteNow().finds containsObject:song]) source = nil;   // a good find, of no list
        if (set.tasters) for (SGDJSource *one in sSources) if ([one.uri isEqualToString:sFrom[song]]) source = one;
        note.source = source.uri;
        note.sourceName = source ? source.name ?: set.names[@"playlist"] : nil;
        note.kind = source ? source.kind : -1;
        note.place = [set.songs indexOfObject:song];
        note.asked = set.asked;
        if ([source.uri isEqualToString:kRequest]) note.sourceName = nil;   // the words of the request
        if (set.tasters && end == SGDJEndSkipped) note.end = SGDJEndSearched;
    }
    SGDJLearn(note);
}

// What the listener saved, one after another: a like and the unlike after it are learned in that order, however long Spotify takes to say what the song is.
static NSMutableArray<dispatch_block_t> *sSaves;
static void nextSave(void) {
    [sSaves removeObjectAtIndex:0];
    if (sSaves.count) sSaves[0]();
}
static void inTurn(dispatch_block_t save) {
    [sSaves = sSaves ?: [NSMutableArray array] addObject:save];
    if (sSaves.count == 1) save();
}

// The listener liked, hid or added songs, with whatever button.
enum { kSaved = 10 };   // songs at once: more are a playlist that is copied or tidied up
static void saved(SGDJSave *save) {
    sAlone = 0;
    SGLog(@"vitrine dj: %lu songs with the letter %C", (unsigned long)save.songs.count, save.what);
    SPTPlayerState *state = SGPlayerState();
    SPTPlayerTrack *track = state.track;
    BOOL playing = save.songs.count == 1 && [save.songs[0] isEqualToString:SGURIString(track.URI)];
    if (playing && save.what == SGDJNoteLiked && isOurs(state)) grow(save.songs[0], track.trackTitle, SGDJCauseLiked);
    if (sGrows && (save.what == SGDJNoteUnliked || save.what == SGDJNoteHidden) && [save.songs containsObject:sGrows.seed]) sGrows = nil;
    if (save.what == SGDJNoteLiked || save.what == SGDJNoteUnliked) for (SGDJSource *source in sSources) if (source.tracks && [source.uri isEqualToString:SGDJLiked]) {
        NSMutableOrderedSet<NSString *> *liked = [NSMutableOrderedSet orderedSetWithArray:save.what == SGDJNoteLiked ? save.songs : @[]];
        [liked addObjectsFromArray:source.tracks];
        if (save.what == SGDJNoteUnliked) [liked minusSet:[NSSet setWithArray:save.songs]];
        source.tracks = liked.array;
    }
    if (save.songs.count > kSaved || !SGDJLearnsNow()) return;
    NSString *account = SGDJAccount();
    void (^learnt)(NSString *, NSString *, NSString *, NSString *) = ^(NSString *song, NSString *artist, NSString *name, NSString *title) {
        if (![SGDJAccount() isEqualToString:account]) return;   // another one signed in meanwhile
        SGDJNote *note = noteOf(save.what, song, nil);
        note.artist = artist;
        note.artistName = name;
        note.context = save.context;
        if (save.what == SGDJNoteHidden) note.title = title;
        SGDJLearn(note);
        [sShow look];   // a set that is ready can have the song that was hidden
    };
    NSString *artist = playing ? SGURIString(track.artistURI) : nil, *name = playing ? track.artistName : nil;
    inTurn(^{
        // The artist of the song that plays is at hand, and one that is hidden waits for nothing.
        if (playing && (sTraits[save.songs[0]] || save.what == SGDJNoteHidden || save.what == SGDJNoteUnhidden)) {
            learnt(save.songs[0], artist, name, track.trackTitle);
            nextSave();
            return;
        }
        __block BOOL over = NO;
        void (^learn)(NSDictionary<NSString *, NSArray<SGPBField *> *> *, NSDictionary<NSString *, NSString *> *) = ^(NSDictionary<NSString *, NSArray<SGPBField *> *> *artists, NSDictionary<NSString *, NSString *> *titles) {
            if (over) return;
            over = YES;
            for (NSString *song in save.songs) learnt(song, artist ?: SGMetadataURI(@"artist", SGPBFirst(artists[song], kArtistID).payload), name ?: SGPBText(SGPBFirst(artists[song], kArtistName)), titles[song]);
            nextSave();
        };
        // The request ends after 15 s, but it starts only once Spotify itself has asked its server for something, and without a connection it does not.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ learn(nil, nil); });
        SGSpotifyMetadata(SGMetadataRequest(save.songs, @[@(SGMetadataTrack), @(SGDJMetadataTempo), @(SGDJMetadataWords)]), ^(NSData *data, NSInteger status, NSError *error) {
            NSMutableDictionary<NSString *, NSArray<SGPBField *> *> *artists = [NSMutableDictionary dictionary];
            NSMutableDictionary<NSString *, NSString *> *titles = [NSMutableDictionary dictionary];
            NSMutableDictionary<NSString *, SGDJSound *> *sounds = [NSMutableDictionary dictionary];
            SGMetadataEach(data, ^(NSString *uri, uint64_t kind, NSArray<SGPBField *> *fields) {
                readSound(sounds, uri, kind, fields);
                if (kind != SGMetadataTrack) return;
                artists[uri] = SGPBParse(SGPBFirst(fields, kTrackArtist).payload);
                titles[uri] = SGPBText(SGPBFirst(fields, kTrackName));
            });
            NSDictionary *traits = traitsIn(sounds);
            dispatch_async(dispatch_get_main_queue(), ^{
                keepTraits(traits);
                learn(artists, titles);
            });
        });
    });
}

// The X beside Add in the player: the DJ goes on with its next song and does not pick this one again. It counts as hiding the song does.
static BOOL canRefuse(SPTPlayerState *state) {
    NSString *song = SGURIString(state.track.URI);
    return isOurs(state) && [state.track.UID hasPrefix:SGDJMark] && [song hasPrefix:@"spotify:track:"] && ![setOf(song).source.named containsObject:song];
}
BOOL SGVitrineDJCanRefuse(void) { return canRefuse(SGPlayerState()); }

void SGVitrineDJRefuse(void) {
    SPTPlayerState *state = SGPlayerState();
    NSString *song = SGURIString(state.track.URI), *account = SGDJAccount();
    if (!canRefuse(state) || ([song isEqualToString:sRefused] && !sRefusal.undone)) return;   // a second tap came before the next song
    SGPlayFeedback(SGFeedbackSkip);
    BOOL teaches = SGDJLearnsNow();
    SGDJSave *save = [SGDJSave new];
    save.what = SGDJNoteHidden;
    save.songs = @[song];
    saved(save);
    sRefused = song;
    SGDJRefusal *refusal = sRefusal = [[SGDJRefusal alloc] initWithSong:song position:state.position];
    [(id<SPTPlayer>)SGPlayer() skipToNextTrackWithOptions:nil];
    NSString *title = teaches ? SGL(@"Not picked again") : [NSString stringWithFormat:SGL(@"Skipped %@"), state.track.trackTitle], *undo = SGL(@"Tap to undo");
    [SGAlbumQueueNotice showTitle:title detail:undo label:[NSString stringWithFormat:@"%@, %@", title, undo] symbol:@"arrow.uturn.backward" action:^{
        if (teaches) inTurn(^{
            if ([SGDJAccount() isEqualToString:account]) SGDJTakeBack(song, ^{ [sShow look]; });
            nextSave();
        });
        [refusal undo:SGDJQueueKeeper() skip:^(NSString *uid) {
            if ([SGPlayerState().track.UID isEqualToString:uid]) [(id<SPTPlayer>)SGPlayer() skipToNextTrackWithOptions:nil];
        }];
    }];
}

// A song of what was asked for was left. Two skips in a row mean it was understood wrong: the next thing that fits
// plays, and after two such the listener is asked for other words.
static void judge(SPTPlayerState *left, double position, SPTPlayerState *now) {
    // By the set, which is kept when Spotify is closed.
    if (sShow.unheard || goesBack(left, now) || !setOf(SGURIString(left.track.URI)).asked) return;
    resumeRequest();
    sSkips = SGPlayCounts(position, left.duration) ? 0 : sSkips + 1;
    if (sSkips < 2 || !(sNext || sRequest) || sShow.ends) return;
    sSkips = 0;
    // A radio that goes with the request is not wanted, or nothing more fits its words: on to what follows, or to the DJ's own sets.
    SGDJSource *source = sShow.playing.source;
    if (sRequest && sGoesOn && (source.near || !sNext)) {
        SGLog(@"vitrine dj: two songs skipped, the request goes on with something else");
        // The set that is ready can be of what follows already. One of before a relaunch has no songs beside its own.
        BOOL same = source == sRequest || !source.tracks;
        if (same) sRequest.tracks = @[];
        play(sStart, same, nil, nil);
        return;
    }
    if (!sNext) return;
    SGLog(@"vitrine dj: two songs of a request skipped");
    if (++sMisses < 2) sNext();
    else nothingElse(sSaid);
}

static SGDJNow *nowOf(SPTPlayerState *state) {
    SGDJNow *now = [SGDJNow new];
    now.song = SGURIString(state.track.URI);
    now.context = SGURIString(state.contextURI);
    now.mine = isOurs(state) && [SGDJQueueKeeper() owns:now.context];
    now.queued = ![state.track.UID hasPrefix:SGDJMark];
    now.plays = state.isPlaying;
    now.paused = state.isPaused;
    now.position = state.position;
    now.loads = state.isPlaying && !state.isPaused && [state respondsToSelector:@selector(isBuffering)] && state.isBuffering;
    now.duration = state.duration;
    now.reported = state.timestamp.timeIntervalSinceReferenceDate;
    // Two at most when the DJ queue switch is off (DJQueue.x).
    now.left = now.mine ? SGDJLeft(state.future, now.context, SGDJPlayed()) : 0;
    return now;
}

// The player shows the DJ in the song's place until the song is heard.
static void showVoice(void) {
    BOOL speaks = sShow.speaks;
    if (speaks != SGPlayerVoice()) {
        SGPlayerSetVoice(speaks);
        SGRetellPlayerState();
    }
    SGPlayerVoiceFollow();
}

@implementation SGVitrineDJ {
    NSTimer *_looks;
    NSString *_chosen;      // the song of the DJ's that plays, nil for one that the listener queued or asked for by name
    int64_t _chosenSince;
    BOOL _tells, _tellsOver;   // that Spotify plays nothing, when it is in front again
}
// Listening stats counts all plays. The DJ keeps apart which of them it chose, or its own songs would become the listener's favorites.
- (void)chose:(NSString *)song {
    if (song == _chosen || [song isEqualToString:_chosen]) return;
    int64_t now = (int64_t)NSDate.date.timeIntervalSince1970;
    if (_chosen && SGEnabled(SGKeyListeningStats)) {
        SGPlay *play = [SGPlay new];
        play.uri = _chosen;
        play.end = now;
        play.ms = (now - _chosenSince) * 1000;
        [SGListeningChosenLog() record:play];
    }
    _chosen = song;
    _chosenSince = now;
}
- (void)terminate {
    [self chose:nil];
    [SGListeningChosenLog() flush];   // the process exits when this returns
    SGDJLearningFlush();
}
// A song's first state says 0 until it is left: Spotify makes it before the sound runs.
- (void)playerStateDidReport:(SPTPlayerState *)state {
    if ([SGURIString(sOn.track.URI) isEqualToString:SGURIString(state.track.URI)]) {
        sOn = state;
        [sShow reports:nowOf(state)];   // not of a new song, whose position would be read before the old one's (below)
        prepare(state);   // Spotify can name autoplay's songs late
    }
    if (!sPlaying || ![SGURIString(sPlaying.track.URI) isEqualToString:SGURIString(state.track.URI)]) return;
    sPlaying = state;
    if (sShow.talks) [sShow position:nowOf(state)];   // at once when the song is back at its start
}
- (void)playerStateDidChange:(SPTPlayerState *)state {
    if (!state.track) { [sShow now:nowOf(state) left:0]; return; }   // between two songs, or nothing plays
    dispatch_async(dispatch_get_main_queue(), ^{ SGVitrineDJReasonChanged(); showVoice(); });   // once the show knows of it
    SPTPlayerState *before = sPlaying, *on = sOn;   // the same one, when the DJ played
    // Read once, and before the new song's: at another speed than 1x the mod counts the position itself, and starts over for each other song that is read (SpeedPitch.x).
    double position = on.position, heard = [sShow heard:position];
    sOn = state;
    if (on && on.isPaused != state.isPaused) sAlone = 0;
    sPlaying = isOurs(state) ? state : nil;
    NSString *song = SGURIString(state.track.URI);
    [self chose:[state.track.UID hasPrefix:SGDJMark] && !([sNamed containsObject:song] && [sFrom[song] isEqualToString:kRequest]) ? song : nil];
    otherMusic(state);
    takeOver(state, on.duration - position);
    SGDJNow *now = nowOf(state);
    BOOL left = ![SGURIString(on.track.URI) ?: song isEqualToString:song];
    now.refused = left && [SGURIString(on.track.URI) isEqualToString:sRefused];
    now.undone = left && [sRefusal isBack:state.track.UID];
    now.from = sRefusal.position;
    [sShow now:now left:position];
    prepare(state);
    // A set of before Spotify was closed, and songs of the listener's own, were not looked up.
    if (sPlaying && [song hasPrefix:@"spotify:track:"]) askTraits(setOf(song).songs ?: @[song]);
    if (left) {
        if (sPlaying && before && !now.refused) judge(before, position, state);
        learn(on, position, heard, state);
        sRefused = nil;
        if (now.undone) sRefusal = nil;
        [sRefusal left:SGURIString(on.track.URI) for:state.track.UID in:now.context];
    }
}

- (double)clock { return CFAbsoluteTimeGetCurrent(); }
- (void)after:(double)seconds do:(dispatch_block_t)block {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}
- (void)log:(NSString *)line { SGLog(@"vitrine dj: %@", line); }
- (NSString *)conditions {
    NSDictionary *told = SGDJTold();
    return [NSString stringWithFormat:@"%@ %d %d %ld %ld %@ %@ %lu %@ %lu", SGDJAccount(), SGHidden(SGKeyVitrineDJSinging), SGHidden(SGKeyVitrineDJMatch), (long)[NSUserDefaults.standardUserDefaults integerForKey:SGKeyVitrineDJMatchFile], (long)holidayStored(), [SGDJOwn()[@"taps"] lastObject][@"at"], sGrows.uri,
            (unsigned long)told.count, [told.allValues valueForKeyPath:@"@max.at"], (unsigned long)SGDJTasteNow().hidden.count];
}
// A set can wait for hours, or until the car is parked.
- (BOOL)stands:(SGDJSet *)set {
    if (![set.made isEqualToString:self.conditions]) return NO;
    if (set.find && (nightEnds() || !SGEnabled(SGKeyVitrineDJLearns) || ![SGDJTasteNow().finds containsObject:set.songs[0]])) return NO;
    return set.asked || set.source.about != SGDJAboutMood || set.source.leaning || fitsNow(set.source.name) >= set.source.fits;
}
- (NSString *)account { return SGDJAccount(); }
- (SGDJTalks)talks { return talksStored(); }
- (void)foundNothing {
    sTitle = sDetail = nil;
    notice(@"Vitrine DJ found no songs. Try again.");
}

- (void)playsNothing:(BOOL)over {
    // The banner needs a window: with the phone locked, or another app open, it comes when the listener is back.
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        _tells = YES;
        _tellsOver = over;
        return;
    }
    [SGAlbumQueueNotice showIn:nil title:SGL(@"Spotify is not playing this song right now") detail:over ? SGL(@"Press play to try again") : SGL(@"The DJ goes on when a song plays again") symbol:kFails];
}
- (void)active {
    if (!_tells) return;
    _tells = NO;
    if (sShow.stuck) [self playsNothing:_tellsOver && SGPlayerState().isPaused];   // they can have pressed play on the Lock Screen
}

- (void)pick:(void (^)(SGDJSet *))done {
    sPicks++;
    SGSpotifyReadBlends();   // for -taken, when its introduction is to be said
    NSString *conditions = self.conditions;
    newSet(^(NSArray<NSString *> *songs, SGDJSource *source) {
        if (!songs) { done(nil); return; }
        SGDJSet *set = [SGDJSet new];
        set.songs = songs;
        set.source = source;
        set.asked = source == sRequest || sKind;
        set.goesOn = set.asked && sGoesOn;
        set.plain = set.goesOn && source.ordered;
        sGoesOn = set.asked;
        set.made = conditions;
        set.account = self.account;
        NSMutableDictionary *names = [NSMutableDictionary dictionary];
        set.tasters = [source.uri isEqualToString:SGDJTasters];
        set.find = !set.asked && source.kind == SGDJKindFamiliar && [sBrought containsObject:songs[0]];
        set.reason = set.find ? @"Songs you've heard before" : SGDJReason(source, set.asked, names);
        set.names = names;
        done(set);
        if (set.asked || set.plain || !SGHidden(SGKeyVitrineDJSinging)) return;
        // Read when each song begins, so nothing waits for it.
        SGSpotifyMetadata(SGMetadataRequest(songs, @[@(SGDJMetadataVoice)]), ^(NSData *data, NSInteger status, NSError *error) {
            NSMutableDictionary<NSString *, NSNumber *> *late = [NSMutableDictionary dictionary];
            SGMetadataEach(data, ^(NSString *uri, uint64_t kind, NSArray<SGPBField *> *voice) {
                double singing = SGDJLateSinging(voice);
                if (singing) late[uri] = @(singing);
            });
            dispatch_async(dispatch_get_main_queue(), ^{
                if (SGHidden(SGKeyVitrineDJSinging)) set.late = late;
                SGLog(@"vitrine dj: %lu of %lu songs start near the singing", (unsigned long)late.count, (unsigned long)songs.count);
            });
        });
    });
}
- (void)began:(SGDJSet *)set again:(BOOL)again sets:(NSArray<SGDJSet *> *)sets {
    if (set.hurries || again) sOutcome = @{@"said": @""};   // not the next set of a session, while a request is looked up
    if (!again) {
        set.began = unixNow();
        if (set.source == sGrows) sGrows = nil;
        SGDJKeep(@{@"said": SGDJSaidOfSet(SGDJKept()[@"said"], set.lines)});
    }
    SGDJKeep(@{@"sets": SGDJKeptOf(sets), @"request": requestNow(again ? sShow.next : nil) ?: NSNull.null});
}
- (void)kept:(NSString *)song { grow(song, SGPlayerState().track.trackTitle, SGDJCauseNone); }
// Its songs were not heard, and can play later.
- (void)unpick:(SGDJSet *)set {
    if (set.source.ordered) set.source.tracks = [set.songs arrayByAddingObjectsFromArray:set.source.tracks];   // an album has its songs taken off it
    remember([SGDJKept()[@"recent"] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"NOT SELF IN %@", set.songs]] ?: @[]);
    if ([set.source.uri isEqualToString:kRequest]) [sGiven minusSet:[NSSet setWithArray:set.songs]];
}
- (void)left:(void (^)(NSUInteger))done { [SGDJQueueKeeper() left:done]; }
- (void)add:(SGDJSet *)set to:(NSString *)context replacing:(BOOL)replacing done:(void (^)(BOOL))done {
    NSArray<SPTPlayerTrack *> *tracks = tracksFor(set.songs, context);
    for (SPTPlayerTrack *track in tracks) track.provider = @"context";
    [SGDJQueueKeeper() add:tracks to:context replacing:replacing done:^(BOOL added) {
        if (added && set.asked) SGDJKeep(@{@"request": requestNow(nil) ?: NSNull.null});   // its songs are in the queue, which Spotify keeps
        done(added);
    }];
}
- (void)leave:(NSArray<NSString *> *)songs in:(NSString *)context done:(void (^)(BOOL))done { [SGDJQueueKeeper() leave:[NSSet setWithArray:songs] in:context done:done]; }
- (void)play:(SGDJSet *)set done:(void (^)(BOOL))done { begin(set.songs, done); }

- (NSString *)silence { return SGDJVoiceSilence(); }
- (BOOL)startsLate { return SGHidden(SGKeyVitrineDJSinging); }
- (NSString *)taken { return SGDJSoundTaken() ?: (SGSpotifyKeptBlends().crossfade ? @"Crossfade is on" : nil); }
- (NSString *)speech { return SGLanguageInUse(); }
- (double)speed { return SGPlayerSpeed(); }
- (double)position { return SGPlayerState().position; }
- (BOOL)elsewhere { return SGPlaysElsewhere(); }
- (double)said { return SGPlayerSaid(); }
// Introduces the set with what is known to be true of it.
- (void)record:(SGDJSet *)set done:(dispatch_block_t)done {
    NSString *song = set.songs[0];
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    NSInteger year = [[NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian] component:NSCalendarUnitYear fromDate:NSDate.date];
    BOOL request = [set.source.uri isEqualToString:kRequest];
    SGDJFacts facts = set.goesOn ? SGDJFactsOfMore(set.source, request, names) : SGDJFactsOf(set.source, request, song, sListened, year, names);
    if (set.find) facts = SGDJFactFind;
    names[@"song"] = sNames[song];
    names[@"artist"] = sBy[song];
    SGDJRecord(set, facts, names, done);
}
- (SGDJClip *)lead:(SGDJLead)lead { return SGDJTakeLead(lead); }
- (void)say:(SGDJClip *)clip alone:(BOOL)alone {
    SGPlayerSpeak(clip.samples, clip.rate, alone);
    [_looks invalidate];
    _looks = nil;
    // One word can follow another at once: the player is told of what is said in the end.
    dispatch_async(dispatch_get_main_queue(), ^{ showVoice(); });
    if (!clip) return;
    // timer: exact (the listener hears the time between the last word and the song; it ends with the introduction)
    _looks = [NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) {
        [sShow position:nowOf(SGPlayerState())];
        showVoice();
    }];
    [NSRunLoop.mainRunLoop addTimer:_looks forMode:NSRunLoopCommonModes];
}
- (void)seek:(double)to { [(id<SPTPlayer>)SGPlayer() seekTo:to]; }
@end

#pragma mark - In Spotify's DJ's place

// Whether the session is a DJ's, by which Spotify's DJ screen shows itself. Spotify reads it from the context's metadata
// (lexicon_set_type, your_dj), which the core writes anew when it restores a session, so it cannot be set there.
%hook SPTPlayerState
- (BOOL)isEndless {
    return %orig || isOurs(self);
}
%end

// The DJ button fades out and takes no touches unless the song is the DJ's and the DJ has a set to go on to. Ours
// always has one.
%hook _TtC16Endless_AIDJImpl18AIDJPredicatesImpl
- (BOOL)isFromAIDJWithState:(SPTPlayerState *)state {
    return isOurs(state) || %orig;
}
%end

// Spotify offers its DJ only where its playlist loads.
%hook _TtC16Endless_AIDJImpl26AIDJEligibilityCheckerImpl
- (void)isEligibleForDJWithCompletion:(void (^)(BOOL))completion {
    if (completion) completion(YES);
}
%end

%hook _TtC16Endless_AIDJImpl17CompositeJumpable
- (void)findJumpWithCompletion:(void (^)(SPTPlayerState *state, BOOL found))completion {
    SPTPlayerState *state = SGPlayerState();
    if (completion && isOurs(state)) completion(state, YES);
    else %orig;
}
%end

%hook SPTEsperantoCosmosTransport
- (id)callSingle:(NSString *)service method:(NSString *)method payload:(NSData *)payload onResponse:(void (^)(NSData *))done {
    if ([service hasPrefix:@"spotify.playlist_esperanto.proto."]) sTransport = self;
    SGDJSave *save = SGDJSaveIn(service, method, payload);
    if (save) dispatch_async(dispatch_get_main_queue(), ^{ saved(save); });
    NSString *prompt;
    if (![method isEqualToString:@"Play"] || ![service isEqualToString:@"spotify.playlist_esperanto.proto.PlaylistPlayService"] ||
        !SGDJPlayRequest(payload, &prompt)) return %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        // The row in Your Library sends the same as "Let DJ pick" on the sheet over the player. While the DJ plays, the row opens it.
        SPTPlayerState *state = SGPlayerState();
        if (!prompt && !SGPlayerIsOpen() && isOurs(state) && state.isPlaying && !state.isPaused) SGOpenSpotifyURI([NSURL URLWithString:@"spotify:now-playing"]);
        else SGVitrineDJStart(prompt);
        if (done) done(SGDJPlayAnswer());
    });
    return [[NSClassFromString(@"SPTEsperantoLifetimeImpl") alloc] initWithCancelBlock:^{}];
}
- (id)callStream:(NSString *)service method:(NSString *)method payload:(NSData *)payload onResponse:(BOOL (^)(NSData *))next {
    if ([service hasPrefix:@"spotify.playlist_esperanto.proto."]) sTransport = self;
    if (![method isEqualToString:@"StreamAll"] || ![service isEqualToString:@"spotify.your_library_esperanto.proto.YourLibraryService"]) return %orig;
    SGDJLibraryPart part = SGDJLibraryPartOf(payload);
    if (part == SGDJLibraryOther) return %orig;
    // The lists whose first rows hold Spotify's own DJ, which got no row more. Asked and answered on any thread.
    static NSMutableSet<NSData *> *holding;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ holding = [NSMutableSet set]; });
    // Your Library is opened, and the DJ is mostly started from its row there.
    if (part == SGDJLibraryFirst) dispatch_async(dispatch_get_main_queue(), ^{ SGDJVoiceWake(); });
    NSData *list = SGDJLibraryList(payload);
    if (part == SGDJLibraryLater) {
        @synchronized (holding) { if ([holding containsObject:list]) return %orig; }
        payload = SGDJLibraryShifted(payload);
    }
    BOOL (^withDJ)(NSData *) = ^BOOL(NSData *answer) {
        if (![answer isKindOfClass:NSData.class]) return next(answer);
        BOOL held = NO;
        NSData *changed = SGDJLibraryAnswer(answer, part, &held);
        if (part == SGDJLibraryFirst) @synchronized (holding) {
            if (held) [holding addObject:list];
            else [holding removeObject:list];
        }
        return next(changed ?: answer);
    };
    return %orig(service, method, payload, withDJ);
}
%end

// Spotify's own X on a song that Smart Shuffle added, which hides nothing in the library. On all other songs it ends in callSingle: above.
%hook _TtC21SmartShuffle_CoreImpl33SmartShuffleHandlerImplementation
- (void)handleNegativeSignalForRecommendationWithID:(id)recommendation uri:(id)uri inContext:(id)context andCompletion:(id)completion {
    %orig;
    NSString *song = SGURIString(uri);
    if (![song hasPrefix:@"spotify:track:"]) return;
    SGDJSave *save = [SGDJSave new];
    save.what = SGDJNoteHidden;
    save.songs = @[song];
    dispatch_async(dispatch_get_main_queue(), ^{ saved(save); });
}
%end

SGModSection *SGVitrineDJSettingsSection(void) {
    SGModRow *start = SGActionRow(@"Start Vitrine DJ", @"Plays a set now", ^{ SGVitrineDJStart(nil); });
    NSArray<NSString *> *providers = SGAIListProviders();
    NSMutableArray<NSString *> *names = [NSMutableArray arrayWithObject:@"Automatic"];
    for (NSString *provider in providers) [names addObject:SGAIProviderName(provider)];
    SGModRow *requests = SGMenuRow(@"Song requests", names, ^NSString *{ return SGAIProviderName(requestAI()) ?: names[0]; }, ^(NSInteger index) {
        NSString *provider = index ? providers[(NSUInteger)index - 1] : nil;
        if (provider) [NSUserDefaults.standardUserDefaults setObject:provider forKey:SGKeyVitrineDJRequests];
        else [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeyVitrineDJRequests];
        NSString *problem = provider ? SGAIProviderProblem(provider) : nil;
        if (problem) SGShowNotice(nil, SGAIProviderName(provider), problem);
    });
    requests.subtitle = SGDJReading.available ? @"Automatic uses Apple Intelligence on this iPhone. An AI you choose gets the words of your request"
                                              : @"An AI you choose gets the words of your request";
    SGModRow *voice = SGOptionRow(@"DJ voice", @"Introduces each set, in one of your iPhone's voices", SGKeyVitrineDJVoice);
    NSArray<NSString *> *amounts = @[@"Every set", @"Now and then", @"Only on requests"];   // as SGDJTalks
    SGModRow *talks = SGMenuRow(@"DJ talks", amounts, ^NSString *{ return amounts[(NSUInteger)talksStored()]; }, ^(NSInteger index) {
        [NSUserDefaults.standardUserDefaults setInteger:index forKey:SGKeyVitrineDJTalks];
    });
    talks.waitsOn = SGKeyVitrineDJVoice;
    NSMutableArray<NSString *> *writers = [NSMutableArray arrayWithObject:@""], *writerNames = [NSMutableArray arrayWithObject:@"Ready-made"];
    if ([SGDJWriting knows:SGLanguageInUse()]) {
        [writers addObject:SGDJWordsApple];
        [writerNames addObject:@"Apple Intelligence"];
    }
    for (NSString *provider in providers) {
        [writers addObject:provider];
        [writerNames addObject:SGAIProviderName(provider)];
    }
    SGModRow *words = SGMenuRow(@"DJ's words", writerNames, ^NSString *{
        NSUInteger at = [writers indexOfObject:SGDJWriter() ?: @""];
        return writerNames[at == NSNotFound ? 0 : at];
    }, ^(NSInteger index) {
        NSString *writer = writers[(NSUInteger)index];
        if (index) [NSUserDefaults.standardUserDefaults setObject:writer forKey:SGKeyVitrineDJWords];
        else [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeyVitrineDJWords];
        NSString *problem = [providers containsObject:writer] ? SGAIProviderProblem(writer) : nil;
        if (problem) SGShowNotice(nil, SGAIProviderName(writer), problem);
    });
    words.subtitle = @"An AI can put each introduction in new words. If you choose one with your own key, it gets the song, the artist and why they were picked.";
    words.waitsOn = SGKeyVitrineDJVoice;
    SGModRow *name = SGStatActionRow(@"Your name", @"The DJ greets you by it now and then. It stays on this iPhone.", ^{
        return SGDJNameOf([NSUserDefaults.standardUserDefaults objectForKey:SGKeyVitrineDJName]) ?: SGL(@"Off");
    }, ^{
        askText(@"Your Name", SGL(@"Leave it empty and the DJ uses no name."), @"Save", SGDJNameOf([NSUserDefaults.standardUserDefaults objectForKey:SGKeyVitrineDJName]), @"Name", NO, ^(NSString *typed) {
            NSString *called = SGDJNameOf(typed);
            if (called) [NSUserDefaults.standardUserDefaults setObject:called forKey:SGKeyVitrineDJName];
            else [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeyVitrineDJName];
        });
    });
    name.waitsOn = SGKeyVitrineDJVoice;
    NSArray<NSString *> *wishes = @[@"Automatic", @"On", @"Off"];   // as SGDJHoliday
    SGModRow *holiday = SGMenuRow(@"Holiday music", wishes, ^NSString *{ return wishes[(NSUInteger)holidayStored()]; }, ^(NSInteger index) {
        [NSUserDefaults.standardUserDefaults setInteger:index forKey:SGKeyVitrineDJHoliday];
        [sShow look];
    });
    holiday.subtitle = @"A few sets for Christmas and Halloween, close to the day. Automatic waits until you play or ask for such songs.";
    SGModRow *night = SGStatActionRow(@"Not me tonight", @"Until the morning, nothing you play changes what the DJ thinks you like", ^{ return nightShown(); }, ^{ switchNight(); });
    SGModRow *learned = SGPageRow(@"What the DJ learned", ^UIViewController *{ return SGDJLearnedPage(); });
    learned.subtitle = @"What it thinks you like, and why";
    SGModRow *singing = SGOptionRow(@"Start near the singing", @"In the DJ's own sets, a song with a long intro starts a few seconds before the singing. Not with Crossfade on.", SGKeyVitrineDJSinging);
    singing.changed = ^(BOOL on) { [sShow look]; };   // the set that is ready is picked again (stands:)
    singing.appliesAtOnce = voice.appliesAtOnce = YES;
    SGModRow *after = SGOptionRow(@"Continue when your music ends", @"When an album or playlist is over, the DJ plays songs like it in place of Spotify's Autoplay. It stays out if Autoplay is off in Spotify, in a Jam, while a sleep timer runs and with Crossfade on.", SGKeyVitrineDJAfter);
    after.appliesAtOnce = YES;
    start.waitsOn = after.waitsOn = singing.waitsOn = holiday.waitsOn = requests.waitsOn = voice.waitsOn = night.waitsOn = SGKeyVitrineDJ;
    SGModRow *on = SGNeedsRestart(SGOptionRow(SGDJName, @"A DJ made on your phone, in place of Spotify's", SGKeyVitrineDJ));
    on.info = @"Sets take turns between songs you know, new ones, your mixes and the charts, and favor the mixes you skip less. It has a row in Your Library, and the DJ button in the player starts another set or takes a request. Ask for an artist, a song, a mood, a genre or a decade, for songs like another one, or for what to leave out. Tap DJ at the top of the player for more or less of what plays, or to go back a set. On an iPhone with Apple Intelligence, the phone works out what you mean by itself. An AI can pick the songs instead: it gets the words of your request, on your own key from API keys. Its voice is one of your iPhone's own. For a better one, open the Settings app, then Accessibility, then Read & Speak or Spoken Content, then Voices, and download an Enhanced or Premium voice for this language.";
    // Under the page's first header the switch already says the name.
    SGModSection *section = SGNotedSection(nil, @[on, requests, voice, talks, words, name, after, singing, holiday, learned, night, start],
        @"Plays short sets of songs you know, new ones, your mixes and the charts. Start it from Your Library or the DJ button in the player.");
    section.searchTitle = SGDJName;
    return section;
}

%ctor {
    if (!SGVitrineDJOn()) return;
    %init;
    SGRequireClasses(@[@"_TtC16Endless_AIDJImpl26AIDJEligibilityCheckerImpl", @"_TtC21SmartShuffle_CoreImpl33SmartShuffleHandlerImplementation"]);
    sFrom = [NSMutableDictionary dictionary];
    // A request can come before the sources are found.
    sNames = [NSMutableDictionary dictionary];
    sBy = [NSMutableDictionary dictionary];
    sDJ = [SGVitrineDJ new];
    SGDJLearningBegin(nil);
    sShow = [[SGDJShow alloc] initWithStudio:sDJ sets:SGDJSetsIn(SGDJKept()[@"sets"])];
    SGAddPlayerStateObserver(sDJ);
    for (NSNotificationName name in @[UIApplicationWillTerminateNotification, SGWillRestartNotification]) {
        [NSNotificationCenter.defaultCenter addObserver:sDJ selector:@selector(terminate) name:name object:nil];
    }
    [NSNotificationCenter.defaultCenter addObserver:sDJ selector:@selector(active) name:UIApplicationDidBecomeActiveNotification object:nil];
}
