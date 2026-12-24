// Identify the actual Spotify AI DJ card, not a user playlist called "DJ": on Home and in Recents the last field of the
// label names the publisher.
#import <UIKit/UIKit.h>
BOOL SGDJArtworkIsConfirmedCard(UIView *card);

// Cache the nearest Home/Recents card, invalidating it when the image holder
// moves under a different card even if the immediate parent stays unchanged.
UIView *SGDJArtworkEnclosingCard(UIView *holder);
