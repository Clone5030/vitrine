// Episodes start again where the listener last followed them, under either look. After a pause of some minutes an episode
// (audiobook chapters play as spotify:episode: too) starts a few seconds earlier, and once a sleep timer has ended one,
// the next play offers the way back to where the timer was set. Songs are never touched.
//
// EpisodeStep.m has the rules and is tested on the Mac by harness/episode-step/; EpisodeOffer.x shows the offer and
// tells of seeks. The pause is stored, as iOS may close Spotify overnight. Main thread only.
#import "Shared/Player/PlayerState.h"

// The step after a pause, on until switched off. The offer after a sleep timer has no switch.
#define SGKeyEpisodeStep @"spotifyglass.episodeStep"
// The last episode that stopped: its address, second and time, and the sleep timer's place if that ended it.
#define SGKeyEpisodePause @"spotifyglass.episodePause"

// Seconds to step back after a pause of `pause` seconds, 0 for a short one.
double SGEpisodeStep(double pause);

// A sleep timer, Vitrine's or Spotify's, was set or set anew while `state` played; and one ended what plays, just before
// or after its pause is reported.
void SGEpisodeTimerSet(SPTPlayerState *state);
void SGEpisodeTimerEnded(void);
// A seek was sent to the player.
void SGEpisodeSeeked(void);
// The offer to go back to `place` could not be made while a song plays: the next episode that starts makes it.
void SGEpisodeTimerKept(NSDictionary *place);

// EpisodeOffer.x's: whether another device plays, and the offer to go back to `place`, a dictionary with the "episode",
// the "seconds" and the "context" to start it in.
BOOL SGPlaysElsewhere(void);
void SGOfferTimerPlace(NSDictionary *place);
