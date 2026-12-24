#ifndef SGR_TAB_ROLL_SHIFT_DEFINED
#define SGR_TAB_ROLL_SHIFT_DEFINED
#include <math.h>

static inline double SGRTabRollShift(
    double platterX,
    double platterHeight,
    double compactCenterX
) {
    return fmin(0, compactCenterX -
                    platterHeight * 0.5 - platterX);
}

static inline double SGRTabProgressInset(double radius, double clearance) {
    radius = fmax(0, radius);
    clearance = fmax(0, fmin(radius, clearance));
    return radius - sqrt(fmax(0, clearance * (2 * radius - clearance)));
}

#endif

#pragma once
#include <math.h>
#include <stddef.h>

// CoreGraphics requires both diameters to fit the actual path rect. The
// spring may legitimately produce a taller-than-wide lens; only its path
// radius is bounded, never the pose or the spring's deformation.
static inline double SGRTabRoundedRadius(double width, double height, double requested) {
    if (!isfinite(width) || !isfinite(height) || !isfinite(requested) ||
        width <= 0 || height <= 0 || requested <= 0) return 0;
    return fmin(requested, fmin(width, height) * 0.5);
}

// Native four-tab reference: 100.333pt slots, 83.889pt center spacing,
// 4pt edge clearance. A 390pt display can fit the 360pt platter with 15pt
// margins. Smaller layouts scale the overlapping slots, not the glyphs.
static const double SGRTabReferenceSlotWidth = 100.3333333333;
static const double SGRTabReferenceStep = 83.8888888889;
static inline double SGRTabPreferredPlatterWidth(size_t count) {
    if (!count) return 0;
    return count <= 4 ? SGRTabReferenceSlotWidth + 8 + (count - 1) * SGRTabReferenceStep : 90 * (double)count;
}
static inline double SGRTabPlatterWidth(double hostWidth, double apartRoom, size_t count) {
    double margin = count == 4 && apartRoom == 0 ? 15 : 16;
    return fmax(0, fmin(SGRTabPreferredPlatterWidth(count), hostWidth - 2*margin - apartRoom));
}
static inline double SGRTabNativeSlotWidth(double platterWidth, size_t count) {
    if (!count || count > 4 || platterWidth <= 8) return 0;
    double preferred = SGRTabPreferredPlatterWidth(count) - 8;
    return SGRTabReferenceSlotWidth * fmin(1, (platterWidth - 8) / preferred);
}
static inline double SGRTabNativeSlotCenter(double platterWidth, size_t count, size_t index) {
    double slot = SGRTabNativeSlotWidth(platterWidth, count);
    if (!slot || index >= count) return NAN;
    if (count == 1) return platterWidth / 2;
    return 4 + slot / 2 + index * (platterWidth - 8 - slot) / (count - 1);
}
// UIKit's adaptive button widths can alternate by a point after rounding.
// Derive a single rest width from the row, not whichever button is selected.
// Preserve the observed 4pt system gap plus the old 4pt inset on each side.
static inline double SGRTabAdaptivePillWidth(double platterWidth, size_t count) {
    return count ? fmax(1, platterWidth / count - 12) : 0;
}

// All three compact shapes share a centerline. Search places the player
// exactly one gap above its actual lower row, not the reserved host height.
static inline double SGRTabCenteredOrigin(double middle, double side) {
    return middle - side / 2;
}
static inline double SGRTabSearchPlayerShift(double rowTop, double gap, double side,
                                             double hostOriginY, double trackMiddleY) {
    return SGRTabCenteredOrigin(rowTop - gap, side) - hostOriginY - trackMiddleY;
}
static inline double SGRTabSearchFieldWidth(double hostWidth, double margin, double side, double gap) {
    return fmax(0, hostWidth - 2 * margin - side - gap);
}

// iOS 26.3 Music: 21pt rails, 62pt Search, 8pt gap; with three
// regular tabs the 402pt viewport leaves exactly 290pt for the platter.
static inline double SGRTabPinnedSearchWidth(double hostWidth, double searchSide,
                                            double gap, double preferredWidth) {
    return fmax(0, fmin(preferredWidth, hostWidth - 42 - searchSide - gap));
}
// How wide the now playing card over that row is: as the row, and never under the 360pt of the reference's.
static inline double SGRTabPinnedCardWidth(double hostWidth, double rowWidth) {
    return fmax(0, fmin(hostWidth - 42, fmax(360, rowWidth)));
}
static inline double SGRTabPinnedThreeSlotWidth(double platterWidth) {
    return platterWidth > 8 ? (302.0 / 3.0) * fmin(1, (platterWidth - 8) / 282.0) : 0;
}
static inline double SGRTabPinnedThreeSlotCenter(double platterWidth, size_t index) {
    double slot = SGRTabPinnedThreeSlotWidth(platterWidth);
    if (!slot || index >= 3) return NAN;
    return 4 + slot / 2 + index * (platterWidth - 8 - slot) / 2;
}

// How wide the now playing card is in a wide window, where it has previous, next and the queue too:
// from the `now` Spotify gives it up to 530, as far as the `room` goes. 0 where it stays as Spotify has it:
// a window upright, or less than 480, in which the song's name would have less room than it had.
static inline double SGRWideCardWidth(double now, double room, double windowWidth, double windowHeight) {
    double width = fmax(now, fmin(530, room));
    return windowWidth > windowHeight && width >= 480 ? width : 0;
}
