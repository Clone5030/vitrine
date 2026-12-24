// Plays from other devices, off until switched on: Spotify keeps a list of the account's recent plays, the one its Recents
// page shows, whatever device they were on. It is asked for as the Listening stats page opens, at most once an hour, and
// what it says goes into a file beside the log (SGOtherPlays.h says what is made of it). Whatever goes wrong changes
// nothing that is stored, and only the log says so.
#import "Core/SGCore.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"
#import "ListeningStats.h"
#import "SGOtherPlays.h"

// When the list was last asked for. A timestamp, so it stays out of a settings export (SGPrefsKeyIsInstallState).
static NSString *const kAsked = @"spotifyglass.stats.others.asked";
static const NSTimeInterval kEvery = 3600;
// Songs named with one request.
static const NSUInteger kNamedAtOnce = 48;

BOOL SGListeningCountsOthers(void) {
    return SGHidden(SGKeyOtherPlays);
}

// A request never reached Spotify, so the next time the page opens may ask.
static void mayAskAgain(void) {
    SGPrefsWriteUnmemoized(^{ [NSUserDefaults.standardUserDefaults removeObjectForKey:kAsked]; });
}

// One request after the other, until every song has its name or one fails; the next ask goes on from there.
static void nameSongs(NSArray<NSString *> *uris, dispatch_block_t changed) {
    if (!uris.count || !SGListeningCountsOthers()) return;
    NSArray<NSString *> *now = [uris subarrayWithRange:NSMakeRange(0, MIN(uris.count, kNamedAtOnce))];
    NSArray<NSString *> *later = [uris subarrayWithRange:NSMakeRange(now.count, uris.count - now.count)];
    SGSpotifyMetadata(SGMetadataRequest(now, @[@(SGMetadataTrack)]), ^(NSData *data, NSInteger status, NSError *error) {
        NSDictionary<NSString *, SGSongName *> *songs = status == 200 ? SGSongNamesIn(data) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (songs.count < now.count) SGLog(@"stats: other devices, %lu of %lu songs named, status %ld", (unsigned long)songs.count, (unsigned long)now.count, (long)status);
            // Songs Spotify no longer has get no name, and must not stop those after them.
            if (!songs) {
                if (!status) mayAskAgain();
                return;
            }
            __block NSSet<NSString *> *wanted;
            [SGListeningLog() withOthers:^BOOL(SGOtherPlays *others) {
                [others name:songs];
                // After an erase none of them are wanted.
                wanted = [NSSet setWithArray:others.unnamed];
                return YES;
            } then:^(BOOL more) {
                changed();
                nameSongs([later filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF IN %@", wanted]], changed);
            }];
        });
    });
}

void SGListeningAskOthers(dispatch_block_t changed) {
    if (!SGEnabled(SGKeyListeningStats) || !SGListeningCountsOthers()) return;
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970, asked = [store doubleForKey:kAsked];
    // A clock set back would hold it off for longer.
    if (now >= asked && now - asked < kEvery) return;
    SGPrefsWriteUnmemoized(^{ [store setDouble:now forKey:kAsked]; });
    SGSpotifyList(@"recents/page", ^(NSData *reply, NSInteger status) {
        NSArray<SGListedPlay *> *listed = SGListedPlaysIn(reply);
        if (!listed) {
            if (!status) mayAskAgain();
            SGLog(@"stats: other devices, no list in %lu bytes, status %ld", (unsigned long)reply.length, (long)status);
            return;
        }
        __block NSUInteger added = 0;
        __block NSArray<NSString *> *unnamed;
        [SGListeningLog() withOthers:^BOOL(SGOtherPlays *others) {
            added = [others take:listed];
            unnamed = others.unnamed;
            return added > 0;
        } then:^(BOOL more) {
            SGLog(@"stats: other devices, %lu listed, %lu new, %lu songs to name", (unsigned long)listed.count, (unsigned long)added, (unsigned long)unnamed.count);
            if (more) changed();
            nameSongs(unnamed, changed);
        }];
    });
}
