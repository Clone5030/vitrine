#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Privacy.h"

SGModSection *SGPrivacySection(void) {
    SGModRow *jam = SGWithSymbol(SGFormerly(SGOptionRow(@"Block Jam auto-invite", nil, SGKeyJamInvitesOff), @"Keep Jam auto-invite off"), @"person.2.slash");
    jam.info = @"This device doesn't invite people nearby, even when Spotify turns that on. You can still start a Jam and share its link.";
    return SGSection(@"Privacy", @[
        SGWithSymbol(SGSwitchRow(@"Block telemetry", @"Spotify's own events still go out, since Recents is built from them", SGKeyBlockTelemetry), @"antenna.radiowaves.left.and.right.slash"),
        SGAppliesAtOnce(SGWithSymbol(SGSwitchRow(@"Clean shared links", @"Takes the tracking (si, utm) off the links you copy or share", SGKeyCleanLinks), @"link")),
        jam,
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
        SGAskToErase(SGL(@"Reset the Telemetry Counters?"), SGL(@"They start again from 0."), SGL(@"Reset"), ^{
            SGResetBlocked();
            reset();
        });
    })];
    return SGSection(@"Telemetry blocked so far", counts);
}
