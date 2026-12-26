// What the three retro styles have over the other four: a page drawn once as one picture, controls that are touch areas
// over that picture or small pictures of their own, shuffle and repeat, a visualization, a maximized state and menus.
// Positions are in page units; what hangs from the top of the page moves down by `top`, what stands on its foot moves up
// by `less` (SkinView.h), and the part between takes up the difference.
#import "SkinView.h"
#import "SkinArt.h"
#import "SkinVis.h"

@interface SGRSkinRetro : SGRSkinView
@property (nonatomic, readonly) BOOL maximized;
@property (nonatomic, readonly) BOOL shuffling, repeating, repeatingOne;
@property (nonatomic, readonly) SGRSkinButton *shuffle, *repeat;
@property (nonatomic, readonly) SGRSkinVis *vis;
@property (nonatomic, readonly) UIImageView *art;   // the cover
@property (nonatomic, readonly) UIControl *volume;  // nil when the player's volume slider is switched off

// The style's page, for the state it is in now. Asked on the main thread; the block runs off it, so it takes what it
// needs (the words in the listener's language too) as the block is made.
- (void (^)(CGContextRef context))page;
// The faces of the buttons that show a state, drawn again after a layout or a change.
- (void)showFaces;
// The state was changed by a button: lay out and draw again.
- (void)toggleMaximized;
// What VoiceOver has once, with its state, however many places of the page do the same.
@property (nonatomic, strong) SGRSkinButton *fullScreen;
- (void)unspoken:(NSArray<UIView *> *)twins;
// How the page draws the word Lyrics: faint for a song without any.
@property (nonatomic, readonly) CGFloat lyricsAlpha;

// A touch area over the page, named for VoiceOver.
- (SGRSkinButton *)spot:(NSString *)label tap:(void (^)(SGRSkinRetro *skin))tapped;
// A button that opens a menu, built as it opens.
- (UIButton *)menu:(NSString *)label items:(NSArray<UIMenuElement *> *(^)(SGRSkinRetro *skin))items;
// The visualizations by name, in the order of -visualizations:key:, to pick one.
- (NSArray<UIMenuElement *> *)visItems:(NSArray<NSString *> *)names;
// The player styles, to pick another from the player itself.
- (NSArray<UIMenuElement *> *)styleItems;
- (UIAction *)item:(NSString *)title on:(BOOL)on tap:(void (^)(SGRSkinRetro *skin))tapped;
// Takes a base button's glyph off and gives it a wash while touched.
- (void)bare:(SGRSkinButton *)button;
- (UIImage *)face:(CGSize)size draw:(void (^)(CGContextRef context))draw;
- (void)seekBy:(double)seconds;
// The row for the volume, drawn small: `rect` is where it goes, its height the area it takes a touch in.
- (void)addVolume:(UIColor *)ink empty:(UIColor *)empty;
- (void)placeVolume:(CGRect)rect;
// The volume's thumb, `size` in page units.
- (void)volumeKnob:(CGSize)size draw:(void (^)(CGContextRef context))draw;
// The volume's track as a picture bar, `size` in page units: `full` up to the value, `empty` past it.
- (void)volumeBar:(CGSize)size full:(void (^)(CGContextRef context))full empty:(void (^)(CGContextRef context))empty;
// The progress as a straight groove the page draws, with `knob` riding on it.
- (void)progressX:(CGFloat)x y:(CGFloat)y w:(CGFloat)w knob:(CGSize)size draw:(void (^)(CGContextRef context))draw;
// The visualizations to step through and the setting that keeps the pick.
- (void)visualizations:(NSArray<NSNumber *> *)kinds key:(NSString *)key;
@property (nonatomic, readonly) NSInteger pick;
- (void)pickVisualization:(NSInteger)index;
@end
