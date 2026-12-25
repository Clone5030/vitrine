#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Privacy.h"

SGModSection *SGPrivacySection(void) {
    return SGSection(@"Privacy", @[
        SGWithSymbol(SGSwitchRow(@"Block telemetry", @"Spotify's own events still go out, since Recents is built from them", SGKeyBlockTelemetry), @"antenna.radiowaves.left.and.right.slash"),
        SGAppliesAtOnce(SGWithSymbol(SGSwitchRow(@"Clean shared links", @"Takes the tracking (si, utm) off the links you copy or share", SGKeyCleanLinks), @"link")),
        SGWithSymbol(SGOptionRow(@"Keep Jam auto-invite off", @"This device doesn't invite people nearby, even when Spotify turns that on. You can still start a Jam and share its link", SGKeyJamInvitesOff), @"person.2.slash"),
    ]);
}

SGModSection *SGPrivacyCountersSection(void (^reset)(void)) {
    NSMutableArray<SGModRow *> *counts = [NSMutableArray array];
    for (NSString *label in SGBlockedLabels()) {
        [counts addObject:SGStatRow(label, ^NSString *{
            return @(SGBlockedCount(label)).stringValue;
        })];
    }
    [counts addObject:SGStatRow(@"Total", ^NSString *{
        return @(SGBlockedCount(nil)).stringValue;
    })];
    [counts addObject:SGEraseRow(@"Reset the telemetry counters", nil, ^{
        SGAskToErase(SGL(@"Reset the telemetry counters?"), SGL(@"They start again from 0."), SGL(@"Reset"), ^{
            SGResetBlocked();
            reset();
        });
    })];
    return SGSection(@"Telemetry blocked so far", counts);
}
