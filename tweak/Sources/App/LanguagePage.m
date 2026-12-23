// The App language page: which language the mod's settings pages are written in (Core/SGLanguage.h).
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Pages.h"

static BOOL chosen(NSString *code) {
    NSString *stored = SGString(SGKeyLanguage);
    return code == stored || [code isEqualToString:stored];
}

NSString *SGLanguageSummary(void) {
    NSString *stored = SGString(SGKeyLanguage);
    if (!stored) return @"Automatic";
    return SGLanguageName(stored) ?: @"English";
}

UIViewController *SGLanguagePage(void) {
    NSString *spotify = NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en";
    NSString *spotifyName = [[NSLocale localeWithLocaleIdentifier:spotify] localizedStringForLocaleIdentifier:spotify] ?: spotify;
    NSString *follows = [NSString stringWithFormat:SGL(SGLanguageOfSpotify() || [spotify hasPrefix:@"en"] ? @"Spotify's language: %@" : @"Spotify's language, %@, has no translation yet, so English is shown"), spotifyName];
    __block __weak SGModPage *page;
    // nil is Automatic, the language Spotify runs in.
    SGModRow *(^languageRow)(NSString *, NSString *, NSString *) = ^SGModRow *(NSString *title, NSString *subtitle, NSString *code) {
        SGModRow *row = SGActionRow(title, subtitle, ^{
            if (chosen(code)) return;
            SGRestartWillChange(SGKeyLanguage, ^id { return SGString(SGKeyLanguage); });
            [NSUserDefaults.standardUserDefaults setObject:code forKey:SGKeyLanguage];
            SGPrefsChanged();
            [page.tableView reloadData];
            SGOfferRestart(@"The language changes when Spotify starts again. Spotify closes now; open it again to see it.");
        });
        row.checked = ^BOOL { return chosen(code); };
        return row;
    };
    NSMutableArray<SGModRow *> *translated = [NSMutableArray array];
    for (NSString *code in SGLanguageCodes()) [translated addObject:languageRow(SGLanguageName(code), SGLanguageEnglishName(code), code)];
    NSMutableArray<SGModSection *> *sections = [NSMutableArray arrayWithArray:@[
        SGSection(nil, @[languageRow(@"Automatic", follows, nil), languageRow(@"English", @"Built in", @"en")]),
        SGNotedSection(@"Machine translated", translated,
                       @"A language model wrote these translations and nobody has checked them. Text with no translation is shown in English."),
    ]];
    if (SGRepoURL) [sections addObject:SGSection(nil, @[SGLinkRow(@"Help translate", @"Correct a translation or add a language on GitHub", SGRepoURL)])];
    SGModPage *made = [[SGModPage alloc] initWithTitle:@"App language"
                                      intro:@"The language of Vitrine settings. Alerts, menus, a few pages of their own design and the mod's text outside Vitrine settings stay in English."
                                   sections:sections footer:nil];
    page = made;
    return made;
}
