// The covers in what Spotify's server says of a podcast, of an episode and of a song (SGExtendedMetadata.h).
// Foundation only, for harness/haptics/track.m.
#import "SGExtendedMetadata.h"

// Each answers the picture's id at i.scdn.co, 40 hex digits; nil without one. The show's is the largest, out of a reply with
// its SGMetadataShow.
NSString *SGShowCoverIn(NSData *reply);
// The album's picture in a song's SGMetadataTrack message: the first Spotify names, 300 pixels wide.
NSString *SGTrackCoverIn(NSArray<SGPBField *> *track);
// An episode's own picture in its SGMetadataEpisode message, the smallest that fills a row of a list.
NSString *SGEpisodeCoverIn(NSArray<SGPBField *> *episode);
