// The rules behind going back after a stray tap and going on with an album (Shared/Player/SGFollowing.m).
#import "SGFollowing.h"

static int checks, failed;
static void check(BOOL holds, NSString *what) {
    checks++;
    if (holds) return;
    failed++;
    printf("FAILED: %s\n", what.UTF8String);
}

static NSString *const kAlbum = @"spotify:album:a", *const kList = @"spotify:playlist:p";

// Song `number` of 10, 200 s long, playing at `position`.
static SGMoment *at(NSString *context, int number, double position) {
    SGMoment *m = [SGMoment new];
    m.context = context;
    m.track = [NSString stringWithFormat:@"spotify:track:%d", number];
    m.title = [NSString stringWithFormat:@"Song %d", number];
    if (number < 10) {
        m.nextTrack = [NSString stringWithFormat:@"spotify:track:%d", number + 1];
        m.nextTitle = [NSString stringWithFormat:@"Song %d", number + 1];
    }
    m.position = position;
    m.duration = 200;
    m.playing = YES;
    m.fromContext = YES;
    return m;
}
static SGMoment *paused(SGMoment *m) { m.playing = NO; return m; }
static SGMoment *shuffled(SGMoment *m) { m.shuffled = YES; return m; }
static SGMoment *queued(SGMoment *m) { m.fromContext = NO; return m; }

static void settling(void) {
    SGFollowing *f = [SGFollowing new];
    [f went:nil to:at(kList, 1, 0) at:100];
    check([f settledAt:120] == 20, @"playing counts");
    [f went:at(kList, 1, 20) to:paused(at(kList, 1, 20)) at:120];
    check([f settledAt:500] == 20, @"a pause does not count");
    [f went:paused(at(kList, 1, 20)) to:at(kList, 1, 20) at:500];
    check([f settledAt:520] == 40, @"it goes on after the pause");
    [f went:at(kList, 1, 199) to:at(kList, 2, 0) at:679];
    check([f settledAt:680] == 200, @"the next song by itself goes on counting");
    [f went:at(kList, 2, 189) to:at(kList, 3, 0) at:868];
    check([f settledAt:869] == 389, @"so does one a crossfade cut 11 s short");
    [f went:at(kList, 3, 60) to:at(kList, 4, 0) at:928];
    check([f settledAt:930] == 2, @"a skip starts over");
    [f went:at(kList, 4, 199) to:at(kAlbum, 1, 0) at:1127];
    check([f settledAt:1130] == 3, @"another album starts over, even at a song's end");
}

static void inOrder(void) {
    SGFollowing *f = [SGFollowing new];
    [f went:nil to:at(kAlbum, 3, 0) at:0];
    check(!f.inOrder, @"one song tapped is not the album");
    [f went:at(kAlbum, 3, 50) to:at(kAlbum, 7, 0) at:50];
    check(!f.inOrder, @"nor are songs jumped between");
    [f went:at(kAlbum, 7, 199) to:queued(at(kAlbum, 1, 0)) at:249];
    check(!f.inOrder, @"nor one queued by hand after it");
    [f went:queued(at(kAlbum, 1, 199)) to:at(kAlbum, 8, 0) at:449];
    check(!f.inOrder, @"nor the album's song after that");
    [f went:at(kAlbum, 8, 199) to:at(kAlbum, 9, 0) at:649];
    check(f.inOrder, @"one song into the next is");
    [f went:at(kAlbum, 9, 20) to:at(kAlbum, 2, 0) at:669];
    check(f.inOrder, @"and it stays so after a skip");
    [f went:at(kAlbum, 2, 20) to:at(kList, 1, 0) at:689];
    check(!f.inOrder, @"but not in another list");
}

static void taps(void) {
    check(SGWasSettled(at(kList, 2, 90), 90), @"90 s in, it was listened to");
    check(!SGWasSettled(at(kList, 2, 10), 10), @"10 s in, nothing was settled");
    check(!SGWasSettled(paused(at(kList, 2, 90)), 90), @"paused, nothing is cut off");
    check(!SGWasSettled(at(kList, 2, 190), 190), @"the song was over");
    check(!SGWasSettled(nil, 90), @"nothing played before");
    check(SGIsStrayTap(at(kAlbum, 3, 0), YES, @"album"), @"a tapped song of an album");
    check(!SGIsStrayTap(at(kAlbum, 1, 0), NO, @"album"), @"Play is a choice");
    check(!SGIsStrayTap(at(kAlbum, 3, 0), YES, @"search"), @"a song from a search was looked for");
    check(!SGIsStrayTap(at(@"spotify:search:x", 3, 0), YES, nil), @"also by its context");
    check(!SGIsStrayTap(at(@"spotify:internal:vitrine-dj:1", 3, 0), YES, nil), @"the DJ's own change");
    SGMoment *ad = at(kAlbum, 3, 0);
    ad.track = @"spotify:ad:1";
    check(!SGIsStrayTap(ad, YES, @"album"), @"never over an ad");
    SGMoment *episode = at(@"spotify:show:s", 3, 0);
    episode.track = @"spotify:episode:e";
    check(!SGIsStrayTap(episode, YES, @"show"), @"an episode is chosen by its Play button");
    check(!SGIsStrayTap(at(@"spotify:track:3", 3, 0), YES, @"home"), @"a song by itself was chosen");
}

static void places(void) {
    const double now = 1e9, day = 86400;
    NSDictionary *kept = SGAlbumPlacesLeft(nil, @"me", at(kAlbum, 4, 61.8), now);
    NSDictionary *place = SGAlbumPlaceIn(kept, @"me", kAlbum, now + day);
    check([place[@"track"] isEqual:@"spotify:track:4"] && [place[@"title"] isEqual:@"Song 4"] && [place[@"seconds"] isEqual:@61], @"the song and the second");
    check(!SGAlbumPlaceIn(kept, @"you", kAlbum, now), @"another account sees none of it");
    check(!SGAlbumPlaceIn(kept, nil, kAlbum, now), @"nor no account");
    check(SGAlbumPlaceIn(kept, @"me", kAlbum, now + 41 * day) && !SGAlbumPlaceIn(kept, @"me", kAlbum, now + 43 * day), @"six weeks long");

    check(SGAlbumPlacesLeft(kept, @"me", at(kList, 5, 9), now) == kept, @"no place for a playlist");
    check(SGAlbumPlacesLeft(kept, @"me", shuffled(at(kAlbum, 5, 9)), now) == kept, @"a shuffled play leaves the place alone");
    NSDictionary *next = SGAlbumPlaceIn(SGAlbumPlacesLeft(kept, @"me", queued(at(kAlbum, 5, 9)), now), @"me", kAlbum, now);
    check([next[@"track"] isEqualToString:@"spotify:track:6"] && [next[@"seconds"] doubleValue] == 0, @"after a song queued by hand comes the album's next");
    check(SGAlbumPlacesLeft(kept, nil, at(kAlbum, 5, 9), now) == kept, @"so does no account");

    place = SGAlbumPlaceIn(SGAlbumPlacesLeft(kept, @"me", at(kAlbum, 5, 190), now), @"me", kAlbum, now);
    check([place[@"track"] isEqual:@"spotify:track:6"] && [place[@"seconds"] isEqual:@0], @"a song that was over goes on with the next");
    check(!SGAlbumPlaceIn(SGAlbumPlacesLeft(kept, @"me", at(kAlbum, 10, 5), now), @"me", kAlbum, now), @"the last song forgets the album");
    check(!SGAlbumPlacesLeft(nil, @"me", at(kAlbum, 10, 5), now).count, @"and keeps nothing");

    NSDictionary *many = nil;
    for (int i = 0; i < 130; i++) many = SGAlbumPlacesLeft(many, @"me", at([NSString stringWithFormat:@"spotify:album:%d", i], 2, 5), now + i);
    check(many.count == SGAlbumPlacesKept, @"no more than the limit");
    check(!SGAlbumPlaceIn(many, @"me", @"spotify:album:29", now) && SGAlbumPlaceIn(many, @"me", @"spotify:album:30", now), @"the oldest go first");
    check([NSPropertyListSerialization propertyList:many isValidForFormat:NSPropertyListBinaryFormat_v1_0], @"it can be stored");
    SGMoment *untitled = at(kAlbum, 4, 5);
    untitled.title = nil;
    check(!SGAlbumPlaceIn(SGAlbumPlacesLeft(nil, @"me", untitled, now), @"me", kAlbum, now), @"nothing is offered without a title");
}

int main(void) {
    @autoreleasepool {
        settling();
        inOrder();
        taps();
        places();
        check([SGPlaceTime(134.9) isEqual:@"2:14"] && [SGPlaceTime(0) isEqual:@"0:00"] && [SGPlaceTime(3734) isEqual:@"1:02:14"], @"the time");
        printf("%d checks, %d failed\n", checks, failed);
        return failed || checks != 43;
    }
}
