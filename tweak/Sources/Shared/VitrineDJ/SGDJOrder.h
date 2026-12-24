// The order of a set's songs: small steps in tempo, then from calm to lively or the other way. From what Spotify's metadata says of a
// song, its tempo and key (kind 222) and its weighted words (kind 6). Foundation only, so the Mac harness builds it as the tweak does.
#import <Foundation/Foundation.h>
#import "Shared/AdBlock/Protobuf.h"

enum { SGDJMetadataWords = 6, SGDJMetadataTempo = 222 };   // of ExtensionKind (SGExtendedMetadata.h)

// What is known of a song's sound.
@interface SGDJSound : NSObject
@property (nonatomic) double tempo;   // beats in a minute, 0 when it is not known. Half and double are often taken for each other
@property (nonatomic) NSInteger key;  // on the wheel of fifths, 0 to 11 with a minor key at its relative major, -1 when it is not known
@property (nonatomic) double lively;  // from -1, all of its words are calm ones, to 1. 0 also when none says anything
// What the DJ learns of it, four at most, each with SGDJTraitPrefix: a genre ("sound:Hip-Hop"), "calm" or "energetic", a feeling ("happy", "sad", "dark" or
// "romantic"), and "slow", "medium" or "fast". Only what is told clearly.
@property (nonatomic, readonly) NSArray<NSString *> *traits;
- (void)read:(NSArray<SGPBField *> *)message kind:(uint64_t)kind;
@end
extern NSString *const SGDJTraitPrefix;

// The words of a song, from the message of SGDJMetadataWords: "hip hop", "calm", in English and small letters, with a weight up to 1 each.
NSDictionary<NSString *, NSNumber *> *SGDJWordsIn(NSArray<SGPBField *> *message);
// The genre of the heaviest word that is one of ours, as Spotify's editors name it: "Hip-Hop", "Country". Nil for none. The others are passed over when `of` has only some.
NSString *SGDJGenreOf(NSDictionary<NSString *, NSNumber *> *words, NSSet<NSString *> *of);

// `songs`, each once, in the order they go together best. One without a sound or a tempo keeps its place, and so does the first one when it `stays`.
// Twelve songs at most, more come back as they are: the best order is looked for among all.
NSArray<NSString *> *SGDJInOrder(NSArray<NSString *> *songs, NSDictionary<NSString *, SGDJSound *> *sounds, BOOL stays);
