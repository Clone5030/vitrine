// Skips a blocked song, or a track by a blocked artist, the moment the player moves onto it, whatever started it: the
// queue, autoplay, a radio or a tap. The track is read off SPTEsperantoPlayer, the app's player,
// which the now playing bar asks for its state from launch on; the full screen player's playback
// controller only exists while that player does, so it is the skip's first choice, not the source. A
// track change is heard from the lock screen's now playing info, which Spotify sets on every track.
// A track is looked at once, so an update within it does not skip twice, and the skips in a row are
// limited (SGSkipRunTakes), so a repeating list with nothing else in it comes to rest on a track. A song that only
// its ISRC can tell is judged when that has come, and not before: the count would start again on every track.
#import <MediaPlayer/MediaPlayer.h>
#import <QuartzCore/QuartzCore.h>
#import "Core/SGCore.h"
#import "ArtistBlock.h"
#import "Headers/SPTPlayer.h"
#import "Headers/SPTNowPlayingPlaybackController.h"
#import "Shared/Player/PlayerState.h"

static __weak id sg_player;
static __weak SPTNowPlayingPlaybackControllerImplementation *sg_controller;
static NSString *sg_seenTrack;

static SPTPlayerTrack *playingTrack(BOOL explain) {
    id player = sg_player;
    SPTPlayerState *state = [player respondsToSelector:@selector(state)] ? [(id<SPTPlayer>)player state] : nil;
    SPTPlayerTrack *track = [state respondsToSelector:@selector(track)] ? state.track : nil;
    if (!track && explain) {
        SGLog(@"artist block: no track, player %@ state %@",
              player ? NSStringFromClass([player class]) : @"nil", state ? NSStringFromClass(state.class) : @"nil");
    }
    return track;
}

NSArray<NSDictionary *> *SGPlayingArtists(void) {
    SPTPlayerTrack *track = playingTrack(YES);
    NSArray<NSDictionary *> *artists = SGArtistsOfTrack(track);
    if (track && !artists.count) {
        SGLog(@"artist block: no artists in %@, artistURI %@ (%@)", NSStringFromClass(track.class),
              [track respondsToSelector:@selector(artistURI)] ? track.artistURI : @"-",
              [track respondsToSelector:@selector(artistURI)] ? NSStringFromClass([track.artistURI class]) : @"-");
    }
    return artists;
}

static NSString *trackKey(SPTPlayerTrack *track) {
    id uri = [track respondsToSelector:@selector(URI)] ? track.URI : nil;
    return [uri isKindOfClass:NSURL.class] ? ((NSURL *)uri).absoluteString : [uri description];
}

static NSDictionary *blockedArtistOf(SPTPlayerTrack *track) {
    NSArray<NSDictionary *> *artists = SGArtistsOfTrack(track);
    if (!SGFlag(SGKeyArtistBlockFeatured, NO) && artists.count > 1) artists = @[artists.firstObject];
    // The list is read from defaults once for the track, not once per credited artist.
    NSArray<NSString *> *blocked = [SGBlockedArtists() valueForKey:SGArtistURI];
    for (NSDictionary *artist in artists) {
        if ([blocked containsObject:artist[SGArtistURI]]) return artist;
    }
    return nil;
}

static void skip(SPTPlayerTrack *track, NSDictionary *artist) {
    SPTNowPlayingPlaybackControllerImplementation *controller = sg_controller;
    id player = sg_player;
    if (controller.canSkipNext) {
        [controller skipToNextWhileDragging:NO];
    } else if (!controller && [player respondsToSelector:@selector(skipToNextTrackWithOptions:)]) {
        // 9.2.4 has no playback controller to ask, so the player is told and the core decides. A controller
        // that is there and refuses is still obeyed.
        [(id<SPTPlayer>)player skipToNextTrackWithOptions:nil];
        SGLog(@"artist block: skip sent for %@ by %@", SGTrackLogName(track), SGLogName(trackKey(track), artist[SGArtistName]));
        return;
    } else {
        SGLog(@"artist block: %@ by %@ cannot be skipped", SGTrackLogName(track), SGLogName(trackKey(track), artist[SGArtistName]));
        return;
    }
    SGLog(@"artist block: skipped %@ by %@", SGTrackLogName(track), SGLogName(trackKey(track), artist[SGArtistName]));
}

static NSString *const kSongPrefix = @"spotify:track:";

NSDictionary *SGPlayingSong(void) {
    SPTPlayerTrack *track = playingTrack(YES);
    NSString *uri = trackKey(track);
    if (![uri hasPrefix:kSongPrefix]) return nil;
    return @{SGArtistURI: uri, SGArtistName: track.trackTitle ?: uri, SGSongArtist: track.artistName ?: @""};
}

static void judge(SPTPlayerTrack *track, NSDictionary *artist) {
    static SGSkipRun run;
    if (SGSkipRunTakes(&run, artist != nil, CACurrentMediaTime())) skip(track, artist);
    else if (artist) SGLog(@"artist block: %ld skips in a row, so %@ by %@ plays", (long)SGSkipsInARow, SGTrackLogName(track), SGLogName(trackKey(track), artist[SGArtistName]));
}

static void trackMayHaveChanged(void) {
    SPTPlayerTrack *track = playingTrack(NO);
    NSString *key = trackKey(track);
    if (!key || [key isEqualToString:sg_seenTrack]) return;
    sg_seenTrack = key;
    static NSUInteger looks;
    NSUInteger look = ++looks;
    SGFillSongISRCs();

    NSDictionary *artist = SGFlag(SGKeyArtistBlock, NO) ? blockedArtistOf(track) : nil;
    if (artist) {
        judge(track, artist);
        return;
    }
    SGAskSongBlocked(key, ^(BOOL blocked) {
        // The answer can come after the song has changed, or after it was looked at again.
        if (look != looks || ![key isEqualToString:trackKey(playingTrack(NO))]) return;
        // The song's own artist names it in the log.
        judge(track, blocked ? @{SGArtistName: track.artistName ?: @"?"} : nil);
    });
}

void SGSkipIfPlaying(NSString *uri) {
    if (![uri isEqualToString:trackKey(playingTrack(NO))]) return;
    sg_seenTrack = nil;
    trackMayHaveChanged();
}

%hook SPTEsperantoPlayer
- (id)state {
    if (!sg_player) {
        sg_player = self;
        SGLog(@"artist block: player found");
    }
    return %orig;
}
%end

%hook SPTNowPlayingPlaybackControllerImplementation
- (id)initWithPlayer:(id)player testManager:(id)manager inStreamClient:(id)client {
    id controller = %orig;
    sg_controller = controller;
    return controller;
}
%end

%hook MPNowPlayingInfoCenter
- (void)setNowPlayingInfo:(NSDictionary *)info {
    %orig;
    if (!SGFlag(SGKeyArtistBlock, NO) && !SGBlockedSongs().count) return;
    dispatch_async(dispatch_get_main_queue(), ^{ trackMayHaveChanged(); });
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"SPTEsperantoPlayer", @"MPNowPlayingInfoCenter"]);
}
