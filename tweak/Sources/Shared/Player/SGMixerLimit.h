// Lets Spotify's 1.2x limit on its mixer follow the playback speed (SGMixerLimit.m).
#import <Foundation/Foundation.h>

// Rebinds Spotify's import of std::chrono::steady_clock::now, or on a jailbreak hooks it inline. Call once,
// from a %ctor. NO when neither worked; the limit then stays at 1.2x.
BOOL SGMixerLimitInstall(void);
// Main thread. The bucket's clock runs max(1, speed) times as fast from now on.
void SGMixerLimitSetSpeed(float speed);
