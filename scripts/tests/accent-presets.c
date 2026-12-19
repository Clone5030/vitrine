#include <assert.h>
#include "../../tweak/Sources/Core/SGPrefs.h"

int main(void) {
    assert(SGAppleMusicBlue == 0x0091FF);
    assert(SGAppleMusicRed == 0xFA2D48);
    assert(SGSpotifyGreen == 0x1ED760);
    assert(SGAppleMusicBlue != SGAppleMusicRed);
    assert(SGAppleMusicBlue != SGSpotifyGreen);
    assert(SGAppleMusicRed != SGSpotifyGreen);
    return 0;
}
