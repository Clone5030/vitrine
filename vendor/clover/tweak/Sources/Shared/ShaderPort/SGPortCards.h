#import "SGShaderPort.h"
@class SGKaraokeLine;

// Main queue. Returns compressed artwork for this cue once prepared.
NSData *SGPortCardFor(SGPortShader *pick, NSArray<SGKaraokeLine *> *lines, UIImage *cover,
                      NSInteger index, BOOL resting, void (^refresh)(void));
void SGPortCardsReset(void);
BOOL SGPortHasCachedCards(void);
