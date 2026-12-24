// Where the singing starts in a song with a long intro, from how much voice Spotify hears in it. Foundation only (harness/vitrine-dj).
//
// Measured on 2026-12-24 with the songs of 25 of Spotify's playlists (863, all of which had it): against the first timed line of 92 songs the data was 0.0 s off in the middle,
// and more than 1.5 s late for 5, where it had heard the first words as faint. So a song with anything faint in what would be left out starts at its beginning. Of 17 songs with timed lyrics that it moved, none lost a line.
#import <Foundation/Foundation.h>
#import "Shared/AdBlock/Protobuf.h"

enum { SGDJMetadataVoice = 218 };   // of ExtensionKind (SGExtendedMetadata.h)
enum { SGDJBeforeSinging = 6 };     // seconds of the intro that stay

// In seconds, 0 for a song that is to start at its beginning: its intro is under 15 s, it sings too late or hardly at all, or the data is not clear.
double SGDJLateSinging(NSArray<SGPBField *> *voice);
