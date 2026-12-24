// The two sides of the player on a wide screen with its lyrics open (PlayerLandscape.x): an iPad on its side and an iPhone Duo
// open on its side.
//
//   +----------------------+----------------------+
//   |     +----------+     |  A line before       |
//   |     |  cover   |     |  The line now        |
//   |     +----------+     |  A line after        |
//   |  Title        +  ... |  Another line        |
//   |  ----o-------------- |                      |
//   |  x   <<   ||   >>  o |                      |
//   |  lyrics  route queue |                      |
//   +----------------------+----------------------+
//
// Numbers alone, so harness/player-sides can check them.
#include <math.h>
#include <stdbool.h>

// The rows under the cover, each by the middle of what stands in it, down from the cover's foot. The last ends clear of the home
// indicator. Without a volume row the playback stands alone.
enum { SGRSideHead = 40, SGRSideBar = 85, SGRSidePlay = 146, SGRSidePlayAlone = 166, SGRSideVolume = 197, SGRSideFoot = 247, SGRSideRows = 292 };

typedef struct {
    bool two;                      // false: the screen is laid out as a phone's
    double column, cover;          // the cover, a square, and the controls, as wide: the left edge and the width
    double coverTop;
    double lines, linesWidth;      // the lyrics' side
} SGRPlayerSides;

// `foldFrom` to `foldTo` is an iPhone Duo's fold, both 0 without one: nothing stands on it.
static inline SGRPlayerSides SGRPlayerSidesFor(double width, double height, double safeTop, double safeLeft, double safeRight, double foldFrom, double foldTo) {
    SGRPlayerSides sides = {0};
    double room = width - safeLeft - safeRight;
    if (room < 700 || width <= height || height < 600) return sides;
    bool folds = foldTo > foldFrom;
    double middle = safeLeft + round(room / 2), margin = room < 900 ? 24 : 48;
    double left = safeLeft + margin, right = (folds ? foldFrom : middle) - margin;
    sides.two = true;
    double top = fmax(24, safeTop), free = height - top - SGRSideRows;
    sides.cover = floor(fmin(fmin(500, right - left), free));
    sides.column = round((left + right - sides.cover) / 2);
    sides.coverTop = top + round((free - sides.cover) / 2);
    sides.lines = (folds ? foldTo : middle) + (folds ? 24 : margin / 2);
    // As far from its edge as the cover is.
    sides.linesWidth = fmin(640, width - safeRight - (sides.column - safeLeft) - sides.lines);
    return sides;
}
