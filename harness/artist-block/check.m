// The lists and the skip limit of Shared/ArtistBlock. The limit is driven the way ArtistSkip.x drives it: one call per
// track that comes up.
#import "Shared/ArtistBlock/ArtistBlock.h"

NSArray *SGArray(NSString *key) { return [NSUserDefaults.standardUserDefaults arrayForKey:key]; }

static int failures;
static void expect(BOOL ok, NSString *what) {
    if (!ok) failures++;
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
}

static void skipLimit(void) {
    // A repeating list of blocked tracks only, each skip bringing the next track half a second later.
    SGSkipRun run = {0};
    NSInteger skips = 0;
    double now = 1000;
    while (skips < 1000 && SGSkipRunTakes(&run, YES, now)) { skips++; now += 0.5; }
    expect(skips == SGSkipsInARow, [NSString stringWithFormat:@"a list of blocked tracks only stops after %ld skips", (long)skips]);
    // The track it rests on plays to its end, and the next is judged afresh.
    expect(SGSkipRunTakes(&run, YES, now + 200), @"the next blocked track is skipped again");

    run = (SGSkipRun){0};
    for (NSInteger i = 0; i < SGSkipsInARow - 1; i++) SGSkipRunTakes(&run, YES, now);
    expect(!SGSkipRunTakes(&run, NO, now), @"a track that is not blocked is not skipped");
    expect(SGSkipRunTakes(&run, YES, now) && SGSkipRunTakes(&run, YES, now), @"and it starts the count again");
}

// ArtistSkip.x's: which song was asked to be skipped as it was blocked.
static NSString *skipped;
void SGSkipIfPlaying(NSString *uri) { skipped = uri; }

// Spotify's metadata has nothing to say here: skip.m checks the ISRCs.
NSString *SGKnownISRC(NSString *uri) { return nil; }
void SGSpotifyISRC(NSString *uri, NSUInteger tries, void (^done)(NSString *isrc)) { done(nil); }

static void songList(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:SGKeySongBlockList];
    [defaults removeObjectForKey:SGKeyArtistBlockList];
    SGBlockSong(@"spotify:track:a", @"Title", @"Artist");
    SGBlockSong(@"spotify:track:a", @"Title", @"Artist");
    SGBlockSong(@"spotify:track:b", nil, nil);
    SGBlockSong(nil, @"No song", nil);
    NSArray *expected = @[@{SGArtistURI: @"spotify:track:a", SGArtistName: @"Title", SGSongArtist: @"Artist"},
                          @{SGArtistURI: @"spotify:track:b", SGArtistName: @"spotify:track:b", SGSongArtist: @""}];
    expect([SGBlockedSongs() isEqual:expected], @"a song is kept once, with its title and artist");
    expect([skipped isEqualToString:@"spotify:track:b"], @"a song blocked while it plays is skipped");
    expect(!SGBlockedArtists().count && !SGArtistBlocked(@"spotify:track:a"), @"the artists' list is another one");
    SGUnblockSong(@"spotify:track:a");
    expect(!SGSongBlocked(@"spotify:track:a") && SGSongBlocked(@"spotify:track:b"), @"one song unblocked leaves the other");
    NSDictionary *good = @{SGArtistURI: @"spotify:track:c", SGArtistName: @"C", SGSongArtist: @""};
    [defaults setObject:@[@"text", @{SGArtistURI: @1}, @{SGArtistURI: @"spotify:track:d", SGSongISRC: @[]}, good] forKey:SGKeySongBlockList];
    expect([SGBlockedSongs() isEqual:@[good]] && SGSongBlocked(@"spotify:track:c") && !SGSongBlocked(@"spotify:track:e"),
           @"entries of another shape are left out");
    SGUnblockSong(@"spotify:track:c");
    expect(!SGBlockedSongs().count, @"and do not stop an unblock");
    [defaults removeObjectForKey:SGKeySongBlockList];
}

int main(void) {
    @autoreleasepool {
        songList();
        skipLimit();
        printf(failures ? "%d failed\n" : "all hold\n", failures);
        return failures != 0;
    }
}
