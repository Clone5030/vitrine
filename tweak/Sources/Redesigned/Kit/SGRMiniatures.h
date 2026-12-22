// Small drawings of the redesign's pages, for the rows of Mod Settings that show what an option does
// (SGPictureRow, SGModRow.thumbnail). The art in them is ours.
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, SGRMiniature) {
    SGRMiniatureSquareCover,   // a page led by a square cover
    SGRMiniatureFullCover,     // a page whose cover fills the top
    SGRMiniatureTrackNumbers,  // a track list with a number before each title
    SGRMiniaturePlayCounts,    // a track list with a count under each title
    SGRMiniatureNote,          // a page with a note under its tracks
};

// Corners are rounded by 0.12 of the width, as a picture card rounds its picture (SGPictureCell.m).
UIImage *SGRMiniatureImage(SGRMiniature kind, CGSize size);
