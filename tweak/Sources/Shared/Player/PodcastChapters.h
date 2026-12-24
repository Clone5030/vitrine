// Podcast episode chapters resolved from Spotify's extended-metadata endpoint (DisplaySegmentsExtension,
// PodcastSegments, and description timestamps from Episode/PodcastHtmlDescription) plus SPTPlayerTrack metadata,
// used by SleepTimer and the player's sleep timer menu.
#import <Foundation/Foundation.h>
#import "Headers/SPTPlayer.h"

// Posted on the main queue when a chapter fetch finishes. `object` is the episode URI;
// `userInfo[@"failed"]` is @YES when chapters could not be loaded.
extern NSNotificationName const SGPodcastChaptersDidLoadNotification;

@interface SGPodcastChapter : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic) NSInteger startMs;
@property (nonatomic) NSInteger endMs;
@end

// Pure protobuf builders/parsers for extended-metadata and description timestamps (exposed for unit tests).
NSData *SGPodcastChaptersRequest(NSString *episodeURI);
NSArray<SGPodcastChapter *> *SGPodcastChaptersInDescription(NSString *text, NSInteger episodeDurationMs);
NSArray<SGPodcastChapter *> *SGPodcastChaptersInReply(NSData *reply, NSString *episodeURI, BOOL *answered);

// Cached chapters for `episodeURI`: nil before fetched, @[] when fetched with no chapters.
NSArray<SGPodcastChapter *> *SGPodcastChaptersForURI(NSString *episodeURI);

// YES while a previous fetch for `episodeURI` failed and is still in cooldown. Main thread.
BOOL SGPodcastChaptersFailedForURI(NSString *episodeURI);

// Fetches chapters for `episodeURI` via SGSpotifyMetadata when not cached yet (deduped while in flight or
// cooling down after an error); posts SGPodcastChaptersDidLoadNotification on main when done.
void SGPodcastChaptersPrefetch(NSString *episodeURI);

// The chapter at `positionMs` for `state.track` (only for spotify:episode: tracks), falling back to
// SPTPlayerTrack metadata (`chapter.start_position_in_milliseconds` / `chapter.end_position_in_milliseconds`).
SGPodcastChapter *SGPodcastChapterAt(SPTPlayerState *state, NSInteger positionMs);

// Thread-safe in-memory trace buffer for chapter/sleep-timer diagnostics (shown in Share diagnostics even when
// iOS OSLogStore returns no entries on a sideloaded build). Never pass a title, an auth token or a header value.
void SGPodcastChapterTrace(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
// From any thread; waits for the main one.
NSString *SGPodcastChaptersDiagnosticsText(void);
