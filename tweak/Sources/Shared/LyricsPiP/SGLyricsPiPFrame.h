// What the lyrics' Picture in Picture window shows, and when it next has to be drawn. Core Graphics and Core Text
// only: Spotify is in the background while the window is up, where GPU work gets it killed. No player, no settings, so
// harness/lyrics-pip draws the same pictures on the Mac.
#import <UIKit/UIKit.h>
#import "Shared/Lyrics/Lyrics.h"

// The window's shapes and what is behind the words, as the page lists them (LyricsPiPSettings.m).
typedef NS_ENUM(NSInteger, SGLyricsPiPShape) { SGLyricsPiPWide = 0, SGLyricsPiPSlim, SGLyricsPiPSquare };
typedef NS_ENUM(NSInteger, SGLyricsPiPBackground) { SGLyricsPiPCover = 0, SGLyricsPiPColor, SGLyricsPiPBlack };
// How much bigger than Standard each text size is: Small, Standard, Large.
extern const CGFloat SGLyricsPiPTextScales[3];

// The picture's size for a window `width` pixels wide, both sides even.
CGSize SGLyricsPiPSize(SGLyricsPiPShape shape, CGFloat width);

// One picture: the line large with its neighbors, or what stands in for it.
@interface SGLyricsPiPScene : NSObject
@property (nonatomic, copy) NSString *previous, *main, *next;
// `main`'s words when it is swept word by word; nil for a text lit whole.
@property (nonatomic, copy) NSArray<SGKaraokeWord *> *words;
// Under the line, smaller: its pronunciation and translation, or a song's artist and why it has no lines here.
@property (nonatomic, copy) NSArray<NSString *> *under;
@property (nonatomic) BOOL right;     // against the right edge: a duet's second voice, or written right to left
@property (nonatomic) BOOL resting;   // `main` is the note of a break, not a line
@end

// Line `index` of `lines`; -1 before the first line, and `resting` in a break: a note, and the line coming. `look` is
// SGLyricsLookPlist's: which texts are shown and in which order.
typedef struct { BOOL romanised, replace, estimates; } SGLyricsPiPTexts;
SGLyricsPiPScene *SGLyricsPiPSceneFor(NSArray<SGKaraokeLine *> *lines, NSInteger index, BOOL resting, NSDictionary *look, SGLyricsPiPTexts texts);

// What is behind the words, made once a song: the lock screen clips' backdrops, the cover's darkened further so the
// dim neighbors read on it too. A NULL cover leaves a plain one.
CGImageRef SGLyricsPiPBackdrop(CGImageRef cover, CGSize size, SGLyricsPiPBackground background) CF_RETURNS_RETAINED;

// A scene laid out once. Everything but the lit words is drawn as it is made, so a step of the sweep is a copy of that
// and the line's words on top.
@interface SGLyricsPiPFrame : NSObject
- (instancetype)initWithScene:(SGLyricsPiPScene *)scene size:(CGSize)size textScale:(CGFloat)scale contrast:(BOOL)contrast backdrop:(CGImageRef)backdrop;
@property (nonatomic, readonly) CGSize size;
@property (nonatomic, readonly) NSArray<SGKaraokeWord *> *words;   // the scene's
// The picture at `ms` into 32BGRA memory of `size`. `smooth` fills a word as it is sung; else it lights whole as it starts.
- (void)drawAt:(NSInteger)ms smooth:(BOOL)smooth into:(void *)pixels bytesPerRow:(size_t)bytesPerRow;
@end

// The ms after `ms` at which the picture can next change, -1 for never: another line or a break, `line` ms away or
// negative for none (SGKaraokeMsToChange), a word starting, and while a word of `words` is sung every `step` ms; a step
// of 0 lights words whole, so nothing changes within one.
NSInteger SGLyricsPiPMsToDraw(NSInteger line, NSArray<SGKaraokeWord *> *words, NSInteger ms, NSInteger step);

// Where the window's skip button goes from `ms`: `delta` away as the button says, moved to the start of the line there,
// so it never lands inside a line. Nil lines, or none starting between, leave it as it is; kept inside the song.
NSInteger SGLyricsPiPSkipTarget(NSArray<SGKaraokeLine *> *lines, NSInteger ms, NSInteger delta, NSInteger duration);
