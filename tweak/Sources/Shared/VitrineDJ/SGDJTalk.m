#import "SGDJTalk.h"

static const double kLatestEnd = 15;    // seconds into the song by which a sentence over it must be over
static const double kLongestBlind = 5;  // the longest one over a song where nothing says when the singing starts
static const double kFromStart = 3;     // a song this far in goes back to its start; one that AutoMix began later goes back there
static const double kNoSound = 6;       // the output has played nothing of it: another device plays, or the song does not load
static const double kStuck = 1.5;       // the output stopped in the middle of it
static const double kJump = 2;          // further ahead than the time that passed: the listener moved the song
static const double kSettles = 0.5;     // from the change to the song, until a report of another song counts
static const double kLands = 1.5;       // the longest wait for the song to be back at its start
static const double kMore = 1.5;        // seconds of silence between two sentences: a short pause, and under the 2 s that the output holds it

BOOL SGDJFitsIntro(double length, double position, double singing, double speed) {
    double over = position + length * speed;
    return over <= kLatestEnd && (singing < 0 ? length < kLongestBlind : over <= singing);
}

@implementation SGDJTalk {
    NSString *_song;
    double _length, _began, _said, _saidAt, _position, _positionAt, _rewound;
}

- (instancetype)initWithSong:(NSString *)song length:(double)length alone:(BOOL)alone position:(double)position now:(double)now {
    if (!(self = [super init])) return nil;
    _song = [song copy];
    _length = length;
    _alone = alone;
    _back = position < kFromStart ? 0 : position;
    _began = _saidAt = _positionAt = now;
    _position = position;
    _said = -1;
    return self;
}

- (SGDJTalkStep)over:(NSString *)outcome step:(SGDJTalkStep)step {
    _outcome = outcome;
    return SGDJTalkStop | step;
}

- (SGDJTalkStep)song:(NSString *)song plays:(BOOL)plays position:(double)position reported:(double)reported said:(double)said now:(double)now {
    // The player can report the song before once more right after the change.
    if (![song isEqualToString:_song]) return now - _began < kSettles ? SGDJTalkGoesOn : [self over:said < _length ? @"another song plays" : nil step:0];
    if (_rewound) {
        if (!plays || (reported >= _rewound && position < _back + kLands)) return [self over:nil step:0];
        return now - _rewound < kLands ? SGDJTalkGoesOn : [self over:@"the song did not go back to its start" step:0];
    }
    // Without a word said nothing was heard of the song, which may be another device's and is left alone.
    if (!plays) return [self over:@"the song was paused" step:_alone && said >= 0 ? SGDJTalkRewind : 0];
    BOOL jumped = position - _position > now - _positionAt + kJump;
    _position = position;
    _positionAt = now;
    if (jumped) return [self over:@"the listener moved the song" step:0];
    if (said >= _length && !(_waits && said < _length + kMore)) {
        if (!_alone) return [self over:nil step:0];
        _rewound = now;
        return SGDJTalkRewind;
    }
    if (said < 0) return now - _began < kNoSound ? SGDJTalkGoesOn : [self over:@"no sound on this phone" step:0];
    if (said > _said) _saidAt = now;
    _said = said;
    return now - _saidAt < kStuck ? (said >= _length ? SGDJTalkMore : SGDJTalkGoesOn) : [self over:@"the sound of this phone stopped" step:0];
}

@end
