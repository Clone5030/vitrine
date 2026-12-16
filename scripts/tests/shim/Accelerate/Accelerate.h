// The vDSP names tweak/Sources/Shared/AudioEffects/SGDSPFilters.m uses, so its plain C builds off Apple's
// platforms for scripts/tests/dsp-filters.c. No FFT setup is ever made, so SGDSPMinimumPhase and
// SGDSPDesignGraphicEq take their out of memory path; everything else in the file is plain C and is tested.
#include <stddef.h>

typedef unsigned long vDSP_Length;
typedef long vDSP_Stride;
typedef int FFTRadix;
typedef int FFTDirection;
enum { kFFTRadix2 = 0 };
enum { kFFTDirection_Forward = 1, kFFTDirection_Inverse = -1 };
typedef struct { double real, imag; } DSPDoubleComplex;
typedef struct { double *realp, *imagp; } DSPDoubleSplitComplex;
typedef struct SGTestFFTSetupD *FFTSetupD;

static inline FFTSetupD vDSP_create_fftsetupD(vDSP_Length log2n, FFTRadix radix) {
    (void)log2n; (void)radix;
    return NULL;
}
static inline void vDSP_destroy_fftsetupD(FFTSetupD setup) { (void)setup; }
static inline void vDSP_fft_zripD(FFTSetupD setup, const DSPDoubleSplitComplex *c, vDSP_Stride stride, vDSP_Length log2n,
                                  FFTDirection direction) {
    (void)setup; (void)c; (void)stride; (void)log2n; (void)direction;
}
static inline void vDSP_ztocD(const DSPDoubleSplitComplex *z, vDSP_Stride zStride, DSPDoubleComplex *c, vDSP_Stride cStride,
                              vDSP_Length n) {
    (void)z; (void)zStride; (void)c; (void)cStride; (void)n;
}
static inline void vDSP_ctozD(const DSPDoubleComplex *c, vDSP_Stride cStride, const DSPDoubleSplitComplex *z, vDSP_Stride zStride,
                              vDSP_Length n) {
    (void)c; (void)cStride; (void)z; (void)zStride; (void)n;
}
