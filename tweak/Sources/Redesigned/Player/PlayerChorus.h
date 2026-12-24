// The choruses of the song playing, on the redesigned player: a soft lighter stretch in the progress bar for each, and a button
// between the two times that goes to the next. Only for a song whose lyrics, loaded for other reasons, name their
// chorus (SGLyricsChoruses): nothing is asked for and nothing is guessed, and any other song shows neither.
//
//     PlayerChorus.m      what is known of the song playing, the marks and the button
//     PlayerChorusBar.x   both on Spotify's own progress bar and times, the ordinary player's and the AI DJ's
//
// The landscape player (PlayerScrubber.m, PlayerLandscape.x) and the player styles (Theme/) place their own.
// Main thread only.
#import <UIKit/UIKit.h>

// On until switched off; applies at once.
#define SGRKeyPlayerChoruses @"spotifyglass.redesign.player.choruses"

// Watches the player and the lyrics. From the hooks' %ctor.
void SGRChorusStart(void);
// Reads everything again, once the switch has changed.
void SGRChorusRead(void);
// Posted when the marks change, or whether a chorus is still to come.
extern NSNotificationName const SGRChorusDidChangeNotification;
// Each chorus of the song playing as the shares of it where it starts (x) and ends (y); nil for none known.
NSArray<NSValue *> *SGRChorusShares(void);
BOOL SGRChorusAhead(void);
void SGRChorusJump(void);
// The stretches that mark them on a line `length` points long, from start (x) to end (y): none too short to see, and
// two that nearly touch are one.
NSArray<NSValue *> *SGRChorusStretches(CGFloat length);
extern const CGFloat SGRChorusSoftEdge;   // how far a stretch fades in and out within its two ends

// The stretches in a straight bar, white: over the part already played they cannot be seen, so they show what is ahead.
@interface SGRChorusMarks : UIView
// `bar` in the superview's space. Within an animation the stretches grow with the bar.
- (void)placeOn:(CGRect)bar;
@end

// "Chorus" and two chevrons on a chip (PlayerChip.h), in the look of the time beside it. There while a chorus is
// ahead, and it fades as the last one comes.
@interface SGRChorusButton : UIControl
- (void)takeLook:(UILabel *)time;
- (void)placeAt:(CGPoint)middle like:(UILabel *)time;
@property (nonatomic) UIEdgeInsets reach;   // how far past its text it is touched
@property (nonatomic) BOOL fits;            // NO keeps it away where there is no room
@property (nonatomic) BOOL plain;           // without the chip, on a player style's own art (Theme/)
@property (nonatomic, weak) UIView *under;  // the stack that hands it the touches of the unit over it (PlayerChorusBar.x)
@end

// PlayerChorusBar.x: puts the button between the two times of Spotify's duration unit, beside a text of the width
// `beside` that is centered there (0 for none), and answers how far that text moves over for it.
CGFloat SGRChorusPlaceBetween(UIView *unit, UILabel *taken, UILabel *remaining, CGFloat beside);
// Whether a touch at a point of the unit is the button's.
BOOL SGRChorusTakes(UIView *unit, CGPoint point);
