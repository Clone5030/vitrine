// The artist redesign: Spotify's artist page kept, with its list and its controls, decluttered and given the
// header the playlist and album pages have, so the three read as one app.
//
// The page is TemplateKit's TemplateView, id=creator-page (trees/clean/artist/01.txt:26, recorded
// 2026-09-16), not the album's CreativeWorkTemplateView: its header is an ImageHeaderView, the photo, the
// name, the listeners and a row of explore, follow, more, shuffle and play, which Spotify shrinks to a 100pt
// bar pinned at the top as the page scrolls; under it a strip of Music / Video / Merch tabs, each a list.
//
//     ArtistField.x     the photo's field behind the whole page, the page kept clear on it, the tab strip
//                       gone (the Music list is the page), the flags the screen forces
//     ArtistHeader.x    the header: the photo full bleed dissolving into the field, and the Kit's
//                       SGRHeaderInfo over it -- the name, the listeners, About, a round white Play and Follow
//     ArtistSections.x  the sections the Music list carries that are not the artist's music: its videos, and
//                       the Artist pick, the Release Countdown and About when asked
//     ArtistFollow.x    whether the artist is followed, from Spotify's collection, for Follow's glyph
//     ArtistLogo.m      an artist's own logo, picked from the photo library
//     ArtistSettings.m  the Artists page of Mod Settings: the switches below
//
// Every hook installs only while Redesigned UI is on (SGRedesignedUI); the native look's do not then.
// Threading: main thread only.
#import <UIKit/UIKit.h>

// Apple Music's logo in place of the artist's name (ArtistHeader.x); on until switched off.
#define SGRKeyArtistLogo @"spotifyglass.redesign.artist.logo"
// What the redesign takes off the page, on until switched off: the videos in the Music list (ArtistSections.x)
// and the Music / Video / Merch strip (ArtistField.x).
#define SGRKeyArtistHideVideos @"spotifyglass.redesign.artist.hide.videos"
#define SGRKeyArtistHideTabs @"spotifyglass.redesign.artist.hide.tabs"
// And off until switched on, as the native look's hides are: the Artist pick, the Release Countdown and About
// sections of the Music list (ArtistSections.x).
#define SGRKeyArtistHidePick @"spotifyglass.redesign.artist.hide.pick"
#define SGRKeyArtistHideCountdown @"spotifyglass.redesign.artist.hide.countdown"
#define SGRKeyArtistHideAbout @"spotifyglass.redesign.artist.hide.about"
UIViewController *SGRArtistSettingsPage(void);

// The artist page `view` is on, or nil: the TemplateView with the identifier creator-page.
UIView *SGRArtistPageOf(UIView *view);

// ArtistField.x. The field belongs to the page `view` is on.
//
// The color the page's field is showing, SGRNeutralField() before one has been read.
UIColor *SGRArtistFieldColor(UIView *view);
// The artist's photo, for the page's field to take its color from. The same image again is a no-op.
void SGRArtistSetArtwork(UIView *view, UIImage *image);

// ArtistFollow.x. YES once Spotify's collection has said whether the user follows the page's artist, with
// the answer; NO until then. The first call subscribes for the page's lifetime, and `changed` runs on the
// main thread whenever the answer changes.
BOOL SGRArtistFollowing(UIView *page, NSString *moreIdentifier, BOOL *following, void (^changed)(void));

// The artist the page is for (spotify:artist:<id>), from its controller or the header's ⋯ identifier; nil until known.
NSURL *SGRArtistURI(UIView *page, NSString *moreIdentifier);
// ArtistFollow.x. Whether the player is playing, not paused, in this artist's context.
BOOL SGRArtistPlaying(UIView *page, NSString *moreIdentifier);
// ArtistFollow.x. The page's artist id (the base-62 part of its spotify:artist: URI), nil when it has none or one
// that is not letters and digits.
NSString *SGRArtistID(UIView *page, NSString *moreIdentifier);

// ArtistLogo.m. The artist's own logo, a picture the user picks, kept as Application Support/Vitrine/Logos/<artist id>.png.
// ArtistHeader.x shows it in place of Apple Music's logo and the name, and offers the pick and the removal on a long
// press of the name. The load and the pick's `done` run their blocks on the main thread; `done` not at all when
// the pick could not be read or written.
BOOL SGRArtistHasLogo(NSString *artistID);
void SGRArtistLoadLogo(NSString *artistID, void (^done)(UIImage *logo));
void SGRArtistPickLogo(NSString *artistID, void (^done)(void));
void SGRArtistRemoveLogo(NSString *artistID);
// Whether the own logo is shown in white (its shape kept, its colors not), a choice kept per artist and dropped with the logo.
BOOL SGRArtistLogoIsWhite(NSString *artistID);
void SGRArtistSetLogoWhite(NSString *artistID, BOOL white);

// ArtistAbout.x: the About card in `cell` on glass, its gray and its Follow button's ring gone. Cheap on a cell that
// is not About's.
void SGRArtistDressAbout(UIView *cell);
