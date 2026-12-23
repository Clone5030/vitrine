// What the looks' files share: the look's pictures kept by size, and its type. Private to Theme/. All of it expects a
// look other than Standard.
#import <UIKit/UIKit.h>

UIImage *SGRLookPlate(CGSize size, CGFloat radius);
UIImage *SGRLookChosen(CGSize size);
UIImage *SGRLookOverCover(CGSize size, CGFloat radius);
// A tab's glyph in the look's ink; one object per glyph and state.
UIImage *SGRLookGlyph(UIImage *image, BOOL chosen);
// Where a view of ours goes in one of theirs: a glass view takes subviews only in its contentView, and the system's throws
// otherwise.
UIView *SGRLookRoom(UIView *view);
// `view` in squares of `cell` points: Core Animation keeps a small picture of it and shows that one's pixels.
// 0 takes it off.
void SGRLookCoarsen(UIView *view, CGFloat cell);
BOOL SGRLookIsGlass(UIView *view);   // the system's, or the legacy kind below iOS 26
// Spotify's white glyph in `view` drawn in `ink`, by a filter on its layer: Encore draws its glyphs in white itself. nil
// takes it off.
void SGRLookInkGlyph(UIView *view, UIColor *ink);
// Whatever `view` draws in `ink` alone, its own color dropped and its transparency kept: for the accent's marks.
void SGRLookInkFlat(UIView *view, UIColor *ink);
