// Player styles: the redesigned player drawn as something else, picked on the Player page (Standard, the default, is the
// player as Redesigned/Player builds it). Each style is one opaque view over the player's own screen, with its own
// backdrop, type, progress and buttons, all drawn in code (SkinTextures.m); nothing in it is a picture file.
//
//     PlayerSkin.x         puts the view in the player's list, decides when it shows, the status bar's color
//     SkinView.m           what every style shares: the song, the clock, the lyrics lines, the buttons' actions, the gate
//                          on anything that moves
//     SkinControls.m       the round and square buttons, and a progress line of any shape that seeks
//     SkinTextures.m       the drawings: the two ink print, the dot matrix, the record, the water
//     SkinPrint.m, SkinRecord.m, SkinHandheld.m, SkinWater.m      four of the styles
//     SkinAmp.m, SkinMedia9.m, SkinMedia11.m                      the three retro ones, on what SkinRetro.m gives them
//     SkinArt.m, SkinVis.m  their drawing helpers and visualizations
//     SkinPictures.m       the small drawings on the settings cards
//
// The view is inside the player's list, so Spotify's pull to close and the redesign's open and close (PlayerMorph.x)
// carry it along. Spotify's controls stay laid out under it: like, ⋯, close, device and queue are Spotify's own
// buttons, fired from the style's. It shows for songs and local files on an upright iPhone width. Podcasts, ads, the
// AI DJ, a music video and wide screens keep the Standard player, and so do the open lyrics, which the style fades
// away for.
//
// A pick applies at once (SGRPlayerSkinFollowStyle). Until one other than Standard is in effect no hook of PlayerSkin.x
// is installed and nothing here runs. Main thread only.
#import <UIKit/UIKit.h>

#define SGRKeyPlayerStyle @"spotifyglass.redesign.player.style"
typedef NS_ENUM(NSInteger, SGRPlayerStyle) {
    SGRPlayerStyleStandard,
    SGRPlayerStylePrint,      // two inks on paper: the cover as coarse dots
    SGRPlayerStyleRecord,     // the cover as the label of a turning record
    SGRPlayerStyleHandheld,   // a gray music player with a round dot matrix screen and keys
    SGRPlayerStyleWater,      // the cover sinking into deep water
    SGRPlayerStyleAmp,        // a small pixel player of the late nineties, its windows stacked
    SGRPlayerStyleMedia9,     // the blue skinned media player of the early two thousands, with its visualizations
    SGRPlayerStyleMedia11,    // its glossy black successor
};

// The style picked, Standard on an iPad: no style is made for one, and one stored there (settings imported from an iPhone)
// is kept but does nothing.
SGRPlayerStyle SGRPlayerStylePicked(void);
BOOL SGRPlayerStylesFitDevice(void);

@class SGModRow;
// The Player page's row (Player/PlayerSettings.m), not shown on an iPad.
SGModRow *SGRPlayerStyleRow(void);
UIImage *SGRPlayerStylePicture(SGRPlayerStyle style, CGSize size);

// Whether a style covers the player now. Both of these return at once with Standard.
BOOL SGRPlayerSkinShowing(void);
// Whether the player open now is one a style can cover, were the lyrics and a music video not up.
BOOL SGRPlayerSkinFits(void);
// The style stored was changed: the open player crosses over to it.
void SGRPlayerSkinFollowStyle(void);
// The lyrics opened, closed or came in (PlayerFooter.x), or Spotify's music video came or went (PlayerMotion.x).
void SGRPlayerSkinUpdate(void);
// "Devices" for the player's ⋯ menu (Player/PlayerMenu.m) while a style with no device button covers it, else nil.
UIAction *SGRPlayerSkinDeviceItem(void);
