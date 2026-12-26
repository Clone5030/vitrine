// The covers in what Spotify's server says of a podcast and of a song (SGExtendedMetadata.h).
// Foundation only, for harness/haptics/track.m.
#import "SGExtendedMetadata.h"

// Both answer the picture's id at i.scdn.co, 40 hex digits; nil without one. The show's is the largest, out of a reply with
// its SGMetadataShow.
NSString *SGShowCoverIn(NSData *reply);
// The album's picture in a song's SGMetadataTrack message: the first Spotify names, 300 pixels wide.
NSString *SGTrackCoverIn(NSArray<SGPBField *> *track);
