// Checks LocalFiles.m as the tweak compiles it: a URI read back into names, an edit laid over them, the
// lyrics key an edit gives (a new one for a rename only), and a stored cover's address and its way back.
// Runs in its own defaults domain and Application Support, so nothing of the Mac's is touched. Exits
// non-zero on the first wrong answer.
#import <UIKit/UIKit.h>
#import "Core/SGLog.h"
#import "Shared/LocalFiles/LocalFiles.h"

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

static UIImage *square(void) {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(4, 4)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [UIColor.redColor setFill];
        UIRectFill(CGRectMake(0, 0, 4, 4));
    }];
}

int main(void) {
    @autoreleasepool {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeyLocalFileEdits];
        NSString *uri = @"spotify:local:Daft+Punk:Discovery:One+More+Time%3A+Remix:320";

        NSString *named = @"spotify:local:A:B:C:1";

        // A cover name from a settings file made by hand is no way out of the covers' folder: what it points at stays.
        NSString *outside = [SGLocalFileCoversDirectory() stringByAppendingPathComponent:@"../../outside"].stringByStandardizingPath;
        [NSFileManager.defaultManager createDirectoryAtPath:SGLocalFileCoversDirectory() withIntermediateDirectories:YES attributes:nil error:nil];
        [@"kept" writeToFile:outside atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [NSUserDefaults.standardUserDefaults setObject:@{uri: @{@"cover": @"../../outside"}, named: @{@"title": @"Mine", @"number": @7, @"cover": @"gone.jpg"}} forKey:SGKeyLocalFileEdits];
        CHECK(!SGLocalFileCoverPath(SGLocalFileEditFor(uri)) && !SGLocalFileCoverPath(@{@"cover": @".."}));
        // Nor is a cover that did not come along with the settings: the names stay, and the file's own cover shows.
        CHECK(!SGLocalFileEditFor(uri) && [SGLocalFileEditFor(named) isEqualToDictionary:(@{@"title": @"Mine", @"number": @7})]);
        SGLocalFileSaveEdit(named, @{}, nil, NO);
        SGLocalFileSaveEdit(uri, @{}, nil, NO);
        CHECK(!SGLocalFileEditFor(uri) && [NSFileManager.defaultManager fileExistsAtPath:outside]);

        // The URI's own names, form decoded, and the bare URI as the key.
        NSDictionary *tags = SGLocalFileTags(uri);
        CHECK([tags[@"title"] isEqualToString:@"One More Time: Remix"] && [tags[@"artist"] isEqualToString:@"Daft Punk"]);
        CHECK([tags[@"seconds"] integerValue] == 320);
        CHECK([SGLocalFileLyricsKey(uri) isEqualToString:uri]);
        CHECK(!SGLocalFileLyricsKey(@"spotify:track:4uLU6hMCjMI75M1A2tKUQC"));

        // A cover alone keeps the key: no rename, so the lyrics stay where they are.
        SGLocalFileSaveEdit(uri, @{@"title": @"One More Time: Remix", @"artist": @"", @"album": @"Discovery"}, SGLocalFileCoverData(square()), YES);
        NSDictionary *edit = SGLocalFileEditFor(uri);
        CHECK(edit[@"cover"] && !edit[@"number"] && !edit[@"title"]);
        CHECK([SGLocalFileLyricsKey(uri) isEqualToString:uri]);
        NSString *cover = SGLocalFileCoverPath(edit);
        CHECK([NSFileManager.defaultManager fileExistsAtPath:cover]);
        CHECK([SGLocalFileCoverInURL(SGLocalFileCoverURL(cover)) isEqualToString:cover]);
        CHECK(![SGLocalFileCoverURL(cover) containsString:@"/"]);
        CHECK(!SGLocalFileCoverInURL(@"spotify:localfileimage:%2Fetc%2Fpasswd"));

        // A rename gives a new key, and the names reach the sources through it.
        SGLocalFileSaveEdit(uri, @{@"title": @"One More Time", @"artist": @"Daft Punk"}, nil, YES);
        edit = SGLocalFileEditFor(uri);
        NSString *renamed = SGLocalFileLyricsKey(uri);
        CHECK(edit[@"number"] && edit[@"cover"] && [renamed hasPrefix:[uri stringByAppendingString:@"#"]]);
        CHECK([SGLocalFileInfo(renamed)[@"title"] isEqualToString:@"One More Time"]);
        CHECK([SGLocalFileInfo(renamed)[@"seconds"] integerValue] == 320);

        // The same names saved again, or a new cover with them, keep that key.
        [NSThread sleepForTimeInterval:0.01];
        SGLocalFileSaveEdit(uri, @{@"title": @"One More Time ", @"artist": @"Daft Punk"}, nil, YES);
        CHECK([SGLocalFileLyricsKey(uri) isEqualToString:renamed]);
        SGLocalFileSaveEdit(uri, @{@"title": @"One More Time"}, SGLocalFileCoverData(square()), YES);
        CHECK([SGLocalFileLyricsKey(uri) isEqualToString:renamed]);
        CHECK(![NSFileManager.defaultManager fileExistsAtPath:cover]);
        cover = SGLocalFileCoverPath(SGLocalFileEditFor(uri));

        [NSThread sleepForTimeInterval:0.01];
        SGLocalFileSaveEdit(uri, @{@"title": @"One More Time (Live)"}, nil, YES);
        NSString *again = SGLocalFileLyricsKey(uri);
        CHECK(![again isEqualToString:renamed] && [again hasPrefix:uri]);

        // Back to the file's own names with the cover kept: the bare URI again.
        SGLocalFileSaveEdit(uri, @{@"title": @"One More Time: Remix"}, nil, YES);
        CHECK([SGLocalFileLyricsKey(uri) isEqualToString:uri] && SGLocalFileEditFor(uri)[@"cover"]);

        // A cover that cannot be written changes nothing: not the names given with it, and the old cover stays.
        NSString *covers = SGLocalFileCoversDirectory(), *aside = [covers stringByAppendingString:@" aside"];
        NSDictionary *before = SGLocalFileEditFor(uri);
        [NSFileManager.defaultManager moveItemAtPath:covers toPath:aside error:nil];
        [@"a file in its place" writeToFile:covers atomically:YES encoding:NSUTF8StringEncoding error:nil];
        BOOL saved = SGLocalFileSaveEdit(uri, @{@"title": @"Another"}, SGLocalFileCoverData(square()), YES);
        [NSFileManager.defaultManager removeItemAtPath:covers error:nil];
        [NSFileManager.defaultManager moveItemAtPath:aside toPath:covers error:nil];
        CHECK(!saved && [SGLocalFileEditFor(uri) isEqualToDictionary:before] && [NSFileManager.defaultManager fileExistsAtPath:cover]);

        // Nothing left over: the edit and its cover go.
        SGLocalFileSaveEdit(uri, @{}, nil, NO);
        CHECK(!SGLocalFileEditFor(uri) && ![NSFileManager.defaultManager fileExistsAtPath:cover]);
        CHECK(!SGLocalFileInfo(@"spotify:local:too:few:parts"));

        // The log says of a local file that it is one, and no more; a song's address stays whole.
        NSString *line = SGLogLine([NSString stringWithFormat:@"lyrics: %@#2 ends with none (%@)", uri, uri]);
        CHECK([line isEqualToString:@"lyrics: spotify:local:(file) ends with none (spotify:local:(file)"]);
        CHECK([SGLogLine(@"play spotify:track:4uLU6hMCjMI75M1A2tKUQC") isEqualToString:@"play spotify:track:4uLU6hMCjMI75M1A2tKUQC"]);
        // The same inside another address, encoded once in either case, and twice.
        for (NSString *colon in @[@"%3A", @"%3a", @"%253A"]) {
            NSString *encoded = [uri stringByReplacingOccurrencesOfString:@":" withString:colon];
            line = SGLogLine([NSString stringWithFormat:@"open https://x.test/?uri=%@ now", encoded]);
            CHECK([line isEqualToString:@"open https://x.test/?uri=spotify:local:(file) now"]);
        }
        NSString *song = @"open https://x.test/?uri=spotify%3Atrack%3A4uLU6hMCjMI75M1A2tKUQC from local";
        CHECK([SGLogLine(song) isEqualToString:song]);
        printf("local files: all checks passed\n");
    }
    return 0;
}
