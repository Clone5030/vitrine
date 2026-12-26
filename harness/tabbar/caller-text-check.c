// The call that TabBarUIKit.x answers for the iPhone Duo, told from the others (CallerText.h). A yes to another of
// Spotify's calls would give a normal iPhone the Duo's player or its folded poses. With a path it also checks Spotify's
// binary: caller-text-check <Spotify 9.2.10> tells one of its 20 calls.
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include "CallerText.h"

static uint32_t code[0x4000] __attribute__((aligned(0x4000)));

static void make(uint32_t *at, const void *target, int reg) {
    int64_t pages = ((int64_t)((uintptr_t)target & ~0xfffUL) - (int64_t)((uintptr_t)at & ~0xfffUL)) >> 12;
    at[0] = 0x90000000u | (uint32_t)(pages & 3) << 29 | (uint32_t)(pages >> 2 & 0x7ffff) << 5 | (uint32_t)reg;
    at[1] = 0x91000000u | (uint32_t)((uintptr_t)target & 0xfff) << 10 | (uint32_t)reg << 5 | (uint32_t)reg;
}

int main(int count, char **paths) {
    const uint8_t *text = (const uint8_t *)code;
    char *before = (char *)&code[8], *after = (char *)&code[0x3000];
    const uint32_t *pc = &code[0x2000];
    strcpy(after, "NavigationUI_TabBarImpl");
    strcpy(before, "NavigationUI_TabBarImpl");
#define SAYS(p) SGRCallerNames((p), text, sizeof code, "NavigationUI_TabBarImpl")
    assert(!SAYS(pc));
    make(&code[0x2000 - 21], after, 9);    // as in 9.2.10
    assert(SAYS(pc));
    assert(!SAYS(pc - 21) && !SAYS(pc + 32));   // a call before it, and one too far after it
    make(&code[0x2000 - 21], before, 9);   // a page before the code: the offset is negative
    assert(SAYS(pc));
    code[0x2000 - 20] ^= 1 << 5;           // the ADD of another register
    assert(!SAYS(pc));
    make(&code[0x2000 - 21], after, 9);
    strcpy(after, "NavigationUI_TabBarImplX");   // a longer name is another text
    assert(!SAYS(pc));
    make(&code[0x2000 - 21], after + 0x100000, 9);   // outside the segment: not read
    assert(!SAYS(pc));
    make(&code[2], after, 9);
    strcpy(after, "NavigationUI_TabBarImpl");
    assert(!SAYS(&code[5]) && !SAYS((const uint32_t *)((uintptr_t)code + sizeof code + 4)));   // no room before it, and not in the segment

    if (count > 1) {
        FILE *f = fopen(paths[1], "rb");
        assert(f);
        fseek(f, 0, SEEK_END);
        unsigned long size = (unsigned long)ftell(f), yes = 0, calls = 0;
        // Mapped at a page's start, so the pages of its first segment stand to each other as in the app.
        const uint8_t *image = mmap(NULL, size, PROT_READ, MAP_PRIVATE, fileno(f), 0);
        assert(image != MAP_FAILED);
        unsigned long stub = 0xaf47768;   // isNativeDuo's in 9.2.10 (sha256 f60fda16)
        for (unsigned long o = 0x28000; o < 0x28000 + 0xaf1a110; o += 4) {
            uint32_t w = *(const uint32_t *)(image + o);
            if ((w & 0xfc000000) != 0x94000000) continue;
            int64_t offset = (int64_t)(w & 0x3ffffff) * 4;
            if (offset & 0x8000000) offset -= 0x10000000;
            if (o + (unsigned long)offset != stub) continue;
            calls++;
            if (SGRCallerNames((const uint32_t *)(image + o + 4), image, size, "NavigationUI_TabBarImpl")) {
                yes++;
                printf("yes at 0x1%08lx\n", o);
            }
        }
        printf("%lu of %lu calls\n", yes, calls);
        assert(calls == 20 && yes == 1);
    }
    puts("caller text ok");
}
