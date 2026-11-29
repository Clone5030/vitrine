// Reduce a uniformly sampled linear animation without changing the clock.
// Every omitted sample is bounded in every component by its tolerance.
#pragma once
#include <stddef.h>
#include <stdbool.h>
#include <math.h>

static inline void SGRReduceKeyframeSpan(const double *samples, size_t components,
                                        const double *tolerance, bool *keep,
                                        size_t first, size_t last) {
    if (last <= first + 1) return;
    double worst = 1.0;
    size_t split = first;
    for (size_t i = first + 1; i < last; ++i) {
        double t = (double)(i - first) / (double)(last - first);
        for (size_t c = 0; c < components; ++c) {
            double a = samples[first * components + c];
            double b = samples[last * components + c];
            double actual = samples[i * components + c];
            double error = fabs(actual - (a + (b - a) * t)) / tolerance[c];
            // Fail closed on nonfinite input rather than dropping a key.
            if (!isfinite(error)) error = INFINITY;
            if (error > worst) { worst = error; split = i; }
        }
    }
    if (split == first) return;
    keep[split] = true;
    SGRReduceKeyframeSpan(samples, components, tolerance, keep, first, split);
    SGRReduceKeyframeSpan(samples, components, tolerance, keep, split, last);
}

static inline void SGRReduceLinearKeyframes(const double *samples, size_t count,
                                           size_t components, const double *tolerance,
                                           bool *keep) {
    if (!count) return;
    for (size_t i = 0; i < count; ++i) keep[i] = false;
    keep[0] = keep[count - 1] = true;
    for (size_t c = 0; c < components; ++c) {
        if (!(tolerance[c] > 0) || !isfinite(tolerance[c])) {
            for (size_t i = 0; i < count; ++i) keep[i] = true;
            return;
        }
    }
    SGRReduceKeyframeSpan(samples, components, tolerance, keep, 0, count - 1);
}
