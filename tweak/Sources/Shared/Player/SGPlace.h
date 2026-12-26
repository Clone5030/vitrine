// A place in what plays: the album, playlist or other context, the song in it and the second, and whether it was
// shuffled. Going back to one starts the context there again with one command of Spotify's player.
//
// The order of a shuffled context is Spotify's and is not kept: the song is the same one, and what follows it is shuffled
// anew. Songs queued by hand are not touched. Main thread only.
#import <Foundation/Foundation.h>
@class SPTPlayerState;

@interface SGPlace : NSObject
// What `state` plays, nil where nothing can go back to: an ad, no context, or one Spotify cannot start again from its
// address (a search, a radio station, Vitrine DJ's sets).
+ (instancetype)placeIn:(SPTPlayerState *)state;
+ (instancetype)placeInContext:(NSString *)context track:(NSString *)track title:(NSString *)title seconds:(double)seconds;
@property (nonatomic, copy, readonly) NSString *context, *track;   // spotify: addresses
@property (nonatomic, copy, readonly) NSString *title;             // the song's, nil when not known
@property (nonatomic, readonly) double seconds;
@property (nonatomic, readonly) BOOL shuffled;
@end

// Plays `place`. NO when the player is not there yet or this Spotify has no such command; YES says the command was sent,
// and what plays then comes with the player's state (PlayerState.h).
BOOL SGPlayPlace(SGPlace *place);
// Starts `context`, the spotify: address of an album, an artist or a playlist, from its beginning. NO as SGPlayPlace.
BOOL SGPlayContext(NSString *context);
// Plays one song by its spotify: address, as a context of that song alone: with Repeat on it plays over and over, and otherwise
// what follows it is Spotify's to choose. NO as SGPlayPlace.
BOOL SGPlaySong(NSString *song);
