#import "SGReplay.h"

const double SGReplayLeast = 15;
// Spotify can leave a command without an answer.
static const double kPatience = 3;

// The song put in: by its uid once a report had it, else the queued one that was not there before,
// which could be one the listener queued in these seconds.
static SGQueueEntry *ours(NSArray<SGQueueEntry *> *entries, NSString *uid, NSSet<NSString *> *before, id address) {
    for (SGQueueEntry *entry in entries) {
        if (uid ? [entry.track.UID isEqualToString:uid]
                : entry.part == SGQueuePartQueued && ![before containsObject:entry.key] && [[entry.track.URI description] isEqualToString:[address description]]) return entry;
    }
    return nil;
}

static void takeOut(id<SGReplayPlayer> player, NSString *uid, NSSet<NSString *> *before, id address, NSUInteger tries) {
    [player readQueue:^(id queue, NSArray<SPTPlayerTrack *> *next) {
        void (^retry)(void) = ^{
            if (tries > 1) [player after:kPatience do:^{ takeOut(player, uid, before, address, tries - 1); }];
            else [player entryStayed];
        };
        SGQueueEntry *entry = queue ? ours(SGQueueEntries(next), uid, before, address) : nil;
        if (!entry) {
            // Gone, or a read right after a write gave the queue before it.
            if (!queue || tries > 1) retry();
            return;
        }
        NSMutableArray<SPTPlayerTrack *> *left = [next mutableCopy];
        [left removeObjectIdenticalTo:entry.track];
        [player write:left in:queue done:^(BOOL taken) { if (!taken) retry(); }];
    }];
}

void SGReplay(id<SGReplayPlayer> player, void (^done)(NSString *why)) {
    NSString *playback = player.playback;
    SPTPlayerTrack *entry = [player entry];
    if (!playback || !entry) { done(@"no song"); return; }
    if (player.left < SGReplayLeast) { done(@"the song is almost over"); return; }
    __block NSSet<NSString *> *before = nil;   // set as the song is on its way into the queue
    __block NSString *uid = nil;               // set as it is skipped to
    __block BOOL over = NO, repeats = NO;
    void (^end)(NSString *) = ^(NSString *why) {
        if (over) return;
        over = YES;
        [player watchQueue:nil];
        if (why && before) takeOut(player, uid, before, entry.URI, 3);
        if (!why && repeats) [player repeatSong];
        done(why);
    };
    [player after:2 * kPatience do:^{ if (!uid) end(@"no answer"); }];
    [player readQueue:^(id queue, NSArray<SPTPlayerTrack *> *next) {
        if (over) return;
        if (!queue || ![player.playback isEqualToString:playback]) { end(@"another song"); return; }
        before = [NSSet setWithArray:[SGQueueEntries(next) valueForKey:@"key"]];
        [player watchQueue:^(NSArray<SPTPlayerTrack *> *reported) {
            SGQueueEntry *first = SGQueueEntries(reported).firstObject;
            if (over || uid || !first.track.UID || ours(@[first], nil, before, entry.URI) != first) return;
            uid = first.track.UID;
            if (![player.playback isEqualToString:playback] || player.left < SGReplayLeast / 2) { end(@"the song is over"); return; }
            if (player.paused) { end(@"paused"); return; }
            repeats = player.repeatsSong;
            // A skip that was not answered can still have come through.
            [player after:kPatience do:^{ end([player.playingUID isEqualToString:uid] ? nil : @"no answer to the skip"); }];
            [player skipTo:first.track at:player.position done:^(BOOL went) { end(went ? nil : @"the skip was refused"); }];
        }];
        [player write:[@[entry] arrayByAddingObjectsFromArray:next ?: @[]] in:queue done:^(BOOL taken) {
            if (taken || over) return;
            before = nil;
            end(@"the queue was refused");
        }];
    }];
}
