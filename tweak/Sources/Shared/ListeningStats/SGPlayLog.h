// The plays Listening stats counts, kept on the phone: recorded as they happen and merged in from Spotify's
// own data export (SGStats.h adds them up). Foundation only, so the Mac harness
// (harness/listening-stats) builds it as the tweak does.
//
// The log is a text file of one play per line, appended to as plays end, so recording costs one write:
//     end <tab> ms <tab> uri <tab> title <tab> artist <tab> album [<tab> spotify]
// `end` is when the play stopped, in Unix seconds, which is what both of Spotify's export shapes record. The last field is
// only on plays read from a file of Spotify's; logs from before it have none.
//
// Threading: the plays belong to the log's own serial queue, which reads the file, writes it and changes the plays
// kept from it. An SGPlayLog is told from one thread (the main one in the tweak), which waits for none of that but
// in flush. What is asked happens in the order asked, so a play recorded while the file is read or an import merged
// lands after it. The parsers are pure and run on any thread.
#import <Foundation/Foundation.h>

@class SGOtherPlays;

@interface SGPlay : NSObject
@property (nonatomic) int64_t end;   // Unix seconds, when the play stopped
@property (nonatomic) int64_t ms;    // how long it was listened to
@property (nonatomic, copy) NSString *uri, *title, *artist, *album;   // uri and album may be empty, never nil
@property (nonatomic) BOOL fromSpotify;   // read from a file of Spotify's own, not of the mod's export
@end

// A play counts once it has run 30 s, or half of a track shorter than a minute.
enum { SGPlayMinimumMs = 30000 };
BOOL SGPlayCounts(double listenedSeconds, double durationSeconds);
// How much of the seconds between two reports of the player was listened to: at most the track once through at its speed. With
// another device playing, Spotify can be suspended for hours between the two. A duration of 0 is not known, and caps nothing.
double SGPlayHeard(double elapsedSeconds, double durationSeconds, double speed);

// The plays in one of the export's JSON files, either shape: StreamingHistory_music_*.json (endTime,
// artistName, trackName, msPlayed) or the extended Streaming_History_Audio_*.json (ts, ms_played,
// master_metadata_*, spotify_track_uri). Podcasts and plays under SGPlayMinimumMs are left out, but for the
// short plays SGExtendedHistoryJSON marks as counted. Nil when
// the data is not one of those files.
NSArray<SGPlay *> *SGPlaysFromExport(NSData *json);
// The plays as an extended streaming history file, oldest first, with the keys SGPlaysFromExport reads: ts
// (the end, "2024-05-01T18:04:12Z" in UTC), ms_played, master_metadata_track_name,
// master_metadata_album_artist_name, master_metadata_album_album_name and spotify_track_uri (null when empty).
// Imported again it adds nothing, as merge already has every play in it.
NSData *SGExtendedHistoryJSON(NSArray<SGPlay *> *plays);
// Adds the text to the file, on a line of its own, and makes the file and its folder when they are missing.
void SGAppendText(NSString *text, NSString *path);
// The text as one field of a line: with no tab or line break in it.
NSString *SGLogField(NSString *text);
// The .json files inside a zip, such as the export as Spotify mails it. Empty when it is not a zip.
NSArray<NSData *> *SGJSONFilesInZip(NSData *zip);

// Posted on main after `changes` went up; plays read from then on have the change.
extern NSNotificationName const SGPlayLogChanged;

@interface SGPlayLog : NSObject
- (instancetype)initWithPath:(NSString *)path;
// What other devices played (SGOtherPlays.h), on this log's queue, and whether withPlays adds it: asked on the main thread
// at each withPlays. Nil for a log that has none. Set before the log is used.
@property (nonatomic, strong) SGOtherPlays *others;
@property (nonatomic, copy) BOOL (^countsOthers)(void);
// Runs `use` on the log's queue; its YES says the plays are others now, and `changes` goes up. `done` runs on the main queue.
- (void)withOthers:(BOOL (^)(SGOtherPlays *others))use then:(void (^)(BOOL changed))done;
// Runs `use` on the log's queue with every play, read from the file the first time and kept until forget. The array
// is the log's own: copy it to hold on to it.
- (void)withPlays:(void (^)(NSArray<SGPlay *> *plays))use;
// Every play of the log's own, read without being kept: the export's and the DJ's. `done` runs on the main queue.
- (void)read:(void (^)(NSArray<SGPlay *> *plays))done;
// Goes up with each record, merge and erase, so sums of the plays are known to be old. Read where those are called.
@property (nonatomic, readonly) NSUInteger changes;
- (void)record:(SGPlay *)play;
// Waits for everything asked so far: the app is about to exit.
- (void)flush;
// Adds the plays of `files` (what SGPlaysFromExport read from each) that the log does not have yet, and answers how many
// that was. A play is the same song, by URI or by title (the artist can be the album's in one place and the track's in the other), and:
//   - in one shape of Spotify's files, now or in an import before: the same end and the same time listened to;
//   - otherwise, as the basic shape cuts the end to its minute and the recorder's clock and pauses are its own: ends within
//     90 s of each other, the closest first.
// Each play stands for one play only, so a song heard again within the 90 s stays, and a file imported again, two exports
// that overlap or one that overlaps the recorder's plays add nothing twice. `done` runs on the main queue.
- (void)merge:(NSArray<NSArray<SGPlay *> *> *)files then:(void (^)(NSUInteger added))done;
- (void)erase;
// Lets go of the plays read from the file; the next ask reads it again. The file is untouched.
- (void)forget;
@end
