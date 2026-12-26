// Karaoke's quick controls (issue #601): its switch, what it is doing, the vocals' level and, with a voice model that
// tells the instruments apart, a level each for the drums, the bass and the rest. The redesign's ⋯ opens them in a
// popover; on Spotify's own ⋯ sheet they are a row of Speed and pitch's block (SpeedPitchMenu.x) with the vocals' level
// under it while Karaoke is on. Everything else about Karaoke is on its settings page (Shared/Sing/SingSettings.m).
//
// A level moved off as recorded turns Karaoke on, as on the mic in the lyrics. What another control, a new song or a
// route changes shows here at once: Sing's own notification, the player's state and the route's change are what it is
// drawn again by, with no timer. Where Karaoke cannot run on what plays, the levels stand aside and the words say why.
//
// Threading: main thread only.
#import <UIKit/UIKit.h>

@interface SGKaraokePanel : UIView
// A row of the sheet: a glyph before its name, and the vocals' level alone, only while Karaoke is on.
- (instancetype)initInSheet:(BOOL)inSheet;
@property (nonatomic, readonly) CGFloat height;
// The height has changed.
@property (nonatomic, copy) void (^resized)(void);
@end

// The panel for a popover from the ⋯. It scrolls where the screen is shorter than it is.
UIViewController *SGKaraokePanelController(void);
