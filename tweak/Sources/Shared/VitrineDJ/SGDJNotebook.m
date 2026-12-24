#import "SGDJNotebook.h"

static NSString *clean(NSString *text) {
    return [[(text ?: @"") componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\t\n\r"]] componentsJoinedByString:@" "];
}

@implementation SGDJNote
- (instancetype)init {
    if ((self = [super init])) _kind = -1;
    return self;
}
// A new field goes at the end: a line of an older version has fewer.
- (NSString *)line {
    return [[@[[NSString stringWithFormat:@"%C", _what], [NSString stringWithFormat:@"%.0f", _at], clean(_song), clean(_artist), clean(_artistName), clean(_source), clean(_sourceName),
               @(_kind), @(_place), [NSString stringWithFormat:@"%.0f", _heard], [NSString stringWithFormat:@"%.0f", _length], @(_end), @(_alone), @(_asked), clean(_output), clean(_context), clean([_traits componentsJoinedByString:@","]), clean(_title)]
             componentsJoinedByString:@"\t"] stringByAppendingString:@"\n"];
}
+ (instancetype)noteOf:(NSString *)line {
    NSArray<NSString *> *parts = [line componentsSeparatedByString:@"\t"];
    if (parts.count < 16 || parts[0].length != 1 || ![parts[2] hasPrefix:@"spotify:"]) return nil;
    NSString *(^text)(NSUInteger) = ^NSString *(NSUInteger i) { return parts[i].length ? parts[i] : nil; };
    SGDJNote *note = [self new];
    note.what = [parts[0] characterAtIndex:0];
    note.at = parts[1].doubleValue;
    note.song = parts[2];
    note.artist = text(3);
    note.artistName = text(4);
    note.source = text(5);
    note.sourceName = text(6);
    note.kind = parts[7].integerValue;
    note.place = parts[8].integerValue;
    note.heard = parts[9].doubleValue;
    note.length = parts[10].doubleValue;
    note.end = parts[11].integerValue;
    note.alone = parts[12].integerValue;
    note.asked = parts[13].boolValue;
    note.output = text(14);
    note.context = text(15);
    if (parts.count > 16) note.traits = [text(16) componentsSeparatedByString:@","];
    if (parts.count > 17) note.title = text(17);
    return note;
}
@end

@implementation SGDJNotebook {
    NSURL *_file;
    dispatch_queue_t _queue;
}

// One for all: an account that is signed out and in again has a second notebook of the same file.
static dispatch_queue_t theQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("vitrine.dj.history", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0)); });
    return queue;
}

- (instancetype)initWithPath:(NSString *)path {
    if ((self = [super init])) {
        _file = [NSURL fileURLWithPath:path];
        _queue = theQueue();
    }
    return self;
}

- (void)keepOutOfBackup { [_file setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil]; }

// On the queue, like -write:.
- (NSMutableArray<SGDJNote *> *)notes {
    // Line by line, so that a line with bytes that are no text does not take the others with it.
    NSData *data = [NSData dataWithContentsOfURL:_file] ?: NSData.data;
    NSMutableArray<SGDJNote *> *notes = [NSMutableArray array];
    const char *bytes = data.bytes;
    for (NSUInteger from = 0; from < data.length;) {
        const char *end = memchr(bytes + from, '\n', data.length - from);
        NSUInteger length = (end ? (NSUInteger)(end - bytes) : data.length) - from;
        @autoreleasepool {
            NSString *line = [[NSString alloc] initWithBytes:bytes + from length:length encoding:NSUTF8StringEncoding];
            SGDJNote *note = line ? [SGDJNote noteOf:line] : nil;
            if (note) [notes addObject:note];
        }
        from += length + 1;
    }
    return notes;
}

- (void)write:(NSArray<SGDJNote *> *)notes {
    [[[notes valueForKey:@"line"] componentsJoinedByString:@""] writeToURL:_file atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [self keepOutOfBackup];   // it is a new file
}

static BOOL hides(SGDJNote *note) { return note.what == SGDJNoteHidden || note.what == SGDJNoteUnhidden; }

- (void)read:(id (^)(NSArray<SGDJNote *> *))use then:(void (^)(id))done {
    dispatch_async(_queue, ^{
        NSMutableArray<SGDJNote *> *notes = [self notes];
        if (notes.count > SGDJNotesMost) {
            // A hidden song stays hidden, however long ago that was.
            NSRange old = NSMakeRange(0, notes.count - SGDJNotesMost);
            NSArray<SGDJNote *> *kept = [[notes subarrayWithRange:old] filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SGDJNote *note, NSDictionary *b) { return hides(note); }]];
            if (kept.count > SGDJHiddenMost) kept = [kept subarrayWithRange:NSMakeRange(kept.count - SGDJHiddenMost, SGDJHiddenMost)];
            if (kept.count < old.length) {
                [notes replaceObjectsInRange:old withObjectsFromArray:kept];
                [self write:notes];
            }
        }
        id answer = use(notes);
        dispatch_async(dispatch_get_main_queue(), ^{ done(answer); });
    });
}

- (void)add:(SGDJNote *)note {
    NSString *line = note.line;
    dispatch_async(_queue, ^{
        BOOL there = [NSFileManager.defaultManager fileExistsAtPath:self->_file.path];
        if (!there) [NSFileManager.defaultManager createDirectoryAtURL:self->_file.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        FILE *file = fopen(self->_file.fileSystemRepresentation, "a+");
        if (!file) return;
        // A line that was cut short must not take the next one with it.
        BOOL cut = !fseek(file, -1, SEEK_END) && fgetc(file) != '\n';
        fseek(file, 0, SEEK_END);
        if (cut) fputc('\n', file);
        fputs(line.UTF8String, file);
        fclose(file);
        if (!there) [self keepOutOfBackup];
    });
}

- (void)takeBack:(NSString *)song {
    dispatch_async(_queue, ^{
        NSArray<SGDJNote *> *notes = [self notes];
        NSArray<SGDJNote *> *left = [notes filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SGDJNote *note, NSDictionary *b) { return !hides(note) || ![note.song isEqualToString:song]; }]];
        if (left.count < notes.count) [self write:left];
    });
}

- (void)erase { dispatch_async(_queue, ^{ [NSFileManager.defaultManager removeItemAtURL:self->_file error:nil]; }); }
+ (void)flush { dispatch_sync(theQueue(), ^{}); }
@end
