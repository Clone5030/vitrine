// Who sings when, from the song's lyrics: which stretches Karaoke takes the vocals out of when the user sings one part
// of a duet or wants the backing vocals kept, and the long breaks the voice model can rest through. Only lyrics with
// times say so; the sides of a duet and the backing vocals are the source's (SGKaraokeLine's align, voice and backing).
// All times in milliseconds of the song, as index sets.
#import <Foundation/Foundation.h>

@class SGKaraokeLine;

// The part the user sings: every voice, or one singer of a duet, in the order they are heard. A song whose lyrics name
// one singer is every voice whatever is chosen.
typedef NS_ENUM(NSInteger, SGSingPart) { SGSingPartAll, SGSingPartFirst, SGSingPartSecond };

// When the user's part is sung (`mine`), and when only what stays is (`others`): the other side's lines, and the backing
// vocals with `keepBacking`. Each a little early and late, so a line's first and last sounds are in it; the two never
// overlap, the user's part first. NO and nil for lyrics without times.
BOOL SGSingWhoSings(NSArray<SGKaraokeLine *> *lines, SGSingPart part, BOOL keepBacking, NSIndexSet **mine, NSIndexSet **others);
// The ms after `ms` at which `set` next begins or ends; -1 for never.
NSInteger SGSingNextTurn(NSIndexSet *set, NSInteger ms);
// The rest of the song's time, whatever its length; empty where `mine` is, as nothing then says when the vocals are sung.
NSIndexSet *SGSingOutside(NSIndexSet *mine);
// The long stretch of `idle` that `ms` is in, or the next one, where the model can rest: well clear of the singing around
// it and of the song's ends, where a crossfade plays another song. Length 0 for none.
NSRange SGSingBreak(NSIndexSet *idle, NSInteger ms, NSInteger duration);
