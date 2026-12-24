// The drawing of Spotify on the Font card: a heading, two song rows and the now playing bar as the stored look draws
// them, all set in one font. The songs are the current one (or the last played) and the one heard before it, from
// Listening stats, with their covers; made-up ones stand in only while there is nothing to show.
//
// It is in App/ because it follows settings of both looks: the redesign's bar rows change what it draws.
#import <UIKit/UIKit.h>
#import "Shared/Fonts/Fonts.h"

@interface SGFontPreview : UIView <SGFontPreview>
@end
