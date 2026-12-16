// The language a lyric translation is asked in, as a BCP-47 tag (the Lyrics page's "pt", "zh-Hant", "nb", or the
// iPhone's own "en-GB", "zh-Hant-TW", "pt_PT"), turned into the code a machine translator takes: DeepL's target_lang
// and Google Cloud Translation's target. Plain C, so scripts/tests/translation-language-codes.c checks it off the Mac.
// Each writes into `out`, which holds `size` bytes, and gives the code's length; an empty or malformed tag, or a
// buffer too small for the code, gives "" and 0, which the caller reads as a language it cannot translate into.
#pragma once
#include <ctype.h>
#include <stddef.h>
#include <string.h>

typedef struct {
    char language[4];   // 2 or 3 letters, lower case
    char script[5];     // 4 letters, first upper case, or ""
    char region[4];     // 2 letters upper case or 3 digits, or ""
} SGLanguageTag;

// The tag's language, then a script and a region where they follow in that order; anything after (variants,
// extensions) is ignored. 0 for a tag that does not open with a language of 2 or 3 ASCII letters.
static inline int SGLanguageTagParse(const char *tag, SGLanguageTag *parsed) {
    memset(parsed, 0, sizeof(*parsed));
    if (!tag) return 0;
    const char *at = tag;
    for (int part = 0; part < 3; part++) {
        size_t length = 0, letters = 0, digits = 0;
        for (; at[length] && at[length] != '-' && at[length] != '_'; length++) {
            unsigned char c = (unsigned char)at[length];
            if (c < 0x80 && isalpha(c)) letters++;
            else if (c < 0x80 && isdigit(c)) digits++;
        }
        if (part == 0) {
            if (letters != length || length < 2 || length > 3) return 0;
            for (size_t i = 0; i < length; i++) parsed->language[i] = (char)tolower((unsigned char)at[i]);
        } else if (part == 1 && length == 4 && letters == 4) {
            parsed->script[0] = (char)toupper((unsigned char)at[0]);
            for (size_t i = 1; i < 4; i++) parsed->script[i] = (char)tolower((unsigned char)at[i]);
        } else {
            if ((length == 2 && letters == 2) || (length == 3 && digits == 3)) {
                for (size_t i = 0; i < length; i++) parsed->region[i] = (char)toupper((unsigned char)at[i]);
            }
            break;
        }
        if (!at[length]) break;
        at += length + 1;
    }
    return 1;
}

static inline size_t SGTranslationCodeWrite(const char *code, char *out, size_t size) {
    if (!out || !size) return 0;
    size_t length = strlen(code);
    if (length + 1 > size) {
        out[0] = 0;
        return 0;
    }
    memcpy(out, code, length + 1);
    return length;
}

// Chinese in the traditional script: zh-Hant, or Taiwan, Hong Kong and Macau without a script named.
static inline int SGLanguageTagTraditionalChinese(const SGLanguageTag *tag) {
    if (!strcmp(tag->script, "Hant")) return 1;
    if (tag->script[0]) return 0;
    return !strcmp(tag->region, "TW") || !strcmp(tag->region, "HK") || !strcmp(tag->region, "MO");
}

// DeepL's target_lang: English and Portuguese only as a variant (en alone is US, pt alone Brazil's), Chinese by
// its script, Norwegian as NB, and otherwise the language in upper case.
static inline size_t SGDeepLTargetCode(const char *tag, char *out, size_t size) {
    SGLanguageTag parsed;
    if (!SGLanguageTagParse(tag, &parsed)) return SGTranslationCodeWrite("", out, size);
    const char *language = parsed.language, *region = parsed.region;
    if (!strcmp(language, "en")) {
        int british = !strcmp(region, "GB") || !strcmp(region, "IE") || !strcmp(region, "AU") || !strcmp(region, "NZ");
        return SGTranslationCodeWrite(british ? "EN-GB" : "EN-US", out, size);
    }
    if (!strcmp(language, "pt")) return SGTranslationCodeWrite(!strcmp(region, "PT") ? "PT-PT" : "PT-BR", out, size);
    if (!strcmp(language, "zh")) return SGTranslationCodeWrite(SGLanguageTagTraditionalChinese(&parsed) ? "ZH-HANT" : "ZH-HANS", out, size);
    if (!strcmp(language, "nb") || !strcmp(language, "no") || !strcmp(language, "nn")) return SGTranslationCodeWrite("NB", out, size);
    if (!strcmp(language, "iw")) return SGTranslationCodeWrite("HE", out, size);
    char upper[4] = {0};
    for (size_t i = 0; i < 3 && language[i]; i++) upper[i] = (char)toupper((unsigned char)language[i]);
    return SGTranslationCodeWrite(upper, out, size);
}

// Google's target: Chinese as zh-CN or zh-TW, Portugal's Portuguese as pt-PT (pt alone is Brazil's), Norwegian as
// no, and otherwise the language alone.
static inline size_t SGGoogleTargetCode(const char *tag, char *out, size_t size) {
    SGLanguageTag parsed;
    if (!SGLanguageTagParse(tag, &parsed)) return SGTranslationCodeWrite("", out, size);
    const char *language = parsed.language;
    if (!strcmp(language, "zh")) return SGTranslationCodeWrite(SGLanguageTagTraditionalChinese(&parsed) ? "zh-TW" : "zh-CN", out, size);
    if (!strcmp(language, "pt")) return SGTranslationCodeWrite(!strcmp(parsed.region, "PT") ? "pt-PT" : "pt", out, size);
    if (!strcmp(language, "nb") || !strcmp(language, "nn")) return SGTranslationCodeWrite("no", out, size);
    if (!strcmp(language, "iw")) return SGTranslationCodeWrite("he", out, size);
    return SGTranslationCodeWrite(language, out, size);
}
