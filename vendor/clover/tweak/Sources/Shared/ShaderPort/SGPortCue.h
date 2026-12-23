#pragma once

#include <stdbool.h>

typedef struct {
    bool resting;
    long delayMs;
} SGPortCue;

// The caller supplies the lead chosen by SGKaraokeLeadLine. A still card
// changes only when the lead changes or a gap or outro begins.
static inline SGPortCue SGPortCueAt(long position, bool hasLine, long sungEnd,
                                    bool hasNext, long nextStart, long breakMs) {
    long change = hasNext ? nextStart : position;
    bool resting = !hasLine;
    if (hasLine && (!hasNext || nextStart - sungEnd > 2 * breakMs)) {
        // Use the whole gap so the previous line stays hidden until the next one.
        long restAt = sungEnd + breakMs + 1;
        resting = position >= restAt;
        if (!resting) change = restAt;
    } else if (hasLine && nextStart < sungEnd) {
        // The earlier voice keeps the lead throughout an overlap.
        change = sungEnd;
    }
    return (SGPortCue){resting, change > position ? change - position : -1};
}
