#import "SGDJTaste.h"
#import "SGDJOrder.h"
#import "SGDJMoment.h"
#import "SGDJSets.h"

double SGDJSkipSays(double heard, double length) { return heard < SGDJQuick ? 0.3 : length > 0 && heard >= length / 2 ? 0.1 : 1; }

SGDJEnd SGDJEndAt(double heard, double length) {
    // A crossfade starts the next song some seconds early.
    return length > 0 && (heard >= length - 15 || heard >= length * 0.85) ? SGDJEndFinished : SGDJEndSkipped;
}

BOOL SGDJSearches(NSArray<NSNumber *> *skips) {
    BOOL (^within)(NSUInteger, double) = ^BOOL(NSUInteger count, double seconds) {
        return skips.count >= count && skips.lastObject.doubleValue - skips[skips.count - count].doubleValue <= seconds;
    };
    return within(3, 20) || within(5, 30);
}

NSString *SGDJKindSubject(SGDJKind kind) { return [NSString stringWithFormat:@"kind:%ld", (long)kind]; }
static BOOL isArtist(NSString *subject) { return [subject hasPrefix:@"spotify:artist:"]; }
BOOL SGDJIsTrait(NSString *subject) { return [subject hasPrefix:SGDJTraitPrefix]; }
// What a song sounds like late in the evening and at night, a score beside that of the trait for all day.
static NSString *const kLateCalm = @"late:calm", *const kLateLively = @"late:energetic";
static BOOL isLate(NSString *subject) { return [subject hasPrefix:@"late:"]; }
static NSString *lateOf(NSString *trait) { return [trait stringByReplacingOccurrencesOfString:SGDJTraitPrefix withString:@"late:"]; }
static NSString *traitOf(NSString *late) { return [late stringByReplacingOccurrencesOfString:@"late:" withString:SGDJTraitPrefix]; }
static BOOL isKind(NSString *subject) { return [subject hasPrefix:@"kind:"]; }

NSDictionary<NSString *, NSDictionary *> *SGDJToldAlso(NSDictionary<NSString *, NSDictionary *> *told, NSString *subject, NSString *name, SGDJWord word, double now) {
    NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:told];
    all[subject] = word == SGDJWordNone ? nil : @{@"word": @(word), @"name": name ?: @"", @"at": @(now)};
    return all;
}

@implementation SGDJThought
@end

@interface SGDJScore : NSObject {
    @public
    double mean, doubt, start, doubtAtStart, halfLife, at;
    NSUInteger songs, skipped;
    NSInteger saved;
}
@property (nonatomic, copy) NSString *name;
@end
@implementation SGDJScore
+ (instancetype)start:(double)start deviation:(double)deviation days:(double)days {
    SGDJScore *score = [self new];
    score->mean = score->start = start;
    score->doubt = score->doubtAtStart = deviation * deviation;
    score->halfLife = days * 86400;
    return score;
}
- (double)staysAt:(double)now { return now > at ? exp2((at - now) / halfLife) : 1; }   // not when the clock was set back
- (double)meanAt:(double)now { return start + (mean - start) * [self staysAt:now]; }
- (void)ageTo:(double)now {
    if (at) {
        doubt = doubtAtStart + (doubt - doubtAtStart) * [self staysAt:now];
        mean = [self meanAt:now];
    }
    at = MAX(at, now);
}
@end

static const double kTold = 1.2;       // the score of what the listener said they want more of
static const double kSavedMost = 0.7;   // how far likes, or unlikes and hidden songs, go by themselves: an artist is not left out for a tidied library
static const double kLeftOut = -0.75;  // about five songs of an artist, all of them skipped
static const double kThought = 0.35;   // a score that the DJ says out loud
static const double kLate = 0.3;        // what the late hour says for a calm song and against a lively one, until late plays say something else: less than a trait that was learned
static const double kLeans = 0.1;       // a trait this far from nothing is looked for in songs
enum { kThoughtSongs = 5, kAlone = 3 };

@implementation SGDJTaste {
    NSMutableDictionary<NSString *, NSNumber *> *_forgot;
    SGDJScore *_overall;
    NSMutableDictionary<NSString *, SGDJScore *> *_scores;   // by subject
    NSMutableDictionary<NSString *, SGDJNote *> *_hidden;      // by song
    NSMutableSet<NSString *> *_played;
    NSMutableDictionary<NSString *, NSNumber *> *_finds;       // when a good find ended last
    NSMutableSet<NSString *> *_returned;                       // those that came back once
    NSMutableSet<NSString *> *_met;                            // every song that something was written down of
    NSMutableArray<SGDJNote *> *_quick;   // skips in a row that can turn out to be a search, which counts for nothing
    BOOL _searches;
}

- (instancetype)initWithTold:(NSDictionary *)told forgot:(NSDictionary *)forgot {
    if (!(self = [super init])) return nil;
    _told = [told copy];
    _zone = NSTimeZone.localTimeZone;
    _forgot = [NSMutableDictionary dictionaryWithDictionary:forgot];
    _overall = [SGDJScore start:0.3 deviation:0.7 days:90];
    _scores = [NSMutableDictionary dictionary];
    _hidden = [NSMutableDictionary dictionary];
    _played = [NSMutableSet set];
    _finds = [NSMutableDictionary dictionary];
    _returned = [NSMutableSet set];
    _met = [NSMutableSet set];
    _quick = [NSMutableArray array];
    return self;
}

- (NSSet<NSString *> *)hidden { return [NSSet setWithArray:_hidden.allKeys]; }
- (NSArray<SGDJNote *> *)hiddenNotes {
    return [_hidden.allValues sortedArrayUsingComparator:^NSComparisonResult(SGDJNote *a, SGDJNote *b) { return [@(b.at) compare:@(a.at)] ?: [a.song compare:b.song]; }];
}
- (void)forget:(NSString *)subject at:(double)now {
    _scores[subject] = nil;
    if (SGDJIsTrait(subject)) _scores[lateOf(subject)] = nil;   // the page shows one for both
    _forgot[subject] = @(now);
}
- (BOOL)hasPlayed:(NSString *)song { return song && [_played containsObject:song]; }

#pragma mark - Learning

static double startOf(NSString *subject) { return [subject isEqualToString:kLateCalm] ? kLate : [subject isEqualToString:kLateLively] ? -kLate : 0; }

// `traits` with what the hour adds.
static NSArray<NSString *> *traitsAt(NSArray<NSString *> *traits, double at, NSTimeZone *zone) {
    BOOL calm = [traits containsObject:[SGDJTraitPrefix stringByAppendingString:@"calm"]];
    if ((!calm && ![traits containsObject:[SGDJTraitPrefix stringByAppendingString:@"energetic"]]) || !SGDJIsLate(at, zone)) return traits;
    return [traits arrayByAddingObject:calm ? kLateCalm : kLateLively];
}

// Nil when there is no subject, or `note` is from before the listener had it forgotten.
- (SGDJScore *)scoreOf:(NSString *)subject named:(NSString *)name for:(SGDJNote *)note {
    if (!subject.length || note.at <= _forgot[isLate(subject) ? traitOf(subject) : subject].doubleValue) return nil;
    SGDJScore *score = _scores[subject];
    if (!score) score = _scores[subject] = [SGDJScore start:startOf(subject) deviation:isArtist(subject) ? 0.7 : 0.5 days:isArtist(subject) ? 180 : isKind(subject) || SGDJIsTrait(subject) || isLate(subject) ? 90 : 45];
    if (name.length) score.name = name;
    [score ageTo:note.at];
    return score;
}

- (NSArray<SGDJScore *> *)traitsOf:(SGDJNote *)note {
    NSMutableArray<SGDJScore *> *traits = [NSMutableArray array];
    for (NSString *trait in traitsAt(note.traits, note.at, _zone)) {
        SGDJScore *score = SGDJIsTrait(trait) || isLate(trait) ? [self scoreOf:trait named:nil for:note] : nil;
        if (score) [traits addObject:score];
    }
    return traits;
}

// The part that each of a song's traits has in what they say together, which is as much as one score says.
static double partOf(NSUInteger traits) { return 1 / sqrt(MAX(1, traits)); }

// A song was `heard` to its end or not, and counts by `weight`.
static void learn(BOOL heard, double weight, NSArray<SGDJScore *> *scores, NSArray<SGDJScore *> *traits) {
    double sum = 0, doubt = 0, part = partOf(traits.count);
    for (SGDJScore *score in scores) {
        sum += score->mean;
        doubt += score->doubt;
    }
    for (SGDJScore *score in traits) {
        sum += part * score->mean;
        doubt += part * part * score->doubt;
    }
    double chance = 1 / (1 + exp(-sum)), q = weight * chance * (1 - chance);
    for (SGDJScore *score in scores) {
        score->mean += score->doubt * weight * (heard - chance) / (1 + q * doubt);
        score->doubt -= score->doubt * score->doubt * q / (1 + q * doubt);
    }
    for (SGDJScore *score in traits) {
        score->mean += part * score->doubt * weight * (heard - chance) / (1 + q * doubt);
        score->doubt -= part * part * score->doubt * score->doubt * q / (1 + q * doubt);
    }
}

- (void)learn:(BOOL)heard from:(SGDJNote *)note {
    [_overall ageTo:note.at];
    double weight = heard ? 1 : SGDJSkipSays(note.heard, note.length);
    NSMutableArray<SGDJScore *> *scores = [NSMutableArray arrayWithObject:_overall];
    SGDJScore *kind = note.kind >= 0 ? [self scoreOf:SGDJKindSubject(note.kind) named:nil for:note] : nil;
    SGDJScore *source = [note.source hasPrefix:@"spotify:playlist:"] ? [self scoreOf:note.source named:note.sourceName for:note] : nil;
    SGDJScore *artist = [self scoreOf:note.artist named:note.artistName for:note];
    if (kind) [scores addObject:kind];
    if (source) [scores addObject:source];
    if (artist) [scores addObject:artist];
    NSArray<SGDJScore *> *traits = [self traitsOf:note];
    learn(heard, weight, scores, traits);
    for (SGDJScore *score in [scores arrayByAddingObjectsFromArray:traits]) {
        score->songs++;
        score->skipped += weight > 0.1 && !heard;
    }
}

// A song that the listener asked for, queued or played says something for its artist and its traits when it was heard. When it was not, the request can have been
// understood wrong.
- (void)chosen:(SGDJNote *)note {
    if (note.end != SGDJEndFinished || note.alone >= kAlone) return;
    SGDJScore *artist = [self scoreOf:note.artist named:note.artistName for:note];
    NSArray<SGDJScore *> *scores = artist ? @[artist] : @[], *traits = [self traitsOf:note];
    learn(YES, 0.5, scores, traits);
    for (SGDJScore *score in [scores arrayByAddingObjectsFromArray:traits]) score->songs++;
}

- (void)save:(SGDJNote *)note up:(BOOL)up counts:(BOOL)counts {
    SGDJScore *artist = [self scoreOf:note.artist named:note.artistName for:note];
    NSArray<SGDJScore *> *traits = [self traitsOf:note];
    void (^move)(SGDJScore *, double) = ^(SGDJScore *score, double by) {
        double mean = score->mean;
        score->mean = up ? MAX(mean, MIN(kSavedMost, mean + by)) : MIN(mean, MAX(-kSavedMost, mean - by));
        if (counts) score->saved = MAX(0, score->saved + (up ? 1 : -1));
    };
    if (artist) move(artist, artist->doubt);
    for (SGDJScore *score in traits) move(score, score->doubt / traits.count);
}

// Only the first thing written down of a song makes it a find.
- (void)find:(SGDJNote *)note {
    BOOL known = !_finds[note.song] && [_met containsObject:note.song], plays = note.what == SGDJNotePlayed && !note.asked;
    BOOL new = note.kind == SGDJKindNew || note.kind == SGDJKindMix || note.kind == SGDJKindPopular || note.kind == SGDJKindRadio || note.kind == SGDJKindYear;
    // A song's radio starts with that song, which the listener knows. After a relaunch nothing says where a song of a search came from.
    if ([note.source isEqualToString:SGDJStation(note.song)] || [note.source isEqualToString:SGDJTasters]) new = NO;
    BOOL ends = note.end == SGDJEndSkipped || note.end == SGDJEndSearched;
    if (known || !plays || ends || [_returned containsObject:note.song]) _finds[note.song] = nil;
    else if (_finds[note.song]) {
        [_returned addObject:note.song];
        _finds[note.song] = @(note.at);
    }
    else if (new && note.end == SGDJEndFinished && note.alone < kAlone) _finds[note.song] = @(note.at);
    [_met addObject:note.song];
}

- (NSSet<NSString *> *)finds { return [NSSet setWithArray:_finds.allKeys]; }

- (NSArray<NSString *> *)findsDueAt:(double)now {
    enum { kFirst = 5, kAgain = 14, kLost = 60 };   // days
    NSArray<NSString *> *due = [_finds.allKeys filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *song, NSDictionary *bindings) {
        double days = (now - self->_finds[song].doubleValue) / 86400;
        return days >= ([self->_returned containsObject:song] ? kAgain : kFirst) && days < kLost;
    }]];
    // More finds come than can return. With the oldest first, each would wait until it is nearly given up.
    return [due sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        BOOL again = [self->_returned containsObject:a];
        if (again != [self->_returned containsObject:b]) return again ? NSOrderedAscending : NSOrderedDescending;
        return [self->_finds[b] compare:self->_finds[a]] ?: [a compare:b];
    }];
}

- (void)take:(SGDJNote *)note {
    [self find:note];
    switch (note.what) {
        case SGDJNoteLiked:
        case SGDJNoteAdded: [self save:note up:YES counts:YES]; return;
        case SGDJNoteUnliked: [self save:note up:NO counts:YES]; return;
        case SGDJNoteHidden:
            if (_hidden[note.song]) return;   // one tap can come as two calls of Spotify's
            _hidden[note.song] = note;
            [self save:note up:NO counts:NO];
            return;
        case SGDJNoteUnhidden:
            [_hidden removeObjectForKey:note.song];
            [self save:note up:YES counts:NO];
            return;
        case SGDJNoteQueued:
        case SGDJNoteOwn: [self chosen:note]; return;
        case SGDJNotePlayed: break;
        case SGDJNoteRemoved: return;   // tidying up a playlist
        default: return;                // of a newer version
    }
    [_played addObject:note.song];
    BOOL quick = note.end == SGDJEndSkipped && note.heard < SGDJQuick && !note.asked;
    if (!quick || note.at - _quick.lastObject.at > 30) {
        if (!_searches) for (SGDJNote *one in _quick) [self learn:NO from:one];
        [_quick removeAllObjects];
        _searches = NO;
    }
    if (quick) {
        [_quick addObject:note];
        _searches |= SGDJSearches([_quick valueForKey:@"at"]);
    }
    else if (note.asked) [self chosen:note];
    else if (note.end == SGDJEndSkipped) [self learn:NO from:note];
    else if (note.end == SGDJEndFinished && note.alone < kAlone) [self learn:YES from:note];   // else the phone may play to an empty room
}

#pragma mark - What comes of it

- (double)scoreFor:(NSString *)subject at:(double)now {
    switch ((SGDJWord)[_told[subject][@"word"] integerValue]) {
        case SGDJWordMore: return kTold;
        case SGDJWordLess: return -kTold;
        case SGDJWordWrong: return 0;
        case SGDJWordNone: break;
    }
    SGDJScore *score = _scores[subject];
    return score ? [score meanAt:now] : startOf(subject);
}

- (NSDictionary<NSString *, NSNumber *> *)weightsAt:(double)now {
    NSMutableDictionary *weights = [NSMutableDictionary dictionary];
    for (NSString *subject in [_scores.allKeys arrayByAddingObjectsFromArray:_told.allKeys ?: @[]])
        if (!isArtist(subject) && !isKind(subject) && !SGDJIsTrait(subject) && !isLate(subject)) weights[subject] = @(2 * [self scoreFor:subject at:now]);
    double best = -INFINITY;
    for (NSInteger kind = 0; kind < SGDJKindHoliday; kind++) best = MAX(best, [self scoreFor:SGDJKindSubject(kind) at:now]);
    // What comes for a few weeks says nothing about the kinds that play all year.
    // A kind that is skipped a lot still comes, or nothing could change the DJ's mind. New music comes at least half as often as it would.
    for (NSInteger kind = 0; kind < SGDJKinds; kind++) {
        NSString *subject = SGDJKindSubject(kind);
        weights[subject] = @(MIN(1, MAX(kind == SGDJKindNew ? 0.5 : 0.3, exp([self scoreFor:subject at:now] - best))));
    }
    return weights;
}

- (BOOL)neverPlays:(NSString *)artist { return [_told[artist][@"word"] integerValue] == SGDJWordLess; }

- (BOOL)neverPlaysAny {
    for (NSString *subject in _told) if (isArtist(subject) && [self neverPlays:subject]) return YES;
    return NO;
}

- (BOOL)leavesOut:(NSString *)artist at:(double)now random:(double (^)(void))random {
    if (!artist) return NO;
    if ([self neverPlays:artist]) return YES;
    return [self scoreFor:artist at:now] < kLeftOut && random() < 0.75;
}

- (BOOL)leavesOutAnyAt:(double)now {
    for (NSString *subject in [_scores.allKeys arrayByAddingObjectsFromArray:_told.allKeys ?: @[]]) if (isArtist(subject) && [self scoreFor:subject at:now] < kLeftOut) return YES;
    return NO;
}

- (double)leanTo:(NSArray<NSString *> *)traits late:(BOOL)late at:(double)now {
    double sum = 0;
    if (late) traits = traitsAt(traits, now, _zone);
    for (NSString *trait in traits) if (!isLate(trait) || !_told[traitOf(trait)]) sum += (_told[trait] ? 1 : partOf(traits.count)) * [self scoreFor:trait at:now];
    return 2 * sum;
}

- (BOOL)leansAt:(double)now {
    for (NSString *subject in [_scores.allKeys arrayByAddingObjectsFromArray:_told.allKeys ?: @[]]) if (SGDJIsTrait(subject) && fabs([self scoreFor:subject at:now]) >= kLeans) return YES;
    return NO;
}

- (double)drawTo:(NSString *)artist at:(double)now { return exp2(2 * [self scoreFor:artist at:now]); }

- (NSArray<SGDJThought *> *)thoughtsAt:(double)now {
    NSMutableArray<SGDJThought *> *thoughts = [NSMutableArray array];
    [_scores enumerateKeysAndObjectsUsingBlock:^(NSString *subject, SGDJScore *score, BOOL *stop) {
        double mean = [score meanAt:now];
        if (self->_told[subject] || fabs(mean) < kThought || (score->songs < kThoughtSongs && !score->saved && mean > kLeftOut) || (!isKind(subject) && !SGDJIsTrait(subject) && !score.name)) return;
        SGDJThought *thought = [SGDJThought new];
        thought.subject = subject;
        thought.name = score.name;
        thought.kind = isKind(subject) ? [subject substringFromIndex:5].integerValue : -1;
        thought.likes = mean > 0;
        thought.songs = score->songs;
        thought.skipped = score->skipped;
        thought.saved = (NSUInteger)score->saved;
        [thoughts addObject:thought];
    }];
    [thoughts sortUsingComparator:^NSComparisonResult(SGDJThought *a, SGDJThought *b) {
        return [@(fabs([self->_scores[b.subject] meanAt:now])) compare:@(fabs([self->_scores[a.subject] meanAt:now]))] ?: [a.subject compare:b.subject];
    }];
    NSUInteger traits = 0;
    for (SGDJThought *thought in [thoughts copy]) if (SGDJIsTrait(thought.subject) && ++traits > SGDJTraitsMost) [thoughts removeObject:thought];
    return [thoughts subarrayWithRange:NSMakeRange(0, MIN(thoughts.count, (NSUInteger)SGDJThoughtsMost))];
}
@end
