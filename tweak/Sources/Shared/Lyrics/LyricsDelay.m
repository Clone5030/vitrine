// The Lyrics page's General delay, and one of its own for an audio output (Lyrics.h). Which output plays is AutoEq.m's, told of
// every route change off the audio session's thread.
#import <os/lock.h>
#import "Core/SGCore.h"
#import "Lyrics.h"
#import "Shared/AudioEffects/AudioEffectsPresets.h"

static const NSUInteger kKeptOutputs = 20;
// The own delay of the output playing, negative when it has none, kept as lyrics are timed from any thread and each frame.
static os_unfair_lock sg_ownLock = OS_UNFAIR_LOCK_INIT;
static NSInteger sg_ownMs = -1;

NSInteger SGLyricsOutputDelayMs(void) {
    os_unfair_lock_lock(&sg_ownLock);
    NSInteger ms = sg_ownMs;
    os_unfair_lock_unlock(&sg_ownLock);
    return ms;
}

NSInteger SGLyricsDelayMs(void) {
    NSInteger own = SGLyricsOutputDelayMs();
    return own >= 0 ? own : SGInt(SGKeyLyricsDelay, 0);
}

static BOOL setOwn(NSInteger ms) {
    os_unfair_lock_lock(&sg_ownLock);
    BOOL moved = ms != sg_ownMs;
    sg_ownMs = ms;
    os_unfair_lock_unlock(&sg_ownLock);
    return moved;
}

void SGLyricsDelayMoved(void) {
    [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsDelayDidChangeNotification object:nil];
}

void SGLyricsSetOutputDelayMs(NSInteger ms) {
    NSString *output = SGAutoEqOutputUID();
    // Before the write, whose observers compare the delay.
    if (!output || !setOwn(ms)) return;
    SGKeepFor(SGKeyLyricsOutputDelays, output, ms >= 0 ? @{@"name": SGAutoEqOutputName(), @"ms": @(ms)} : nil, kKeptOutputs);
    SGLyricsDelayMoved();
}

__attribute__((constructor)) static void followOutput(void) {
    // Posted on the main thread.
    [NSNotificationCenter.defaultCenter addObserverForName:SGAutoEqOutputsChangedNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *note) {
        NSString *output = SGAutoEqOutputUID();
        id ms = output ? SGKeptFor(SGKeyLyricsOutputDelays, output)[@"ms"] : nil;
        if (setOwn([ms isKindOfClass:NSNumber.class] ? [ms integerValue] : -1)) SGLyricsDelayMoved();
    }];
}
