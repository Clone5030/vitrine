// Small drawings of the redesign's pages, for the rows of Mod Settings that show what an option does
// (SGPictureRow, SGModRow.looks). The art in them is ours.
#import <UIKit/UIKit.h>

@class SGModRow;

typedef NS_ENUM(NSInteger, SGRMiniature) {
    SGRMiniatureSquareCover,   // a page led by a square cover
    SGRMiniatureFullCover,     // a page whose cover fills the top
    SGRMiniatureTracks,        // a track list
    SGRMiniatureTrackNumbers,  // with a number before each title
    SGRMiniaturePlayCounts,    // or with a count under each title
    SGRMiniatureNoNote,        // an album's cover over its tracks
    SGRMiniatureNote,          // with a note between them
    SGRMiniatureDiscCover,     // a page led by a square cover with a disc out from behind it
    SGRMiniatureArtistName,    // an artist's page with the name in plain type
    SGRMiniatureArtistLogo,    // and with the artist's logo
    SGRMiniatureArtists,       // a list of artists
    SGRMiniatureAIBadge,       // and one of them with an AI badge
    SGRMiniatureCircledTick,   // a track list, the saved ones with a tick in a circle and one to add with a circled plus
    SGRMiniaturePlainTick,     // with the tick and the plus alone
    SGRMiniatureStarTick,      // and with a star, filled and outlined
    SGRMiniatureLibrary,       // Your Library over a playing song
    SGRMiniatureLibraryColor,  // and in the song's color
    SGRMiniatureBar,           // the foot of a page, the mini player over the tab bar
    SGRMiniatureBarNext,       // with a next button
    SGRMiniatureBarProgress,   // with a progress line
    SGRMiniatureBarCompact,    // a lower one
    SGRMiniatureVinylCover,    // a page led by a square cover with a vinyl record out from behind it
};

// Corners are rounded by 0.12 of the width, as a picture card rounds its picture (SGPictureCell.m).
UIImage *SGRMiniatureImage(SGRMiniature kind, CGSize size);

// `row`, a switch, with an ⓘ that shows what it looks like off and on.
SGModRow *SGRWithLooks(SGModRow *row, SGRMiniature off, SGRMiniature on);
