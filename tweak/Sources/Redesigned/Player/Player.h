// The player redesign (screen key "player"): Spotify's full screen player kept, with its controller,
// units, controls and card list, and restyled from the Kit. Every control stays Spotify's own, so its
// action, state and accessibility do too; the redesign adds the artwork field behind it, glass behind
// the header buttons, bare glyphs for previous, play and next, a lyrics glyph in the footer, and one
// screen with nothing under it: every card is collapsed and the player does not scroll. The lyrics
// come to the player itself, the way the Music app shows them, when the lyrics glyph is tapped.
//
//     PlayerField.x      the switch's flags and rows, the field in the background plane, the cover it reads
//     PlayerArtwork.x    the cover's corners, shadow and paused shrink; the lyric preview as Spotify's setting has it
//     PlayerHeader.x     the grabber in place of the down arrow, and the ⋯ at the end of the title row
//     PlayerTitle.x      the title and the artist in the Music app's type
//     PlayerControls.x   previous, play and next as bare glyphs, shuffle and repeat hidden on request, monospaced times
//     PlayerQuality.x    the streaming quality on a chip between the times, off until switched on; a tap opens
//                        PlayerQualityMenu.x, the levels to pick from
//     PlayerChorus.h     a mark over the progress bar for each chorus, and the button to the next one between the times
//     PlayerFooter.x     share gone, lyrics, Connect and queue as one row of three glyphs
//     PlayerVolume.m     the volume slider between the controls and the footer: this iPhone's, or the Connect device's
//     DJPlayer.x         the AI DJ's player (its own units): skip glyphs, a four glyph footer row, over the shared
//                        play glyph, lowered row and Connect of PlayerControls.x and PlayerFooter.x
//     PlayerCards.x      every card under the player collapsed, so the list closes up
//     PlayerScroll.x     the list held at its top, so the player is one screen and cannot be scrolled up,
//                        and its pull held off while the progress bar is scrubbed
//     PlayerLyrics.x     the lyrics in the player: the cover as a thumbnail, the title up beside it
//     PlayerQueue.m      the queue where the lyrics go: what played, was queued and comes, moved, removed and cleared through
//                        Shared/Player/SGQueueEdit.h
//     PlayerLyricLine.x  the line being sung over the progress bar (SGRLyricLine.h), and the room it stands in
//     PlayerGestures.x   the gestures' hookup
//     PlayerMorph.x      the open and close grown out of the now playing bar's card, the cover flown
//     PlayerMotion.x     Animated artwork: the Canvas or Apple Music's animated cover behind the player
//     PlayerVisualiser.m the Visualizer background: a calm spectrum of the song in the cover's colors, read
//                        through SGRSpectrum.m from the audio effects' tap on Spotify's output
//     PlayerLandscape.x  the player turned sideways with the phone, on a screen of its own, with PlayerLandscapeCover.m
//                        (the cover fading into the background) and PlayerScrubber.m (its progress bar)
//     PlayerMenu.m       the more button's system menu: Share, Add to playlist and Add to queue on top, then
//                        speed, pitch and reverb, Customize Player, and Spotify's other rows
//                        under More (Redesigned/ContextMenu)
//     PlayerCustomize.m  Customize Player: the player's look in a sheet under the cover, changed as it is picked
//     PlayerSettings.m   the Player page in Mod Settings, led by a showcase of the player
//     PlayerFree.x       a Spotify Free account given the player mode these units belong to
//
// Speed and pitch, once the redesign's own, are Shared/Player/SpeedPitch.h's; PlayerHeader.x still hands
// the more button over, so a menu opened from it is taken for the player's, and hands it to PlayerMenu.m,
// which opens it as the system menu.
//
// Every hook installs only while Redesigned UI is on (SGRedesignedUI); the native look's do not then.
// Threading: main thread only.
#import <UIKit/UIKit.h>

@class SGRArtworkField, SGRGlyphButton, SGRGlyphView, SGRShadowPlate;

// What is behind the player, chosen on the Player page (PlayerSettings.m).
// SGRKeyPlayerMotion is the switch the choice replaced: until a choice is stored, it picks Still or Colors.
#define SGRKeyPlayerBackground @"spotifyglass.redesign.player.background"
#define SGRKeyPlayerMotion @"spotifyglass.redesign.player.movingBackground"
typedef NS_ENUM(NSInteger, SGRPlayerBackgroundKind) {
    SGRPlayerBackgroundStill,      // the artwork blurred and held still
    SGRPlayerBackgroundColours,    // the artwork's colors drifting (SGRFlow.h)
    SGRPlayerBackgroundFluid,      // the artwork itself blurred and turning (SGRFluid.h)
    SGRPlayerBackgroundAnimated,   // the track's Canvas or Apple Music's animated cover, over Fluid (PlayerMotion.x)
    SGRPlayerBackgroundVisualiser, // a spectrum of the song over Fluid held still (PlayerVisualiser.m)
    SGRPlayerBackgroundBlack,      // plain black, nothing moving; last, so stored choices keep their meaning
    SGRPlayerBackgroundPhoto,      // a picture of the user's over black, nothing moving (PlayerPhoto.m)
};
// Applies at once (SGRPlayerMenuSetBackground).
SGRPlayerBackgroundKind SGRPlayerBackground(void);
// The names of the choices, in order.
NSArray<NSString *> *SGRPlayerBackgroundNames(void);
// A small drawing of one, filling `size`, into the current context.
void SGRPlayerBackgroundDraw(SGRPlayerBackgroundKind kind, CGSize size);
// The Player page's row of them, a swatch for each; `picked` runs once a new one is in effect (BackgroundPictures.m).
@class SGModRow;
SGModRow *SGRPlayerBackgroundRow(void (^picked)(void));

// The field behind the player, nil until the player has laid out once (PlayerField.x).
SGRArtworkField *SGRPlayerField(void);
// Holds the field still, or lets it move, for what is over it now: a paused song, an Animated artwork clip, the
// Visualizer (PlayerField.x).
void SGRPlayerHoldField(void);
// Sets the field up again for the background chosen, after the ⋯ menu switched it (PlayerField.x).
void SGRPlayerFieldApplyBackground(void);
// Sets a field up as `background`: Colors flows, the kinds from Fluid to the Visualizer are the Fluid field, Black is
// plain and Photo is the stored picture over black (plain black while there is none).
void SGRPlayerFieldSetBackground(SGRArtworkField *field, SGRPlayerBackgroundKind background);

#pragma mark - the Photo background (PlayerPhoto.m)

// The stored picture, decoded once off the main thread and kept; nil when none was picked and until it is decoded
// (the player's field gets it then).
// YES once the user has picked a photo (present on disk or already decoded), even before SGRPlayerPhoto() finishes decoding.
BOOL SGRPlayerHasPhoto(void);
UIImage *SGRPlayerPhoto(void);
// Posted on main once the stored picture is decoded, for a field that asked before.
#define SGRPlayerPhotoDidLoadNotification @"Vitrine.PlayerPhotoDidLoad"
// Opens the system photo picker over the top controller. The picked image replaces the stored one, then `done`
// runs on main. A picture that cannot be read or written is logged, leaves the old one and does not run `done`.
void SGRPlayerPickPhoto(void (^done)(void));

#pragma mark - the rows under the cover (PlayerRows.m)

// Their margin from the stack's sides: on an iPhone what makes the Music app's 32 from the player's, and Spotify's own
// where the player is a page that scrolls (an iPad's, a video's) and in the AI DJ's.
CGFloat SGRPlayerSide(UIStackView *stack);
// Whether SGRPlayerSpaceRows gives `stack` the Music app's places.
BOOL SGRPlayerSpacesRows(UIStackView *stack);
// Puts the rows of Spotify's bottom stack on that margin and spreads them. `controls` is the arranged view of the play
// button's row.
void SGRPlayerSpaceRows(UIStackView *stack, UIView *controls);

#pragma mark - the cover (PlayerArtwork.x)

// The sideways list of covers behind the player, nil until one has laid out.
UIView *SGRPlayerCoverList(void);
// The cover on screen as it is drawn, its paused shrink included, in `host`'s coordinates; CGRectNull
// when no cover has laid out.
CGRect SGRPlayerCoverFrameIn(UIView *host);
// The cover on screen as a picture of what Spotify draws there, for when no artwork has been read; nil when no cover
// has laid out.
UIImage *SGRPlayerCoverPicture(void);
// The scale the cover is drawn at: its size while playing, the shrink of that while paused, so a stand-in can draw its
// corners the size the cover's are.
CGFloat SGRPlayerCoverScale(void);
// The shadow of the cover as it is now, playing or paused, on the plate of a stand-in that is drawn at its own size.
void SGRPlayerShadeCover(SGRShadowPlate *plate);
// The cover's look: a card with rounded (0) or square (1) corners, or the whole top of the player (2, Full width,
// PlayerMotion.x), where whatever still shows a card shows the rounded one. And its size in percent of the room the player gives it. Both
// apply at once with SGRPlayerCoverLookChanged. The corner radius is the unscaled cover's.
#define SGRKeyPlayerCoverShape @"spotifyglass.redesign.player.coverShape"
#define SGRKeyPlayerCoverSize @"spotifyglass.redesign.player.coverSize"
static const NSInteger SGRPlayerCoverSizeLeast = 70;
NSInteger SGRPlayerCoverSize(void);
CGFloat SGRPlayerCoverRadius(void);
// Full width is picked, on an iPhone; and whether that is for what `uri` names: a song, a local file's too.
BOOL SGRPlayerCoverFills(void);
BOOL SGRPlayerCoverFillsFor(NSString *uri);
void SGRPlayerCoverLookChanged(void);
// The band that cover sits in -- the room the player gives its artwork, between the header row and the
// title -- in `host`'s coordinates; CGRectNull when no cover has laid out.
CGRect SGRPlayerArtworkAreaIn(UIView *host);
// Hides the cover on screen and its shadow, or shows them again, for a stand-in to fly in its place
// (PlayerMorph.x). Until NO, every cover laid out on screen is hidden too, the first open's included.
void SGRPlayerSetCoverHidden(BOOL hidden);

#pragma mark - the lyrics in the player (PlayerLyrics.x)

BOOL SGRPlayerLyricsAvailable(void);
// None yet, but they are being looked for: the button works, and the page says so until they are here.
BOOL SGRPlayerLyricsComing(void);
BOOL SGRPlayerLyricsOpen(void);
// The queue in the lyrics' place (PlayerQueue.h): on until switched off.
#define SGRKeyPlayerQueue @"spotifyglass.redesign.player.queue"
BOOL SGRPlayerQueueOpen(void);
// Whether the cover is the thumbnail, with the lyrics or the queue under it.
BOOL SGRPlayerStageOpen(void);
// Opens the queue in the player, in the lyrics' place when they are up, or puts the cover back. NO when Spotify's own page is
// to open instead.
BOOL SGRPlayerToggleQueue(void);
// The listener touched the player: lyrics that the DJ's words put away do not come back with the song.
void SGRPlayerLyricsStayAway(void);
// Opens the transcript of the podcast episode playing, which stands in for lyrics. NO for anything else.
BOOL SGRPlayerOpenTranscript(void);
// The thumbnail on screen while the lyrics are open, in `host`'s coordinates; CGRectNull when lyrics are closed
// or the thumbnail has not laid out.
CGRect SGRPlayerLyricsThumbFrameIn(UIView *host);
// Hides the lyrics thumbnail (or shows it again) while PlayerMorph.x flies a stand-in cover in its place.
void SGRPlayerSetLyricsThumbHidden(BOOL hidden);
// YES when the lyrics thumbnail is visible (open and not faded out while controls auto-hide).
BOOL SGRPlayerLyricsThumbShown(void);
// Hides a control that does not fit or while the lines are alone; records it in sg_faded when it fits.
BOOL SGRPlayerLyricsFadeView(UIView *view, BOOL fits);
// Shows them, or puts the cover back; does nothing when there are none to show.
void SGRPlayerToggleLyrics(void);
// Called by PlayerLyrics.x whenever either of those two changed, so the footer's lyrics glyph follows
// (PlayerFooter.x). It returns at once when nothing changed.
void SGRPlayerLyricsChanged(void);
// The line being sung, over the progress bar (PlayerLyricLine.x): on until switched off, read once a launch. Wanted is
// whether the song playing has timed lyrics for it and Spotify's own switch for lyrics in the player is on.
#define SGRKeyPlayerLyricLine @"spotifyglass.redesign.player.lyricLine"
BOOL SGRPlayerLyricLineOn(void);
BOOL SGRPlayerLyricLineWanted(void);
// Spotify's switch, as it is stored now. Only Spotify writes it.
BOOL SGRPlayerLyricsSwitchedOff(void);
// The room the line stands in, or Spotify's preview with it switched off, and how much of it `stack` has now.
CGFloat SGRPlayerLyricLineRoom(void);
CGFloat SGRPlayerLyricLineGiven(UIStackView *stack);
// After the lyrics came, went, opened or closed, and after the opening player's layers were held (PlayerMorph.x).
void SGRPlayerLyricLineUpdate(void);
// The landscape player makes room for its own, or takes it back (PlayerLandscape.x).
void SGRPlayerLandscapeLyricLineChanged(void);
// The lyrics glyph of the footer, made on first ask in `host` and kept there; the ordinary player's footer
// (PlayerFooter.x) and the AI DJ's (DJPlayer.x) share it. Only the one asked for last is followed by
// SGRPlayerLyricsChanged, which is the footer on screen: each layout of a footer asks again.
SGRGlyphButton *SGRPlayerLyricsGlyphIn(UIView *host);
// The one that is followed now, or nil. Makes nothing.
SGRGlyphButton *SGRPlayerLyricsGlyph(void);
// An Endless_DJMusicImpl class of the AI DJ's player by its Swift name, under the mangled spelling or the
// dotted one the trees print; nil when the app has neither.
static inline Class SGRDJClass(NSString *name) {
    NSString *module = @"Endless_DJMusicImpl";
    NSString *mangled = [NSString stringWithFormat:@"_TtC%lu%@%lu%@", (unsigned long)module.length, module, (unsigned long)name.length, name];
    return NSClassFromString(mangled) ?: NSClassFromString([NSString stringWithFormat:@"%@.%@", module, name]);
}
// What fades a few seconds after the last touch while the lyrics play, as the lines grow into the room
// (PlayerLyrics.x): nothing, everything but the lines, or the controls under the title row alone. A scroll
// on through the lines hides the same views, everything when the choice is Off, and a scroll back brings them
// back. The key was a switch first: its NO and YES are the first two indexes, and unset reads as the switch did.
#define SGRKeyLyricsAutoHide @"spotifyglass.redesign.lyrics.autoHide"
typedef NS_ENUM(NSInteger, SGRLyricsHide) { SGRLyricsHideOff, SGRLyricsHideAll, SGRLyricsHideControls };
SGRLyricsHide SGRLyricsHideMode(void);
@class SGModRow;
// The Lyrics page's choice of it (PlayerSettings.m).
SGModRow *SGRLyricsHideRow(void);

// A volume slider under the controls (PlayerVolume.m): this iPhone's, or the Connect device's.
// On until switched off. Placed by the footer's layout, between the controls (`controls`) and the footer row
// (`row`), both arranged in Spotify's bottom stack, `margin` in from each side.
#define SGRKeyPlayerVolume @"spotifyglass.redesign.player.volume"
// Spotify's sound read into SGRSpectrum.h while anything asks: each YES is paired with a NO (PlayerVisualiser.m).
void SGRPlayerSoundWanted(BOOL wanted);

BOOL SGRPlayerVolumeOn(void);
// The same slider for a player style (Theme/): `ink` up to a white knob, `empty` past it, no speakers at its ends.
UIControl *SGRPlayerVolumeRowInked(UIColor *ink, UIColor *empty);
// An inked row's white dot drawn as `picture` instead, at the picture's size.
void SGRPlayerVolumeRowKnob(UIControl *row, UIImage *picture);
// An inked row's track as a square bar `height` tall that doesn't grow when held: `full` shows up to the value over `empty`,
// each a picture of the whole track.
void SGRPlayerVolumeRowBar(UIControl *row, CGFloat height, UIImage *full, UIImage *empty);
// YES when the row shows; NO when it is off, has no controls to sit under or no room between them and the footer.
BOOL SGRPlayerPlaceVolume(UIView *stack, UIView *controls, UIView *row, CGFloat margin);
// Called after any slider's setValue:animated: (PlayerFooter.x), so the row follows its hidden system slider.
void SGRPlayerVolumeSliderSet(UISlider *slider);
// Spotify's Connect volume service (`_TtC18Connect_VolumeImpl10VolumeImpl`) and aggregator
// (`_TtC22Connect_AggregatorImpl24ConnectAggregatorService`), handed over from PlayerFooter.x so the row
// shows and moves the Connect device's volume while one plays.
void SGRPlayerConnectVolumeInit(void);
void SGRPlayerConnectVolumeProvided(id volume);
void SGRPlayerConnectAggregatorProvided(id aggregator);
void SGRPlayerConnectEntityChanged(id aggregator, id entity);
BOOL SGRPlayerConnectVolumeActive(void);

// Follow the cover (PlayerCoverAccent.x): the player's lit controls painted in the cover's color instead of the accent.
// Off until switched on, read at launch. The cover's color (a gray one gives the accent back), and a paint of Spotify's
// bottom stack, which the footer's layout asks for.
#define SGRKeyPlayerFollowsCover @"spotifyglass.redesign.player.followsCover"
BOOL SGRPlayerFollowsCover(void);
void SGRPlayerSetCoverAccent(UIColor *cover);
void SGRPlayerPaintCover(UIView *stack);

// Shuffle and repeat left out of the controls (PlayerControls.x), each by its own switch under On the player, the
// way the Music app keeps them off its main controls. Shown until switched off, read at launch. The buttons go by alpha
// and keep their slots. With one gone, previous, play and next stay where they are, centered; with both gone,
// previous and next move out a quarter of the row either side of play, as the Music app spaces them (issue #162).
#define SGRKeyPlayerHideShuffle @"spotifyglass.redesign.player.hideShuffle"
#define SGRKeyPlayerHideRepeat @"spotifyglass.redesign.player.hideRepeat"

// Spotify's icons in the footer row (PlayerFooter.x, DJPlayer.x): Connect and the queue keep Spotify's own glyphs
// instead of the Music app's, Lyrics and the AI DJ's Queue draw Spotify's Encore glyphs, and the AI DJ's button keeps
// its blue disc instead of the waveform. Off until switched on, read at launch.
#define SGRKeyPlayerSpotifyIcons @"spotifyglass.redesign.player.spotifyIcons"
BOOL SGRPlayerSpotifyIcons(void);

// Color the device button in the footer row (PlayerFooter.x): when on, Connect's stand-in lights in the accent
// color (or the cover's, PlayerCoverAccent.x) while Spotify plays on another device or output, as Spotify does.
// On until switched off; when off, Connect's stand-in keeps the Music app's uniform footer color. Applies at once.
#define SGRKeyPlayerLitDevice @"spotifyglass.redesign.player.litDevice"
void SGRPlayerRefreshConnect(void);
// Spotify's Encore glyph `name` (an SPTEncoreIcon class method: "lyrics", "queue") centered in `button` in place of its
// symbol, which is hidden; kept on the button, so a second call hands back the same view. Nil if Spotify has none.
UIView *SGRPlayerEncoreGlyphIn(SGRGlyphButton *button, NSString *name);

// The player turns sideways with the phone onto a landscape screen of its own (PlayerLandscape.x). On until switched
// off. The key was the landscape lyrics' alone, and stays theirs: who had those off has no player that turns.
#define SGRKeyLyricsLandscape @"spotifyglass.redesign.lyrics.landscape"
// The screen stays on while the lyrics are open and a song plays (PlayerLyrics.x). On until switched off. Applies when the
// lyrics next open or the player next changes.
#define SGRKeyLyricsKeepAwake @"spotifyglass.redesign.lyrics.keepAwake"
// Leave the lyrics open when the player minimizes (PlayerLyrics.x). Off until switched on.
#define SGRKeyLyricsKeepOnMinimize @"spotifyglass.redesign.lyrics.keepOnMinimize"
// Shown or put away by hand, for the harness and the driver.
void SGRPlayerShowLandscape(BOOL show);
// The lyrics opened or closed, or the playing track's lines came in or turned out to be none (PlayerFooter.x,
// PlayerLyrics.x): the landscape screen shows them as the portrait player does.
void SGRPlayerLandscapeLyricsChanged(void);
// Spotify's music video came up in the player or went (PlayerMotion.x): the landscape screen has no place for it.
void SGRPlayerLandscapeVideoChanged(void);
// The ⋯ menu switched the background (PlayerVisualiser.m).
void SGRPlayerLandscapeBackgroundChanged(void);

// What the landscape screen takes from the portrait player, which goes on under it:
// SPTNowPlayingView, where Spotify's own buttons are looked up; nil until the player has laid out (PlayerLyrics.x).
UIView *SGRPlayerSpotifyView(void);
// A sheet, a menu or an alert over the player (PlayerLyrics.x).
BOOL SGRPlayerCoveredBySheet(void);
// Spotify's music video is on in the player (PlayerMotion.x).
BOOL SGRPlayerVideoShowing(void);
// The animated artwork's clip while there is one, and its first frame (PlayerMotion.x). The notification is posted on
// the main thread, object nil, as a clip comes in or goes.
NSURL *SGRPlayerMotionClip(UIImage **poster);
extern NSNotificationName const SGRPlayerMotionDidChangeNotification;
// A volume row of its own (PlayerVolume.m).
UIControl *SGRPlayerMakeVolumeRow(void);
// A lyrics button as the footer's, and what keeps one showing whether the lyrics are open and there to open
// (PlayerFooter.x).
SGRGlyphButton *SGRPlayerMakeLyricsButton(void);
void SGRPlayerLyricsButtonFollow(SGRGlyphButton *button);
// Connect: the glyph of what the audio plays through on `glyph`, the device's name (nil for the phone's own speaker), and
// Spotify's device picker. The notification is posted on the main thread, object nil, when the
// device may have changed (PlayerFooter.x).
void SGRPlayerShowRoute(SGRGlyphView *glyph);
NSString *SGRPlayerRouteName(void);
BOOL SGRPlayerPlaysElsewhere(void);   // on another Connect device
void SGRPlayerOpenConnect(void);
extern NSNotificationName const SGRPlayerRouteDidChangeNotification;

// Device name (PlayerDeviceName.m): that name under the device button of the upright player and of the player styles that
// have one. Off until switched on; SGRPlayerDeviceNameChanged after the switch applies it at once.
#define SGRKeyPlayerDeviceName @"spotifyglass.redesign.player.deviceName"
void SGRPlayerDeviceNameChanged(void);
// The name, hidden while the switch is off or the phone's own speaker plays. It keeps itself up to date, and a tap opens
// the device picker. The text is at the top of its bounds, in the middle.
@interface SGRDeviceName : UIControl
@property (nonatomic) UIFont *font;
@property (nonatomic) UIColor *textColor;
- (void)refresh;
@end
// Under `glyph`, Connect's in the footer `row`, whose next glyph is `spacing` away. SGRPlayerDeviceNameIn is the one in
// `row`, nil if none was ever shown.
void SGRPlayerPlaceDeviceName(UIView *row, UIView *glyph, CGFloat spacing);
SGRDeviceName *SGRPlayerDeviceNameIn(UIView *row);
// The color of a lit control: the accent, or the cover's with Follow the cover (PlayerCoverAccent.x).
UIColor *SGRPlayerLitColor(void);
// The player's ⋯ menu on the landscape screen's own ⋯, whose touch up inside runs Spotify's, with the way back first
// (PlayerMenu.m).
void SGRPlayerLandscapeMenuWatch(UIView *button, void (^turnBack)(void));

// The animated artwork follows the lyrics: blurred behind them (PlayerMotion.x).
void SGRPlayerMotionLyricsChanged(void);
// The field was laid out (PlayerField.x): the clip goes onto it, and the cover is hidden or shown again.
void SGRPlayerMotionFieldLaidOut(void);
// A cover in the player laid out: hides it while a clip plays.
void SGRPlayerMotionCoverLaidOut(void);
// A clip is playing in place of the cover.
BOOL SGRPlayerMotionShowing(void);
// A clip or a full width cover is in the card's place, which is then hidden: the lyrics' thumbnail and the open's
// flown cover fade where they are rather than flying to or from it.
BOOL SGRPlayerCoverReplaced(void);
// The cover's shape was changed, or the playing song's cover came in: shows it at full width, or the card.
void SGRPlayerMotionFollowCover(void);
// A view that draws `cover` as the player does at full width, its own bounds filled, for the Player page's showcase;
// `last` is the one it got before, or nil.
UIView *SGRPlayerCoverPreview(UIView *last, UIImage *cover);
// Lets the playing track's clip go, and looks it up again when the background is now Animated. For the ⋯ menu's
// switches, after they store the background.
void SGRPlayerMotionFollowBackground(void);
// A view of its own playing that clip, drawn as the player draws it (its foot, the blur under the controls),
// for the Player page's showcase. It plays only in a window, like the player's. While the player has no clip
// it is the playing track's, which the page looks up itself, by the player's sources and Low Data Mode, into
// the store the player reads too: nil until it is in, and with `arrived` given the lookup starts, and
// `arrived` runs once on the main queue when a call would return it (never when nothing is found, or the
// track changed). Without `arrived` it only answers with a clip already in.
UIView *SGRPlayerMotionPreview(void (^arrived)(void));
// How dark the clip is drawn (the dim's opacity, where its gradient is whole) for white text over it to keep
// 4.5:1, or 7:1 with `contrast` (Increase Contrast), when `luminance` is the clip's bright end, its 75th
// percentile of linear luminance; between 0.10 and 0.80, 0.15 more while the lyrics are up.
CGFloat SGRPlayerClipDim(CGFloat luminance, BOOL contrast, BOOL lyrics);

#pragma mark - the Visualizer (PlayerVisualiser.m)

BOOL SGRPlayerVisualiserShowing(void);
// Puts the hills on the field or takes them off as the background says, lays them out, and blurs them while the
// lyrics are open. Called on every layout pass of the field (PlayerField.x), when the lyrics come or go
// (PlayerFooter.x), and when the ⋯ menu switches the background (PlayerMotion.x and here); cheap when nothing
// changed.
void SGRPlayerVisualiserUpdate(void);
// A view of its own drawing the same hills, for the Player page's showcase. It moves only in a window.
UIView *SGRPlayerVisualiserPreview(void);
// Switches the background to `kind`, from Customize Player or the Player page.
void SGRPlayerMenuSetBackground(SGRPlayerBackgroundKind kind);

#pragma mark - Customize Player (PlayerCustomize.m)

// The item of the player's ⋯ (`more`, the one the menu opened from) that opens it.
UIAction *SGRPlayerCustomizeItem(UIView *more);
// Shape and size of the cover, for the Player page and the sheet; `changed` runs once a new one is in effect.
NSArray<SGModRow *> *SGRPlayerCoverRows(void (^changed)(void));

#pragma mark - Mod Settings (PlayerSettings.m)

// The redesign's Player page: a card of the player over the background chosen and the control that picks
// it, the background's rows and the Mini player section under it, then `more`, the sections either look
// shares (App/Pages.m).
UIViewController *SGRPlayerSettingsPage(NSArray *beforeControls, id onPlayer, NSArray *more);

// Alpha 0, no touches, hidden from accessibility, set again on every call: for Spotify's Swift views,
// which SGRSuppress cannot keep (PlayerControls.x).
void SGRPlayerVanish(UIView *view);

// The play glyph over the play button in `host`, a controls unit's view: the ordinary player's
// (PlayerControls.x) and the AI DJ's (DJPlayer.x) share it, with its state, spinner and tap handling.
void SGRPlayerPlayGlyphIn(UIView *host);

// The footer's shared parts (PlayerFooter.x), for the AI DJ's footer (DJPlayer.x). `row` is the footer unit's view:
// moved down over the home indicator with the controls following, the volume row and Follow the cover placed.
void SGRPlayerLowerRow(UIView *row);
// Connect's glyph in `connect`, laid out and with the device name hidden; nil while it has no size yet, and `host`
// then lays out again on the next turn of the run loop. Leave Connect where it is while it is nil.
UIView *SGRPlayerConnectGlyphIn(UIView *host, UIView *connect);
// Connect's touches only in a 44pt square over its glyph: `holder` is the view of the footer that holds Connect, whose
// own view reaches far past the glyph (over Queue and the DJ button once the glyph is moved).
void SGRPlayerCoverConnect(UIView *holder, UIView *glyph);
// Translates `arranged`, a view a stack arranges, so that `point` of `view` inside it lands at `x` in `host`: a transform
// survives the stack laying it out again, and the arranged view takes its touches along. Measured where the stack put
// it, its own transform left out, which is returned (-1 for no `arranged`). The footer's glyphs (PlayerFooter.x) and
// previous and next with shuffle and repeat both hidden (PlayerControls.x) move by it.
CGFloat SGRPlayerTranslateArranged(UIView *arranged, UIView *view, CGPoint point, UIView *host, CGFloat x);
// Whether a control is drawn lit: in the accent, judged as Follow the cover judges what it repaints.
BOOL SGRPlayerAccentLike(UIColor *color);
// The color an image is drawn in: the average of its opaque pixels, read once at 16 by 16 and kept on the image; nil
// for one with too few.
UIColor *SGRPlayerImageInk(UIImage *image);

// The tap to seek around the progress bar (PlayerControls.x), apart for the harness: whether a tap at `point`
// in the duration unit's view seeks, and the share of the song a point on the slider stands for, measured
// over the thumb's travel (NAN while the slider has no width).
BOOL SGRSeekTapLands(UIView *unit, UISlider *slider, CGPoint point);
CGFloat SGRSeekShareAt(UISlider *slider, CGPoint point);
// Another seek has the say from here: a tap on the bar just before it does not check, and repeat, its own.
void SGRSeekTapForget(void);

// The more button's menu opens as the system menu with the player's own items (PlayerMenu.m). Called from
// PlayerHeader.x with Spotify's more button and the title row's on every pass; watching one again changes nothing.
void SGRPlayerMenuWatch(UIView *button);
// A hold on the footer's lyrics button brings up the song's Lyrics Source and Lyrics Timing (PlayerMenu.m).
void SGRPlayerLyricsMenuWatch(UIView *button);
// The same for the AI DJ's player, whose sheet has rows of its own.
void SGRDJPlayerMenuWatch(UIView *button);
// The information unit's pass: puts the ⋯ at the end of its title row (PlayerHeader.x).
void SGRPlayerTitleRowLaidOut(UIViewController *unit);

// The title's and the artist's type and the artist's color over `field`, no larger than `largest` (PlayerTitle.x).
UIFont *SGRPlayerTitleFont(UIContentSizeCategory largest);
UIFont *SGRPlayerArtistFont(UIContentSizeCategory largest);
UIColor *SGRPlayerArtistColor(SGRArtworkField *field);
// The title, given by its label, with the artist and the badges under it: small, as beside the lyrics' cover, or full size.
void SGRPlayerPlaceTitle(UIView *title, BOOL small);
// How much of the row the two lines have, from where they start: beside the lyrics' cover, less than their own width.
// A line longer than that scrolls within it.
void SGRPlayerTitleRoom(UIView *title, CGFloat width);
