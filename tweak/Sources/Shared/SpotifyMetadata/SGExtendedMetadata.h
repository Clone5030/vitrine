// Spotify's own metadata, asked as the app asks it: a BatchedEntityRequest to spclient's extended-metadata, with the
// extensions wanted of each URI, answered by a BatchedExtensionResponse whose entries hold each a message in a
// google.protobuf.Any. The field numbers are the ones in the descriptors Spotify 9.1.78's binary carries
// (extended_metadata.proto, entity_extension_data.proto, extension_kind.proto). Foundation only, for the Mac harness
// (harness/haptics/track.m). SpotifyMetadata.m sends it.
#import <Foundation/Foundation.h>
#import "Shared/AdBlock/Protobuf.h"

// ExtensionKind, as many as the mod asks for: spotify.canvaz.cache.EntityCanvazResponse.Canvaz, spotify.metadata.Track,
// .Show and .Episode, and spotify.contentagnostic.v2.OnPlatformReputationTrait.
enum { SGMetadataCanvas = 1, SGMetadataTrack = 10, SGMetadataShow = 11, SGMetadataEpisode = 12, SGMetadataReputation = 185 };

NSData *SGMetadataRequest(NSArray<NSString *> *uris, NSArray<NSNumber *> *kinds);
// The status of the reply's first message: 404 for one Spotify does not have, 451 for one it withholds for legal
// reasons, its provider's when that failed, 0 when the reply names none.
NSInteger SGMetadataStatus(NSData *reply);
// Each message in the reply that was answered with a 200, with what it is of and its kind.
void SGMetadataEach(NSData *reply, void (^use)(NSString *uri, uint64_t kind, NSArray<SGPBField *> *message));
// The address of the artist, album or other `type` with the 16 byte id a message names it by, nil for another length.
NSString *SGMetadataURI(NSString *type, NSData *identifier);
