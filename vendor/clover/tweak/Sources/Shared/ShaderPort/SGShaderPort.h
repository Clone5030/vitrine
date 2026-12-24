// Workshop JSON packages (manifest and generated MSL) and standalone .metal files.
// The renderer receives host-independent frames and line geometry from the live view.
//
// A standalone .metal file is a player shader; a sidecar
// .json next to it names it and picks the spot:
//
//     { "name": "Aurora", "kind": "player" | "tabbar" | "lyrics" | "lock_screen",
//       "params": [ { "id": "backdrop", "label": "Print strength", "type": "float",
//                     "min": 0, "max": 1, "default": 0.6, "step": 0.05 } ] }
//
// Subfolders Player/, TabBar/, Lyrics/ and LockScreen/ pick the spot without a sidecar.
#import <UIKit/UIKit.h>

// The master switch and one key per spot, holding the picked shader's identifier ("off" when unset).
#define SGKeyShaderPort       @"spotifyglass.shaderport"
#define SGKeyShaderPortPlayer @"spotifyglass.shaderport.player"
#define SGKeyShaderPortTabBar @"spotifyglass.shaderport.tabbar"
#define SGKeyShaderPortLyrics @"spotifyglass.shaderport.lyrics"
#define SGKeyShaderPortLockScreen @"spotifyglass.shaderport.lockscreen"

typedef NS_ENUM(NSInteger, SGShaderPortSpot) {
    SGShaderPortSpotPlayer = 0,
    SGShaderPortSpotTabBar = 1,
    SGShaderPortSpotLyrics = 2,
    SGShaderPortSpotLockScreen = 3,
};

@class SGModSection;
#define SGCloverName @"Clover"
#define SGCloverVersion @"0.0.2"
#define SGCloverSwitch @"Enable Clover"
#define SGCloverSymbol @"suit.club.fill"
UIImage *SGCloverTile(void);
NSArray<SGModSection *> *SGShaderPortSections(void);
extern NSNotificationName const SGShaderPortDidChangeNotification;
extern NSNotificationName const SGShaderPortPaletteReadyNotification;
extern NSNotificationName const SGShaderPortArtworkReadyNotification;
void SGShaderPortChanged(void);
NSUInteger SGShaderPortImports(void); // how often the library was read again; fonts may have come with it

// One declared parameter of one shader, straight out of the sidecar's schema.
@interface SGPortShaderParam : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *label;
@property (nonatomic) float minimum, maximum, value, initial, step;
@property (nonatomic) NSUInteger slot;
@property (nonatomic) BOOL color, toggle;
@property (nonatomic, copy) NSString *preference;
@property (nonatomic, copy) NSArray<NSString *> *options;   // set: the values are the index
@end

// One imported shader file, as the library holds it.
@interface SGPortShader : NSObject
@property (nonatomic, copy) NSString *identifier;   // package id, or standalone file stem
@property (nonatomic, copy) NSString *name;         // shown in the pickers
@property (nonatomic) SGShaderPortSpot spot;
@property (nonatomic, copy) NSString *source;       // the MSL text, read whole
@property (nonatomic, copy) NSArray<SGPortShaderParam *> *params;
@property (nonatomic, copy) NSDictionary *manifest;
@property (nonatomic, copy) NSDictionary *lockStyle; // Empty for the native card, nil for movies.
@property (nonatomic, copy) NSString *webLayoutPreference;
@property (nonatomic) BOOL workshop;
@property (nonatomic) BOOL builtInPrism;
@property (nonatomic, copy) NSDictionary<NSNumber *, NSURL *> *imageFiles;
@property (nonatomic) BOOL linePass, backgroundPass;
@property (nonatomic) float fps, scale, backgroundScale;
@property (nonatomic, copy) NSString *problem;      // nil while the file is whole
@property (nonatomic, copy) NSString *clipStatus;   // Lock Screen picker, main thread only
@end

// What the higher look hands the engine: the accent and the cover, refreshed as they change.
// A registry the layer rules allow: declared here, filled from Redesigned/ShaderPort.
@interface SGShaderPortFeed : NSObject
@property (nonatomic, strong) UIColor *accent;      // nil: the engine's neutral
@property (nonatomic, strong) UIColor *color0, *color1, *color2;
@property (nonatomic, strong) UIImage *artwork;
@property (nonatomic, copy) NSString *trackURI;
@property (nonatomic, copy) NSString *artworkID;
@property (nonatomic, copy) NSArray<NSString *> *labels;
@end

BOOL SGShaderPortOn(void);
BOOL SGPortUsesWebLayout(SGPortShader *pick);
NSString *SGPortCardDigest(NSData *data);
static inline BOOL SGCloverPaused(void) {
    NSProcessInfo *process = NSProcessInfo.processInfo;
    return process.lowPowerModeEnabled || process.thermalState >= NSProcessInfoThermalStateSerious;
}
SGPortShader *SGShaderPortLockPick(void);
void SGShaderPortSetPick(SGShaderPortSpot spot, NSString *identifier);

// The folder the files import into, created on first scan.
NSString *SGShaderPortImportDir(void);
// The built-in and imported shaders, on main. The files are read off main: until that is done the library is empty and
// no pick is there, and SGShaderPortDidChangeNotification without an object says when it changed.
NSArray<SGPortShader *> *SGShaderPortLibrary(void);
// Reads the files again on the calling thread, never main, and returns when the library is in place.
void SGShaderPortReloadLibraryFromWorker(void);
// On main, at launch: starts the first reading ahead of the first player.
void SGShaderPortPreloadLibrary(void);
// The file name an imported package is kept under: one name for each shader, so importing it again replaces it.
NSString *SGShaderPortFileName(SGPortShader *shader, NSString *original);
// For the log, which can be shared: an imported shader and its images carry the names of the user's files.
NSString *SGShaderPortLogName(SGPortShader *shader);
NSString *SGShaderPortLogProblem(NSString *problem);
// Where fonts are looked for: those of an imported pack, then those built into the IPA.
NSArray<NSURL *> *SGShaderPortFontFolders(void);
SGPortShader *SGShaderPortRead(NSURL *url, SGShaderPortSpot folderSpot);
void SGShaderPortImport(void);
// The library of one spot, in file-name order.
NSArray<SGPortShader *> *SGShaderPortShadersForSpot(SGShaderPortSpot spot);
// The picked shader of a spot: the SGPortShader for the stored identifier, nil for off or gone.
SGPortShader *SGShaderPortPick(SGShaderPortSpot spot);
NSString *SGShaderPortPickIdentifier(SGShaderPortSpot spot);
NSString *SGShaderPortPickName(SGShaderPortSpot spot);

// Each host owns its own view. Layout and preference changes are handled on main.
void SGShaderPortAttach(UIView *host, SGShaderPortSpot spot, BOOL onTop);
void SGShaderPortPrepare(SGShaderPortSpot spot, SGPortShader *shader);
BOOL SGShaderPortReplacesCover(UIView *host);
SGShaderPortFeed *SGShaderPortCurrentFeed(void);
// Called on main. A clip is rendered only in the foreground, then reused by MediaPlayer.
void SGShaderPortLockClip(SGPortShader *shader, NSString *uri, void (^done)(NSURL *file));
void SGShaderPortCancelLockClip(void);
