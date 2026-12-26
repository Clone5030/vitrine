// The song playing loaded again where it is, for a higher streaming quality picked on the chip (PlayerQualityMenu.x).
#import <Foundation/Foundation.h>

// Why the song playing cannot be played again now, for the log; nil when it can. Main thread.
NSString *SGRReplayBlocked(void);
// Shared/Player/SGReplay.h with Spotify's player.
void SGRReplay(void (^done)(NSString *why));
