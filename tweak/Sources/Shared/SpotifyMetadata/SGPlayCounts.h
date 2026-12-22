// How often each track was played on Spotify, out of a reply with each track's SGMetadataReputation (SGExtendedMetadata.h).
// The count is OnPlatformReputationTrait's field 3: for "Espresso" it was 3,294,567,486, the number Spotify's own artist
// page showed (9.1.78, 2026-12-21). Foundation only, for harness/haptics/track.m.
#import <Foundation/Foundation.h>

// By track URI, without those Spotify gave no count for.
NSDictionary<NSString *, NSNumber *> *SGPlayCountsIn(NSData *reply);
