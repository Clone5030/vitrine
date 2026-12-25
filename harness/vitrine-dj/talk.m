// The DJ's sentence from its first word to the song's return: SGDJTalk.m and the mixing of SpeedPitch.x (build/voice.inc,
// copied from there by build.sh), against a stand-in for Spotify's player and output on a made-up clock.
#import <AudioToolbox/AudioToolbox.h>
#import <Foundation/Foundation.h>
#import <mach/mach_time.h>
#import <stdatomic.h>
#import "Shared/AdBlock/Protobuf.h"
#import "Shared/Player/VoiceLevels.h"
#import "Shared/VitrineDJ/SGDJShow.h"
#import "Shared/VitrineDJ/SGDJTalk.h"
#import "talk.h"

static double sNow;
static mach_timebase_info_data_t sBase;
static uint64_t ticks(void) {
    if (!sBase.denom) mach_timebase_info(&sBase);
    return (uint64_t)((sNow + 1000) * 1e9 * sBase.denom / sBase.numer);
}
#define mach_continuous_time ticks

typedef struct { atomic_uint_fast64_t rateBits; atomic_uint flags, channels, bytes; } Format;
static float sg_gainNow = 1;
static BOOL sFades;
static BOOL SGPlayerFades(void) { return sFades; }
static double rateOf(Format *format) { return 48000; }
static float readSample(const void *data, UInt32 i, UInt32 bytes, BOOL isFloat, UInt32 fraction) { return ((const float *)data)[i]; }
static void writeSample(void *data, UInt32 i, float value, UInt32 bytes, BOOL isFloat, UInt32 fraction) { ((float *)data)[i] = value; }
#include "build/voice.inc"

static int sFailed;
#define CHECK(ok, ...) do { BOOL ok_ = (ok); if (!ok_) sFailed++; printf("%s  ", ok_ ? "ok  " : "FAIL"); printf(__VA_ARGS__); printf("\n"); } while (0)

enum { kFrames = 960, kRate = 48000 };          // a buffer of 0.02 s
static const float kSong = 0.5f, kVoice = 0.25f;

// Spotify: what plays, where it is, and whether its output runs here.
static NSString *sSong;
static BOOL sPaused, sHere, sLosesSeek, sFlagged;   // whether its output flags a buffer without sound
static double sLength, sPosition, sReported, sLoads;     // the time at which a song that loads has sound
static double sSeekAt, sSeekTo;                 // a seek under way, carried out 0.2 s later
static double sOld, sLeft;                      // the song's old place, still in the output until then, and the loudest it was
static SGDJTalk *sTalk;
static NSString *sOutcome;
static int sSeeks;
// What was heard since the talk began: the loudest that the song was under the voice, seconds of the voice, and where in
// the song it was first heard whole again.
static double sUnder, sSpoken, sBackAt;
static double sQuiet;                           // seconds of silence with which each song begins
static double sBegan;                           // the voice's first word
static float sOut;                              // what is heard now: below 0 the voice, else the song

static void seek(double to) { sSeeks++; if (!sLosesSeek) { sSeekAt = sNow + 0.2; sSeekTo = to; } }

static void look(void) {
    if (!sTalk) return;
    SGDJTalkStep step = [sTalk song:sSong plays:!sPaused position:sPosition reported:sReported said:SGPlayerSaid() now:sNow];
    if (step & SGDJTalkRewind) seek(sTalk.back);
    if (!(step & SGDJTalkStop)) return;
    SGPlayerSpeak(nil, 0, NO);
    sOutcome = sTalk.outcome;
    sTalk = nil;
}

static Format sHardware = {.flags = kAudioFormatFlagIsFloat, .bytes = 4, .channels = 1};

static float out0(const float *samples, AudioUnitRenderActionFlags flags) { return flags & kAudioUnitRenderAction_OutputIsSilence ? 0 : samples[kFrames - 1]; }

// 0.02 s of all of it.
static void step(void) {
    sNow += 0.02;
    if (sSeekAt && sNow >= sSeekAt) { sPosition = sSeekTo; sReported = sNow; sSeekAt = 0; look(); sOld = sNow + 0.02; sLoads = sOld + 0.04; }
    BOOL old = sNow < sOld;   // the output is a buffer behind
    BOOL goes = !sPaused && (sNow >= sLoads || old), sounds = goes && (old || sPosition >= sQuiet);
    sOut = 0;
    if (goes && !old) sPosition += 0.02;
    if (sHere && !sPaused) {
        static float samples[kFrames];
        for (int i = 0; i < kFrames; i++) samples[i] = sounds ? kSong : sFlagged ? 9 : 0;   // what a flagged buffer holds is not to be heard
        AudioBufferList data = {1, {{1, sizeof samples, samples}}};
        AudioUnitRenderActionFlags flags = sounds || !sFlagged ? 0 : kAudioUnitRenderAction_OutputIsSilence;
        mixVoice(&sHardware, &flags, kFrames, &data, sounds);
        if (old) sLeft = MAX(sLeft, out0(samples, flags));
        // The voice is negative, so that the two can be told apart.
        float out = sOut = out0(samples, flags);
        if (out < -0.01f) sSpoken += 0.02;
        if (sTalk && SGPlayerSaid() > 0 && sBegan < 0) sBegan = sNow;
        // The song goes down in the first 0.05 s of a voice said alone, when it had sound before.
        BOOL first = sBegan < 0 || (sNow - sBegan < 0.05 && !sLoads);
        if (sTalk && !first && SGPlayerSaid() < sLength) sUnder = MAX(sUnder, out + kVoice);
        if (out > kSong * 0.99f && sBackAt < 0) sBackAt = sPosition;
    }
}
static void run(double seconds) {
    for (double end = sNow + seconds; sNow < end - 0.001;) {
        step();
        if (fmod(sNow + 0.001, 0.1) < 0.02) look();
    }
}

static void begin(double length, double position, BOOL alone) {
    sSong = @"a"; sPaused = sLosesSeek = sFades = NO; sHere = YES; sOld = 0;
    sPosition = position; sReported = sNow; sLoads = sSeekAt = 0; sSeeks = 0; sOutcome = nil;
    SGPlayerSpeak(nil, 0, NO);
    run(1);
    sPosition = position; sUnder = sSpoken = sLeft = 0; sBackAt = sBegan = -1; sLength = length;
    NSMutableData *samples = [NSMutableData dataWithLength:(NSUInteger)(length * 24000) * sizeof(float)];
    for (NSUInteger i = 0; i < samples.length / sizeof(float); i++) ((float *)samples.mutableBytes)[i] = -kVoice;
    sTalk = [[SGDJTalk alloc] initWithSong:sSong length:length alone:alone position:position now:sNow];
    SGPlayerSpeak(samples, 24000, alone);
}
static BOOL near(double a, double b) { return fabs(a - b) < 0.16; }
// Whether the music plays on as loud as it is, with no voice left.
static BOOL loud(void) {
    double spoken = sSpoken;
    sBackAt = -1;
    run(0.5);
    BOOL back = sBackAt >= 0;
    run(3);
    return back && !sTalk && sSpoken - spoken < 0.2 && sg_duckNow == 1;
}

// The circle's loudness against what mixVoice puts out: at each moment the value for SGPlayerSaid is that of the voice then heard.
static void checkCircle(void) {
    begin(4, 0, YES);
    NSMutableData *samples = [NSMutableData dataWithLength:4 * 24000 * sizeof(float)];
    for (int i = 0; i < 4 * 24000; i++) {   // half a second each: quiet, none, loud, none, and so on
        int part = i / 12000 % 4;
        ((float *)samples.mutableBytes)[i] = part % 2 ? 0 : part ? -0.6f : -0.1f;
    }
    SGPlayerSpeak(samples, 24000, YES);
    NSData *spoken;
    double rate;
    CHECK(SGPlayerSpoken(&spoken, &rate) == sg_voiceNumber && SGPlayerSaid() < 0, "a voice asked for has its samples, and is not heard yet");
    NSData *levels = SGVoiceLevels(spoken, rate);
    int same = 0, others = 0, rests = 0, loudest = 0;
    for (int i = 0; i < 190; i++) {
        step();
        double said = SGPlayerSaid() - 0.01;   // the middle of the buffer just heard
        if (said < 0 || said > 3.9 || fmod(said, 0.5) < 0.04 || fmod(said, 0.5) > 0.46) continue;   // not where the loudness changes
        int level = ((const uint8_t *)levels.bytes)[(int)(said / kSGVoiceLevelLength)], heard = (int)lrintf(-sOut * 255);
        if (abs(level - heard) <= 1) same++; else others++;
        rests += heard == 0 && level == 0;
        loudest = MAX(loudest, level);
    }
    CHECK(same > 120 && !others && rests > 50 && loudest == 153, "the circle's loudness is the voice's at the moment it is heard, and 0 between words (%d the same, %d not, %d at rest)", same, others, rests);
    CHECK(SGVoiceLevels(NSData.data, 24000).length == 0 && levels.length == 100, "a value for each 0.04 s, and none without a voice");
    NSArray<SGPBField *> *fields = SGPBParse(SGVoiceLoudnessResponse(levels, @"abc"));
    const uint8_t *packed = SGPBFirst(fields, 1).payload.bytes;
    NSUInteger at = 0, values = 0;
    BOOL right = YES;
    for (NSUInteger size = SGPBFirst(fields, 1).payload.length; at < size; values++) {
        int value = packed[at] & 0x7F;
        if (packed[at++] & 0x80) value |= packed[at++] << 7;
        right &= values < levels.length && value == ((const uint8_t *)levels.bytes)[values];
    }
    CHECK(right && values == levels.length && [SGPBText(SGPBFirst(fields, 2)) isEqualToString:@"abc"], "Spotify's message holds every value and the playback id");
    SGPlayerSpeak(nil, 0, NO);
    CHECK(!SGPlayerSpoken(&spoken, &rate) && !spoken, "a voice that was ended has no samples");
    sTalk = nil;
    run(1);
}

static void checkTalks(void) {
    checkCircle();
    CHECK(SGDJFitsIntro(5.2, 0.1, 9, 1) && SGDJFitsIntro(4.9, 0, -1, 1), "a sentence goes over an intro that is long enough");
    CHECK(!SGDJFitsIntro(7, 0, 8, 1.5) && SGDJFitsIntro(7, 0, 5, 0.5), "a song that plays faster reaches the singing sooner");
    CHECK(SGDJFitsIntro(4.9, 0, -1, 1.5) && !SGDJFitsIntro(5.2, 0, -1, 0.5), "where nothing tells the singing the sentence is as long as it is said");
    CHECK(!SGDJFitsIntro(5.2, 1.4, 3.9, 1) && !SGDJFitsIntro(5.2, 0, -1, 1) && !SGDJFitsIntro(5.2, 10, 30, 1), "not over the singing, and not a long one where nothing tells the singing");

    begin(5, 0, NO);
    run(6);
    CHECK(sSpoken > 4.7 && sSpoken < 5.1, "over an intro: %.2f s of 5 said", sSpoken);   // the music goes down in its first 0.35 s
    CHECK(!sSeeks && near(sPosition, 6), "the song goes on under it");
    CHECK(!sOutcome && loud(), "and is loud again after it");

    for (int alone = 0; alone < 2; alone++) {
        begin(4, 0, alone);
        run(0.12);
        sSong = @"before"; look();
        sSong = @"a"; run(alone ? 5 : 4.5);
        CHECK(sSpoken > 3.7 && !sOutcome && loud(), "one late report of the song before does not cut it off (%s)", alone ? "before the song" : "over it");

        begin(4, 0, alone);
        run(0.12);
        sSong = @"b"; sPosition = 0; sReported = sNow; look();
        run(1);
        CHECK([sOutcome isEqualToString:@"another song plays"] && !sSeeks && sSpoken < 0.8 && loud(), "a skip right after the change does (%s)", alone ? "before the song" : "over it");
    }

    begin(5, 0, NO);
    sHere = NO; run(7); sHere = YES;
    CHECK([sOutcome isEqualToString:@"no sound on this phone"] && !sSeeks && loud(), "nothing is said over an intro on another device");

    begin(5, 0.1, YES);
    run(5.6);
    CHECK(near(sSpoken, 5) && sUnder < 0.001, "before a song that sings at once: %.2f s of 5 said, with the song silent under it", sSpoken);
    run(0.3);
    CHECK(sSeeks == 1 && !sTalk && !sOutcome && sBackAt >= 0 && sBackAt < 0.08, "the song then starts over, heard from %.2f s", sBackAt);
    CHECK(sLeft < 0.001, "with nothing of its old place in between");
    CHECK(loud(), "and plays on");

    begin(5, 0, YES);
    sLoads = sNow + 3;
    run(9);
    CHECK(near(sSpoken, 5) && sUnder < 0.001 && sBackAt < 0.2 && loud(), "a song that loads for 3 s: the sentence waits for it, and nothing of the song is heard before");

    begin(5, 0, YES);
    run(1);
    sLoads = sNow + 2;
    run(5);
    CHECK(near(sSpoken, 5) && sBackAt < 0.2 && loud(), "a gap in the song does not stop the sentence");

    begin(5, 12, YES);
    run(5.6);
    CHECK(sBackAt >= 12 && sBackAt < 12.3, "a song that AutoMix began at 12 s starts there again");

    begin(5, 0, YES);
    run(2);
    sSong = @"b"; sPosition = 0; sReported = sNow; look();
    CHECK([sOutcome isEqualToString:@"another song plays"] && !sSeeks && loud() && near(sPosition, 3.5), "a skip ends it at once, and the next song is left where it is");

    begin(5, 0, YES);
    run(2);
    sPaused = YES; look(); run(20);
    CHECK([sOutcome isEqualToString:@"the song was paused"] && sSeeks == 1 && sPosition == 0, "a pause or a phone call ends it, and the song waits at its start");
    sPaused = NO; look();
    CHECK(loud() && near(sPosition, 3.5), "and plays from there");

    begin(5, 0, YES);
    sLoads = sNow + 2;
    run(1);
    sPaused = YES; look(); run(1); sPaused = NO; run(3);
    CHECK([sOutcome isEqualToString:@"the song was paused"] && !sSeeks && sSpoken == 0 && loud(), "nothing is said after a pause that came before the first word");

    begin(5, 0, YES);
    run(2);
    sPosition = 60; sReported = sNow; look();
    CHECK(!sSeeks && loud() && near(sPosition, 63.5), "a listener who moves the song stays where they went");

    begin(5, 0, YES);
    sHere = NO;
    run(7);
    CHECK([sOutcome isEqualToString:@"no sound on this phone"] && !sSeeks, "a song on another device is left alone");
    sHere = YES;
    CHECK(loud(), "and the phone has its sound when it comes back");

    begin(5, 0, YES);
    run(2);
    sHere = NO; run(2);
    CHECK([sOutcome isEqualToString:@"the sound of this phone stopped"] && !sSeeks, "nor is one that moves to another device");
    sHere = YES;
    CHECK(loud(), "and the phone has its sound then too");

    begin(5, 0, YES);
    run(2);
    sHere = NO; run(0.8); sHere = YES;
    run(4.5);
    CHECK(near(sSpoken, 5) && sSeeks == 1 && sBackAt < 0.2 && loud(), "a short stop, as headphones are plugged in, only holds it up");

    begin(5, 0, YES);
    sLosesSeek = YES;
    run(7);
    CHECK([sOutcome isEqualToString:@"the song did not go back to its start"] && loud(), "a seek that Spotify loses leaves the song playing");

    begin(5, 0, YES);
    sTalk = nil;   // nobody ends it
    run(7.5);
    CHECK(sBackAt > 0 && loud(), "the output brings the music back by itself 2 s after the last word");

    begin(5, 0, YES);
    run(2);
    sFades = YES;
    run(3);
    CHECK(sBackAt > 0, "the sleep timer's fade ends it");
    CHECK(loud(), "and the song goes on");

    begin(5, 0, YES);
    run(2);
    sSong = @"b"; look();
    begin(3, 0, NO);
    run(0.6);
    CHECK(near(sg_duckNow, kUnderVoice), "a sentence over an intro after one that was cut off has music under it again");
}

#pragma mark - A session (SGDJShow.m)

static double sPicks, sRecords, sSpeech;        // seconds until a set is picked and its introduction recorded, below 0 for never; and how long that is
static BOOL sNoSongs, sPlays, sOneByOne;        // whether a session plays or has run out, and whether a report has two songs to come at most
static int sMade, sUnpicked, sPlayed, sNothing; // sets picked, and let go; sessions started, and starts that found nothing
static NSString *sContext, *sSettings, *sTongue, *sWhy;
static NSArray<NSString *> *sSession;           // its songs
static NSMutableArray<NSString *> *sQueue;
static NSMutableArray<NSArray *> *sLater;       // @[time, block]
static NSMutableArray<NSString *> *sLines;      // of the log
static double sChanged;                         // when the queue last did
static BOOL sPlain;                             // sets are an album that goes on
static BOOL sLeads, sRequested;                 // whether leads are recorded, and whether sets are a request's
static NSString *sSource, *sMadeFrom;           // where every set is from, nil for a new source each time; and what that radio was made from
static int sRecorded;
static NSMutableArray<NSNumber *> *sLed;        // the leads that were taken
static SGDJShow *sShow;
static SGDJTalks sTalks;
static NSString *sAccount;
static BOOL sPlayFails, sRefuses;                // whether Spotify does not play, and does not let songs be taken out
static int sAdded;                              // sets put in the queue
static BOOL sNear = YES, sByHand;                // the switch, and whether the listener queued the song
static NSDictionary<NSString *, NSNumber *> *sLate;   // of every set
static double sPlayTakes;                       // seconds from the command to play until the song
static BOOL sLooks;                             // whether something is said, for which the DJ looks at the song ten times a second
static BOOL sWriter;                            // an AI words the introductions
static NSArray<SGDJSet *> *sKept;               // the sets as they were last given to be kept

static BOOL sStuck, sLoading;                    // whether songs that begin do not load, and what was reported last
static BOOL sOver;                              // with the session at its end
static int sTold;                               // how often the listener was told
static double loadsAt(double at) { return sStuck ? INFINITY : at; }
static BOOL sRefuses;   // each song is left with the X
static double sUndone = -1;   // where the song that begins was left, when the X on it was taken back
static SGDJNow *nowPlaying(void) {
    SGDJNow *now = [SGDJNow new];
    now.refused = sRefuses;
    now.undone = sUndone >= 0; now.from = sUndone;
    now.song = sSong; now.context = sContext; now.mine = [sContext hasPrefix:@"dj"];
    now.queued = sByHand; now.plays = sPlays; now.paused = sPlays && sPaused; now.position = sPosition; now.duration = 200; now.reported = sReported;
    now.loads = sLoading = sPlays && !sPaused && sNow < sLoads;
    NSUInteger left = 0;
    for (NSString *song in sQueue) left += [song hasPrefix:@"s"];
    now.left = sOneByOne ? MIN(left, 2u) : left;
    return now;
}
static void plays(NSString *song, double position) {
    double left = sPosition;
    sSong = song; sPosition = position; sReported = sNow; sSeekAt = 0; sChanged = sNow;
    [sShow now:nowPlaying() left:left];
}
static void later(double seconds, dispatch_block_t block) { if (seconds >= 0) [sLater addObject:@[@(sNow + seconds), [block copy]]]; }

static SGDJClip *clipOf(double length) {
    NSMutableData *samples = [NSMutableData dataWithLength:(NSUInteger)(length * 24000) * sizeof(float)];
    for (NSUInteger i = 0; i < samples.length / sizeof(float); i++) ((float *)samples.mutableBytes)[i] = -kVoice;
    return [SGDJClip clip:samples rate:24000];
}
static NSString *sKeptSong;                      // that ended a search
@interface Studio : NSObject <SGDJStudio>
@end
@implementation Studio {
    int _ask;
}
- (double)clock { return sNow; }
- (BOOL)stands:(SGDJSet *)set { return [set.made isEqualToString:sSettings]; }
- (NSString *)account { return sAccount; }
- (SGDJTalks)talks { return sTalks; }
- (NSString *)silence { return sWhy; }
- (BOOL)startsLate { return sNear; }
- (NSString *)taken { return sWhy; }
- (NSString *)speech { return sTongue; }
- (double)speed { return 1; }
- (double)position { return sPosition; }
- (BOOL)elsewhere { return !sHere; }
- (double)said { return SGPlayerSaid(); }
- (void)after:(double)seconds do:(dispatch_block_t)block { later(seconds, block); }
- (void)pick:(void (^)(SGDJSet *))done {
    int ask = ++_ask;
    later(sPicks, ^{
        if (ask != self->_ask) return;
        if (sNoSongs) { done(nil); return; }
        SGDJSet *set = [SGDJSet new];
        int number = ++sMade;
        NSMutableArray *songs = [NSMutableArray array];
        for (char c = 'a'; c < 'f'; c++) [songs addObject:[NSString stringWithFormat:@"s%d%c", number, c]];
        set.songs = songs; set.made = sSettings; set.account = sAccount; set.asked = sRequested; set.plain = sPlain; set.tasters = sShow.searching;
        set.late = sLate;
        set.source = [SGDJSource source:sSource ?: [NSString stringWithFormat:@"source %d", number] kind:SGDJKindMix];
        set.source.from = sMadeFrom;
        done(set);
    });
}
- (void)record:(SGDJSet *)set done:(dispatch_block_t)done {
    double length = sSpeech;
    sRecorded++;
    dispatch_block_t say = ^{
        set.clip = clipOf(length);
        set.singing = -1;
        done();
    };
    later(sRecords, ^{
        if (!sWriter || set.hurries) { say(); return; }
        __weak SGDJSet *one = set;
        set.hurry = ^{ one.hurry = nil; say(); };   // an AI that never answers
    });
}
- (void)unpick:(SGDJSet *)set { sUnpicked++; }
- (void)began:(SGDJSet *)set again:(BOOL)again sets:(NSArray<SGDJSet *> *)sets { sKept = sets; }
- (SGDJClip *)lead:(SGDJLead)lead {
    if (!sLeads) return nil;
    [sLed addObject:@(lead)];
    return clipOf(lead == SGDJLeadGreeting ? 3 : 1.5);
}
// As the keeper: not while the queue changed in the last second.
- (void)left:(void (^)(NSUInteger))done {
    if (sNow - sChanged < 1) { later(0.5, ^{ [self left:done]; }); return; }
    NSUInteger left = 0;
    for (NSString *song in sQueue) left += [song hasPrefix:@"s"];
    done(left);
}
- (void)kept:(NSString *)song { sKeptSong = song; }
- (void)add:(SGDJSet *)set to:(NSString *)context replacing:(BOOL)replacing done:(void (^)(BOOL))done {
    later(0.2, ^{
        BOOL added = [context isEqualToString:sContext];
        if (added && replacing) [sQueue filterUsingPredicate:[NSPredicate predicateWithFormat:@"NOT SELF BEGINSWITH 's'"]];
        sAdded += added;
        if (added) { [sQueue addObjectsFromArray:set.songs]; sChanged = sNow; }
        done(added);
    });
}
- (void)leave:(NSArray<NSString *> *)songs in:(NSString *)context done:(void (^)(BOOL))done {
    later(0.2, ^{
        BOOL there = [context isEqualToString:sContext] && ([songs containsObject:sSong] || ![sSong hasPrefix:@"s"]) && !sRefuses;
        if (there) [sQueue filterUsingPredicate:[NSPredicate predicateWithFormat:@"SELF IN %@ OR NOT SELF BEGINSWITH 's'", songs]];
        if (there) sChanged = sNow;
        done(there);
    });
}
- (void)play:(SGDJSet *)set done:(void (^)(BOOL))done {
    BOOL fails = sPlayFails;
    later(sPlayTakes, ^{
        if (fails) { done(NO); return; }
        done(YES);
        sPlayed++;
        sContext = [NSString stringWithFormat:@"dj%d", sPlayed];
        sSession = set.songs;
        sQueue = [[set.songs subarrayWithRange:NSMakeRange(1, set.songs.count - 1)] mutableCopy];
        sPlays = YES; sPaused = NO;
        sLoads = loadsAt(sNow + 0.4);
        plays(set.songs[0], 0);
    });
}
- (void)foundNothing { sNothing++; }
- (void)playsNothing:(BOOL)over { sTold++; sOver = over; }
- (void)say:(SGDJClip *)clip alone:(BOOL)alone { sLooks = clip != nil; SGPlayerSpeak(clip.samples, clip.rate, alone); }
- (void)seek:(double)to { seek(to); }
- (void)log:(NSString *)line { [sLines addObject:line]; }
@end

// The seconds go by, and what is heard is written down.
static NSMutableArray<NSArray *> *sParts;       // @[what, from, its place in the song]
static NSMutableArray<NSNumber *> *sScreen;     // when the player began to show the DJ in the song's place, and when it ended, in turn
static double sBehind;                          // the longest that it did with the song heard, in all sessions
static void live(double seconds) {
    for (double end = sNow + seconds; sNow < end - 0.001;) {
        step();
        if (sLoading != (sPlays && !sPaused && sNow < sLoads)) { sReported = sNow; [sShow reports:nowPlaying()]; }
        NSString *what = sOut < -0.01f ? @"voice" : sOut > kSong * 0.99f ? sSong : sOut == 0 ? @"silence" : sParts.lastObject[0] ?: @"silence";
        if (![what isEqualToString:sParts.lastObject[0]]) [sParts addObject:@[what, @(sNow), @(sPosition)]];
        if (sShow.speaks != sScreen.count % 2) [sScreen addObject:@(sNow)];
        if (sShow.speaks && sHere && sOut > kSong * 0.99f) sBehind = MAX(sBehind, sNow - MAX(sScreen.lastObject.doubleValue, [sParts.lastObject[1] doubleValue]));
        for (NSArray *due in [sLater copy]) if ([due[0] doubleValue] <= sNow) { [sLater removeObjectIdenticalTo:due]; ((dispatch_block_t)due[1])(); }
        // At each tenth of a second, and when the song is back at its start.
        if (sShow.talks && (sReported == sNow || fmod(sNow + 0.001, 0.1) < 0.02)) [sShow position:nowPlaying()];
    }
}
// Since `from`, without what was shorter than 0.5 s.
static NSString *heard(double from) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    [sParts enumerateObjectsUsingBlock:^(NSArray *part, NSUInteger i, BOOL *stop) {
        double end = i + 1 < sParts.count ? [sParts[i + 1][1] doubleValue] : sNow;
        if (end <= from || end - MAX(from, [part[1] doubleValue]) < 0.5 || [part[0] isEqualToString:parts.lastObject]) return;
        [parts addObject:part[0]];
    }];
    return [parts componentsJoinedByString:@" "];
}
// Seconds of the voice since `from`.
static double spokenSince(double from) {
    double said = 0;
    for (NSUInteger i = 0; i < sParts.count; i++) if ([sParts[i][0] isEqualToString:@"voice"] && [sParts[i][1] doubleValue] >= from)
        said += (i + 1 < sParts.count ? [sParts[i + 1][1] doubleValue] : sNow) - [sParts[i][1] doubleValue];
    return said;
}
// How long after `from` `what` was first heard, and where in the song that was.
static double heardAt(NSString *what, double from, double *place) {
    for (NSArray *part in sParts) if ([part[1] doubleValue] >= from && [part[0] isEqualToString:what]) { if (place) *place = [part[2] doubleValue]; return [part[1] doubleValue] - from; }
    return -1;
}
static BOOL logged(NSString *words) { return [[sLines componentsJoinedByString:@"\n"] containsString:words]; }

static BOOL sSearches;   // whether quick skips count as a search: the checks of anything else skip as fast as they can
static void skip(void) {
    if (!sSearches) [[sShow valueForKey:@"_quick"] removeAllObjects];
    if (sQueue.count) {
        NSString *next = sQueue[0];
        [sQueue removeObjectAtIndex:0];
        sLoads = loadsAt(0);
        plays(next, 0);
        return;
    }
    // It ran out, as Spotify 9.1.90 and 9.2.10 report it, within 10 ms: no song, no session, and then its first song, paused, with the
    // others to come again.
    NSString *context = sContext;
    sPlays = NO;
    plays(nil, 0);
    sContext = nil;
    plays(nil, 0);
    sContext = context; sPlays = sPaused = YES;
    sQueue = [[sSession subarrayWithRange:NSMakeRange(1, sSession.count - 1)] mutableCopy];
    plays(sSession[0], 0);
}
static void skips(int songs, double each) { while (songs--) { skip(); live(each); } }
// Nothing of the DJ's yet: an album plays.
static void fresh(void) {
    SGPlayerSpeak(nil, 0, NO);
    sLater = [NSMutableArray array]; sLines = [NSMutableArray array]; sParts = [NSMutableArray array]; sScreen = [NSMutableArray array];
    sStuck = NO; sTold = 0;
    sHere = sPlays = YES; sPaused = sLosesSeek = sFades = sNoSongs = sOneByOne = sLeads = sRequested = sPlain = NO;
    sSource = sMadeFrom = nil; sLate = nil; sLed = [NSMutableArray array];
    sLoads = sSeekAt = sOld = sQuiet = 0;
    sPicks = 0.5; sRecords = 1; sSpeech = 3;
    sMade = sUnpicked = sPlayed = sNothing = 0;
    sSettings = @"account"; sTongue = @"en"; sWhy = nil;
    sContext = @"album"; sQueue = [NSMutableArray array];
    sTalk = nil; sTalks = SGDJTalksAlways; sPlayFails = NO; sPlayTakes = 0.3; sAccount = @"me"; sKept = nil;
    sShow = [[SGDJShow alloc] initWithStudio:[Studio new] sets:nil];
    plays(@"album", 50);
    live(1);
}
// The first set plays, and the second is ready.
static void started(void) { fresh(); [sShow start:NO]; live(15); }

static void checkShow(void) {
    printf("A session:\n");
    double place = 0, from;

    fresh(); from = sNow;
    sWriter = YES;
    [sShow start:NO]; live(10);
    CHECK([heard(from) isEqualToString:@"album voice s1a"], "with an AI that words the introductions, the first set waits for none (%s)", heard(from).UTF8String);
    live(5); from = sNow;
    [sShow start:NO]; live(3);
    CHECK(sMade == 2 && heardAt(@"voice", from, NULL) >= 0 && heardAt(@"voice", from, NULL) < 1, "and one that is asked for while the AI is at it plays at once with the ready-made words, after %.1f s", heardAt(@"voice", from, NULL));
    fresh();
    [sShow start:NO]; live(10); from = sNow;
    skips(5, 1.5); live(6);
    CHECK([heard(from) containsString:@"s2a voice"] || [heard(from) containsString:@"voice s2a"], "nor does a set that begins by itself lose its introduction to an AI (%s)", heard(from).UTF8String);
    sWriter = NO;

    fresh(); from = sNow;
    [sShow start:NO]; live(10);
    CHECK([heard(from) isEqualToString:@"album voice s1a"] && heardAt(@"s1a", from, &place) > 0 && place < 0.1, "a set that was asked for: the voice, then the song from its start (%s)", heard(from).UTF8String);
    CHECK(sMade == 1, "no set is made in the seconds of the start");
    live(5);
    CHECK(sMade == 2 && sPlayed == 1 && sQueue.count == 4, "10 s later the next one is ready, and is not in the queue yet");

    from = sNow;
    [sShow start:NO]; live(1.2);
    CHECK([sSong isEqualToString:@"s2a"] && heardAt(@"voice", from, NULL) >= 0 && heardAt(@"voice", from, NULL) < 1 && sMade == 2, "asked for another one, it plays at once, with its introduction after %.1f s", heardAt(@"voice", from, NULL));
    live(20);
    CHECK([heard(from) hasSuffix:@"voice s2a"] && sMade == 3, "and the one after that is made (%s)", heard(from).UTF8String);
    skips(2, 1.5); live(1.5);
    CHECK(sQueue.count == 7 && sMade == 3, "a set goes in the queue when under three songs are left");
    skips(2, 1); from = sNow; skip(); live(8);
    CHECK([heard(from) isEqualToString:@"voice s3a"] && logged(@"over the song"), "a set that follows by itself is announced over its first bars (%s)", heard(from).UTF8String);

    fresh(); [sShow start:NO]; sSpeech = 6; live(16); skips(2, 1.5); live(1.5); skips(2, 1); from = sNow; skip(); live(12);
    CHECK([heard(from) isEqualToString:@"voice s2a"] && !logged(@"over the song") && heardAt(@"s2a", from + 1, &place) > 0 && place < 0.2, "and before the song when it is too long for them (%s)", heard(from).UTF8String);

    // Slow and never.
    for (int never = 0; never < 2; never++) {
        fresh(); sRecords = never ? -1 : 10; from = sNow;
        [sShow start:NO]; live(20);
        CHECK([heard(from) hasPrefix:@"album"] && [heard(from) hasSuffix:@"s1a"] && ![heard(from) containsString:@"voice"] && near(heardAt(@"s1a", from, &place), 0.5 + 2 + 0.3 + 0.4) && place < 0.1, "asked for, and the introduction %s: the song starts without it after %.1f s, and nothing is said later", never ? "never comes" : "takes 10 s", heardAt(@"s1a", from, NULL));
        CHECK(logged(@"too late"), "the log says so");
        fresh(); [sShow start:NO]; live(8); sRecords = never ? -1 : 10; live(5); skips(2, 1); live(1);
        CHECK(sQueue.count == 7, "a set waits for no introduction to go in the queue");
        skips(2, 0.4); from = sNow; skip(); live(20);
        CHECK([heard(from) isEqualToString:@"s2a"] && logged(@"too late"), "one that follows by itself is not announced in the middle of its song (%s)", heard(from).UTF8String);
    }

    // The queue runs out.
    started(); skips(4, 0.3);
    from = sNow; skip(); live(8);
    CHECK([sSong isEqualToString:@"s2a"] && sPlays && heardAt(@"voice", from, NULL) >= 0 && heardAt(@"voice", from, NULL) < 2.5, "skipped to the end before a set was in the queue: the next one starts by itself, heard after %.1f s", heardAt(@"voice", from, NULL));
    CHECK([heard(from) hasSuffix:@"voice s2a"], "with its introduction (%s)", heard(from).UTF8String);
    fresh(); [sShow start:NO]; live(3); sPicks = 2;
    skips(5, 0.2); live(12);
    CHECK(sPlays && sPlayed == 2, "also before the next one was made");
    started(); skips(4, 0.3);
    skip(); live(0.1); sPaused = NO; skip(); live(8);
    CHECK(sPlayed == 2 && [sSong isEqualToString:@"s2a"], "also when the listener skips on in the songs that come again");
    started(); NSString *song = sSong; plays(nil, 0); plays(song, 0); live(5);
    CHECK(sPlayed == 1, "not when a report without a song is followed by the same one, as on another device");
    started(); plays(nil, 0); skip(); live(5);
    CHECK(sPlayed == 1 && [sSong isEqualToString:@"s1b"], "nor when another song of the set follows one, without a report that the session is over");
    started(); [sShow start:NO]; live(1.5);
    CHECK(sShow.talks, "an introduction is followed ten times a second");
    // The sound goes on in this model, and only the reports end.
    sSong = @""; for (int i = 0; i < 2; i++) { if (i) sContext = nil; SGDJNow *none = nowPlaying(); none.song = nil; none.plays = NO; [sShow now:none left:0]; }
    live(4);
    CHECK(!sShow.talks, "and no more when nothing plays after it");
    started(); sPaused = YES; plays(sSong, sPosition); live(5);
    CHECK(sPlayed == 1, "not when the listener pauses");
    started(); sContext = @"album"; sQueue = [NSMutableArray array]; plays(@"album", 0); live(1);
    CHECK(sUnpicked == 1, "what was ready is let go when something else plays");
    sPlays = NO; sPaused = YES; plays(@"album", 0); live(20);
    CHECK(sPlayed == 1 && sMade == 2, "and nothing starts or is made after that");
    started(); skips(4, 0.3); skip(); sContext = @"album"; sPlays = YES; sPaused = NO; plays(@"album", 0); live(5);
    CHECK(sPlayed == 1, "nor when something else is started just then");
    fresh(); sContext = @"dj0"; sSession = @[@"s0a", @"s0b"]; sPaused = YES;
    sShow = [[SGDJShow alloc] initWithStudio:[Studio new] sets:nil];
    sContext = nil; plays(nil, 0); sContext = @"dj0"; plays(@"s0a", 0); live(20);
    CHECK(!sPlayed && !sMade, "a session that comes back after a launch and has run out stays as it is");
    sPlays = YES; sPaused = NO; sQueue = [@[@"s0b"] mutableCopy]; plays(@"s0a", 0); live(12);
    CHECK(sMade == 1 && sQueue.count == 6, "one that plays after a launch gets its next set");

    started(); sNoSongs = YES; skips(5, 0.3); live(30);
    CHECK(sPlayed == 2 && !sNothing && [sSong isEqualToString:@"s2a"], "offline: what was ready plays");
    skips(5, 0.3); live(60);
    CHECK(sPlayed == 2 && sNothing == 1 && sPaused, "and with nothing more the listener is told once");
    started();
    for (int i = 0; i < 100 && !sNothing; i++) { if (sPlays) skip(); live(0.4); }
    live(60);
    CHECK(sPlayed == 4 && sNothing == 1, "songs that never play are not started over and over (%d sessions)", sPlayed);

    // What no longer fits.
    started(); [sShow start:YES]; live(5);
    CHECK(sUnpicked == 1 && sMade == 3 && [sSong isEqualToString:@"s3a"], "a request does not get the set that was ready");
    started(); sSettings = @"another account"; [sShow start:NO]; live(5);
    CHECK(sUnpicked == 1 && [sSong isEqualToString:@"s3a"], "nor does a start with other settings");
    // Another account signs in while a set is picked for the one before, and starts the DJ itself.
    fresh(); sPicks = 3; [sShow start:NO]; live(1); [sShow leave]; sAccount = @"another"; sSettings = @"another account";
    live(1); [sShow start:NO]; live(8);
    CHECK(sPlayed == 1 && [sShow.playing.account isEqualToString:@"another"] && [sShow.playing.made isEqualToString:@"another account"], "a set that is being picked is not played for the account that signs in meanwhile (%d played)", sPlayed);
    fresh(); sRecords = 3; [sShow start:NO]; live(1); int spare = sUnpicked; [sShow leave]; live(10);
    CHECK(!sPlayed && sUnpicked == spare + 1, "nor is one that waits for its introduction");
    started(); sTongue = @"de"; sSpeech = 4; plays(sSong, 20); live(2); from = sNow;
    [sShow start:NO]; live(8);
    CHECK(sMade == 2 && [heard(from) hasSuffix:@"voice s2a"] && near(heardAt(@"s2a", from + 1, NULL) + 1 - heardAt(@"voice", from, NULL), 4.2), "another language is spoken with the same set");
    started(); [sQueue insertObject:@"s2c" atIndex:0]; skip(); live(1);
    CHECK(sUnpicked == 1 && sMade == 3, "a set of which a song was played meanwhile is made anew");
    fresh(); [sShow start:NO]; live(8); sPaused = YES; plays(sSong, sPosition); live(100);
    CHECK(sMade == 1, "nothing is made while the listener has paused");
    started(); sOneByOne = YES; skip(); live(10);
    CHECK(sMade == 2 && sQueue.count == 3, "a report with two songs to come does not fill the queue");
    fresh(); [sShow start:NO]; live(0.2); [sShow start:YES]; live(8);
    CHECK(sPlayed == 1 && sMade == 1, "two starts in a row play once");
    for (int picked = 0; picked < 2; picked++) {
        fresh(); sRecords = 10; if (!picked) sPicks = 8;
        [sShow start:YES]; live(1);
        sContext = @"album2"; [sShow drop]; plays(@"other", 0); live(30);
        CHECK(!sPlayed && !sNothing && [sSong isEqualToString:@"other"], "a start is dropped when the listener plays something else while its %s", picked ? "introduction is recorded" : "songs are looked up");
        plays(@"other2", 0);
        CHECK(sUnpicked == 1, "and its songs can play later");
        [sShow start:NO]; live(20);
        CHECK(sPlayed == 1, "and the DJ can be started again");
    }
    fresh(); sPicks = 8; [sShow start:YES]; live(1); sContext = @"radio"; plays(@"other", 0); live(12);
    CHECK(sPlayed == 1, "it goes on when it is not dropped, as when Spotify's autoplay starts");
    started(); sWhy = @"VoiceOver is on"; from = sNow; [sShow start:NO]; live(5);
    CHECK([heard(from) hasSuffix:@"s2a"] && ![heard(from) containsString:@"voice"] && logged(@"VoiceOver is on"), "nothing is said while the voice is to be silent (%s)", heard(from).UTF8String);
}

static void checkEnds(void) {
    printf("The last set:\n");
    started(); [sShow end:YES]; live(1);
    CHECK(sUnpicked == 1 && sShow.ends, "a set that is ready is let go");
    skips(2, 1); live(30);
    CHECK(sMade == 2 && sQueue.count == 2, "none is made or added");
    [sQueue addObject:@"mine"]; skips(3, 1);
    CHECK([sSong isEqualToString:@"mine"] && sPlays && sShow.ends, "the listener's queue plays after it");
    skip(); live(60);
    CHECK(sPlayed == 1 && sPaused && !sNothing && !sShow.ends, "and then the music stops, and no set starts by itself");
    sPaused = NO; plays(sSong, 0); live(15);
    CHECK(sMade == 3, "played again, the session goes on as before");

    started(); skips(2, 1); live(3);
    BOOL added = sQueue.count == 7;
    [sShow end:YES]; live(5);
    CHECK(added && sQueue.count == 2 && sUnpicked == 1, "a set that is in the queue is taken out");
    skips(3, 0.5); live(30);
    CHECK(sPlayed == 1 && sPaused, "and the music stops there too");
    started(); skips(2, 0.1); sAdded = 0;
    while (![[sShow valueForKey:@"_added"] boolValue]) live(0.02);
    BOOL before = !sAdded; [sShow end:YES]; live(6);
    CHECK(before && sAdded == 1 && sUnpicked == 1 && sQueue.count == 2, "also one that is on its way there (%lu to come)", (unsigned long)sQueue.count);

    fresh(); [sShow start:NO]; sPicks = 3; live(12.5); [sShow end:YES]; live(10);
    CHECK(sUnpicked == 1 && sQueue.count == 4, "also one that is being picked");
    [sShow end:NO]; live(8);
    CHECK(!sShow.ends && sMade == 3, "a second tap, and the DJ goes on");
    started(); skips(2, 1); live(3); skips(2, 1); [sShow end:YES]; skip(); live(5);
    CHECK([sSong isEqualToString:@"s2a"] && sQueue.count == 4 && sShow.ends && sMade == 2, "a set that begins just then plays, and is the last one");
    started(); skips(2, 1); live(3); sRefuses = YES; [sShow end:YES]; live(3); sRefuses = NO;
    added = sQueue.count == 7; skip(); live(2);
    CHECK(added && sQueue.count == 1, "when Spotify refuses, it is taken out at the next song");
    started(); skips(2, 1); live(3); sShow = [[SGDJShow alloc] initWithStudio:[Studio new] sets:sKept]; plays(sSong, 5); [sShow end:YES]; live(3);
    CHECK(sQueue.count == 2, "a set that was in the queue before a relaunch is taken out too");
    started(); skips(2, 1); live(3); sShow = [[SGDJShow alloc] initWithStudio:[Studio new] sets:sKept];
    [sQueue insertObject:@"mine" atIndex:0]; skip(); [sShow end:YES]; live(2); skip(); live(3);
    CHECK(sQueue.count == 1, "and when a song of the listener's played as they asked, it goes at the next song");
    started(); skips(2, 0.1); [sShow end:YES]; live(6);
    CHECK(sUnpicked == 1 && sQueue.count == 2, "a wish while the songs to come are counted is kept");
    started(); [sShow end:YES]; [sShow start:NO]; live(20);
    CHECK(!sShow.ends && sPlayed == 2 && sMade == 4, "so it does when the listener asks for another set");
    started(); [sShow end:YES]; sContext = @"album"; plays(@"album", 0); live(1);
    CHECK(!sShow.ends, "and other music ends the wish");
    started(); sSearches = YES; [sShow end:YES]; skips(3, 0.5); live(5); sSearches = NO;
    CHECK(!sShow.searching && sPlayed == 1, "quick skips in the last set bring no other songs");
    started(); sSearches = YES; sPicks = 3; skips(3, 0.5); live(1); BOOL searched = sShow.searching; [sShow end:YES]; live(10); sSearches = NO;
    CHECK(searched && sPlayed == 1 && !sNothing, "nor do those of a search that has just begun");
}

// The longest that nothing was heard since `from`.
static double silent(double from) {
    double most = 0;
    for (NSUInteger i = 0; i < sParts.count; i++) if ([sParts[i][0] isEqualToString:@"silence"] && [sParts[i][1] doubleValue] >= from)
        most = MAX(most, (i + 1 < sParts.count ? [sParts[i + 1][1] doubleValue] : sNow) - [sParts[i][1] doubleValue]);
    return most;
}
static NSString *led(void) { return [sLed componentsJoinedByString:@" "]; }
static void leads(void) { fresh(); sLeads = YES; }
// The listener goes through `songs` songs: the last `skipped` are skipped, those before are heard for the most part.
static void through(int skipped, int songs) {
    for (int i = 0; i < songs; i++) {
        live(1.2);
        if (i < songs - skipped) sPosition = 150;
        skip();
    }
}

static void checkLeads(void) {
    printf("What is said first:\n");
    double from, place = 0;
    leads(); from = sNow; [sShow start:NO]; live(12);
    CHECK([led() isEqualToString:@"0"] && heardAt(@"voice", from, NULL) < 0.1, "the first start since the launch: a greeting, at once");
    CHECK([heard(from) isEqualToString:@"voice s1a"] && near(spokenSince(from), 6), "the introduction follows it, with the first song silent under both (%s, %.1f s of 6)", heard(from).UTF8String, spokenSince(from));
    CHECK(silent(from) < 0.6 && heardAt(@"s1a", from, &place) > 0 && place < 0.1, "at most %.1f s of silence, and the song starts at its start", silent(from));
    live(5); from = sNow; sLed = [NSMutableArray array];
    [sShow start:NO]; live(8);
    CHECK([led() isEqualToString:@"1"] && heardAt(@"voice", from, NULL) < 0.1 && near(spokenSince(from), 4.5) && [heard(from) isEqualToString:@"voice s2a"], "the DJ button: that something else comes, at once, then the introduction (%s, %.1f s of 4.5)", heard(from).UTF8String, spokenSince(from));
    CHECK(silent(from) < 0.6, "with no gap (%.1f s)", silent(from));
    live(5); from = sNow; sLed = [NSMutableArray array];
    [sShow start:NO]; live(8);
    CHECK(!sLed.count && [heard(from) hasSuffix:@"voice s3a"], "not for two sets in a row");

    for (int never = 0; never < 2; never++) {
        leads(); sRecords = never ? -1 : 10; from = sNow; [sShow start:NO]; live(20);
        CHECK([heard(from) isEqualToString:@"voice silence s1a"] && near(spokenSince(from), 3) && silent(from) < 2.2, "a greeting, and the introduction %s: the song starts %.1f s after the tap, and nothing is said later", never ? "never comes" : "takes 10 s", heardAt(@"s1a", from, NULL));
    }
    leads(); sRecords = -1; sPlayTakes = 8; [sShow start:NO]; live(30);
    CHECK([sSong isEqualToString:@"s1a"] && !sShow.talks && !sLooks, "a greeting that ends before the first song: the DJ stops looking at the song");
    leads(); sPicks = 8; from = sNow; [sShow hear]; live(0.2); [sShow start:YES]; live(0.2); sContext = @"album2"; [sShow drop]; plays(@"other", 0); live(20);
    CHECK([sSong isEqualToString:@"other"] && !sLooks && spokenSince(from) < 0.6, "words for a request end when something else is played (%.1f s)", spokenSince(from));
    leads(); sPicks = 8; from = sNow; [sShow start:NO]; live(20);
    CHECK([heard(from) hasPrefix:@"voice silence album"] && [heard(from) hasSuffix:@"voice s1a"], "songs that take 8 s: what plays comes back until then (%s)", heard(from).UTF8String);
    leads(); sNoSongs = YES; from = sNow; [sShow start:NO]; live(8);
    CHECK(sNothing == 1 && heardAt(@"album", from, NULL) < 1, "no songs: the greeting stops and what plays is back");
    leads(); sPaused = YES; plays(@"album", 50); from = sNow; [sShow start:NO]; live(12);
    CHECK([heard(from) hasSuffix:@"voice s1a"] && near(spokenSince(from), 6) && heardAt(@"voice", from, NULL) < 1.5, "with nothing playing the greeting comes with the first song, after %.1f s", heardAt(@"voice", from, NULL));
    leads(); from = sNow; [sShow start:NO]; live(4); skip(); live(5);
    CHECK([sSong isEqualToString:@"s1b"] && loud(), "a skip ends it");
    leads(); [sShow start:NO]; live(2); sPaused = YES; plays(sSong, sPosition); live(3); sPaused = NO; from = sNow; plays(sSong, sPosition); live(6);
    CHECK([heard(from) isEqualToString:@"s1a"] && !sShow.talks, "so does a pause (%s)", heard(from).UTF8String);
    leads(); sWhy = @"VoiceOver is on"; [sShow start:NO]; live(8);
    CHECK(!sLed.count, "nothing is said while the voice is to be silent");

    leads(); from = sNow; [sShow hear]; live(3);
    CHECK([led() isEqualToString:@"2"] && [heard(from) isEqualToString:@"voice album"], "a request: that it is looked up, over what plays, which goes on");
    [sShow start:YES]; live(12);
    CHECK([led() isEqualToString:@"2"] && [heard(from) hasSuffix:@"voice s1a"], "and no greeting after that (%s)", heard(from).UTF8String);
    leads(); from = sNow; [sShow hear]; live(0.2); [sShow start:YES]; live(12);
    CHECK([heard(from) hasSuffix:@"voice s1a"] && near(spokenSince(from), 4.5), "songs that are found quickly wait for it (%.1f s of 4.5)", spokenSince(from));
    fresh(); [sShow start:NO]; live(2); sLeads = YES; [sShow hear]; live(1);
    CHECK([led() isEqualToString:@"2"] && [sSong isEqualToString:@"s1a"] && sPosition < 1.1, "a request while an introduction is said over the silent first song: the song goes back to its start (at %.1f s after 1 s)", sPosition);

    struct { int skips; BOOL said; const char *what; } cases[] = {{0, NO, "all heard"}, {1, NO, "one skipped"}, {2, NO, "two skipped"}, {3, YES, "the last three skipped"}, {5, YES, "all skipped"}};
    for (int i = 0; i < 5; i++) {
        started(); sLeads = YES; sLed = [NSMutableArray array];
        through(cases[i].skips, 5); from = sNow; live(8);
        CHECK([led() isEqualToString:cases[i].said ? @"1" : @""] && [sSong isEqualToString:@"s2a"] && near(spokenSince(from), cases[i].said ? 4.7 : 3), "%s: %s (%.1f s said)", cases[i].what, cases[i].said ? "the DJ says that something else comes" : "only the introduction", spokenSince(from));
    }
    live(5); sLed = [NSMutableArray array]; through(5, 5); live(8);
    CHECK(!sLed.count && [sSong isEqualToString:@"s3a"], "nothing after a second set in a row that is skipped");
    live(5); through(5, 5); live(8);
    CHECK([led() isEqualToString:@"1"], "but after a third");
    started(); sLeads = YES; live(12); sSource = @"radio"; sMadeFrom = @"source 2";
    through(5, 5); live(15); sLed = [NSMutableArray array]; through(5, 5); live(8);
    CHECK(!sLed.count && [sSong isEqualToString:@"s3a"], "not when the next set is the radio of the one that was skipped");
    fresh(); sSource = @"same"; [sShow start:NO]; live(15); sLeads = YES; through(5, 5); live(8);
    CHECK(!sLed.count && [sSong isEqualToString:@"s2a"], "nor when it is from the same playlist");
    fresh(); sRequested = YES; [sShow start:YES]; live(15); sLeads = YES; through(5, 5); live(8);
    CHECK(!sLed.count && [sSong isEqualToString:@"s2a"], "nor for the songs of a request");
    fresh(); sRequested = YES; [sShow start:YES]; live(5); sPlain = YES; live(15); int recorded = sRecorded; from = sNow; through(0, 5); live(12);
    CHECK(![heard(from) containsString:@"voice"] && [sSong isEqualToString:@"s2a"] && sRecorded == recorded, "an album goes on without a word (%s)", heard(from).UTF8String);
    started(); sLeads = YES; sContext = @"album"; sQueue = [NSMutableArray array]; plays(@"album", 0); live(20); sLed = [NSMutableArray array];
    [sShow start:NO]; live(8);
    CHECK(!sLed.count && [sSong hasPrefix:@"s"], "nor when an album was played in between");
    sContext = @"album"; sQueue = [NSMutableArray array]; plays(@"album", 0); live(16 * 60); sLed = [NSMutableArray array];
    [sShow start:NO]; live(8);
    CHECK([led() isEqualToString:@"0"], "after a quarter of an hour without the DJ it greets again");
}

// When the player shows the DJ in the song's place, in seconds after `from`: "0.0-6.3 9.0-", with no end while it still does.
static NSString *screens(double from) {
    NSMutableString *all = [NSMutableString string];
    [sScreen enumerateObjectsUsingBlock:^(NSNumber *at, NSUInteger i, BOOL *stop) { [all appendFormat:i % 2 ? @"%.1f" : i ? @" %.1f-" : @"%.1f-", at.doubleValue - from]; }];
    return all;
}
static BOOL screenIs(NSUInteger times) { return sScreen.count == 2 * times && !sShow.speaks; }

static void checkScreen(void) {
    printf("The DJ in the song's place:\n");
    double from;
    fresh(); from = sNow; [sShow start:NO]; live(10);
    CHECK(screenIs(1) && fabs(sScreen[0].doubleValue + 0.4 - from - heardAt(@"voice", from, NULL)) < 0.1 && near(sScreen[1].doubleValue - from, heardAt(@"s1a", from, NULL)), "as the song loads for the introduction, 0.4 s before its first word, until the song is heard (%s)", screens(from).UTF8String);
    leads(); from = sNow; [sShow start:NO]; live(12);
    CHECK(screenIs(1) && near(sScreen[0].doubleValue, from) && near(sScreen[1].doubleValue - from, heardAt(@"s1a", from, NULL)), "without a break from the greeting on (%s)", screens(from).UTF8String);
    leads(); from = sNow; [sShow hear]; live(5);
    CHECK(spokenSince(from) > 1 && screenIs(0), "not for words over a song that goes on");
    started(); skips(4, 1.5); sScreen = [NSMutableArray array]; from = sNow; skip(); live(10);
    CHECK(spokenSince(from) > 1 && logged(@"over the song") && screenIs(0), "nor for an introduction over the first bars");
    fresh(); sLate = @{@"s1b": @40}; [sShow start:NO]; live(10); sScreen = [NSMutableArray array]; skip(); live(5);
    CHECK(sPosition > 30 && screenIs(0), "nor for the silence in which a song jumps to its singing");
    sLate = nil;
    fresh(); [sShow start:NO]; live(2); from = sNow; BOOL shown = sShow.speaks; skip(); live(1);
    CHECK(shown && screenIs(1) && sScreen[1].doubleValue - from < MIN(0.6, heardAt(@"s1b", from, NULL) + 0.05), "a skip ends it before the other song is heard, after %.2f s", sScreen.lastObject.doubleValue - from);
    fresh(); [sShow start:NO]; live(2); from = sNow; shown = sShow.speaks; sPaused = YES; plays(sSong, sPosition); live(3);
    CHECK(shown && screenIs(1) && sScreen[1].doubleValue - from < 0.15, "and a pause, after %.2f s", sScreen.lastObject.doubleValue - from);
    fresh(); [sShow start:NO]; live(2); from = sNow; shown = sShow.speaks; sContext = @"album2"; [sShow drop]; plays(@"other", 0); live(3);
    CHECK(shown && screenIs(1) && sScreen[1].doubleValue - from < MIN(0.6, heardAt(@"other", from, NULL) + 0.05), "other music, after %.2f s", sScreen.lastObject.doubleValue - from);
    leads(); sPicks = 8; [sShow start:NO]; live(1); from = sNow; shown = sShow.speaks; [sShow drop]; sContext = @"album2"; plays(@"other", 0); live(3);
    CHECK(shown && screenIs(1) && sScreen[1].doubleValue - from < 0.15, "also after a greeting whose songs were not found yet (%.2f s)", sScreen.lastObject.doubleValue - from);
    fresh(); [sShow start:NO]; live(2); shown = sShow.speaks; sSong = @""; for (int i = 0; i < 2; i++) { if (i) sContext = nil; SGDJNow *none = nowPlaying(); none.song = nil; none.plays = NO; [sShow now:none left:0]; } live(4);
    CHECK(shown && screenIs(1), "and the end of the session");
    fresh(); sWhy = @"DJ voice is off"; [sShow start:NO]; live(10);
    CHECK([sSong isEqualToString:@"s1a"] && screenIs(0), "with the voice off it never comes");
    leads(); sPlayTakes = 8; sRecords = -1; from = sNow; [sShow start:NO]; live(20);
    CHECK(screenIs(1) && sScreen[1].doubleValue - from < heardAt(@"album", from, NULL) && heardAt(@"album", from, NULL) < 7, "what played before is back when Spotify takes 8 s to play the first song (%s)", screens(from).UTF8String);
    fresh(); sHere = NO; from = sNow; [sShow start:NO]; live(12);
    CHECK(screenIs(0) && sPosition > 5, "nor for a song that another device plays (%s)", screens(from).UTF8String);
    fresh(); sQuiet = 2; from = sNow; [sShow start:NO]; live(12);
    CHECK(spokenSince(from) > 1 && screenIs(1), "without a break when the song begins with 2 s of silence (%s)", screens(from).UTF8String);
    leads(); sPicks = 8; [sShow start:NO]; live(1); from = sNow; shown = sShow.speaks; sPaused = YES; plays(sSong, sPosition); live(3);
    CHECK(shown && screenIs(1) && near(sScreen[1].doubleValue, from), "a pause ends it in a greeting too, after %.2f s", sScreen.lastObject.doubleValue - from);
    leads(); sPicks = 8; [sShow start:NO]; live(1); from = sNow; shown = sShow.speaks; sHere = NO; live(3);
    CHECK(shown && screenIs(1) && near(sScreen[1].doubleValue, from), "and so does playback that moves to another device, after %.2f s", sScreen.lastObject.doubleValue - from);
    leads(); sPaused = YES; plays(sSong, sPosition); from = sNow; [sShow start:NO]; live(14);
    CHECK([sSong isEqualToString:@"s1a"] && screenIs(1) && near(sScreen[1].doubleValue - from, heardAt(@"s1a", from, NULL)), "with the DJ started from a pause it comes once, until the song is heard (%s)", screens(from).UTF8String);
    CHECK(sBehind < 0.15, "in none of the sessions above was a song heard under it for more than %.2f s", sBehind);
}

static NSString *setsOf(NSArray<SGDJSet *> *sets) {
    NSMutableArray *firsts = [NSMutableArray array];
    for (SGDJSet *set in sets) [firsts addObject:set.songs[0]];
    return [firsts componentsJoinedByString:@" "];
}

static void checkBack(void) {
    printf("Back a set, and how much it says:\n");
    double place = 0, from;
    started(); through(0, 5); live(15);
    CHECK([sShow.playing.songs[0] isEqualToString:@"s2a"] && [setsOf(sKept) isEqualToString:@"s1a s2a"], "the set that plays is known, and the one before");
    skips(1, 5); from = sNow; [sShow back]; live(3);
    CHECK([sSong isEqualToString:@"s1a"] && heardAt(@"s1a", from, &place) > 0 && place < 0.1 && ![heard(from) containsString:@"voice"] && sQueue.count == 4, "back: the set before plays from its start, at once and without a word (%s)", heard(from).UTF8String);
    CHECK([sShow.playing.songs[0] isEqualToString:@"s1a"] && [setsOf(sKept) isEqualToString:@"s1a"] && !sShow.before, "and there is none before the first");
    int made = sMade; from = sNow; live(12); through(0, 5); live(8);
    CHECK([sSong isEqualToString:@"s3a"] && sMade == made && [heard(from) hasSuffix:@"voice s3a"], "the set that was ready comes after it, with its introduction (%s)", heard(from).UTF8String);
    started(); skips(2, 1.5); live(1.5); BOOL queued = sQueue.count == 7; skips(2, 1); skip(); live(15); skips(2, 1.5); live(1.5); queued &= sQueue.count == 7;
    [sShow back]; live(15); through(0, 5); live(8);
    CHECK(queued && [sSong isEqualToString:@"s3a"], "also when that one was in the queue already");
    started(); through(0, 5); live(15); through(0, 5); live(15); [sShow back]; live(5); [sShow back]; live(5);
    CHECK([sSong isEqualToString:@"s1a"], "twice goes back two sets");
    started(); through(0, 5); live(5); sAccount = @"another"; from = sNow;
    CHECK(!sShow.before, "not to a set of another account");
    started(); through(0, 5); live(5); sContext = @"album"; sQueue = [NSMutableArray array]; plays(@"album", 0); live(5);
    CHECK(!sShow.playing && [sShow.before.songs[0] isEqualToString:@"s2a"], "from an album, to the set that played last");

    // Back in the last moment of a set: the next one begins from the queue before the player does what it was told.
    for (int fails = 0; fails < 2; fails++) {
        started(); through(0, 5); live(15); skips(2, 1.5); live(1.5); skips(2, 1); sPlayFails = fails;
        [sShow back]; skip(); BOOL still = [sSong isEqualToString:@"s3a"]; live(3);
        if (fails) CHECK(still && [sShow.playing.songs[0] isEqualToString:@"s3a"] && [setsOf(sKept) isEqualToString:@"s1a s2a s3a"], "and when the player refuses, the set that began is known (%s)", setsOf(sKept).UTF8String);
        else CHECK(still && [sSong isEqualToString:@"s1a"] && [sShow.playing.songs[0] isEqualToString:@"s1a"] && [setsOf(sKept) isEqualToString:@"s1a"], "back as the next set begins: the set before plays, and is known (%s)", setsOf(sKept).UTF8String);
    }
    started(); through(0, 5); live(1); plays(@"s1e", 0); live(1);
    CHECK([sShow.playing.songs[0] isEqualToString:@"s1a"] && !sShow.before && [setsOf(sShow.sets) isEqualToString:@"s1a s2a"], "Spotify's button back over the start of a set: the one before is known, and none is forgotten");
    plays(@"s2a", 0); live(1);
    CHECK([sShow.playing.songs[0] isEqualToString:@"s2a"] && [sShow.before.songs[0] isEqualToString:@"s1a"], "and the other one on the way forward");

    // A relaunch in the second set.
    started(); through(0, 5); live(5); skip(); live(2);
    sShow = [[SGDJShow alloc] initWithStudio:[Studio new] sets:sKept];
    CHECK(!sShow.playing, "nothing is known of a set before its song is reported");
    sPaused = YES; plays(sSong, 0); live(1);
    CHECK([sShow.playing.songs[0] isEqualToString:@"s2a"] && [sShow.before.songs[0] isEqualToString:@"s1a"], "after a relaunch the set is known again, and the one before");
    [sQueue insertObject:@"own" atIndex:0]; sPaused = NO; skip(); live(1);
    CHECK(!sShow.playing, "a song that the listener queued is none of a set's");
    skip(); live(1); [sShow back]; live(3);
    CHECK([sSong isEqualToString:@"s1a"], "back works then too");

    int spoken[3] = {0};
    for (SGDJTalks talks = 0; talks < 3; talks++) {
        fresh(); sTalks = talks; from = sNow;
        [sShow start:NO]; live(15);
        for (int set = 0; set < 7; set++) { spoken[talks] += spokenSince(from) > 0.5; from = sNow; through(0, 5); live(15); }
    }
    CHECK(spoken[0] == 7 && spoken[1] == 3 && spoken[2] == 0, "of 7 sets it introduces %d, now and then %d, and only on requests %d", spoken[0], spoken[1], spoken[2]);
    leads(); sTalks = SGDJTalksAsked; from = sNow; [sShow start:NO]; live(8);
    CHECK(!sLed.count && spokenSince(from) == 0, "then it does not greet either");
    fresh(); sTalks = SGDJTalksAsked; sRequested = YES; from = sNow; [sShow start:YES]; live(8);
    CHECK([heard(from) hasSuffix:@"voice s1a"], "and a request has its introduction (%s)", heard(from).UTF8String);
    started(); sTalks = SGDJTalksAsked; plays(sSong, 20); live(2); from = sNow; through(0, 5); live(8);
    CHECK([sSong isEqualToString:@"s2a"] && spokenSince(from) == 0, "a set that was ready before the setting changed is quiet too");
}

static void checkSearch(void) {
    printf("Songs skipped one after the other:\n");
    sSearches = YES;
    double from;
    started(); sLeads = YES; sKeptSong = nil; from = sNow;
    skips(2, 5);
    CHECK(!sShow.searching && sPlayed == 1, "two quick skips are no search");
    skips(1, 3);
    CHECK(sShow.searching && sPlayed == 2 && [sShow.playing.songs[0] isEqualToString:sSong] && sShow.playing.tasters, "after three in 20 s unlike songs play at once");
    skips(3, 5);
    CHECK(sPlayed == 2 && spokenSince(from) == 0, "and the DJ says nothing while they are skipped too");
    NSString *song = sSong;
    live(20);
    CHECK(!sKeptSong && sShow.searching, "a song heard for 25 s is not kept yet");
    [sQueue insertObject:@"own" atIndex:0];
    live(10);
    CHECK([sKeptSong isEqualToString:song] && !sShow.searching && sPlayed == 2, "after 30 s it is, and it goes on");
    NSString *anew = [NSString stringWithFormat:@"own s%1$da s%1$db s%1$dc s%1$dd s%1$de", sMade];
    CHECK([[sQueue componentsJoinedByString:@" "] isEqualToString:anew], "the next set takes the place of the other unlike songs, and the listener's own song stays (%s)", [sQueue componentsJoinedByString:@" "].UTF8String);
    skip(); live(2); from = sNow; skip(); live(8);
    CHECK(!sShow.playing.tasters && [sSong isEqualToString:sShow.playing.songs[0]] && spokenSince(from) > 0, "it is introduced again");

    started(); sRefuses = YES; skips(4, 3); sRefuses = NO;
    CHECK(!sShow.searching && sPlayed == 1, "four songs refused with the X are none, and the set goes on");
    for (int from = 3; from <= 42; from += 39) {
        started(); skips(2, 3);   // two quick skips, one short of a search
        song = sSong; plays(song, from); live(1);
        sRefuses = YES; skip(); sRefuses = NO; live(2);
        NSString *next = sSong;
        [sQueue insertObject:next atIndex:0]; [sQueue insertObject:song atIndex:0];
        sUndone = from; skip(); sUndone = -1; live(3);
        CHECK(!sShow.searching && sPlayed == 1 && [sSong isEqualToString:song], "a refused song that is brought back makes no search of the song between");
        CHECK([[sShow valueForKey:@"_quick"] count] == 2, "nor is it forgotten what was skipped before");
        CHECK(![[sShow valueForKey:@"_skipped"] containsObject:next] && ![[sShow valueForKey:@"_skipped"] containsObject:song], "neither of the two counts as skipped");
        CHECK(from < 5 ? sPosition < 4 : sPosition > 42 && sPosition < 46, "left at %d s it goes on at %.1f s", from, sPosition);
        CHECK(sShow.playing && [sQueue.firstObject isEqualToString:next], "and its set goes on with the next song");
    }
    started(); sNear = NO; sUndone = 42; plays(sQueue[0], 0); sUndone = -1; live(3); sNear = YES;
    CHECK(sPosition > 42, "it goes on where it was left with late starts off too");
    started(); sWhy = @"Karaoke is on"; sUndone = 42; plays(sQueue[0], 0); sUndone = -1; live(3); sWhy = nil;
    CHECK(sPosition < 4, "and plays from its start when it cannot be silent for a moment");
    started(); skips(2, 12); skips(1, 3);
    CHECK(!sShow.searching, "three skips in half a minute are none");
    started(); live(16); skips(3, 16);
    CHECK(!sShow.searching && sPlayed == 1, "nor are skips after 15 s of each song");
    fresh(); sRequested = YES; [sShow start:YES]; live(15); skips(4, 2);
    CHECK(!sShow.searching, "nor are those in a request, which has its own answer");

    started(); skips(3, 3);
    [sShow start:NO]; live(8);
    CHECK(!sShow.searching && !sShow.playing.tasters, "asked for another set, the search is over");
    started(); skips(3, 3);
    sContext = @"album"; plays(@"album", 0); live(2);
    CHECK(!sShow.searching, "and so it is when other music plays");
    started(); skips(3, 3); sPaused = YES; plays(sSong, sPosition); live(60);
    CHECK(sShow.searching, "a paused song is not kept");
    sPaused = NO; plays(sSong, sPosition); live(35);
    CHECK(!sShow.searching, "until it has played on");
    started(); skips(2, 3); sNoSongs = YES; skip(); live(5);
    CHECK(!sShow.searching && !sNothing && sPlayed == 1, "without unlike songs the set goes on, and no notice comes");
    started(); skips(3, 3); skips(12, 3);
    CHECK(sShow.searching && sShow.playing.tasters && !sPaused && sMade > 3, "when all of them are skipped, others come");
    started();
    for (int i = 0; i < 100 && !sNothing; i++) { if (sPlays) skip(); live(0.4); }
    live(60);
    CHECK(sPlayed <= 4 && sNothing == 1, "songs that never play do not start one search after the other (%d sessions)", sPlayed);
    sSearches = NO;
}

// Spotify's server gives no song, or the connection is slow: the player says that it plays, at 0 s.
static void checkStuck(void) {
    printf("Songs that do not play:\n");
    sSearches = YES;
    started(); live(10); int made = sMade;
    skip(); live(16); CHECK(!sShow.unheard, "a song that was left after 15 s was heard");
    sStuck = YES; skip(); live(3); skip(); live(3);
    CHECK(sShow.unheard, "one that was left at 0 s was not");
    CHECK([[sShow valueForKey:@"_skipped"] isEqualToSet:([NSSet setWithObjects:@"s1a", @"s1b", nil])], "and is no skip of the set: %s", [[[sShow valueForKey:@"_skipped"] allObjects] componentsJoinedByString:@" "].UTF8String);
    skips(2, 3); live(5);
    CHECK(!sShow.searching && sPlayed == 1 && ![[sShow valueForKey:@"_quick"] count], "and four of them are no search");
    CHECK(!sTold, "nothing is said yet");
    live(10); CHECK(sTold == 1 && sShow.stuck, "after 25 s without a song that moves the listener is told");
    live(120); if (sQueue.count) skip(); live(60);
    CHECK(sTold == 1 && sMade == made && sPlayed == 1 && !sNothing, "once, and no set is picked or started in three minutes (%d told, %d sets)", sTold, sMade - made);

    started(); skip(); live(1); skip();
    CHECK(!sShow.unheard && [[sShow valueForKey:@"_skipped"] containsObject:@"s1b"], "a song that played for a second was skipped");
    started(); sLoads = INFINITY; plays(sSong, 0); live(3); skip();
    CHECK(sShow.unheard, "a song that begins again and does not load was not heard");

    // It begins again.
    fresh(); sStuck = YES; [sShow start:NO]; live(20);
    CHECK(sMade == 1 && !sTold, "in a slow start no second set is picked");
    live(10); CHECK(sTold == 1 && sMade == 1, "and it is told after 25 s as well");
    sStuck = NO; sLoads = sNow; live(3);
    CHECK(!sShow.stuck && sPosition > 2 && sMade == 2, "once the song plays the next set is picked");
    skips(5, 16);
    CHECK([sSong isEqualToString:@"s2a"] && sPlayed == 1 && sTold == 1, "and the DJ goes on (%s)", sSong.UTF8String);
    sStuck = YES; skip(); live(30); CHECK(sTold == 2, "a song that is stuck later is told of again");
    sStuck = NO; sLoads = sNow; live(3); skips(1, 1); skips(2, 1);
    CHECK(sShow.searching, "and quick skips count again");

    fresh(); sStuck = YES; [sShow start:NO]; live(20); sStuck = NO; sLoads = sNow; live(20);
    CHECK(!sTold && sMade == 2, "a song that loads for 20 s is not told of");
    sLoads = sNow + 20; live(21); sLoads = sNow + 20; live(21);
    CHECK(!sTold, "nor is one that stops now and then");
    sLoads = INFINITY; live(30); CHECK(sTold == 1, "but one that stops in its middle for good is");
    skip(); live(1); CHECK(!sShow.unheard, "and that one was heard");

    fresh(); sStuck = YES; [sShow start:NO]; live(4); sPaused = YES; plays(sSong, 0); live(60);
    CHECK(!sTold, "a paused song is not told of");
    sPaused = NO; plays(sSong, 0); live(20); CHECK(!sTold, "and the 25 s begin again when it goes on");
    sPosition = 60; sReported = sNow; [sShow reports:nowPlaying()]; skip();
    CHECK(sShow.unheard, "a song that the listener only moved was not heard");

    started(); sStuck = YES; while (sQueue.count) { skip(); live(2); }
    sStuck = NO; sLoads = sNow; live(1); skip(); live(5);
    CHECK(sPlayed == 2 && !sTold, "but one does when the last song had just begun to play");
    fresh(); sStuck = YES; [sShow start:NO]; live(26); sStuck = NO; sLoads = sNow; live(5);
    CHECK(sMade == 2 && !sTold, "a song that loads for just under 25 s holds the next set back no longer");
    started(); made = sMade; sStuck = YES; for (int i = 0; i < 20 && !sPaused; i++) { skip(); live(3); }
    live(10);
    CHECK(sPlayed == 1 && !sNothing && sTold && sOver, "when such a session runs out no other starts, and it is told that it has");
    sStuck = NO; [sShow start:NO]; live(8);
    CHECK(sPlayed == 2 && !sShow.stuck && sPosition > 1, "until the listener starts one");

    started(); sStuck = YES; skip(); live(30); [sShow start:NO]; live(30);
    CHECK(sTold == 2, "and when that is stuck too, it is told again");
    started(); sStuck = YES; skip(); live(30); sContext = @"album"; sStuck = NO; sLoads = 0; plays(@"album", 0); live(2);
    CHECK(!sShow.stuck, "with other music it is over");
    sStuck = sSearches = NO;
}

static void checkLate(void) {
    printf("Songs with a long intro:\n");
    double place = 0, from;
    fresh(); sLate = @{@"s1a": @30, @"s1b": @40, @"s1c": @50, @"s2a": @30}; from = sNow;
    [sShow start:NO]; live(10);
    CHECK([heard(from) isEqualToString:@"album voice s1a"] && heardAt(@"s1a", from, &place) > 0 && near(place, 24), "after the introduction of a set that was asked for, the song starts 6 s before the singing, at %.1f s", place);
    from = sNow; skip(); live(5);
    CHECK([heard(from) hasSuffix:@"s1b"] && near(sPosition, 34 + 4.4), "so does the song after it, at %.1f s after 5 s", sPosition);
    CHECK(near([sShow heard:sPosition], sPosition - 34) && near([sShow heard:3], 0), "what was passed over does not count as heard");
    sPosition = 3; sReported = sNow; [sShow now:nowPlaying() left:0]; live(3);
    CHECK(near(sPosition, 6) && near([sShow heard:sPosition], 6), "the listener can go back to its beginning, and then its intro counts");
    skip(); live(0.1); sPaused = YES; plays(sSong, sPosition); live(3); sPaused = NO; sReported = sNow; [sShow now:nowPlaying() left:0]; live(3);
    CHECK(sPosition < 50, "paused at once, the song is not moved past its singing (%.1f s)", sPosition);
    from = sNow; skip(); live(5);
    CHECK([heard(from) isEqualToString:@"s1d"] && near(sPosition, 5), "one without a long intro starts at its beginning");
    skip(); live(2); from = sNow; skip(); live(6);
    CHECK([sSong isEqualToString:@"s2a"] && [heard(from) hasSuffix:@"voice s2a"] && logged(@"over the song at 24") && sPosition > 24, "a set that follows by itself is announced over the bars before the singing (%s, %.1f s)", heard(from).UTF8String, sPosition);

    fresh(); sLate = @{@"s1b": @40}; [sShow start:NO]; live(10); sHere = NO; skip(); live(10);
    CHECK(near(sPosition, 10) && logged(@"no sound on this phone"), "a song that plays on another device is left alone");
    fresh(); sLate = @{@"s1b": @40}; [sShow start:NO]; live(10); sWhy = @"Karaoke is on"; skip(); live(5);
    CHECK(near(sPosition, 5) && logged(@"a long intro is played"), "and so it is with Karaoke on");
    fresh(); sLate = @{@"s1b": @40}; [sShow start:NO]; live(10); sNear = NO; skip(); live(5);
    CHECK(near(sPosition, 5), "switched off during a set, its next song starts at its beginning");
    sNear = YES;
    fresh(); sLate = @{@"s1b": @40}; [sShow start:NO]; live(10); sByHand = YES; skip(); live(5); sByHand = NO;
    CHECK(near(sPosition, 5), "and so does one that the listener queued");
    fresh(); sLate = @{@"s1b": @40}; [sShow start:NO]; live(10); sLosesSeek = YES; skip(); live(6);
    CHECK(near([sShow heard:sPosition], sPosition), "a song that was not moved counts whole");
    fresh(); sLate = @{@"s1a": @30}; sTalks = SGDJTalksAsked; [sShow start:NO]; live(8);
    CHECK(sPosition > 24, "a set without a word starts near the singing as well (%.1f s)", sPosition);
}

// The album's last song is over, and Spotify goes on with one of its own.
static BOOL ends(void) {
    BOOL takes = [sShow takeOver:@"auto"];
    plays(@"auto", 0);
    return takes;
}

static void checkAfter(void) {
    printf("After the listener's own music:\n");
    double from, place = 9;
    fresh(); sPlayTakes = 1; [sShow prepare]; live(20);
    CHECK(sMade == 1 && sRecorded && !sPlayed && [sSong isEqualToString:@"album"] && sShow.next, "a set is made during the last song, which plays on");
    plays(@"album", sPosition); live(1);
    CHECK(sShow.next && !sUnpicked, "a pause of that song does not lose it");
    from = sNow; BOOL takes = ends(); live(8);
    CHECK(takes && sPlayed == 1 && [heard(from) isEqualToString:@"silence voice s1a"] && heardAt(@"s1a", from, &place) > 0 && place < 0.2, "it plays when that song is over, with its introduction first and nothing of autoplay (%s)", heard(from).UTF8String);
    skips(4, 12);
    CHECK([sSong isEqualToString:@"s1e"], "its songs play");
    skip(); live(2);
    CHECK([sSong isEqualToString:@"s2a"] && !sShow.ends, "and the session goes on like any other");

    fresh(); sWhy = @"DJ voice is off"; [sShow prepare]; live(20); from = sNow; ends(); live(8);
    CHECK(sPlayed == 1 && [sSong isEqualToString:@"s1a"] && spokenSince(from) == 0, "without the voice it plays as well");
    fresh(); sTalks = SGDJTalksAsked; sPlayTakes = 1; [sShow prepare]; live(20); from = sNow; ends(); live(8);
    CHECK([heard(from) isEqualToString:@"silence s1a"] && heardAt(@"s1a", from, &place) < 1.6 && place < 0.2, "a set without a word is heard from its first moment (%s)", heard(from).UTF8String);
    fresh(); sLeads = YES; sPlayTakes = 1; [sShow prepare]; live(20); from = sNow; ends(); live(12);
    CHECK(!sLed.count && [heard(from) isEqualToString:@"silence voice s1a"], "nobody called the DJ, so it greets nobody");

    fresh(); sLeads = YES; [sShow prepare]; live(0.2); [sShow start:NO]; live(12);
    CHECK([sLed isEqual:@[@(SGDJLeadGreeting)]] && sPlayed == 1 && [sSong isEqualToString:@"s1a"], "a listener who starts the DJ meanwhile gets a set of their own, and is greeted");
    fresh(); [sShow prepare]; live(20); [sShow start:NO]; live(12);
    CHECK(sPlayed == 1 && [sSong isEqualToString:@"s2a"] && sUnpicked == 1, "also when the one for after the song was ready");

    fresh(); sPlayTakes = 2; [sShow prepare]; live(20); from = sNow; ends(); live(9);
    CHECK([heard(from) isEqualToString:@"silence voice s1a"] && heardAt(@"auto", from + 0.2, NULL) < 0, "a start that takes 2 s lets nothing of autoplay through (%s)", heard(from).UTF8String);
    fresh(); sRecords = 60; [sShow prepare]; live(20); takes = ends(); live(10);
    CHECK(!takes && !sPlayed && [sSong isEqualToString:@"auto"], "without its introduction the set is not ready");
    fresh(); sLeads = YES; sPlayTakes = 2; [sShow prepare]; live(20); ends(); live(0.5); from = sNow; [sShow start:NO]; live(12);
    CHECK(sLed.count == 1 && sUnpicked == 1 && spokenSince(from) > 5.5, "a listener who starts the DJ just then hears the whole greeting (%.1f s)", spokenSince(from));

    fresh(); sPlayTakes = 2; [sShow prepare]; live(20); ends(); live(0.5); from = sNow; plays(@"theirs", 0); live(1);
    CHECK(!sShow.starts && heardAt(@"theirs", from, &place) >= 0 && heardAt(@"theirs", from, NULL) < 0.3 && sUnpicked == 1, "a song that the listener chooses just then is heard at once (after %.1f s)", heardAt(@"theirs", from, NULL));
    fresh(); sPlayTakes = 0.5; [sShow prepare]; live(20); ends(); live(0.3); sTalks = SGDJTalksAsked; sPicks = 0.5; sPlayTakes = 1; from = sNow; [sShow start:NO]; live(12);
    CHECK(spokenSince(from) == 0, "nor does a set that is to be without a word get one for the silence before it (%s)", heard(from).UTF8String);
    fresh(); sPicks = 5; [sShow prepare]; live(1); plays(@"theirs", 0); live(1); sPicks = 0.5; from = sNow; [sShow start:NO]; live(2.4);
    CHECK(sMade == 1, "a start by hand after another song has a set picked for it, and does not wait for the one from before");
    fresh(); sPicks = 5; [sShow prepare]; live(2); from = sNow; takes = ends(); live(20);
    CHECK(!takes && !sPlayed && sUnpicked == 1 && [heard(from) isEqualToString:@"auto"], "a set that is not ready in time never cuts off what plays");
    fresh(); sNoSongs = YES; [sShow prepare]; live(20); takes = ends(); live(10);
    CHECK(!takes && !sPlayed && !sNothing, "without songs nothing happens, and nobody is told");
    fresh(); [sShow prepare]; live(20); plays(@"theirs", 0); live(1); takes = ends(); live(10);
    CHECK(!takes && !sPlayed && sUnpicked == 1, "another song of the listener's in between, and the set is gone");
    fresh(); [sShow prepare]; live(20); sSettings = @"other"; takes = ends(); live(10);
    CHECK(!takes && !sPlayed, "nor does a set play that does not fit any more");
    fresh(); [sShow prepare]; live(20); sPlayFails = YES; from = sNow; takes = ends(); live(10);
    CHECK(takes && !sPlayed && sUnpicked == 1 && !sNothing && !sShow.starts && [sSong isEqualToString:@"auto"] && sOut > kSong * 0.99f, "a start that comes to nothing leaves autoplay playing, and loud");
    fresh(); CHECK(!ends() && !sPlayed, "and without -prepare nothing is taken over");
    fresh(); [sShow start:NO]; live(20); [sShow end:YES]; live(2); skips(4, 12); skip(); live(5);
    int played = sPlayed;
    sContext = @"album"; sPaused = NO; plays(@"album", 50); [sShow prepare]; live(20); ends(); live(5);
    CHECK(sPlayed == played + 1, "after a session that the listener ended, an album of theirs can be gone on from");
}

int DJTalkChecks(void) {
    checkTalks();
    printf("The same with an output that flags its silence:\n");
    sFlagged = YES;
    checkTalks();
    checkShow();
    checkEnds();
    checkLeads();
    checkScreen();
    checkBack();
    checkSearch();
    checkStuck();
    checkLate();
    checkAfter();
    return sFailed;
}
