#import "SGDJSinging.h"

enum { kRate = 1, kHop = 4, kVoice = 5 };                         // samples a second, samples for each value, and the values from 0 to 100
enum { kSings = 50, kFaint = 20 };
static const double kLongIntro = 15, kLatest = 60, kPart = 0.4;   // seconds, and the part of the song by which it has to sing

double SGDJLateSinging(NSArray<SGPBField *> *voice) {
    NSData *values = SGPBFirst(voice, kVoice).payload;
    SGPBField *rate = SGPBFirst(voice, kRate);
    uint64_t hop = SGPBFirst(voice, kHop).varint;
    if (rate.wire != 5 || rate.payload.length != 4 || !hop) return 0;
    float samples;
    memcpy(&samples, rate.payload.bytes, sizeof samples);
    double second = samples / hop;
    if (!(second > 10 && second < 1000)) return 0;
    const uint8_t *heard = values.bytes;
    NSUInteger count = values.length, half = (NSUInteger)(second / 2), ten = (NSUInteger)(10 * second);
    for (NSUInteger i = 0; i < count; i++) if (heard[i] > 100) return 0;   // a longer number, which is not one of these
    // The first half a second that is mostly sung.
    NSUInteger at = 0, sung = 0;
    for (NSUInteger i = 0; i < MIN(half, count); i++) sung += heard[i] >= kSings;
    while (at + half < count && !(heard[at] >= kSings && sung * 5 > half * 3)) {
        sung += (heard[at + half] >= kSings) - (heard[at] >= kSings);
        at++;
    }
    if (at + ten >= count || at < kLongIntro * second || at > kLatest * second || at > kPart * count) return 0;
    // And it goes on: a shout in a long intro is not the song's singing.
    sung = 0;
    for (NSUInteger i = at; i < at + ten; i++) sung += heard[i] >= kSings;
    if (sung * 5 < ten * 2) return 0;
    // Nothing for a tenth of a second in what is left out.
    NSUInteger faint = 0;
    for (NSUInteger i = 0; i < at - (NSUInteger)(SGDJBeforeSinging * second); i++) {
        faint = heard[i] >= kFaint ? faint + 1 : 0;
        if (faint >= second / 10) return 0;
    }
    return at / second;
}
