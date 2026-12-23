// What the Stage page draws (SGStageView.m), all of it as seen from straight above: the parts' instruments, the light one
// stands in, the listener, and the plan of each venue's room. White lines on dark, no color of their own.
#import <UIKit/UIKit.h>
#import "SGSingStage.h"

extern const CGFloat SGStageArtSize;   // the side of a part's picture, its shadow's room around it
UIImage *SGStagePartImage(SGStagePlace place);
UIImage *SGStageLightImage(void);      // white, brightest in the middle and gone at the edge
UIView *SGStageListenerBody(void);
UIView *SGStageListenerHead(void);     // turns on the body

// The frame a room is drawn in, about the listener at (0, 0): half its width between the walls, how far up and down it goes, how
// far the farthest place on the stage is, and half the width a room with no end is drawn to.
typedef struct { CGFloat half, over, under, reach, bleed; } SGStagePlan;
// The stage's floor, the same in every venue.
UIBezierPath *SGStageFloor(SGStagePlan plan);
UIBezierPath *SGStageBoards(SGStagePlan plan);
// The walls, every venue's with the same corners in the same order so one moves into the next; and whether they are seen.
UIBezierPath *SGStageWalls(SGStageVenue venue, SGStagePlan plan);
BOOL SGStageHasWalls(SGStageVenue venue);
// What stands in the room, as lines and as solid shapes.
void SGStageFurnish(SGStageVenue venue, SGStagePlan plan, UIBezierPath *lines, UIBezierPath *solids);
// How much of the stage's size a venue leaves it: a large one is seen from farther up.
CGFloat SGStageZoom(SGStageVenue venue);
// A venue's card in the list of them.
UIImage *SGStageVenuePicture(SGStageVenue venue, CGSize size);
