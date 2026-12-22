// Covers drawn here for the pages Spotify has none for: Liked Songs until its picture is in (Playlist/PlaylistLiked.x) and
// Local Files, which is a playlist page on some accounts and an album's on others (Playlist/, Album/AlbumHeader.x).
//
// Threading: main thread only.
#import <UIKit/UIKit.h>

// The side of what is drawn, in pixels.
extern const CGFloat SGRGlyphCoverSide;
// One of Spotify's glyphs in `color` in the middle of a cover, `share` of its width across, over what `ground` draws. Laid
// out at that size, so it is drawn sharp rather than stretched. A Spotify without the glyph gets a star from
// SGTabIconView, and the system's `symbol` here. nil when the glyph drew nothing, asked of the glyph alone: on the
// ground one that drew nothing could not be told from one that did.
UIImage *SGRGlyphCover(NSString *name, NSString *symbol, UIColor *color, CGFloat share, void (^ground)(CGContextRef context));
// Local Files' cover, kept once drawn; nil when its folder drew nothing.
UIImage *SGRLocalFilesCover(void);
