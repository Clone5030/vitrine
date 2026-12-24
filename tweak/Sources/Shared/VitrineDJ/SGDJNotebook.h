// What Vitrine DJ learns from. Each song it played is written down with how it ended, and so are likes, hidden songs, songs added to a
// playlist, songs queued while it played, and plays the listener started of songs it once played. Whether a song came back, and whether the
// listener then played it by themselves, can be read from the order of a song's lines. SGDJTaste.h makes scores of them.
//
// The file stays on the phone and out of its backups. It never holds the words of a request, and the log never says what is in it.
// Foundation only (harness/vitrine-dj).
#import <Foundation/Foundation.h>
#import "SGDJSets.h"

typedef NS_ENUM(unichar, SGDJNoteKind) {   // the letter in the file
    SGDJNotePlayed = 'p',     // the DJ's song ended or was left
    SGDJNoteQueued = 'q',     // the same of one that the listener queued while the DJ played
    SGDJNoteOwn = 'o',        // the same of one that the listener played, and the DJ had once
    SGDJNoteLiked = 'l',
    SGDJNoteUnliked = 'u',
    SGDJNoteHidden = 'h',
    SGDJNoteUnhidden = 's',
    SGDJNoteAdded = 'a',      // to a playlist
    SGDJNoteRemoved = 'd',    // from one
};
typedef NS_ENUM(NSInteger, SGDJEnd) {   // the number in the file
    SGDJEndFinished = 0,
    SGDJEndSkipped = 1,
    SGDJEndSearched = 2,      // skipped while the DJ tried unlike songs
    SGDJEndOther = 3,         // left with Back, by other music, by the DJ button or as a blocked song: it says nothing of the song
};

@interface SGDJNote : NSObject
@property (nonatomic) SGDJNoteKind what;
@property (nonatomic) double at;                       // Unix seconds, when it ended
@property (nonatomic, copy) NSString *song, *artist;   // addresses
@property (nonatomic, copy) NSString *artistName;
@property (nonatomic, copy) NSString *source, *sourceName;   // of the DJ's songs: SGDJSource's
@property (nonatomic) SGDJKind kind;                   // its kind, -1 when that is not known
@property (nonatomic) NSInteger place;                 // in the set, from 0
@property (nonatomic) double heard, length;            // where the song was left, and its length, in seconds
@property (nonatomic) SGDJEnd end;
@property (nonatomic) NSInteger alone;                 // songs that ended by themselves since the listener last touched anything
@property (nonatomic) BOOL asked;                      // of a set that the listener asked for
@property (nonatomic, copy) NSString *output;          // AVAudioSession's port type: "CarAudio", "Speaker"
@property (nonatomic, copy) NSString *context;         // of a playlist's songs: its address
@property (nonatomic, copy) NSArray<NSString *> *traits;   // what it sounds like (SGDJOrder.h), nil when that was not known and in lines from before 2026-12-24
@property (nonatomic, copy) NSString *title;           // of a hidden song, for the page of what was learned; nil when that was not known and in older lines
@property (nonatomic, readonly) NSString *line;        // with its newline
+ (instancetype)noteOf:(NSString *)line;               // nil for a line that is none
@end

enum { SGDJNotesMost = 10000, SGDJHiddenMost = 1000 };
@interface SGDJNotebook : NSObject
- (instancetype)initWithPath:(NSString *)path;
// Every note, oldest first, handed to `use` on a background queue. `done` runs on the main queue with what `use` answered. A file of more
// than SGDJNotesMost is cut to that, and to the newest SGDJHiddenMost of the lines before those that say which songs are hidden.
- (void)read:(id (^)(NSArray<SGDJNote *> *notes))use then:(void (^)(id answer))done;
- (void)add:(SGDJNote *)note;   // after what was asked before
- (void)takeBack:(NSString *)song;   // that it was hidden, as if it had never been
- (void)erase;
+ (void)flush;                  // waits for all of it, of every notebook
@end
