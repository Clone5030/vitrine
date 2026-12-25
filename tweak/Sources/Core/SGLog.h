#import <Foundation/Foundation.h>
#import <os/log.h>

// A line without the address of a local file, which is the file's artist, album and title, or of its cover, which is the
// file's path: what the log says of a track names it by its URI, and Share diagnostics hands the log on. Inside another
// address its colons are percent-encoded, once for each address it is in.
static inline NSString *SGLogLine(NSString *line) {
    if (![line containsString:@"local"]) return line;
    return [line stringByReplacingOccurrencesOfString:@"spotify(:|%(25)*3[Aa])local(fileimage)?(:|%(25)*3[Aa])\\S+" withString:@"spotify:local:(file)"
                                              options:NSRegularExpressionSearch range:NSMakeRange(0, line.length)];
}

// A song's title, artist or album as the log may show it, by the song's URI or lyrics key: a local file's are its tags, as
// its address is. Every log line that names a song goes through this (scripts/check-traps.sh).
static inline NSString *SGLogName(NSString *uri, NSString *name) {
    return [uri hasPrefix:@"spotify:local:"] ? @"(file)" : name;
}

// %{public}s so idevicesyslog on the Mac sees the text instead of <private>.
#if SG_DRIVER
// A build with the phone driver (FLEX builds, SG_DRIVER in tweak/Makefile) also keeps the last lines in
// memory, for the driver's log and wait commands (Diagnostics/Driver.m).
#define SGLog(fmt, ...) do { \
    NSString *sg_log_line_ = SGLogLine([NSString stringWithFormat:(fmt), ##__VA_ARGS__]); \
    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_DEFAULT, "[spotifyglass] %{public}s", sg_log_line_.UTF8String); \
    SGLogRemember(sg_log_line_); \
} while (0)
void SGLogRemember(NSString *line);
// The remembered lines numbered after `after`, oldest first, each {seq, t (seconds since 1970), text}.
NSArray<NSDictionary *> *SGLogRecent(uint64_t after);
uint64_t SGLogLastSeq(void);
#else
#define SGLog(fmt, ...) os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_DEFAULT, "[spotifyglass] %{public}s", SGLogLine([NSString stringWithFormat:(fmt), ##__VA_ARGS__]).UTF8String)
#endif

// An NSError as the log may show it. Share diagnostics hands the log on, and an error's own text holds file names,
// addresses with their queries and what a server wrote; scripts/check-traps.sh fails a log line that prints one. The
// error under it is what tells a full disk from a refused write, or why AVFoundation's "unknown" -11800 came.
static inline NSString *SGErrorCode(NSError *error) {
    if (!error) return nil;
    NSError *under = error.userInfo[NSUnderlyingErrorKey];
    NSString *code = [NSString stringWithFormat:@"%@ %ld", error.domain, (long)error.code];
    return under ? [code stringByAppendingFormat:@" (%@ %ld)", under.domain, (long)under.code] : code;
}

// Long dumps, split into numbered parts under the unified log's size cap.
void SGLogLong(NSString *tag, NSString *text);
// NSClassFromString that asks once for a name Spotify does not have: Swift looks through every type for one, about 2 ms
// each time. Used for a class that only some versions have and that is looked up more than once at launch, by two
// features or by a feature's %init and its SGRequireClasses: %init(TheClass = SGFindClass(@"TheClass")). Main thread.
Class SGFindClass(NSString *name);
// Logs every class of the list that this Spotify does not have; a feature calls it from its %ctor. Main thread.
void SGRequireClasses(NSArray<NSString *> *names);
