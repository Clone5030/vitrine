// Black or white on a glass color, by WCAG 2 contrast. On its own so harness/tabbar/ink-check.c can run it over every
// color. The bubble under the open tab has about 0.6 of the bar's luminance (measured in Spotify on red and yellow, iOS
// 27.0), so black is judged there and white on the bar itself: each at its worst. The better of the two is never under
// 3.7:1, where the bar alone would allow black at 3.1:1 in the bubble (black on red).
#include <math.h>
#include <stdbool.h>

static inline double SGRLinearChannel(long channel) {
    double value = (channel & 0xFF) / 255.0;
    return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4);
}

static inline double SGRLuminance(long rgb) {
    return 0.2126 * SGRLinearChannel(rgb >> 16) + 0.7152 * SGRLinearChannel(rgb >> 8) + 0.0722 * SGRLinearChannel(rgb);
}

static inline double SGRBlackContrast(long rgb) {
    return (0.6 * SGRLuminance(rgb) + 0.05) / 0.05;
}

static inline double SGRWhiteContrast(long rgb) {
    return 1.05 / (SGRLuminance(rgb) + 0.05);
}

static inline bool SGRBlackReadsBetter(long rgb) {
    return SGRBlackContrast(rgb) >= SGRWhiteContrast(rgb);
}
