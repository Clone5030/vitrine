// Between the audio effects' settings (AudioEffectsSettings.m) and their engine (AudioEffects.x), inside
// Shared/AudioEffects.
#import <Foundation/Foundation.h>

// The switches of the effects, in the order they are set when everything is. Each is the prefix of its effect's keys.
NSArray<NSString *> *SGDSPEffectSwitches(void);

// The effect a key belongs to, named by its switch key. The master switch and output control's keys
// belong to SGKeyDSP.
NSString *SGDSPEffectOf(NSString *key);

// Re-reads the effect's keys into the engine off the main thread, a burst of calls (a slider being dragged)
// coming down to the last. SGKeyDSP starts the engine when Spotify's output has started, or bypasses it;
// SGKeyDSPBalance sets only the balance, on an engine already made.
// Main thread.
void SGDSPApply(NSString *effect);
