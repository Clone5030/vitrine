// The sheet that marks and sends segments and votes on them. It comes from the player's ⋯ menu and the
// skip banner, only while SGSponsorBlockContributeAvailable().
#import <UIKit/UIKit.h>

@class SGSponsorBlockSegment;

// SponsorBlock and its "Submit and vote" switch are on and an episode is playing.
BOOL SGSponsorBlockContributeAvailable(void);
void SGSponsorBlockShowContribute(void);
// The action sheet that votes on a segment of the server's.
void SGSponsorBlockShowVote(SGSponsorBlockSegment *segment);
