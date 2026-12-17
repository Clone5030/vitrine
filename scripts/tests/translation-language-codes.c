#include <assert.h>
#include <string.h>
#include "../../tweak/Sources/Shared/LyricsTranslation/SGTranslationCodes.h"

static int deepl(const char *tag, const char *expected) {
    char out[16];
    memset(out, 'x', sizeof(out));
    size_t length = SGDeepLTargetCode(tag, out, sizeof(out));
    return length == strlen(expected) && !strcmp(out, expected);
}

static int google(const char *tag, const char *expected) {
    char out[16];
    memset(out, 'x', sizeof(out));
    size_t length = SGGoogleTargetCode(tag, out, sizeof(out));
    return length == strlen(expected) && !strcmp(out, expected);
}

int main(void) {
    // Every language the Lyrics page offers has a code for both.
    const char *page[] = {"ar", "zh-Hans", "zh-Hant", "cs", "da", "nl", "en", "fi", "fr", "de", "el", "he", "hi", "hu",
                          "id", "it", "ja", "ko", "nb", "pl", "pt", "ro", "ru", "sk", "es", "sv", "th", "tr", "uk", "vi"};
    for (size_t i = 0; i < sizeof(page) / sizeof(page[0]); i++) {
        char out[16];
        assert(SGDeepLTargetCode(page[i], out, sizeof(out)) > 0);
        assert(SGGoogleTargetCode(page[i], out, sizeof(out)) > 0);
    }

    // DeepL: variants for English, Portuguese and Chinese, upper case for the rest.
    assert(deepl("en", "EN-US"));
    assert(deepl("en-US", "EN-US"));
    assert(deepl("en-GB", "EN-GB"));
    assert(deepl("en_AU", "EN-GB"));
    assert(deepl("en-IN", "EN-US"));
    assert(deepl("pt", "PT-BR"));
    assert(deepl("pt-BR", "PT-BR"));
    assert(deepl("pt-PT", "PT-PT"));
    assert(deepl("zh", "ZH-HANS"));
    assert(deepl("zh-Hans", "ZH-HANS"));
    assert(deepl("zh-CN", "ZH-HANS"));
    assert(deepl("zh-Hans-HK", "ZH-HANS"));
    assert(deepl("zh-Hant", "ZH-HANT"));
    assert(deepl("zh-Hant-TW", "ZH-HANT"));
    assert(deepl("zh-TW", "ZH-HANT"));
    assert(deepl("zh-HK", "ZH-HANT"));
    assert(deepl("ZH-hant", "ZH-HANT"));
    assert(deepl("nb", "NB"));
    assert(deepl("no", "NB"));
    assert(deepl("de", "DE"));
    assert(deepl("fr-CA", "FR"));
    assert(deepl("es-419", "ES"));
    assert(deepl("sr-Latn-RS", "SR"));
    assert(deepl("ja-JP-u-ca-japanese", "JA"));

    // Google: Chinese by region, Portugal's Portuguese kept, the language alone for the rest.
    assert(google("zh-Hans", "zh-CN"));
    assert(google("zh", "zh-CN"));
    assert(google("zh-Hant", "zh-TW"));
    assert(google("zh-Hant-HK", "zh-TW"));
    assert(google("zh-HK", "zh-TW"));
    assert(google("pt-BR", "pt"));
    assert(google("pt", "pt"));
    assert(google("pt-PT", "pt-PT"));
    assert(google("en-GB", "en"));
    assert(google("EN", "en"));
    assert(google("nb", "no"));
    assert(google("iw", "he"));
    assert(google("fil", "fil"));
    assert(google("es_419", "es"));

    // Nothing usable: an empty string and 0.
    const char *bad[] = {"", "e", "english", "1", "-en", "_", "é", "zh\xc3\xa9", "12-US"};
    for (size_t i = 0; i < sizeof(bad) / sizeof(bad[0]); i++) {
        assert(deepl(bad[i], ""));
        assert(google(bad[i], ""));
    }
    assert(deepl(NULL, ""));
    assert(google(NULL, ""));

    // A buffer too small for the code is left empty, never overrun; none at all is not written.
    char small[8] = {'x', 'x', 'x', 'x', 'x', 'x', 'x', 'x'};
    assert(SGDeepLTargetCode("zh-Hant", small, 7) == 0 && small[0] == 0 && small[7] == 'x');
    assert(SGDeepLTargetCode("zh-Hant", small, 8) == 7 && !strcmp(small, "ZH-HANT"));
    char two[2] = {'x', 'x'};
    assert(SGGoogleTargetCode("de", two, 2) == 0 && two[0] == 0 && two[1] == 'x');
    assert(SGGoogleTargetCode("de", two, 0) == 0 && two[0] == 0);
    assert(SGGoogleTargetCode("de", NULL, 0) == 0);
    return 0;
}
