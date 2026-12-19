// A read-only probe for the bar's position value, in this file alone so it comes out by deleting the file.
// The last probe (build 97) patched Spotify's code and iOS killed the app for it (code-signing invalid
// page), so this one patches nothing and calls nothing of Spotify's. It only reads heap memory with
// vm_read_overwrite, which fails cleanly on a bad pointer.
//
// What it looks for: the number the bar shows. Spotify's own position value (what is heard plus the
// lead the karaoke model holds) is known to the mod as SGSingSourcePosition(state). Once a second the
// probe walks the live player object and every object reachable from it (pointers only, depth-limited,
// cycle-safe) and records any double within a second of that value. Candidates that advance with
// playback on the next pass are logged over telemetry with their path from the player, so the bar's
// value box can be named by address and owner. Reading the value changes nothing; a fix that writes
// the box is a data write, not a code patch, and stays an option after this names the box.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <mach/mach.h>
#import "Core/SGLog.h"
#import "Shared/Sing/Sing.h"
#import "Shared/Sing/SGSingTelemetry.h"
#import "Shared/Player/PlayerState.h"

// How deep and how wide the walk goes. Bounded so a pass stays cheap on a low-power phone.
enum {
    kMaxDepth = 6,
    kMaxObjects = 1500,
    kMaxWords = 48,          // 384 bytes scanned per object
    kMaxLogged = 24          // candidates reported per pass
};

static BOOL sgRead(uintptr_t address, void *buffer, size_t size) {
    if (address < 0x10000) return NO;
    vm_size_t got = 0;
    kern_return_t kr = vm_read_overwrite(mach_task_self(), (vm_address_t)address, (vm_size_t)size,
                                         (vm_address_t)buffer, &got);
    return kr == KERN_SUCCESS && got == size;
}

// A word counts as an object pointer when reading the word it points at works and that word reads as
// an aligned pointer too (the would-be isa). malloc is 16-aligned; no message is ever sent, so a
// wrong guess costs nothing.
static BOOL sgLooksLikeObject(uintptr_t word) {
    if ((word & 0xf) != 0) return NO;
    uintptr_t isa = 0;
    if (!sgRead(word, &isa, sizeof isa)) return NO;
    return isa >= 0x10000;
}

// A block: flags small, invoke a readable code pointer (top bits stripped, PAC tags live there).
static BOOL sgLooksLikeBlock(const uint64_t *words) {
    if (words[1] == 0 || words[1] >= 0x10000) return NO;
    uint32_t insn = 0;
    return sgRead((uintptr_t)(words[2] & 0x0000ffffffffffff), &insn, sizeof insn);
}

// One pass over the reachable graph, appending "path offset value" rows for doubles near expected.
static void sgScanFrom(id root, NSString *rootName, double expected, NSMutableArray<NSString *> *hits,
                       NSMutableArray<NSString *> *blocks) {
    if (!root || hits.count >= kMaxLogged) return;
    // The queue carries boxed pointers, never ids: a wrong guess at an object must not be sent
    // retain (array storage) or any other message.
    NSMapTable *visited = [NSMapTable strongToStrongObjectsMapTable];
    NSMutableArray<NSNumber *> *queue = [NSMutableArray arrayWithObject:@((uintptr_t)root)];
    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithObject:rootName];
    NSMutableArray<NSNumber *> *depths = [NSMutableArray arrayWithObject:@0];
    NSUInteger seen = 0;
    while (queue.count && seen < kMaxObjects && hits.count < kMaxLogged) {
        uintptr_t base = queue.firstObject.unsignedLongLongValue; [queue removeObjectAtIndex:0];
        NSString *path = paths.firstObject; [paths removeObjectAtIndex:0];
        NSUInteger depth = depths.firstObject.unsignedIntegerValue; [depths removeObjectAtIndex:0];
        if ([visited objectForKey:@(base)]) continue;
        [visited setObject:@YES forKey:@(base)];
        seen++;
        uint64_t words[kMaxWords] = {0};
        if (!sgRead(base, words, sizeof words)) continue;
        // Blocks name their body at [block+0x10]: log the head of anything shaped like a block, so
        // the delivery body's address falls out of the same pass.
        if (blocks.count < 8 && sgLooksLikeBlock(words)) {
            [blocks addObject:[NSString stringWithFormat:@"%s blockish at 0x%lx head %016llx %016llx %016llx",
                               path.UTF8String, (unsigned long)base,
                               (unsigned long long)words[0], (unsigned long long)words[1], (unsigned long long)words[2]]];
        }
        for (NSUInteger i = 1; i < kMaxWords; i++) {
            double value;
            memcpy(&value, &words[i], sizeof value);
            if (expected > 1.0 && fabs(value - expected) < 1.0) {
                [hits addObject:[NSString stringWithFormat:@"%@+0x%lx = %.3f", path,
                                 (unsigned long)(i * 8), value]];
                if (hits.count >= kMaxLogged) break;
            }
        }
        if (depth >= kMaxDepth) continue;
        for (NSUInteger i = 1; i < kMaxWords; i++) {
            uintptr_t word = (uintptr_t)words[i];
            if (sgLooksLikeObject(word) && ![visited objectForKey:@(word)]) {
                [queue addObject:@(word)];
                [paths addObject:[NSString stringWithFormat:@"%@+0x%lx>", path, (unsigned long)(i * 8)]];
                [depths addObject:@(depth + 1)];
            }
        }
    }
    if (blocks.count) {
        for (NSString *line in blocks) [hits addObject:line];
    }
}

// Two passes one second apart: a candidate stays only if its value moved with playback between them.
static void sgProbeTick(NSMutableDictionary<NSString *, NSNumber *> *previous, BOOL playing) {
    SPTPlayerState *state = SGPlayerState();
    id player = SGPlatformPlayerObject();
    if (!state || !player) return;
    double expected = SGSingSourcePosition(state);
    NSMutableArray<NSString *> *hits = [NSMutableArray array];
    NSMutableArray<NSString *> *blocks = [NSMutableArray array];
    sgScanFrom(player, @"player", expected, hits, blocks);
    NSMutableDictionary<NSString *, NSNumber *> *now = [NSMutableDictionary dictionary];
    for (NSString *hit in hits) {
        NSArray<NSString *> *parts = [hit componentsSeparatedByString:@" = "];
        if (parts.count == 2) now[parts[0]] = @([parts[1] doubleValue]);
    }
    NSMutableArray<NSString *> *survivors = [NSMutableArray array];
    [now enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSNumber *value, BOOL *stop) {
        NSNumber *before = previous[key];
        if (!before) return;
        double moved = value.doubleValue - before.doubleValue;
        if (!playing || (moved > 0.4 && moved < 1.6)) {
            [survivors addObject:[NSString stringWithFormat:@"%@->%.3f", key, value.doubleValue]];
        }
    }];
    [previous removeAllObjects];
    [previous addEntriesFromDictionary:now];
    if (survivors.count || blocks.count) {
        NSString *line = [NSString stringWithFormat:@"memprobe: pos %.2f, %lu of %lu live%@%@",
                          expected, (unsigned long)survivors.count, (unsigned long)now.count,
                          survivors.count ? @": " : @"", [survivors componentsJoinedByString:@", "]];
        SGSingTelemetryEvent(line);
        for (NSString *block in blocks) SGSingTelemetryEvent([@"memprobe " stringByAppendingString:block]);
    }
}

// The probe rides the mod's own telemetry switch: no player access beyond the one the mod already
// holds, no timers before the first state report, nothing patched and nothing written but its own
// dictionary.
__attribute__((constructor)) static void sgMemProbeInit(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __block NSMutableDictionary<NSString *, NSNumber *> *previous = [NSMutableDictionary dictionary];
        NSTimer *pollTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
            SPTPlayerState *state = SGPlayerState();
            sgProbeTick(previous, state && !state.isPaused);
        }];
        pollTimer.tolerance = 0.1 * 1.0;
    });
    SGLog(@"memprobe armed (read-only)");
}
