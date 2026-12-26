#import "SGDJMatches.h"
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Shared/ModelDownload/SGModelPicker.h"
#import "SGDJMatch.h"
#import "VitrineDJ.h"

// Made by harness/vitrine-dj/song_match.py. Another run of it can give other bytes, so upload these.
static NSString *const kFile = @"songs.vsm";
static const SGModelFile kSmall[] = {{kFile, 14099707, "960062d8505e99b607d9db8e86d48c80e6c269e1b55457bf1409cbb5b45d4adf"}};
static const SGModelFile kLarge[] = {{kFile, 30802772, "f6c801b8b2935b226dd1c7f315e3be23bc9a54071a62b6456da64724054089ae"}};
static const SGModelFiles kFiles[] = {
    {@"song-match-500k", @"download-500k", @"spotifyglass.vitrineDJ.match.500k.downloadPaused", kSmall, .count = 1},
    {@"song-match-1m", @"download-1m", @"spotifyglass.vitrineDJ.match.1m.downloadPaused", kLarge, .count = 1},
};

static SGModelStore *files(void) {
    static SGModelStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        store = [[SGModelStore alloc] initWithModels:kFiles count:sizeof kFiles / sizeof kFiles[0]
                                                repo:@"https://huggingface.co/My-Name-Is-Jeff/vitrine-dj/resolve/main/" folder:@"DJ" key:SGKeyVitrineDJMatchFile];
        store.notification = @"SGDJMatchChangedNotification";
        store.tag = @"vitrine dj";
        store.owner = @"Vitrine DJ";
        store.noun = @"the match file";
    });
    return store;
}

__attribute__((constructor)) static void registerStore(void) { SGModelRegister(@"DJ", files); }

void SGDJMatch(NSArray<NSString *> *songs, BOOL waits, void (^done)(NSArray<NSString *> *nearest)) {
    NSURL *folder = SGHidden(SGKeyVitrineDJMatch) ? files().url : nil;
    if (!folder) { done(nil); return; }
    dispatch_async(dispatch_get_global_queue(waits ? QOS_CLASS_USER_INITIATED : QOS_CLASS_UTILITY, 0), ^{
        CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
        NSData *file = [NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:kFile] options:NSDataReadingMappedAlways error:nil];
        NSArray<NSString *> *nearest = SGDJNearest(file, songs);
        SGLog(@"vitrine dj: song match on %lu songs %@, %.0f ms", (unsigned long)songs.count, nearest ? @"done" : @"knows too few of them", (CFAbsoluteTimeGetCurrent() - start) * 1000);
        dispatch_async(dispatch_get_main_queue(), ^{ done(nearest); });
    });
}

@interface SGDJMatchPicker : SGModelPicker
@end

@implementation SGDJMatchPicker
- (NSString *)summaryOf:(NSInteger)model {
    return SGL(model ? @"Also has less common songs" : @"The songs in the most playlists. Recommended");
}
- (NSString *)downloadTitle { return SGL(self.store.pausedBytes ? @"Carry on with the download?" : @"Download the match file?"); }
- (NSString *)downloadMessageAfter:(NSString *)failure {
    return [NSString stringWithFormat:SGL(@"%@%@ from Hugging Face. It waits for Wi-Fi unless you let it use cellular. It stays on this iPhone, and nothing about what you play leaves it."),
            failure, self.store.sizeText];
}
- (NSString *)switchMessage { return SGL(@"The match file coming in stops, and what has come in is kept for when you choose it again."); }
- (NSString *)removeName { return SGL(@"Remove match file"); }
- (NSString *)removeTitle { return SGL(@"Remove the match file?"); }
- (NSString *)removeMessage { return [NSString stringWithFormat:SGL(@"It frees %@. Until you download it again, the DJ picks songs as before."), self.store.sizeText]; }
- (NSString *)othersName { return SGL(@"Remove the other match file"); }
- (NSString *)othersTitle { return SGL(@"Remove the other match file?"); }
- (NSString *)othersMessage {
    return [NSString stringWithFormat:SGL(@"The DJ uses only the chosen match file. Removing the other one frees %@, and choosing it again downloads it again."), SGModelBytes(self.store.otherBytes)];
}
@end

NSArray<SGModSection *> *SGDJMatchSettingsSections(void) {
    SGModRow *match = SGAppliesAtOnce(SGOptionRow(@"Song match", @"The DJ picks songs that go together better. Needs a download", SGKeyVitrineDJMatch));
    match.waitsOn = SGKeyVitrineDJ;
    // A download goes on only while its card shows how far it is.
    match.changed = ^(BOOL on) { if (!on && files().downloading) [files() cancel]; };
    SGModRow *file = SGStatRow(@"Match file", nil);
    file.visible = ^BOOL { return SGHidden(SGKeyVitrineDJMatch); };
    file.searchAliases = @[@"500,000 songs", @"1 million songs", @"Remove match file", @"Remove the other match file"];
    __block SGDJMatchPicker *picker = nil;
    file.cell = ^UITableViewCell *(UITableView *table) {
        if (!picker) picker = [[SGDJMatchPicker alloc] initWithStore:files() titles:@[@"500,000 songs", @"1 million songs"] name:@"Match file" changed:^{}];
        [picker refresh];
        return picker;
    };
    return @[SGSection(nil, @[match]), SGNotedSection(@"Match file", @[file],
        @"The file says which songs people put in the same playlists. In a blind test, both files gave equally good sets. The DJ uses the file for "
        @"radios and for requests such as a mood, a genre or songs like another one. New releases are not in it, so they are not matched. "
        @"Turning Song match off keeps the file.")];
}
