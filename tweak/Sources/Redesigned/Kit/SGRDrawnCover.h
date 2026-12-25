// Covers drawn here for the pages Spotify has none for: Liked Songs until its picture is in (Playlist/PlaylistLiked.x),
// Your Episodes (Playlist/PlaylistHeader.x) and Local Files, which is a playlist page on some accounts and an album's on others (Playlist/, Album/AlbumHeader.x).
//
// Threading: main thread only.
#import <UIKit/UIKit.h>

// The side of what is drawn, in pixels.
extern const CGFloat SGRGlyphCoverSide;
// One of Spotify's glyphs in `color`, `share` of a cover's width across. Laid out at that size, so it is drawn sharp
// rather than stretched. A Spotify without the glyph gets a star from SGTabIconView, and the system's `symbol` here. nil
// when it drew nothing, asked of the glyph alone: on a cover one that drew nothing could not be told from one that did.
UIImage *SGRCoverGlyph(NSString *name, NSString *symbol, UIColor *color, CGFloat share);
// `glyph` in the middle of a cover, over what `ground` draws.
UIImage *SGRGlyphCover(UIImage *glyph, void (^ground)(CGContextRef context));
// Local Files' cover, kept once drawn; nil when its folder drew nothing.
UIImage *SGRLocalFilesCover(void);
// Your Episodes' cover, kept once drawn; nil when its bookmark drew nothing.
UIImage *SGRYourEpisodesCover(void);
