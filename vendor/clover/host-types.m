// Compiled, never linked: the functions Clover finds with dlsym and types by hand, which no header checks.
// Each pointer below has the type Clover gives it (companion/Player.m, Lyrics.m, LockScreen.m), so a changed
// declaration in tweak/Sources fails the build.
#import "Redesigned/Kit/SGRAccent.h"
#import "Redesigned/Kit/SGRBridges.h"
#import "Redesigned/Player/Player.h"
#import "Redesigned/Player/SGRSpectrum.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/LockScreenLyrics/SGLyricsClip.h"
#import "Shared/Lyrics/KaraokeLines.h"
#import "Shared/Player/NowPlayingExtras.h"
#import "Shared/Player/PlayerState.h"

#define SAME(function, ...) _Static_assert(__builtin_types_compatible_p(__typeof__(&function), __VA_ARGS__), #function " changed")

SAME(SGRPlayerField, SGRArtworkField *(*)(void));
SAME(SGRPlayerCoverList, UIView *(*)(void));
SAME(SGRPlayerCoverFrameIn, CGRect (*)(UIView *));
SAME(SGRPlayerLyricsOpen, BOOL (*)(void));
SAME(SGRNowPlayingArtwork, UIImage *(*)(NSString **, NSString **));
SAME(SGRAccentRGB, NSInteger (*)(void));
SAME(SGRSpectrumRead, uint64_t (*)(float *));
SAME(SGKaraokeReadsRightToLeft, BOOL (*)(NSString *));
SAME(SGNowPlayingSetExtras, void (*)(NSString *, NSDictionary *, NSString *));
SAME(SGMotionPoster, void (*)(NSURL *, void (^)(UIImage *)));
SAME(SGLyricsClipWrite, BOOL (*)(NSURL *, CGImageRef, NSString *, NSString *, CGSize, SGLyricsClipStyle));
SAME(SGAddPlayerStateObserver, void (*)(id<SGPlayerStateObserver>));
// Clover's Player.m gives SGRSpectrumRead 24 floats.
_Static_assert(SGRSpectrumBands == 24, "SGRSpectrumBands changed");
