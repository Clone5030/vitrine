// The ink TabBarInk.h picks, over every color: 3.7:1 or more on the bar and in the darker bubble of the open tab, black on
// white, white on black, and white on the row's red, where a rule that looks at the bar alone picks black (3.7:1 there
// and 3.1:1 at its worst). Exits 1 when one is under.
#include <stdio.h>
#include "TabBarInk.h"

int main(void) {
    double worst = 21;
    long at = 0;
    for (long rgb = 0; rgb <= 0xFFFFFF; rgb++) {
        double bar = SGRLuminance(rgb), bubble = 0.6 * bar;
        double contrast = SGRBlackReadsBetter(rgb) ? (bubble + 0.05) / 0.05 : 1.05 / (bar + 0.05);
        if (contrast < worst) { worst = contrast; at = rgb; }
    }
    int ends = SGRBlackReadsBetter(0xFFFFFF) && !SGRBlackReadsBetter(0) && !SGRBlackReadsBetter(0xFA2D48);
    printf("lowest contrast %.2f:1, on #%06lX; black on white, white on black and on red: %s\n", worst, at, ends ? "yes" : "NO");
    return worst >= 3.7 && ends ? 0 : 1;
}
