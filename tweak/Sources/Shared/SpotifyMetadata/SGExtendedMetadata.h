// Spotify's own metadata, asked as the app asks it: a BatchedEntityRequest to spclient's extended-metadata, with the
// extensions wanted of each URI, answered by a BatchedExtensionResponse whose entries hold each a message in a
// google.protobuf.Any. The field numbers are the ones in the descriptors Spotify 9.1.78's binary carries
// (extended_metadata.proto, entity_extension_data.proto, extension_kind.proto). Foundation only, for the Mac harness
// (harness/haptics/track.m). SpotifyMetadata.m sends it.
#import <Foundation/Foundation.h>
#import "Shared/AdBlock/Protobuf.h"

// ExtensionKind, as many as the mod asks for: spotify.metadata.Track and .Show, and
// spotify.contentagnostic.v2.OnPlatformReputationTrait.
enum { SGMetadataTrack = 10, SGMetadataShow = 11, SGMetadataReputation = 185 };

NSData *SGMetadataRequest(NSArray<NSString *> *uris, NSArray<NSNumber *> *kinds);
// Each message in the reply that was answered with a 200, with what it is of and its kind.
void SGMetadataEach(NSData *reply, void (^use)(NSString *uri, uint64_t kind, NSArray<SGPBField *> *message));
