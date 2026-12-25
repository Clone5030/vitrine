// Keep Jam auto-invite off (JamInvites.m). Spotify's server decides whether a device invites people nearby to its
// Jam and pushes that to the app as a BroadCastStatusUpdate. The app's Bluetooth and local network invitations and
// the switch in the Jam's sheet all follow it, so the update reads "off" here before Spotify parses it. Nothing is
// sent to the account: with the switch off again, the next update counts as it came.
//
// Read in Spotify 9.2.10 (UUID 822DE92A-98B6-334D-9B6B-32553FAA105B): Jam_PlatformImpl's
// BroadcastStatusPubSubEventSource subscribes to the topic at 0x1049bb0e4 and parses the first of -payloads at
// 0x1049bb2e0.
#import "Core/SGCore.h"
#import "Privacy.h"

@interface SPTPubSubMessageImplementation : NSObject
@property (nonatomic, readonly) NSString *ident;
@end

%hook SPTPubSubMessageImplementation
- (NSArray *)payloads {
    NSArray<NSData *> *payloads = %orig;
    if (!SGHidden(SGKeyJamInvitesOff) || ![self.ident hasSuffix:@"social-connect/v2/broadcast_status_update"]) return payloads;
    NSMutableArray<NSData *> *off = [NSMutableArray arrayWithCapacity:payloads.count];
    for (NSData *payload in payloads) [off addObject:SGJamInvitesOff(payload)];
    if (![off isEqualToArray:payloads]) SGLog(@"privacy: Jam auto-invite kept off");
    return off;
}
%end
