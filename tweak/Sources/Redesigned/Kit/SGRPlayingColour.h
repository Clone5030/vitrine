// The color of the song in the player, for a page that washes its top with it (Home, Library): the playing
// cover's tint, the one Home's tiles and Top picks cards wear (SGRPalette +tintForImage:, strong, on the
// elevated black), read once per artwork the player publishes (SGRNowPlayingArtwork) and kept until the
// next one. The follow starts with the first ask.
//
// Threading: main thread only.
#import <UIKit/UIKit.h>

// Posted on the main thread when SGRPlayingColour() has changed: a new cover was read, or the player emptied.
extern NSNotificationName const SGRPlayingColourDidChangeNotification;

// nil with nothing in the player, and until the first cover has been read. The previous cover's color stays
// while the next is being read.
UIColor *SGRPlayingColour(void);
