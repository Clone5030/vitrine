// The order inside a set (SGDJOrder.m), against every order there is.
#import <Foundation/Foundation.h>
#import "Shared/VitrineDJ/SGDJOrder.h"
#import "order.h"

static int failed;
#define CHECK(ok, ...) do { BOOL yes = (ok); printf(yes ? "ok    " : "FAIL  "); printf(__VA_ARGS__); printf("\n"); if (!yes) failed++; } while (0)

static SGDJSound *sound(double tempo, NSInteger key, double lively) {
    SGDJSound *one = [SGDJSound new];
    one.tempo = tempo; one.key = key; one.lively = lively;
    return one;
}

static double steps(NSArray<NSString *> *songs, NSDictionary<NSString *, SGDJSound *> *sounds) {
    double sum = 0;
    for (NSUInteger i = 1; i < songs.count; i++) {
        double octaves = log2(sounds[songs[i]].tempo / sounds[songs[i - 1]].tempo);
        sum += fabs(octaves - round(octaves));
    }
    return sum;
}

int DJOrderChecks(void) {
    printf("The order inside a set:\n");
    NSString *(^joined)(NSArray *) = ^(NSArray *songs) { return [songs componentsJoinedByString:@""]; };
    NSArray *five = @[@"a", @"b", @"c", @"d", @"e"];
    NSDictionary *tempos = @{@"a": sound(120, -1, 0), @"b": sound(90, -1, 0), @"c": sound(140, -1, 0), @"d": sound(100, -1, 0), @"e": sound(110, -1, 0)};
    CHECK([joined(SGDJInOrder(five, tempos, NO)) isEqual:@"caedb"] || [joined(SGDJInOrder(five, tempos, NO)) isEqual:@"bdeac"], "the tempo goes one way: %s", joined(SGDJInOrder(five, tempos, NO)).UTF8String);
    CHECK([SGDJInOrder(five, tempos, YES)[0] isEqual:@"a"], "a first song that stays is first");
    NSDictionary *halves = @{@"a": sound(80, -1, 0), @"b": sound(113, -1, 0), @"c": sound(160, -1, 0)};
    CHECK(([@[@"acb", @"cab", @"bac", @"bca"] containsObject:joined(SGDJInOrder(@[@"a", @"b", @"c"], halves, NO))]), "80 and 160 are neighbors");
    NSDictionary *moods = @{@"a": sound(100, -1, 0.8), @"b": sound(100, -1, -0.5), @"c": sound(101, -1, 0.2), @"d": sound(100, -1, 1)};
    CHECK(([joined(SGDJInOrder(@[@"a", @"b", @"c", @"d"], moods, NO)) isEqual:@"bcad"]), "at one tempo it goes from calm to lively, or back: %s", joined(SGDJInOrder(@[@"a", @"b", @"c", @"d"], moods, NO)).UTF8String);
    CHECK(([joined(SGDJInOrder(@[@"d", @"b", @"c", @"a"], moods, YES)) isEqual:@"dacb"]), "and down from a lively song that stays first");
    NSDictionary *keys = @{@"a": sound(100, 0, 0), @"b": sound(100, 6, 0), @"c": sound(100, 1, 0), @"d": sound(100, 5, 0)};
    CHECK(([joined(SGDJInOrder(@[@"a", @"b", @"c", @"d"], keys, NO)) isEqual:@"acdb"]), "the key decides when nothing else does");
    NSMutableDictionary *some = [tempos mutableCopy];
    some[@"b"] = nil;
    some[@"d"] = sound(0, 3, 1);
    NSArray *left = SGDJInOrder(five, some, NO);
    CHECK([left[1] isEqual:@"b"] && [left[3] isEqual:@"d"] && [joined(left) isEqual:@"cbade"], "a song of which too little is known keeps its place: %s", joined(left).UTF8String);
    CHECK([SGDJInOrder(five, nil, NO) isEqual:five] && [SGDJInOrder(@[], nil, YES) isEqual:@[]], "and without an answer all do");

    // What Spotify's metadata says, in its own bytes.
    double beats = 138.99940490722656;
    float weights[] = {0.75f, 0.25f, 0.9f};
    NSArray<NSString *> *words = @[@"energetic", @"calm", @"pop"];
    NSMutableArray *message = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        SGPBField *weight = [SGPBField new];
        weight.number = 2; weight.wire = 5; weight.payload = [NSData dataWithBytes:&weights[i] length:4];
        [message addObject:SGPBBytes(1, SGPBSerialize(@[SGPBString(1, words[i]), weight]))];
    }
    SGPBField *tempo = [SGPBField new];
    tempo.number = 1; tempo.wire = 1; tempo.payload = [NSData dataWithBytes:&beats length:8];
    NSArray *tune = @[tempo, SGPBBytes(2, SGPBSerialize(@[SGPBString(1, @"E"), SGPBVarint(2, 2), SGPBBytes(3, SGPBSerialize(@[SGPBString(1, @"12B"), SGPBString(2, @"#04ebeb")]))]))];
    SGDJSound *read = [SGDJSound new];
    [read read:SGPBParse(SGPBSerialize(tune)) kind:SGDJMetadataTempo];
    [read read:SGPBParse(SGPBSerialize(message)) kind:SGDJMetadataWords];
    CHECK(fabs(read.tempo - 139) < 0.01 && read.key == 11 && fabs(read.lively - 0.5) < 0.001, "tempo, key and words are read: %.1f, %ld, %.2f", read.tempo, (long)read.key, read.lively);
    NSArray<NSString *> *(^traits)(double, NSDictionary<NSString *, NSNumber *> *) = ^(double tempo_, NSDictionary<NSString *, NSNumber *> *said) {
        NSMutableArray *fields = [NSMutableArray array];
        for (NSString *word in said) {
            float value = said[word].floatValue;
            SGPBField *weight = [SGPBField new];
            weight.number = 2; weight.wire = 5; weight.payload = [NSData dataWithBytes:&value length:4];
            [fields addObject:SGPBBytes(1, SGPBSerialize(@[SGPBString(1, word), weight]))];
        }
        SGDJSound *one = [SGDJSound new];
        one.tempo = tempo_;
        [one read:SGPBParse(SGPBSerialize(fields)) kind:SGDJMetadataWords];
        return one.traits;
    };
    NSArray *ballad = @[@"sound:Rock", @"sound:calm", @"sound:sad", @"sound:slow"];
    NSDictionary *words_ = @{@"children's music": @0.9, @"alternative rock": @0.8, @"pop": @0.6, @"calm": @0.7, @"sad": @0.7, @"happy": @0.5, @"slow": @0.6, @"fast": @0.2};
    CHECK([traits(156, words_) isEqual:ballad] && [traits(78, words_) isEqual:ballad], "a song has a genre, a mood, a feeling and a pace, the same at half the tempo: %s", [traits(156, words_) componentsJoinedByString:@" "].UTF8String);
    CHECK([traits(105, @{@"children's music": @1}) isEqual:@[@"sound:medium"]] && [traits(210, @{}) isEqual:@[@"sound:medium"]] && ![traits(80, @{}) count] && ![traits(0, @{}) count], "without words only a medium tempo is told");
    CHECK([traits(105, @{@"upbeat": @0.6, @"chill": @0.5}) isEqual:@[@"sound:medium"]], "and what is both calm and lively is neither");
    SGDJSound *none = [SGDJSound new];
    [none read:@[] kind:SGDJMetadataTempo];
    [none read:@[] kind:SGDJMetadataWords];
    CHECK(none.tempo == 0 && none.key == -1 && none.lively == 0, "and an empty answer says nothing");

    // Any set comes back whole, with its first song when it stays, and never with larger steps than it had.
    srand48(7);
    BOOL whole = YES, first = YES;
    double before = 0, after = 0, longest = 0;
    for (int round = 0; round < 400; round++) {
        int count = round % 10 == 0 ? 12 : 4 + (int)(drand48() * 4);
        NSMutableArray *songs = [NSMutableArray array];
        NSMutableDictionary *sounds = [NSMutableDictionary dictionary];
        for (int i = 0; i < count; i++) {
            [songs addObject:@(i).stringValue];
            sounds[songs[i]] = sound(65 + 110 * drand48(), (NSInteger)(drand48() * 13) - 1, 2 * drand48() - 1);
        }
        NSTimeInterval start = NSProcessInfo.processInfo.systemUptime;
        NSArray *order = SGDJInOrder(songs, sounds, round % 2);
        longest = MAX(longest, NSProcessInfo.processInfo.systemUptime - start);
        whole &= order.count == songs.count && [[NSSet setWithArray:order] isEqual:[NSSet setWithArray:songs]];
        if (round % 2) first &= [order[0] isEqual:songs[0]];
        before += steps(songs, sounds);
        after += steps(order, sounds);
    }
    CHECK(whole, "no song is lost or comes twice");
    CHECK(first, "the first song stays when it has to");
    CHECK(after < before / 2, "the steps in tempo are less than half as large (%.0f %%)", 100 * after / before);
    printf("      twelve songs take %.1f ms at most here\n", longest * 1000);
    return failed;
}
