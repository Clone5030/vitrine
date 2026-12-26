// What every player style shares. A style subclasses it, makes its look in -build, places it in -place and draws the
// cover its own way in -showCover:. Main thread only.
#import <UIKit/UIKit.h>
#import "Redesigned/Player/PlayerChorus.h"
#import "SkinControls.h"
#import "PlayerSkin.h"

@class SPTPlayerState;

// Everything is placed in the units of the drawings the styles were laid out on, a page 440pt wide, and scaled to the
// width there is.
static const CGFloat SGRSkinPage = 440;

@interface SGRSkinView : UIView
// Fires Spotify's own control of that name in the player, and finds it (PlayerSkin.x).
@property (nonatomic, copy) UIView *(^spotify)(NSString *identifier);

@property (nonatomic, readonly) UILabel *title, *artist, *elapsed, *remaining;
@property (nonatomic, readonly) SGRSkinProgress *progress;
@property (nonatomic, readonly) SGRChorusButton *chorus;   // between the times, in their look
@property (nonatomic, readonly) SGRSkinButton *close, *more, *like, *previous, *play, *next, *lyrics, *device, *queue;
// The device's name under `device`, centered on `x` and from `top` down, for a style that has that button. Whether it shows;
// the style is laid out again when that changes.
- (BOOL)nameDevice:(UIFont *)font color:(UIColor *)color x:(CGFloat)x top:(CGFloat)top w:(CGFloat)w;
// The lines sung before, now and next; hidden for a song with none that are timed.
@property (nonatomic, readonly) NSArray<UILabel *> *lines;
@property (nonatomic, readonly) BOOL showsLines;

// The style's own.
+ (Class)labelClass;                  // what `title`, the times and `lines` are made of
- (void)showPlaying:(BOOL)playing;
- (void)showTimes:(double)position;
- (void)fitLines;
- (void)playerStateDidChange:(SPTPlayerState *)state;
- (void)playerStateDidReport:(SPTPlayerState *)state;
@property (nonatomic, readonly) NSString *songTitle, *artistNames;
@property (nonatomic, readonly) BOOL moves;   // what -setMoving: was last told
- (void)build;
- (void)place;
- (void)showCover:(BOOL)animated;     // `cover` is another one
- (void)setMoving:(BOOL)moving;
@property (nonatomic, readonly) BOOL isLight;         // dark status bar text
@property (nonatomic, readonly) UIImage *cover;
@property (nonatomic, readonly) NSString *coverKey;   // names it for SGRSkinDraw
@property (nonatomic, readonly) CGFloat unit;         // the width over SGRSkinPage
// The page was laid out 956 high with 62 of it over the safe area. How much further down the safe area starts than
// that, and how much shorter this screen is: a style's picture gives up both, and what is under it moves up by `less`.
@property (nonatomic, readonly) CGFloat top, less;
@property (nonatomic, readonly) BOOL liked;

// All of these in page units.
- (void)put:(UIView *)view x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w h:(CGFloat)h;   // x and y are its middle
- (CGRect)x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w h:(CGFloat)h;
- (void)line:(UILabel *)label font:(UIFont *)font x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w;
// The button to the next chorus, in the middle of the page with its text at `y`, touched from `above` it to `below`.
- (void)chorusAt:(CGFloat)y above:(CGFloat)above below:(CGFloat)below;
// The lyrics lines one under another, all of them in the one size at which the longest fits, down to 0.6 of `font`.
- (void)lines:(NSArray<UILabel *> *)labels font:(UIFont *)font x:(CGFloat)x y:(CGFloat)y step:(CGFloat)step w:(CGFloat)w;
- (void)titleFont:(UIFont *)font kern:(CGFloat)kern x:(CGFloat)x bottom:(CGFloat)bottom w:(CGFloat)w most:(CGFloat)most;
- (void)put:(UIImageView *)view image:(UIImage *)image animated:(BOOL)animated;

// Opaque and in front: what is under it need not move, and it may.
@property (nonatomic) BOOL showing;
- (void)likeChanged;
- (void)refresh;
- (void)togglePlay;
- (void)skip:(BOOL)onward;
- (void)fire:(NSString *)identifier;   // presses Spotify's own control
@end

// Draws off the main thread and hands the picture back on it, unless a later draw for the same `slot` was asked for.
// The last few pictures are kept by `key`, so going back a song draws nothing.
void SGRSkinDraw(UIView *owner, const void *slot, NSString *key, UIImage *(^draw)(void), void (^done)(UIImage *image));

// Endless motion on the render server, 30 frames a second at most. `layer` holds it and everything under it still, or
// lets it go on from where it stood; a layer held still costs nothing.
void SGRSkinLoop(CALayer *layer, NSString *path, id by, CFTimeInterval seconds, BOOL back);
void SGRSkinRun(CALayer *layer, BOOL running);
