#import "SGDJShow.h"
#import "SGDJSinging.h"
#import "SGDJTalk.h"
#import "SGDJMemory.h"
#import "SGDJTaste.h"
#import "Shared/ListeningStats/SGPlayLog.h"

static const double kSettled = 10;     // seconds a set has played before the next one is made: not in the seconds of its own start
static const double kLongestWait = 2;  // a start waits so long for its introduction once its songs are picked
static const double kLatestStart = 3;  // seconds since the set's first song began, after which its introduction is left out
static const double kStopped = 0.3;    // from a session's end, which is reported when something else is played as well, until its next set starts
static const double kStarts = 15;      // the longest from the command to play until the song
static const double kWhile = 15 * 60;  // seconds without the DJ, after which it greets the listener again
static const double kHolds = 2;        // the output keeps the music silent for so long after a lead
static const double kHeard = 5;        // seconds of a song after which the session works
static const double kSilent = 2;       // without a song for so long, an introduction is over
static const double kShortJump = 5;    // seconds of an intro that are not worth a jump
static const double kAtStart = 3;      // a song this far in is not moved
static const double kSilence = 0.3;    // seconds before a jump
static const double kHush = 1.5;       // seconds of silence for a start that nobody asked for, and the output's 2 s (kHolds) after them
static const double kLate = 1;         // seconds by which a reported position can be behind
static const double kStill = 5;        // seconds without a song that moves, after which no set is picked: other songs would not load either
static const double kStuck = 25;       // and after which the listener is told
static const double kRuns = 1.5;       // seconds of sound that end it
static const double kMoved = 0.5;      // a song that got no further was not heard
enum { kSilenceRate = 8000 };          // samples a second
enum { kQuietSets = 2 };               // without a word before one that is introduced, when the DJ is to talk now and then
enum { kRestarts = 3 };                // in a row with no song heard: offline, or songs that do not play

NSData *SGDJResampled(NSData *samples, double from, double to) {
    NSUInteger count = samples.length / sizeof(float), wanted = (NSUInteger)(count * to / from);
    if (from == to || !count) return samples;
    NSMutableData *out = [NSMutableData dataWithLength:wanted * sizeof(float)];
    const float *in = samples.bytes;
    float *written = out.mutableBytes;
    for (NSUInteger i = 0; i < wanted; i++) {
        double at = i * from / to;
        NSUInteger whole = MIN((NSUInteger)at, count - 1);
        written[i] = in[whole] + (in[MIN(whole + 1, count - 1)] - in[whole]) * (float)(at - whole);
    }
    return out;
}

@implementation SGDJClip
+ (instancetype)clip:(NSData *)samples rate:(double)rate {
    SGDJClip *clip = [self new];
    clip->_samples = samples;
    clip->_rate = rate;
    clip->_length = samples.length / sizeof(float) / rate;
    return clip;
}
- (instancetype)then:(SGDJClip *)next {
    NSMutableData *both = [_samples mutableCopy];
    [both increaseLengthBy:(NSUInteger)(_rate * 0.2) * sizeof(float)];   // a breath
    [both appendData:SGDJResampled(next.samples, next.rate, _rate)];
    return [SGDJClip clip:both rate:_rate];
}
@end
@implementation SGDJSet
- (instancetype)init {
    if ((self = [super init])) _singing = -1;
    return self;
}
@end
@implementation SGDJNow
@end

// A set that is to play at once.
@interface SGDJStart : NSObject
@property (nonatomic, strong) SGDJSet *set;       // nil until picked
@property (nonatomic) double picked;
@property (nonatomic) BOOL itself;                // the session ran out, and nobody asked
@property (nonatomic, copy) NSString *over;       // Spotify's Autoplay goes on with this song, whose place the set takes
@property (nonatomic) BOOL told;                  // the player was told to play it
@property (nonatomic) BOOL sent;                  // and that went out to Spotify
@property (nonatomic, copy) NSString *context;    // what played then
@property (nonatomic) BOOL greets;
@property (nonatomic) BOOL again;                 // the listener went back to it
@end
@implementation SGDJStart
@end

@implementation SGDJShow {
    id<SGDJStudio> _studio;
    SGDJNow *_now;
    double _played;               // when the DJ last played, 0 when it did not since the launch
    SGDJSet *_set;                // that plays, nil when that is not known; else one of _sets
    NSMutableArray<SGDJSet *> *_sets;
    NSUInteger _quiet;            // how many sets in a row began without a word
    NSMutableSet<NSString *> *_skipped;   // of its songs
    double _began;                // when it did
    SGDJSet *_next;
    BOOL _picking, _added, _adding;   // of _next
    NSString *_failed;            // the song at which nothing was found for it
    SGDJStart *_start;
    SGDJSet *_due;                // that began, and whose introduction can still be said
    BOOL _first;                  // it goes before the song: the set was asked for
    BOOL _acknowledges;           // the set before was mostly skipped
    SGDJClip *_lead;              // said since the listener asked, until the set's first song plays or it is over
    BOOL _hush;                   // it is silence, until the set that takes over begins
    BOOL _over;                   // it is said over what plays, which goes on
    double _leadAt;
    double _heardAt;              // when its first song was first seen playing, 0 until then
    SGDJTalk *_talk;
    NSUInteger _restarts;
    BOOL _ending;   // the session was reported without a song
    NSMutableArray<NSNumber *> *_quick;   // when songs were skipped quickly, one after the other
    BOOL _replaces;               // _next takes the place of the session's songs to come
    NSString *_takes;             // the song it does that for now. Nobody called the DJ then, and it greets nobody
    BOOL _prepares;               // _next is for when the listener's own music ends
    NSUInteger _waits;            // the last wait for a song to be kept
    double _jump;                 // where the song is to start, 0 at its beginning or once it did
    BOOL _jumps;                  // _talk is only the silence of a jump
    BOOL _returns;                // the song was refused, and that was undone: it goes on where it was left
    BOOL _stays;                  // what comes after it can be in the queue still
    BOOL _taking;                 // what comes after the last set is being taken out of the queue
    double _leftOut;              // the seconds of the song's intro that were passed over
    SGDJNow *_report;             // the last one
    double _from;                 // where its song was first seen, or loads
    double _runs;                 // since when it has sound, 0 while it loads or is paused
    BOOL _moved;
    SGDJNow *_leftReport;         // the same of the song before it
    double _leftFrom;
    BOOL _leftMoved;
    double _still, _stillAt;      // since when nothing moves, 0 when something does, and where the song is
    BOOL _held;                   // a look has waited for that
    BOOL _endedStill;             // the session ran out so
}

- (instancetype)initWithStudio:(id<SGDJStudio>)studio sets:(NSArray<SGDJSet *> *)sets {
    if (!(self = [super init])) return nil;
    _studio = studio;
    _sets = [NSMutableArray arrayWithArray:sets ?: @[]];
    _quiet = kQuietSets;
    _quick = [NSMutableArray array];
    return self;
}

#pragma mark - Songs that do not play

- (void)reports:(SGDJNow *)now {
    if (!now.song) return;
    BOOL other = ![now.song isEqualToString:_report.song];
    if (other) {
        _leftReport = _report;
        _leftFrom = _from;
        _leftMoved = _moved;
        _from = _stillAt = now.position;
        _runs = 0;
        _moved = NO;
    } else if (_runs && now.position - _from >= kMoved) _moved = YES;
    _report = now;
    if (!now.mine) _stuck = NO;
    if (!now.mine || now.paused || !now.plays) _still = 0;
    if (now.loads || now.paused || !now.plays) _runs = 0;
    if (now.loads) {
        if (now.position < kMoved) _moved = NO;   // it begins again
        if (!_moved) _from = now.position;        // the listener can move it
        if (now.mine && (!_still || fabs(now.position - _stillAt) >= kMoved)) [self waits];
    } else if (now.plays && !now.paused && !_runs) {
        double runs = _runs = _studio.clock;
        [_studio after:kRuns do:^{ if (runs == self->_runs) [self moves]; }];
    }
}

- (void)waits {
    double since = _still = _studio.clock;
    _stillAt = _report.position;
    [_studio after:kStuck do:^{
        if (since != self->_still || self->_stuck) return;
        if (self->_report.loads) [self isStuck:NO];
        else self->_still = 0;   // it has just begun, or stops again and is reported anew
    }];
}

- (void)isStuck:(BOOL)over {
    _stuck = YES;
    [_studio log:@"no song has moved for a while: no set is picked until one does"];
    [_studio playsNothing:over];
}

- (void)moves {
    _moved = YES;
    if (_stuck) [_studio log:@"a song moves again"];
    _still = 0;
    _stuck = NO;
    if (_held) [self look];
}

- (BOOL)still { return _stuck || (_still && _studio.clock - _still >= kStill); }

- (BOOL)ready { return _next && !_prepares; }
- (BOOL)starts { return _start != nil; }
- (BOOL)talks { return _talk || _lead; }
- (BOOL)speaks {
    double said = _studio.said;
    // The first word waits for the first sound of the song, which can begin with seconds of silence.
    if (_talk) return _talk.alone && !_jumps && !_studio.elsewhere;
    // What played before is heard again when the DJ's song takes longer than the silence after a lead.
    return _lead && !_hush && !_over && !_now.paused && !_studio.elsewhere && said >= 0 && said < _lead.length + kHolds;
}
- (NSArray<SGDJSet *> *)sets { return [_sets copy]; }
// The last one of this account's that has the song.
- (SGDJSet *)known {
    NSUInteger at = [_sets indexOfObjectWithOptions:NSEnumerationReverse passingTest:^BOOL(SGDJSet *set, NSUInteger i, BOOL *stop) {
        return [set.account isEqualToString:self->_studio.account] && [set.songs containsObject:self->_now.song];
    }];
    return at == NSNotFound ? nil : _sets[at];
}
// The listener can go back into the set before with Spotify's own button, and on again.
- (SGDJSet *)playing {
    if (!_now.mine) return nil;
    return [_set.songs containsObject:_now.song] ? _set : self.known;
}

#pragma mark - The next set

- (void)forget {
    if (_next) [_studio unpick:_next];
    _next = nil;
    _added = NO;
}

- (void)pick {
    _picking = YES;
    [_studio pick:^(SGDJSet *set) {
        self->_picking = NO;
        SGDJStart *start = self->_start.set ? nil : self->_start;
        if (start) {
            if (set) { [self record:set]; [self start:start with:set]; return; }
            self->_start = nil;
            [self endLead];
            if (self->_searching) self->_searching = NO;   // the set that plays goes on
            else [self->_studio foundNothing];
            return;
        }
        if (!set) { self->_failed = self->_now.song; return; }
        if (self->_ends || (!self->_now.mine && !self->_prepares)) { [self->_studio unpick:set]; return; }
        self->_next = set;
        self->_added = NO;
        [self record:set];
        [self look];
    }];
}

- (BOOL)talksOf:(SGDJSet *)set {
    if (set.plain || set.tasters) return NO;
    if (_studio.talks == SGDJTalksAlways || (set.asked && !set.goesOn)) return YES;
    return _studio.talks == SGDJTalksSometimes && _quiet >= kQuietSets;
}

- (void)record:(SGDJSet *)set { [self record:set quiet:![self talksOf:set]]; }

- (void)record:(SGDJSet *)set quiet:(BOOL)quiet {
    set.quiet = quiet;
    set.lines = nil;
    NSString *speech = set.spoken = _studio.silence || quiet ? nil : _studio.speech;
    set.recorded = !speech;
    set.clip = nil;
    if (speech) [_studio record:set done:^{
        if (set.spoken != speech) return;   // recorded again since
        set.recorded = YES;
        [self go];
        [self speak];
    }];
}

// What the session needs now.
- (void)look {
    if (_start || _ends || _taking || !_now.mine || !_now.plays || _now.paused) return;
    if ((_held = self.still)) return;
    if (_next && !_added && ![_studio stands:_next]) [self forget];
    if (_next && (_next.quiet == [self talksOf:_next] || (!_next.quiet && !_studio.silence && ![_next.spoken isEqualToString:_studio.speech]))) [self record:_next];
    BOOL few = _now.left < SGDJSetMinimum;
    if (!_next) {
        if (!_picking && (few || _studio.clock - _began >= kSettled) && ![_failed isEqualToString:_now.song]) [self pick];
        return;
    }
    if (_added || _adding || !(few || _replaces)) return;
    if (_replaces) { [self replace]; return; }
    // The report is only a first look, and the queue itself decides.
    SGDJSet *next = _next;
    NSString *context = _now.context;
    _adding = YES;
    dispatch_block_t takeBack = [self takesBack];
    [_studio left:^(NSUInteger left) {
        self->_adding = NO;
        if (self->_ends) { takeBack(); return; }
        if (left >= SGDJSetMinimum || next != self->_next || self->_start) return;   // NSNotFound as well
        self->_adding = self->_added = YES;
        [self->_studio add:next to:context replacing:NO done:^(BOOL added) {
            self->_adding = NO;
            if (!added && next == self->_next) self->_added = NO;
            takeBack();
        }];
    }];
}

- (void)replace {
    SGDJSet *next = _next;
    _adding = _added = YES;
    dispatch_block_t takeBack = [self takesBack];
    [_studio add:next to:_now.context replacing:YES done:^(BOOL added) {
        self->_adding = NO;
        if (next != self->_next) return;
        self->_added = added;
        if (added) self->_replaces = NO;
        takeBack();
    }];
}

#pragma mark - The last set

// For a set that is on its way into the queue when the listener wants no other.
- (dispatch_block_t)takesBack { return ^{ if (self->_ends) [self end:YES]; }; }

- (void)end:(BOOL)ends {
    _ends = _stays = ends;
    if (!ends) { [self look]; return; }
    if (_start.itself) [self drop];   // the songs of a search, which nobody asked for
    [self endSearch];
    if (_adding || _taking) return;   // once it is in the queue it is taken out
    if (_next && !_added) [self forget];
    SGDJSet *last = _now.queued ? _set : self.playing ?: _set;   // a song that the listener queued can be one of an older set too
    if (!last) return;
    // After a search the set in the queue is what the listener found, and the last one.
    if (last.tasters) { _stays = NO; return; }
    // Also a set of before Spotify was closed, or after one that was gone back to.
    _taking = YES;
    SGDJSet *next = _next;
    [_studio leave:last.songs in:_now.context done:^(BOOL out) {
        self->_taking = NO;
        if (out) self->_stays = NO;
        if (out && next && next == self->_next) [self forget];   // else it plays, and is the last one
        [self look];
    }];
}

#pragma mark - A search

- (void)left:(NSString *)song at:(double)position {
    if (_unheard || _now.refused || _now.undone) return;
    NSArray<NSString *> *songs = _set.songs;
    BOOL back = [songs containsObject:_now.song] && [songs indexOfObject:_now.song] < [songs indexOfObject:song];
    if (back || _ends || !_now.mine || _set.asked || position >= SGDJQuick || ![songs containsObject:song]) { [_quick removeAllObjects]; return; }
    [_quick addObject:@(_studio.clock)];
    // Songs that play for a moment only are left as quickly, so a search counts as a start with no song heard.
    if (_searching || !SGDJSearches(_quick) || _restarts >= kRestarts) return;
    _restarts++;
    [_studio log:@"songs are skipped one after the other: unlike ones play until one is kept"];
    _searching = YES;
    [self forget];
    _picking = NO;
    [self startItself:YES];
}

// Asks again when the song has played for as long as a play counts.
- (void)keeps {
    NSUInteger wait = ++_waits;
    if (!_searching || !_set.tasters || !_now.mine || !_now.plays || _now.paused) return;
    double left = SGPlayMinimumMs / 1000.0 - [self heard:_studio.position];
    if (left > 0) {
        [_studio after:left + 0.1 do:^{ if (wait == self->_waits) [self keeps]; }];
        return;
    }
    [_studio log:@"a song was kept, and the next set goes on from it"];
    [self endSearch];
    [_studio kept:_now.song];
    [self forget];
    _replaces = YES;
    _failed = nil;
    [self pick];
}

- (void)endSearch {
    _searching = _replaces = NO;
    [_quick removeAllObjects];
}

#pragma mark - A set that plays at once

- (void)start:(BOOL)fresh {
    _restarts = 0;
    if (_searching || (_prepares && !_takes)) fresh = YES;   // "That was", while the listener cuts it off
    [self endSearch];
    if (fresh) {
        [self forget];
        _picking = NO;
    }
    [self startItself:NO];
}

- (void)prepare {
    if (_start) return;
    [self forget];
    _prepares = YES;
    [self pick];
}

// A set that is still being picked for the end of the music is no other start's.
- (void)prepares:(BOOL)prepares {
    if (_prepares && !prepares && !_next) _picking = NO;
    _prepares = prepares;
}

- (BOOL)takeOver:(NSString *)song {
    if (_start || !_prepares || !_next.recorded || ![_studio stands:_next]) return NO;
    _takes = song;
    [self start:NO];
    _takes = nil;
    // Nothing is heard of the song that Spotify goes on with, which plays for a second until the DJ's does.
    if (_start && !_lead && !_studio.taken) {
        _hush = YES;
        _lead = [self silence:kHush];
        _over = NO;
        _leadAt = _studio.clock;
        [_studio say:_lead alone:YES];
    }
    return YES;
}

// The set for after the listener's music was not heard, and its songs can be picked again.
- (void)giveBack {
    if (_start.over && _start.set) [_studio unpick:_start.set];
}

- (void)startItself:(BOOL)itself {
    [self giveBack];
    _ends = _prepares = NO;
    SGDJStart *start = _start = [SGDJStart new];
    start.itself = itself;
    start.over = _takes;
    start.greets = !itself && !_takes && _studio.talks != SGDJTalksAsked && [self wasAway] && !(_over && _studio.clock - _leadAt < kStarts);   // not after the words for a request
    if (start.greets) [self say:SGDJLeadGreeting over:NO];
    if (_next && ![_studio stands:_next]) [self forget];
    SGDJSet *next = _next;
    _next = nil;
    _added = _replaces = NO;
    if (next) [self start:start with:next];
    else if (!_picking) [self pick];
}

- (void)start:(SGDJStart *)start with:(SGDJSet *)set {
    start.set = set;
    start.picked = _studio.clock;
    set.hurries = YES;
    if (set.hurry) set.hurry();
    if (!start.itself && !_lead) {
        if (start.greets) [self say:SGDJLeadGreeting over:NO];   // it was not recorded yet at the tap
        else if (!set.asked && !set.quiet && [self changesTo:set asked:YES]) set.acknowledged = [self say:SGDJLeadChange over:NO];
    }
    if (_lead && !_hush && !_over && set.quiet && !set.plain) [self record:set quiet:NO];   // the greeting is not left alone
    [_studio after:kLongestWait do:^{ [self go]; }];
    [self go];
}

- (SGDJSet *)next { return _next; }

- (SGDJSet *)before {
    SGDJSet *now = self.playing ?: _set;
    NSUInteger at = now ? [_sets indexOfObjectIdenticalTo:now] : _sets.count;
    while (at && _sets[at - 1].tasters) at--;
    SGDJSet *set = at ? _sets[at - 1] : nil;
    return [set.account isEqualToString:_studio.account] ? set : nil;
}

// What is ready stays so, for after it.
- (void)back {
    SGDJSet *set = self.before;
    if (!set) return;
    _restarts = 0;
    _ends = NO;
    [self endSearch];
    [self endLead];
    [self giveBack];
    SGDJStart *start = _start = [SGDJStart new];
    start.again = YES;
    start.set = set;
    set.quiet = set.recorded = YES;
    set.clip = nil;
    [self go];
}

// Plays the start's set once its introduction is there, or under the lead, so that its first song loads meanwhile. What plays
// goes on until then.
- (void)go {
    SGDJStart *start = _start;
    if (!start.set || start.told || (_lead && _over)) return;
    if (!start.set.recorded && !(_lead && !_hush && _studio.said < _lead.length)) {
        if (_studio.clock - start.picked < kLongestWait) return;
        [_studio log:@"the first song does not wait longer for its introduction"];
    }
    start.told = YES;
    start.context = _now.context;
    [_studio play:start.set done:^(BOOL starts) {
        if (start != self->_start) return;
        if (!starts) {
            [self giveBack];
            self->_start = nil;
            [self endLead];
            [self follow];
            return;
        }
        start.sent = YES;
        [self->_studio after:kStarts do:^{
            if (start != self->_start) return;
            [self giveBack];
            self->_start = nil;
            [self endLead];
            [self follow];
        }];
    }];
}

- (void)leave {
    _ends = _prepares = NO;
    [self drop];
    [self endLead];
    [self giveBack];
    _start = nil;
    _picking = NO;
    [self forget];
    [self endSearch];
}

- (void)drop {
    if (_start.told) return;
    [self endLead];
    if (_start.set && !_start.again) [_studio unpick:_start.set];
    _start = nil;
}

// The start came to nothing, and the set from the queue can have begun meanwhile.
- (void)follow { if (_now.mine && _added && [_next.songs containsObject:_now.song]) [self begins:_next first:NO again:NO]; }

// The queue is empty. Spotify goes back to the session's first song and pauses it, and the songs behind that one count as to come
// again, so nothing else would ask for a set. The same song after `last` means that it only loaded again.
- (void)ranOut:(SGDJNow *)last {
    if (_start || ![_now.context isEqualToString:last.context] || [_now.song isEqualToString:last.song]) return;
    if (_ends) {
        _ends = NO;   // when the listener plays it again it goes on
        [_studio log:@"the last set is over"];
        return;
    }
    if (_endedStill) {   // another set would not play either
        [_studio log:@"the session has run out, and no song moved"];
        [self isStuck:YES];   // also when they were told that the DJ goes on: Spotify has paused
        return;
    }
    if (++_restarts > kRestarts) {
        [_studio log:@"the session has run out, and none of its songs was heard"];
        [_studio foundNothing];
        return;
    }
    [_studio log:@"the session has run out, and the next set starts"];
    [self startItself:YES];
}

#pragma mark - What plays

- (void)now:(SGDJNow *)now left:(double)position {
    // A session that has run out is reported without a song, then without the session, and then with its first song, within 10 ms (Spotify
    // 9.1.90 and 9.2.10). The second report is not something else that plays.
    if (!now.song) {
        SGDJNow *last = _now;
        if (now.mine) {
            _ending = [now.context isEqualToString:last.context];
            _endedStill = self.still && !_runs;
        }
        else if (_ending) [_studio after:kStopped do:^{ [self ranOut:last]; }];
        if (_talk) [_studio after:kSilent do:^{ if (self->_now == last) [self endTalk:@"nothing plays"]; }];
        return;
    }
    _ending = NO;
    [self reports:now];
    SGDJNow *before = _now;
    _now = now;
    BOOL changed = !before || ![now.song isEqualToString:before.song] || ![now.context isEqualToString:before.context];
    if (changed) {
        BOOL left = before && ![now.song isEqualToString:before.song] && [_leftReport.song isEqualToString:before.song];
        _unheard = left && !_leftMoved && (_leftReport.loads || position - _leftFrom < kMoved);
        if (left && !_unheard && _still) [self waits];
    }
    position = [self heard:position];
    if (changed) _jump = _leftOut = 0;
    if (before.mine && before.plays) _played = _studio.clock;
    if (before.mine && changed) {
        if (position >= kHeard) _restarts = 0;
        if ([now.context isEqualToString:before.context]) [self left:before.song at:position];
        if ([_set.songs containsObject:before.song]) {
            if (SGPlayCounts(position, before.duration)) [_skipped removeObject:before.song];
            else if (!_unheard && !now.undone) [_skipped addObject:before.song];
        }
        if (now.undone) [_skipped removeObject:now.song];
    }
    // The listener chose another song while the DJ was to take over from Autoplay's first one.
    if (!now.mine && _start.over && ![now.song isEqualToString:_start.over]) {
        if (!_start.sent) {   // or Spotify can still begin the DJ's session
            [self giveBack];
            _start = nil;
        }
        [self endLead];
    }
    if (now.mine) {
        [self prepares:NO];
        SGDJStart *start = _start.told && now.plays && ![now.context isEqualToString:_start.context] ? _start : nil;
        if ([start.set.songs containsObject:now.song]) [self begins:start.set first:!start.itself again:start.again];
        else if (_start.told && [_next.songs containsObject:now.song]) ;   // the set before it ended while the player was told to go back
        else if (_added && [_next.songs containsObject:now.song]) [self begins:_next first:NO again:NO];
        else if ([_next.songs containsObject:now.song]) [self forget];   // the listener played it meanwhile
        else if (!before.mine && !_start) [self settle];                 // back after a launch or an album
        if (!_set && !_start) _set = self.known;
    } else if (!_start) {
        if (changed || !_prepares) {
            [self prepares:NO];
            [self forget];   // something else plays
        }
        _ends = NO;
        [self endSearch];
        _set = _due = nil;
    }
    if (!changed && !_talk && !_lead && now.position < _leftOut - kLate) _leftOut = 0;   // the listener went back to its intro
    if (changed) _returns = now.undone;
    if (changed && now.undone) _jump = now.from >= kShortJump ? now.from : 0;
    else if (changed && now.mine && _studio.startsLate) _jump = [self startOf:now.song];
    [self keeps];
    [self speak];
    if (changed && _ends && _stays) [self end:YES];   // Spotify refused before, or it was not known which set plays
    [self look];
}

- (void)begins:(SGDJSet *)set first:(BOOL)first again:(BOOL)again {
    _stays = NO;
    if (set == _next) {
        _next = nil;
        _added = _replaces = NO;
    }
    _start = nil;
    if (_hush) [self endLead];
    _talk.waits = NO;   // for another set
    _acknowledges = !first && [self changesTo:set asked:NO];
    if (again) {
        NSUInteger at = [_sets indexOfObjectIdenticalTo:set];
        if (at != NSNotFound) [_sets removeObjectsInRange:NSMakeRange(at + 1, _sets.count - at - 1)];
        _added = NO;   // the set that is ready went with the queue of the session before
    } else {
        [_sets addObject:set];
        if (_sets.count > SGDJKeptSets) [_sets removeObjectAtIndex:0];
        _quiet = set.quiet ? _quiet + 1 : 0;
    }
    _set = set;
    if (first) {   // asked for
        _stuck = NO;
        if (_still) [self waits];
    }
    [_studio began:set again:again sets:self.sets];
    _skipped = [NSMutableSet set];
    _due = [_now.song isEqualToString:set.songs[0]] && !set.quiet ? set : nil;
    _first = first;
    _heardAt = 0;
    if (_due && set.hurry) set.hurry();
    if (_due) [_studio after:kLatestStart + 0.5 do:^{ [self speak]; }];   // the log says when it came too late
    [self settle];
}

- (void)settle {
    _began = _studio.clock;
    [_studio after:kSettled do:^{ [self look]; }];
}

#pragma mark - The lead

- (BOOL)wasAway { return !(_now.mine && _now.plays && !_now.paused) && (!_played || _studio.clock - _played > kWhile); }

// Whether `next` is told as something else than the set that plays. That one was left, as the listener `asked` for another set, or
// skipped for the most part: one or two of five songs are skipped in any set. Not twice in a row, and not when the next set has the same songs, or
// is the radio that was made from them. Nor is a request judged by its skips: those play something else that fits it.
- (BOOL)changesTo:(SGDJSet *)next asked:(BOOL)asked {
    if (!_set || _set.acknowledged || _set.tasters || next.tasters) return NO;
    if (!asked && (_set.asked || next.asked || _skipped.count * 2 <= _set.songs.count)) return NO;
    return ![next.source.uri isEqualToString:_set.source.uri] && ![next.source.from isEqualToString:_set.source.uri];
}

- (BOOL)say:(SGDJLead)lead over:(BOOL)over {
    SGDJClip *clip = _studio.silence ? nil : [_studio lead:lead];
    if (!clip) return NO;
    [_studio log:[NSString stringWithFormat:@"a lead of %.1f s is said", clip.length]];
    if (over && _talk.alone && !_jumps && _studio.said >= 0) {   // the song ran silently, and sounds under the lead
        if (_jump) _leftOut = _talk.back;
        _jump = 0;
        [_studio seek:_talk.back];
    }
    _talk = nil;
    _jumps = NO;
    _due = nil;
    _lead = clip;
    _hush = NO;
    _over = over;
    _leadAt = _studio.clock;
    [_studio say:clip alone:!over];
    return YES;
}

- (void)endLead {
    if (!_lead) return;
    _lead = nil;
    _hush = NO;
    [_studio say:nil alone:NO];
}

- (void)hear { if (_now.plays && !_now.paused) [self say:SGDJLeadRequest over:YES]; }

#pragma mark - A long intro

- (double)heard:(double)position { return MAX(0, position - _leftOut); }

// Where the song that begins is to start. The introduction of a set that follows by itself is said over the last bars before the singing.
- (double)startOf:(NSString *)song {
    double late = _set.late[song].doubleValue;
    if (!late || _now.queued) return 0;
    BOOL introduced = _due && !_first;
    double start = late - MAX(SGDJBeforeSinging, introduced ? _due.clip.length * _studio.speed + 1 : 0);
    if ([song isEqualToString:_set.songs[0]] && _set.singing >= 0 && _set.singing < start) return 0;   // its timed lyrics know of an earlier line
    return start >= kShortJump ? start : 0;
}

- (SGDJClip *)silence:(double)seconds { return [SGDJClip clip:[NSMutableData dataWithLength:(NSUInteger)(seconds * kSilenceRate) * sizeof(float)] rate:kSilenceRate]; }

// The song goes there in a moment of silence, which begins only when this phone is the one that sounds.
- (void)jump {
    if (!_jump || _talk || _lead || !_now.plays || _now.paused) return;
    double to = _jump;
    _jump = 0;
    if (!_studio.startsLate && !_returns) return;
    NSString *why = _studio.taken;
    if (why || _now.position > kAtStart) {
        [_studio log:[_returns ? @"a song that is back plays from its start, " : @"a long intro is played, " stringByAppendingString:why ?: @"as the song began a while ago"]];
        return;
    }
    SGDJClip *silence = [self silence:kSilence];
    _talk = [[SGDJTalk alloc] initWithSong:_now.song length:silence.length alone:YES position:_now.position now:_studio.clock];
    _talk.back = to;
    _jumps = YES;
    [_studio say:silence alone:YES];
}

#pragma mark - The introduction

- (void)position:(SGDJNow *)now {
    if (_lead && !_start.told && (_studio.said >= _lead.length + (_over ? 0 : kHolds) || _studio.clock - _leadAt > _lead.length + kStarts)) {
        [self endLead];
        [self go];
    }
    if (![now.song isEqualToString:_now.song]) return;
    _now = now;
    [self speak];
}

- (void)leaveOut:(NSString *)why {
    [_studio log:[@"a set is not announced, " stringByAppendingString:why]];
    _due = nil;
    [self jump];
}

// Says what is due when its song plays: over the first bars of a set that follows by itself when it ends before the singing
// starts, else before the song.
- (void)speak {
    if (_talk) [self talk];
    if (!(_first && _due)) [self jump];
    if (_talk || !_due || !_now.plays || _now.paused || ![_now.song isEqualToString:_due.songs[0]]) return;
    if (_lead) {
        // The song is silent under it, and what is said next comes when it is over.
        SGDJClip *lead = _lead;
        _lead = nil;
        if (_studio.said < lead.length + kHolds) {
            if (_studio.said < 0) [_studio say:lead alone:YES];   // nothing played on this phone until now
            _talk = [[SGDJTalk alloc] initWithSong:_now.song length:lead.length alone:YES position:_now.position now:_studio.clock];
            _talk.waits = YES;
            if (_jump) _talk.back = _jump;
            return;
        }
        [_studio say:nil alone:NO];
    }
    if (!_heardAt) _heardAt = _studio.clock;
    BOOL late = _studio.clock - _heardAt > kLatestStart;
    NSString *why = _studio.silence;
    if (why) { [self leaveOut:why]; return; }
    // The song of a set that was asked for has waited already, and never starts before the voice.
    if (!_due.recorded && !_first && !late) return;
    if (late || !_due.recorded) { [self leaveOut:@"its introduction came too late"]; return; }
    if (!_due.clip) { [self leaveOut:@"it could not be made"]; return; }
    SGDJClip *clip = _due.clip, *change = _acknowledges ? [_studio lead:SGDJLeadChange] : nil;
    if (change) {
        clip = [change then:clip];
        _due.acknowledged = YES;
    }
    [self introduce:clip back:-1];
}

- (void)introduce:(SGDJClip *)clip back:(double)back {
    // Where nothing but the rest of a long intro is heard, that is the song's beginning.
    double singing = _due.singing < 0 && _leftOut ? _due.late[_now.song].doubleValue : _due.singing;
    if (_leftOut) singing = MAX(0, singing - _leftOut);
    BOOL alone = _first || !SGDJFitsIntro(clip.length, _now.position - _leftOut, singing, _studio.speed);
    [_studio log:[NSString stringWithFormat:@"the introduction is said %@ at %.1f s, singing from %.1f s", alone ? @"before the song" : @"over the song", _now.position, _due.singing]];
    _talk = [[SGDJTalk alloc] initWithSong:_now.song length:clip.length alone:alone position:_now.position now:_studio.clock];
    if (back >= 0) _talk.back = back;
    if (_jump) _talk.back = _jump;
    [_studio say:clip alone:alone];
    _due = nil;
}

- (void)talk {
    SGDJTalkStep step = [_talk song:_now.song plays:_now.plays && !_now.paused position:_now.position reported:_now.reported said:_studio.said now:_studio.clock];
    if (step & SGDJTalkMore && _due.recorded) {
        if (_due.clip) { [self introduce:_due.clip back:_talk.back]; return; }
        _talk.waits = NO;
    }
    if (step & (SGDJTalkRewind | SGDJTalkStop) && _talk.waits) [self leaveOut:@"its introduction came too late"];
    if (step & SGDJTalkRewind) {
        if (_jumps || _jump) _leftOut = _talk.back;
        _jump = 0;
        [_studio seek:_talk.back];
    }
    if (step & SGDJTalkStop) [self endTalk:_talk.outcome];
}

- (void)endTalk:(NSString *)outcome {
    if (!_talk) return;
    if (_now.position < _leftOut - kLate) _leftOut = 0;   // it was not moved
    SGDJTalk *talk = _talk;
    BOOL jumps = _jumps;
    _talk = nil;
    _jumps = NO;
    [_studio say:nil alone:NO];
    if (jumps) [_studio log:[NSString stringWithFormat:@"%@, at %.1f s%@", _returns ? @"a song goes on where it was left" : @"a song starts near the singing", _now.position, outcome ? [@", " stringByAppendingString:outcome] : @""]];
    else if (outcome) [_studio log:[NSString stringWithFormat:@"the introduction ends after %.1f s, %@", _studio.said, outcome]];
    else if (talk.alone) [_studio log:[NSString stringWithFormat:@"the song starts at %.1f s after the introduction", _now.position]];
}

@end
