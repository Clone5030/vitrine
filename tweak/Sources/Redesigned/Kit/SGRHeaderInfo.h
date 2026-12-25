// The text and the controls of a redesigned page's header, under its full bleed picture, the way the Music
// app (iOS 26.4) sets a playlist or an album: the title, the creator and the length centered, one row of
// playback and library controls, and the description under the row.
//
// A page conceals what Spotify draws in its header and puts this in its place, so nothing of Spotify's lays
// it out. It keeps no state of its own: the page hands it the text it read (from Spotify's model or from
// Spotify's concealed labels) and Spotify's own controls to draw from and fire, on every pass, and it lays
// itself out again only when something it shows changed.
//
// Its content sits on its bottom edge with SGRHeaderInfoBottom under it, whatever height the page gives it,
// so the buttons stay just above the first track; what does not fit rises over the picture. The page's
// picture reaches SGRHeaderInfoTitleRise below the content's top, so the title and the creator sit on the
// bottom of its dissolve. A page whose header changes height under it (the album's, a point or more as Play
// turns to Pause, more with a taller font) pins the content's top instead (pinnedTop).
//
// Ownership: the page that adds it; it keeps only weak references to Spotify's controls.
// Threading: main thread only.
#import <UIKit/UIKit.h>

extern const CGFloat SGRHeaderInfoBottom;     // 14, under the content
extern const CGFloat SGRHeaderInfoTitleRise;  // 56, of the content over the picture
extern const CGFloat SGRHeaderColumn;         // 672, the songs' width in the middle of an iPad's page

// Full bleed covers (issue #98): the album's and the playlist's cover across the top of the page. Off, the cover
// is the square Spotify lays out above the title, and only an album's animated cover still runs full bleed. On
// until switched off or the CD cover is picked (Appearance), read once, by the first album or playlist header.
#define SGRKeyFullBleedCovers @"spotifyglass.redesign.fullBleedCovers"
BOOL SGRFullBleedCovers(void);

// Album/AlbumHeader.x. The square cover with a CD of it slid out from behind; off until switched on (Appearance).
// While on, Full bleed covers is off.
#define SGRKeyAlbumDisc @"spotifyglass.redesign.album.disc"
// The disc beside the square is a vinyl record rather than a CD.
#define SGRKeyDiscVinyl @"spotifyglass.redesign.album.disc.vinyl"

// Download control supplied by the current Spotify header, if available.
UIControl *SGRHeaderDownloadControl(UIView *header);

@interface SGRHeaderInfo : UIView
// Beside the cover on a phone on its side (SGRSideways.h) rather than under it: every line and the row of buttons start at
// the leading edge, with no inset of their own.
@property (nonatomic) BOOL leading;
// With `leading`: the row of buttons is as wide as the text, Play taking what the others leave.
@property (nonatomic) BOOL fillsRow;
// The page never has a shuffle: the centered row keeps no place for one, so what it does have stands in the middle.
@property (nonatomic) BOOL unshuffled;
// There the page's bar shows the name while the lines are still under it, so each line goes as it reaches the middle of the
// bar. Called as the page scrolls; nil brings every line back.
- (void)fadeUnderBarOf:(UIView *)page;
// YES when anything shown changed. nil or empty hides that line.
- (BOOL)showTitle:(NSString *)title creator:(NSString *)creator length:(NSString *)length about:(NSString *)about;
// What a tap on the description does, for one that is the start of a longer text: "More" stands at its end. nil, the
// default, leaves it as text and its touches to the page.
@property (nonatomic, copy) void (^aboutAction)(void);
// A view of the page's own between the row of buttons and the description, as high as its sizeThatFits:; nil, the default,
// for none. Its height counts as the description's in the two below.
@property (nonatomic, strong) UIView *underRow;
// The most lines the description takes, 2 until set; 0 is all of it, or none beside a cover (leading) it is too tall for.
@property (nonatomic) NSInteger aboutLines;
// What the description adds to the content's height at `width`, the gap over it included; 0 without one.
- (CGFloat)aboutHeightForWidth:(CGFloat)width;
// How much of the view's height the page has added for the description, 0 until it has. Pinned content has to fit without it.
@property (nonatomic) CGFloat aboutRoom;
// Runs `change`, which hands over a description that came late, and fades it and the length line in where they are. The
// rest of the block stays put: pinned, it does not wait for the page to make room for the description.
- (void)fadeInLateText:(void (^)(void))change;
// Spotify's own control behind the creator line -- the album's artist row, the playlist's collaborators
// button -- so a tap on the line opens whoever made it, and several of them open Spotify's own picker.
// The line keeps its color: it is the page's one piece of secondary text, not a link to be tinted. nil
// leaves it as text.
- (void)showCreatorLink:(UIView *)control;
// The picture of whoever made it -- the album's artist, the playlist's owner -- drawn round, a line high, before
// the creator's name, the two centered together, as Spotify's own facepile sat beside the name. `source` is the
// image view Spotify draws it in (SGRCreatorPicture), followed as Spotify fills it, so a picture that lands
// after the page has laid out still shows. With no picture in it, or nil, the name stands alone.
- (void)showCreatorPicture:(UIImageView *)source;
// For a trailing control that shows its state only as a word (the artist's Follow): SGRMirrorButton's
// readState and its two symbols. Set before the first -showShuffle:...; -trailingStateChanged redraws it.
@property (nonatomic, copy) BOOL (^trailingState)(BOOL *on);
@property (nonatomic, copy) NSString *trailingOffSymbol;
@property (nonatomic, copy) NSString *trailingOnSymbol;
- (void)trailingStateChanged;
// Drawn when Spotify's leading control has no image to copy; nil, the default, keeps the shuffle glyph. The three
// places are leading, centre and trailing whatever goes in them: a show's are settings, Follow and its bell.
@property (nonatomic, strong) UIImage *leadingFallback;
// Spotify's controls, each drawn from and fired; nil hides that button. Play stays in the middle of the
// page whether the other two are there or not, and right to left the row is mirrored. `trailingFallback` is drawn when Spotify's trailing control
// has no image to copy. `playColor` is the color of the capsule's glyph and word.
- (void)showShuffle:(UIView *)shuffle play:(UIView *)play trailing:(UIView *)trailing
   trailingFallback:(UIImage *)trailingFallback playColor:(UIColor *)playColor;
// The artist's row instead of the three above: a small glass "i" that runs `infoAction`, a round white play over
// Spotify's `play` button, and `trailing` as before, centered as a group. No shuffle. Only a page that asks for
// it gets the round play; the others keep -showShuffle:..., which draws as it always did. `playColor` is the
// color of the play glyph. The glyph is play.fill or pause.fill by `playing`.
- (void)showInfoPlay:(UIView *)play trailing:(UIView *)trailing
    trailingFallback:(UIImage *)trailingFallback playColor:(UIColor *)playColor;
// Artist controls with the optional Pixie release picker beside Follow.
- (void)showArtistInfoPlay:(UIView *)play trailing:(UIView *)trailing
           downloadAction:(void (^)(void))downloadAction playColor:(UIColor *)playColor;
// What the "i" does. Set once, before -showInfoPlay:..., which runs on every pass of the header.
@property (nonatomic, copy) void (^infoAction)(void);
// Whether the round play's context is the one playing and not paused. Set before -showInfoPlay:...;
// -playingStateChanged draws it again when the player reports.
@property (nonatomic, copy) BOOL (^playing)(void);
- (void)playingStateChanged;
// An album's and a playlist's row: Add and Download beside each other after Play, the group centered. Add is nil on a
// playlist of one's own. A Download that Spotify has switched off shows only where there is no Add.
- (void)showShuffle:(UIView *)shuffle play:(UIView *)play add:(UIView *)add
           download:(UIControl *)download playColor:(UIColor *)playColor;
// A picture drawn in the title's place, such as an artist's logo; the title stays its spoken name. nil
// draws the title again.
- (void)showTitleImage:(UIImage *)image;
// The tallest that picture gets, 64 until set; less where a cover ends right above it. Set before the first picture.
@property (nonatomic) CGFloat titleImageMaxHeight;
// For the name in the bar over the page (SGRBarTitle.h): what the title says, and the lower edge in `view` of the title or
// of the picture in its place, NAN before the first layout.
@property (nonatomic, readonly) NSString *titleText;
- (CGFloat)titleBottomIn:(UIView *)view;
// How large it is drawn, 1 as the header would have it, and up to titleImageMostScale, which is 1 where a cover leaves no
// room; and where in the room beside it, -1 all the way left to 1 all the way right, but for one beside a cover (leading).
@property (nonatomic) CGFloat titleImageScale, titleImagePlace;
@property (nonatomic, readonly) CGFloat titleImageMostScale;
@property (nonatomic, copy) void (^titleImageScaled)(void);   // for a page whose own picture ends at this view's top
@property (nonatomic, readonly) UIImageView *titleImageView;   // what draws it
@property (nonatomic, readonly) UIView *titleView;             // the name, or the picture in its place
// A long press of the name, or of the picture in its place, shows this menu; nil from the block, or no block, leaves
// the touch to the page. Set once, before the first touch.
@property (nonatomic, copy) UIMenu *(^titleMenu)(void);
// The height the content wants at `width`, from the top of the title to the bottom of the description.
- (CGFloat)contentHeightForWidth:(CGFloat)width;
// Where the content starts, from the top; 0 keeps it on the bottom edge. Content that would then run past the
// bottom goes back on the bottom edge, the description aside: its room may come a layout pass after it.
@property (nonatomic) CGFloat pinnedTop;
// Kept for the page, which reads them back to tell whether a pass has anything new to hand over: the play color
// it last handed over, and whether it has found Spotify's buttons' row. The info itself never reads them.
@property (nonatomic, strong) UIColor *handedPlayColor;
@property (nonatomic) BOOL rowFound;
@end

// The image view of the leading face on Spotify's creator line `root` -- the playlist header's collaborators
// button, which carries a facepile, or the album header's artist row, which carries an Encore.ImageView: the
// square image view nearest the leading edge, so a badge after the name is not taken for it. nil when there is
// none yet.
UIImageView *SGRCreatorPicture(UIView *root);
