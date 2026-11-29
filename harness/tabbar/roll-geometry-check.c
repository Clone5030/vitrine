// Portable check of the actual compact-circle roll geometry.
#include <assert.h>
#include <stdio.h>
#include "TabBarGeometry.h"
int main(void) {
    unsigned n = 0;
    for (int host = 320; host <= 500; ++host) {
        for (int count = 2; count <= 8; ++count) {
            for (int split = 0; split <= 1; ++split) {
                double h = 62, apart = split ? 70 : 0;
                double w = SGRTabPlatterWidth(host, apart, count);
                double x = floor((host-w-apart)/2), cx = 21+h/2, r = (h-8)/2;
                double shift = SGRTabRollShift(x,h,cx);
                double local = cx-x-shift;
                assert(fabs(x+shift+local-cx)<1e-8);
                assert(local >= h/2-1e-8 && local <= w-h/2+1e-8);
                assert(local-r>=0 && local+r<=w);
                // The smaller circle is wholly within the rounded full capsule.
                for (int a=0; a<360; ++a) {
                    double t=a*3.141592653589793/180, px=local+r*cos(t), py=h/2+r*sin(t);
                    double nearest=fmax(h/2,fmin(w-h/2,px));
                    assert(hypot(px-nearest,py-h/2)<=h/2+1e-8);
                    ++n;
                }
            }
        }
    }
    printf("roll geometry: %u boundary points passed\n", n);
    return 0;
}
