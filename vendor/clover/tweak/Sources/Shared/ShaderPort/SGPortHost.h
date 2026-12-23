#import "SGPortRenderer.h"
#import <AVFoundation/AVFoundation.h>

// Implemented in the redesigned layer. No player or layout lookup in the Metal renderer.
void SGRShaderAudio(BOOL need);
void SGRSpectrumShaderRead(float spectrum[128], float wave[256], float keys[12]);
CGRect SGRShaderCover(UIView *host);
UIImage *SGRShaderArtworkForURI(NSString *uri);
UIView *SGRShaderLyricsCanvas(UIView *page);
AVPlayerItem *SGRShaderMotionItem(void);

@protocol SGPortLyricsHost <NSObject>
- (NSArray<SGPortLine *> *)sg_shaderLines:(SGPortShader *)shader device:(id<MTLDevice>)device frame:(SGPortFrame *)frame;
- (void)sg_restoreWords;
@end
