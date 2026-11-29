#include <assert.h>
#include <math.h>
#include "../../tweak/Sources/Redesigned/Navbar/TabBarGeometry.h"

int main(void) {
    // Exact geometry reported by CoreGraphics on the iPhone 13 Pro.
    const double w = 77.019478, h = 79.744039;
    assert(SGRTabRoundedRadius(w, h, h/2) == w/2);
    assert(SGRTabRoundedRadius(100.3333333333, 54, 27) == 27);
    assert(SGRTabRoundedRadius(70, 70, 35) == 35);
    assert(SGRTabRoundedRadius(0, 80, 40) == 0);
    assert(SGRTabRoundedRadius(NAN, 80, 40) == 0);
    for (double width = 1; width <= 160; width += 0.25)
        for (double height = 1; height <= 120; height += 0.25) {
            double radius = SGRTabRoundedRadius(width, height, height/2);
            assert(radius >= 0 && 2*radius <= width && 2*radius <= height);
        }
    // Same 360pt platter and 100.333pt selection on both physical devices.
    const double p13 = SGRTabPlatterWidth(390, 0, 4);
    const double p11 = SGRTabPlatterWidth(414, 0, 4);
    assert(fabs(p13 - 360) < 1e-8 && fabs(p11 - p13) < 1e-8);
    assert(fabs(SGRTabNativeSlotWidth(p13, 4) - 100.3333333333) < 1e-8);
    assert(fabs(SGRTabNativeSlotCenter(p13, 4, 1) - SGRTabNativeSlotCenter(p13, 4, 0) - 83.8888888889) < 1e-8);
    // Smaller phones and split layouts retain 4pt rail clearance and
    // monotonically ordered overlapping slots, with no abrupt fallback.
    for (double width = 320; width <= 430; width += 1)
        for (size_t count = 1; count <= 4; ++count)
            for (double apart = 0; apart <= 70; apart += 70) {
                double platter = SGRTabPlatterWidth(width, apart, count);
                double slot = SGRTabNativeSlotWidth(platter, count);
                assert(slot > 0 && slot <= SGRTabReferenceSlotWidth);
                assert(fabs(SGRTabNativeSlotCenter(platter, count, 0) - slot/2 - 4) < 1e-7);
                assert(fabs(SGRTabNativeSlotCenter(platter, count, count-1) + slot/2 - (platter-4)) < 1e-7);
            }
    for (size_t count = 5; count <= 8; ++count) {
        double platter = SGRTabPlatterWidth(390, 0, count);
        double pill = SGRTabAdaptivePillWidth(platter, count);
        assert(pill > 0 && pill < platter / count);
    }
    return 0;
}
