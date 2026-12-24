#import "SGDJOrder.h"
#import <math.h>

enum { kMost = 12 };

// ExtensionDescriptorData: field 1 for each word, with the word, its weight as a float and what kind of word it is.
NSDictionary<NSString *, NSNumber *> *SGDJWordsIn(NSArray<SGPBField *> *message) {
    NSMutableDictionary<NSString *, NSNumber *> *words = [NSMutableDictionary dictionary];
    for (SGPBField *field in message) {
        if (field.number != 1) continue;
        NSArray<SGPBField *> *one = SGPBParse(field.payload);
        NSString *word = SGPBText(SGPBFirst(one, 1));
        NSData *data = SGPBFirst(one, 2).payload;
        float weight = 0;
        if (data.length == sizeof weight) memcpy(&weight, data.bytes, sizeof weight);
        if (word && weight > 0 && isfinite(weight)) words[word] = @(weight);
    }
    return words;
}

// The genre of a word; nil for "calm", and for "children's music", which Spotify says of many a hit.
static NSString *genreIn(NSString *word, NSSet<NSString *> *of) {
    // The first that fits: "trap latino" is Latin, "indie rock" Indie and "pop rap" Hip-Hop.
    static NSString *const kGenres[][2] = {
        {@"Latin", @"\\b(latin\\w*|reggaeton|corridos?|urbano)\\b"}, {@"K-Pop", @"^k-pop\\b"}, {@"Metal", @"metal"}, {@"Hip-Hop", @"\\b(hip hop|rap|trap|drill|grime)\\b"}, {@"R&B", @"\\br&b"},
        {@"Country", @"\\bcountry\\b"}, {@"Indie", @"\\bindie\\b"}, {@"Folk", @"\\bfolk\\b"}, {@"Punk", @"\\bpunk\\b"}, {@"Jazz", @"\\bjazz\\b"}, {@"Blues", @"\\bblues\\b"}, {@"Reggae", @"\\breggae\\b"},
        {@"Soul", @"\\bsoul$"}, {@"Classical", @"^classical\\b"}, {@"Rock", @"\\brock\\b"}, {@"Dance", @"^(dance|edm|electronic|techno|trance)$|\\bhouse$"}, {@"Pop", @"(?<!-)\\bpop$|^electropop$"},
    };
    for (size_t i = 0; i < sizeof kGenres / sizeof kGenres[0]; i++) if ((!of || [of containsObject:kGenres[i][0]]) && [word rangeOfString:kGenres[i][1] options:NSRegularExpressionSearch].location != NSNotFound) return kGenres[i][0];
    return nil;
}

NSString *SGDJGenreOf(NSDictionary<NSString *, NSNumber *> *words, NSSet<NSString *> *of) {
    NSString *genre;
    for (NSString *word in [words keysSortedByValueUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) { return [b compare:a]; }]) if ((genre = genreIn(word, of))) break;
    return genre;
}

// What it costs to go from one song to the next, `way` 1 for a set that gets livelier and -1 for one that gets calmer. The tempo comes first:
// its step is in twelfths of an octave, so 80 and 160 are one tempo and 6 is the largest, and nobody hears half a one. The words are next, for
// a step the wrong way only. The key decides between orders that are alike else.
static double cost(SGDJSound *a, SGDJSound *b, int way) {
    double octaves = fabs(log2(a.tempo / b.tempo));
    octaves = fabs(octaves - round(octaves));
    double steps = MAX(0, 12 * octaves - 0.5) + 1.5 * MAX(0, way * (a.lively - b.lively));
    if (a.key < 0 || b.key < 0) return steps + 0.05 * 3;
    NSInteger fifths = labs(a.key - b.key);
    return steps + 0.05 * MIN(fifths, 12 - fifths);
}

// The cheapest order of `sounds` into `order`, from the first one when it `stays`. Of two that cost the same, the one that starts with the earlier.
static double best(NSArray<SGDJSound *> *sounds, BOOL stays, int way, int *order) {
    int count = (int)sounds.count, all = (1 << count) - 1;
    double between[kMost][kMost];
    for (int a = 0; a < count; a++) for (int b = 0; b < count; b++) between[a][b] = cost(sounds[a], sounds[b], way);
    // The cheapest way through the songs of a set of bits that starts with one of them, and which comes after it.
    NSMutableData *costs = [NSMutableData dataWithLength:(all + 1) * kMost * sizeof(double)], *nexts = [NSMutableData dataWithLength:(all + 1) * kMost];
    double (*least)[kMost] = costs.mutableBytes;
    int8_t (*next)[kMost] = nexts.mutableBytes;
    for (int set = 1; set <= all; set++) for (int a = 0; a < count; a++) {
        int rest = set & ~(1 << a);
        if (rest == set || !rest) continue;
        least[set][a] = INFINITY;
        for (int b = 0; b < count; b++) if (rest & 1 << b && between[a][b] + least[rest][b] < least[set][a] - 1e-9) {
            least[set][a] = between[a][b] + least[rest][b];
            next[set][a] = (int8_t)b;
        }
    }
    int from = 0;
    for (int a = 1; !stays && a < count; a++) if (least[all][a] < least[all][from] - 1e-9) from = a;
    double total = least[all][from];
    for (int i = 0, set = all; i < count; i++) {
        order[i] = from;
        int after = next[set][from];
        set &= ~(1 << from);
        from = after;
    }
    return total;
}

NSArray<NSString *> *SGDJInOrder(NSArray<NSString *> *songs, NSDictionary<NSString *, SGDJSound *> *sounds, BOOL stays) {
    NSMutableIndexSet *places = [NSMutableIndexSet indexSet];
    [songs enumerateObjectsUsingBlock:^(NSString *song, NSUInteger i, BOOL *stop) { if (sounds[song].tempo > 0) [places addIndex:i]; }];
    if (places.count < 3 || places.count > kMost) return songs;
    NSArray<NSString *> *known = [songs objectsAtIndexes:places];
    NSArray<SGDJSound *> *of = [sounds objectsForKeys:known notFoundMarker:SGDJSound.new];
    BOOL first = stays && places.firstIndex == 0;
    int up[kMost], down[kMost];
    double livelier = best(of, first, 1, up), calmer = best(of, first, -1, down);
    // Without a first song that stays, both ways cost the same, one being the other from its end.
    int *order = fabs(livelier - calmer) > 1e-9 ? (livelier < calmer ? up : down) : up[0] <= down[0] ? up : down;
    NSMutableArray<NSString *> *ordered = [NSMutableArray array];
    for (NSUInteger i = 0; i < known.count; i++) [ordered addObject:known[order[i]]];
    NSMutableArray<NSString *> *all = [songs mutableCopy];
    [all replaceObjectsAtIndexes:places withObjects:ordered];
    return all;
}

NSString *const SGDJTraitPrefix = @"sound:";

// The weight of these words together.
static double said(NSDictionary<NSString *, NSNumber *> *words, NSArray<NSString *> *some) {
    double sum = 0;
    for (NSString *word in some) sum += words[word].doubleValue;
    return sum;
}

@implementation SGDJSound {
    NSDictionary<NSString *, NSNumber *> *_words;
}
- (instancetype)init {
    if ((self = [super init])) _key = -1;
    return self;
}
- (void)read:(NSArray<SGPBField *> *)message kind:(uint64_t)kind {
    if (kind == SGDJMetadataTempo) {
        // AudioAttributes: the tempo as a double, and the key with its place on the wheel DJs use, "12B" for E major and "12A" for its relative minor.
        NSData *tempo = SGPBFirst(message, 1).payload;
        double beats = 0;
        if (tempo.length == sizeof beats) memcpy(&beats, tempo.bytes, sizeof beats);
        _tempo = isfinite(beats) && beats > 0 ? beats : 0;
        NSInteger place = SGPBText(SGPBFirst(SGPBParse(SGPBFirst(SGPBParse(SGPBFirst(message, 2).payload), 3).payload), 1)).integerValue;
        _key = place >= 1 && place <= 12 ? place - 1 : -1;
        return;
    }
    _words = SGDJWordsIn(message);
    double up = said(_words, @[@"energetic", @"upbeat", @"pump up", @"fast", @"party", @"hype", @"dance", @"club", @"intense", @"aggressive"]),
           down = said(_words, @[@"calm", @"chill", @"soft", @"slow", @"quiet", @"mellow", @"peaceful", @"soothing", @"relaxing", @"tranquil", @"gentle", @"sleep"]);
    _lively = up + down > 0 ? (up - down) / (up + down) : 0;
}

- (NSArray<NSString *> *)traits {
    NSMutableArray<NSString *> *traits = [NSMutableArray array];
    NSString *genre = SGDJGenreOf(_words, nil);
    if (genre) [traits addObject:genre];
    if (fabs(_lively) >= 0.5) [traits addObject:_lively > 0 ? @"energetic" : @"calm"];
    // One feeling, the heaviest. Spotify gives no word under about 0.45.
    NSString *feeling;
    double most = 0;
    for (NSString *one in @[@"happy", @"sad", @"dark", @"romantic"]) if ([_words[one] doubleValue] > most) {
        feeling = one;
        most = _words[one].doubleValue;
    }
    if (feeling) [traits addObject:feeling];
    // 80 beats a minute can be 160: the word tells which. Without one, only a tempo that is neither slow nor fast both ways is told.
    double pace = [_words[@"fast"] doubleValue] - [_words[@"slow"] doubleValue], beats = _tempo;
    while (beats >= 140) beats /= 2;
    while (beats > 0 && beats < 70) beats *= 2;
    if (pace) [traits addObject:pace > 0 ? @"fast" : @"slow"];
    else if (beats >= 90 && beats < 125) [traits addObject:@"medium"];
    for (NSUInteger i = 0; i < traits.count; i++) traits[i] = [SGDJTraitPrefix stringByAppendingString:traits[i]];
    return traits;
}
@end
