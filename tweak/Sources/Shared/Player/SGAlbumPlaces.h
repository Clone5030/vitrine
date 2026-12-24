// Go back and continue (GoBack.x):
//  - after a tap on a song ended the album or playlist that was listened to, a notice offers to go back to it;
//  - an album left part way is remembered on this iPhone, for each account, and its page offers to go on with it
//    (Redesigned/Album/AlbumContinue.m, Native/Album/AlbumContinue.x).
// Main thread only.
#import "SGPlace.h"

// Never exported (Core/SGPrefs.m).
#define SGKeyAlbumPlaces @"spotifyglass.albumPlaces"

// Where the album was left, nil without a place, and while it is what Spotify has now, playing or paused.
SGPlace *SGAlbumPlace(NSString *albumURI);
void SGContinueAlbum(SGPlace *place);
// Plays `place` for another offer of the mod's, which is no stray tap.
void SGGoToPlace(SGPlace *place);
// "Go back to album".
NSString *SGPlaceTitle(SGPlace *place);
// "Song, 2:14", and with the time as VoiceOver says it.
NSString *SGPlaceLine(SGPlace *place);
NSString *SGPlaceSpoken(SGPlace *place);
NSString *SGSpokenTime(double seconds);
// Whether the notice that goes back is up: it comes first.
BOOL SGOffersGoBack(void);
