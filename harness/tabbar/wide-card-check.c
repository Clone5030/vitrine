// The wide now playing card's rule (SGRWideCardWidth), at the sizes measured on a 9.2.10 iPad mini and an open iPhone Duo.
#include <assert.h>
#include <stdio.h>
#include "TabBarGeometry.h"
int main(void) {
    assert(SGRWideCardWidth(374, 554, 1133, 744) == 530);   // an iPad mini on its side
    assert(SGRWideCardWidth(374, 521, 1133, 744) == 521);   // up to longer names of the tabs
    assert(SGRWideCardWidth(374, 400, 1133, 744) == 0);     // a tab apart at the bar's end
    assert(SGRWideCardWidth(374, -40, 1133, 744) == 0);
    assert(SGRWideCardWidth(374, 554, 744, 1133) == 0);     // upright
    assert(SGRWideCardWidth(600, 700, 1366, 1024) == 600);  // never narrower than Spotify's
    assert(SGRWideCardWidth(375, 775, 951, 669) == 530);    // the Duo open on its side
    assert(SGRWideCardWidth(400, 669, 669, 951) == 0);
    // Below iOS 26 the card over three tabs and Search ends where they do: 290 + 8 + 62.
    for (int host = 320; host <= 480; ++host) {
        double row = SGRTabPinnedSearchWidth(host, 62, 8, 290) + 70;
        assert(SGRTabPinnedCardWidth(host, row) == row);
    }
    assert(SGRTabPinnedCardWidth(430, 262) == 360);   // two tabs and Search: as wide as on the reference
    puts("wide card: passed");
    return 0;
}
