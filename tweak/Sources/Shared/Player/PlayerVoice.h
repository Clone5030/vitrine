// While Vitrine DJ speaks before a song, that song runs silently and is moved back to its start afterwards. Until it is heard,
// the player shows the DJ in its place, the way Spotify's own DJ does.
//
// Spotify's DJ screen draws its circle for a track whose metadata says is_narration
// (-[_TtC16Endless_AIDJImpl18AIDJPredicatesImpl isNarrationWithTrack:]). So Spotify's now playing platform is told of the song with
// that metadata and "DJ" as its title (PlayerState.x). The song keeps its address: Spotify's screens ask the server about any
// address that they do not know. The core, the queue and the mod's own observers still have the song as it is.
#import <UIKit/UIKit.h>
#import "Headers/SPTPlayer.h"

BOOL SGPlayerVoice(void);
// Posts the notification below. Who sets it tells Spotify too, with SGRetellPlayerState. Main thread.
void SGPlayerSetVoice(BOOL speaks);
extern NSNotificationName const SGPlayerVoiceDidChangeNotification;
// Call often while the DJ is shown: at the first word it gives the circle the voice to move with (PlayerVoiceCircle.x). Main thread.
void SGPlayerVoiceFollow(void);
// Posted at that first word.
extern NSNotificationName const SGPlayerVoiceDidBeginNotification;
// The voice's loudness (SGVoiceLevels) while the DJ is shown and speaks, else nil. Main thread.
NSData *SGPlayerVoiceLevels(void);
// The state as a screen is to show it: a copy with the DJ in the song's place, or `state` itself while the DJ is silent. Any thread.
SPTPlayerState *SGPlayerVoiceShown(SPTPlayerState *state);
// Whether `state` is such a copy, or a copy of one. Its position is no news of the song's (SpeedPitch.x).
static inline BOOL SGPlayerVoiceMade(SPTPlayerState *state) {
    return state.duration == 0 && [@"true" isEqual:state.track.metadata[@"is_narration"]];
}
