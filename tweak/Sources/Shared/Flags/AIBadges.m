// Spotify's own labels for AI: "AI Persona" and "Likely AI Persona" on artists, and AI in a song's credits. Spotify
// has them behind flags and sends the data to every account; one switch turns the lot on.
#import "Core/SGFlagForce.h"
#import "Core/SGPrefs.h"
#import "Settings/SGModPage.h"
#import "Flags.h"

SGModRow *SGAIBadgesRow(void) {
    return SGOptionRow(@"AI badges", @"Spotify's own labels on AI artists and in song credits", SGKeyAIBadges);
}

__attribute__((constructor)) static void forceAIBadges(void) {
    if (!SGFlag(SGKeyAIBadges, NO)) return;
    NSSet<NSString *> *flags = [NSSet setWithObjects:
        @"ios-creator-impl.is_ai_persona_badge_enabled",
        @"ios-creator-impl.is_likely_ai_persona_badge_enabled",
        @"ios-creator-impl.is_ai_attribution_enabled",
        @"ios-feature-search.ai_persona_badge_enabled",
        @"ios-feature-search.likely_ai_persona_badge_enabled",
        @"ios-listuxplatformconsumers-defaultrowslotplugins.ai_persona_badge_enabled", nil];   // from 9.1.88 on
    SGRegisterFlagForcer(NO, ^id(NSString *key) { return [flags containsObject:key] ? @YES : nil; }, nil);
}
