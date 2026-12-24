// What the mod keeps of Apple Music's catalog on disk (SGCatalogStore.m), and the byte limit that it, the moving artwork
// and the artist photos share (SGFolderLimit.m).
#import "Core/SGFolderLimit.h"
#import "Shared/AnimatedArtwork/SGAlbumAbout.h"
#import "Shared/AnimatedArtwork/SGCatalogStore.h"

#define CHECK(c, what) do { if (!(c)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, what); exit(1); } printf("  ok  %s\n", what); } while (0)

static const NSTimeInterval kDay = 24 * 3600;

static NSURL *caches(NSString *name) {
    NSURL *folder = [[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:name isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    return folder;
}

static NSArray<NSURL *> *filesIn(NSURL *folder) {
    return [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil options:0 error:nil];
}

static void date(NSURL *file, NSTimeInterval written, NSTimeInterval read) {
    file = [NSURL fileURLWithPath:file.path];
    [file setResourceValue:[NSDate dateWithTimeIntervalSinceNow:-written] forKey:NSURLContentModificationDateKey error:nil];
    [file setResourceValue:[NSDate dateWithTimeIntervalSinceNow:-read] forKey:NSURLContentAccessDateKey error:nil];
}

// The answer kept under `key`, NSNull for a kept "none", nil when nothing is kept.
static id kept(NSString *key, NSTimeInterval life) {
    __block id answer;
    __block BOOL done = NO;
    SGCatalogRead(key, life, ^id(id value) { return [value isKindOfClass:NSData.class] && [value length] ? value : nil; }, ^(id value, BOOL found) {
        answer = found ? value ?: NSNull.null : nil;
        done = YES;
    });
    while (!done) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    return answer;
}

static void answers(void) {
    NSURL *folder = caches(@"Vitrine/Catalog");
    NSData *logo = [@"a logo" dataUsingEncoding:NSUTF8StringEncoding];
    CHECK(!kept(@"a", 30 * kDay), "nothing is kept at first");
    SGCatalogSave(@"a", logo);
    CHECK([kept(@"a", 30 * kDay) isEqual:logo], "a saved answer is read");
    CHECK(!kept(@"b", 30 * kDay), "and not for another key");
    NSURL *file = filesIn(folder).firstObject;
    CHECK(filesIn(folder).count == 1 && file.lastPathComponent.length == 46, "the file's name does not hold the key");
    date(file, 29 * kDay, 29 * kDay);
    CHECK([kept(@"a", 30 * kDay) isEqual:logo], "it holds for its 30 days");
    NSDate *written = nil;
    [[NSURL fileURLWithPath:file.path] getResourceValue:&written forKey:NSURLContentModificationDateKey error:nil];
    CHECK(-written.timeIntervalSinceNow > 28 * kDay, "and reading it does not make it younger");
    date(file, 31 * kDay, 0);
    CHECK(!kept(@"a", 30 * kDay) && !filesIn(folder).count, "after that it is gone, however lately it was read");

    SGCatalogSave(@"a", nil);
    CHECK(kept(@"a", 30 * kDay) == NSNull.null, "\"none\" is kept as an answer");
    date(filesIn(folder).firstObject, 8 * kDay, 8 * kDay);
    CHECK(!kept(@"a", 30 * kDay), "for a week");
    SGCatalogSave(@"a", nil);
    SGCatalogSave(@"a", logo);
    CHECK([kept(@"a", 30 * kDay) isEqual:logo] && filesIn(folder).count == 1, "a later answer takes its place");

    file = filesIn(folder).firstObject;
    [[[NSData dataWithContentsOfURL:file] subdataWithRange:NSMakeRange(0, 20)] writeToURL:file atomically:YES];
    CHECK(!kept(@"a", 30 * kDay) && !filesIn(folder).count, "a file cut short is dropped");
    SGCatalogSave(@"a", @{@"not": @"a logo"});
    CHECK(!kept(@"a", 30 * kDay) && !filesIn(folder).count, "and so is one with another kind of answer, not taken for \"none\"");

    for (int i = 0; i < 25; i++) SGCatalogSave([NSString stringWithFormat:@"big %d", i], [NSMutableData dataWithLength:1000 * 1000]);
    CHECK(kept(@"big 24", kDay) && filesIn(folder).count == 19, "the folder stays under 20 MB");
}

static void notes(void) {
    SGAlbumAbout *about = [SGAlbumAbout aboutInPlist:@{@"genre": @"Jazz", @"teaser": @"Short", @"note": @"Long"}];
    SGAlbumAbout *again = [SGAlbumAbout aboutInPlist:about.plist];
    CHECK([again.genre isEqual:@"Jazz"] && [again.teaser isEqual:@"Short"] && [again.note isEqual:@"Long"], "what is said of an album comes back whole");
    CHECK([[SGAlbumAbout aboutInPlist:about.genreAlone.plist].genre isEqual:@"Jazz"], "a genre alone too");
    CHECK(![SGAlbumAbout aboutInPlist:@{@"genre": @1}] && ![SGAlbumAbout aboutInPlist:@{}] && ![SGAlbumAbout aboutInPlist:@"x"], "and nothing from a list of another kind");
}

static void limit(void) {
    NSURL *folder = caches(@"Limit");
    NSURL *(^file)(NSString *) = ^(NSString *name) { return [folder URLByAppendingPathComponent:name]; };
    BOOL (^there)(NSString *) = ^BOOL(NSString *name) { return [NSFileManager.defaultManager fileExistsAtPath:file(name).path]; };
    void (^fill)(void) = ^{
        NSArray *names = @[@"oldest", @"older", @"old", @"new"];
        for (NSUInteger i = 0; i < names.count; i++) {
            [[NSMutableData dataWithLength:100] writeToURL:file(names[i]) atomically:YES];
            date(file(names[i]), (10 - i) * kDay, (10 - i) * kDay);
        }
    };
    fill();
    SGFolderTrim(folder, 400, nil);
    CHECK(filesIn(folder).count == 4, "a folder at its limit keeps all");
    SGFolderTrim(folder, 250, nil);
    CHECK(!there(@"oldest") && !there(@"older") && there(@"old") && there(@"new"), "past it the files used longest ago go, and no more than needed");
    fill();
    SGFileUsed(file(@"oldest"));
    SGFolderTrim(folder, 250, nil);
    CHECK(there(@"oldest") && !there(@"older") && !there(@"old") && there(@"new"), "one that was read since stays");
    fill();
    SGFolderTrim(folder, 100, ^BOOL(NSURL *one) { return [one.lastPathComponent isEqual:@"oldest"]; });
    CHECK(there(@"oldest") && filesIn(folder).count == 1, "the file in use stays, though it is the oldest");
    fill();
    SGFolderTrim(folder, 300, ^BOOL(NSURL *one) {
        if ([one.lastPathComponent isEqual:@"oldest"]) SGFileUsed([NSURL fileURLWithPath:one.path]);
        return NO;
    });
    CHECK(there(@"oldest") && !there(@"older") && there(@"old"), "and one that comes into use while the folder is gone through");
}

int main(void) {
    @autoreleasepool {
        answers();
        notes();
        limit();
        puts("catalog: all checks passed");
    }
    return 0;
}
