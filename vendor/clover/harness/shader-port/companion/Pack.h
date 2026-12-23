#import "Shared/ShaderPort/SGShaderPort.h"

@interface CloverPack : NSObject
@property (nonatomic) NSUInteger player, lyrics, lockScreen; // imported, for each spot
@property (nonatomic) NSUInteger failed;
@property (nonatomic, copy) NSString *problem;               // the first shader that failed, and why
@end

// Whether a ZIP holds shaders already generated as Metal, and no WGSL draft.
BOOL CloverIsPack(NSData *zip);
// Unpacks every shader of a pack, with its images and the pack's fonts, into the import folder. The shaders are read
// and not compiled: a pack has hundreds, and the player compiles the one that is picked. nil and a problem when nothing
// was imported.
CloverPack *CloverInstallPack(NSData *zip, NSString **problem);
