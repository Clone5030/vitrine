// Which of Spotify's calls a hooked function answers, told by a text the caller has made the address of just before
// (TabBarUIKit.x). Plain C, checked by harness/tabbar/caller-text-check.c.
#import <stdbool.h>
#import <stdint.h>
#import <string.h>

#define SGR_CALLER_WINDOW 32

// Whether one of the SGR_CALLER_WINDOW instructions before `pc` (arm64) makes the address of the C string `name`, by an ADRP
// and the ADD after it. `text` and `size` are the segment the code and its strings are in; nothing outside it is read.
static inline bool SGRCallerNames(const uint32_t *pc, const uint8_t *text, unsigned long size, const char *name) {
    const uint8_t *end = text + size;
    size_t length = strlen(name) + 1;
    if ((const uint8_t *)pc > end || (const uint8_t *)pc < text + SGR_CALLER_WINDOW * 4) return false;
    for (const uint32_t *at = pc - SGR_CALLER_WINDOW; at < pc - 1; at++) {
        uint32_t adrp = at[0], add = at[1];
        if ((adrp & 0x9f000000) != 0x90000000 || (add & 0xffc00000) != 0x91000000 || ((add >> 5) & 31) != (adrp & 31)) continue;
        int64_t pages = (adrp >> 5 & 0x7ffff) << 2 | (adrp >> 29 & 3);
        if (pages & 0x100000) pages -= 0x200000;
        uintptr_t made = ((uintptr_t)at & ~(uintptr_t)0xfff) + (uintptr_t)(pages * 0x1000) + (add >> 10 & 0xfff);
        if (made < (uintptr_t)text || made > (uintptr_t)end - length) continue;
        if (!memcmp((const void *)made, name, length)) return true;
    }
    return false;
}
