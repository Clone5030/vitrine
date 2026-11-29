#include "../../tweak/Sources/Redesigned/Navbar/TabBarKeyframeReduction.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    enum { N = 141, C = 4 };
    double a[N*C]; bool keep[N]; const double tol[C] = {.06,.06,.06,.06};
    for (size_t i=0;i<N;i++) {
        double t=(double)i/120;
        a[i*C]=160*(1-exp(-8*t)*cos(14*t));
        a[i*C+1]=20+6*exp(-5*t)*sin(11*t);
        a[i*C+2]=100+16*exp(-4*t)*sin(15*t);
        a[i*C+3]=54+12*exp(-4*t)*sin(8*t);
    }
    SGRReduceLinearKeyframes(a,N,C,tol,keep);
    assert(keep[0] && keep[N-1]);
    size_t prev=0, keys=1; double worst=0;
    for(size_t i=1;i<N;i++) if(keep[i]) {
        keys++;
        for(size_t j=prev+1;j<i;j++) for(size_t c=0;c<C;c++) {
            double t=(double)(j-prev)/(i-prev);
            double e=fabs(a[j*C+c]-(a[prev*C+c]+(a[i*C+c]-a[prev*C+c])*t));
            if(e>worst) worst=e;
            assert(e <= tol[c]+1e-10);
        }
        prev=i;
    }
    assert(keys<N);
    printf("synthetic four-channel spring: %zu/%d keys, max sample error %.6fpt\n",keys,N,worst);
    double plateau[]={1,1,1,1,1}; bool k[5]; double e=.08;
    SGRReduceLinearKeyframes(plateau,5,1,&e,k);
    assert(k[0]&&!k[1]&&!k[2]&&!k[3]&&k[4]);
    double spike[]={0,0,1,0,0};
    SGRReduceLinearKeyframes(spike,5,1,&e,k);assert(k[2]);
    SGRReduceLinearKeyframes(spike,1,1,&e,k);assert(k[0]);
    puts("PASS");
}
