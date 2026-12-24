// Files that a feature runs on and the listener downloads by choice: Karaoke's voice models (Shared/Sing/SGSingModel.m)
// and Vitrine DJ's song matches (Shared/VitrineDJ/SGDJMatches.m). A store has one or more models, of which one is
// chosen, and downloads, keeps and removes each on its own. A choice can also be made of other models of the store, its
// parts: it has no files of its own, is there when they all are, and downloads only the ones missing. SGModelPicker.h is the card that shows it.
//
// A model comes in file by file from its folder in the store's repo, each file kept only once its size and SHA-256
// are the ones pinned in the code, and is then moved as a whole into Application Support/Vitrine/<store>/<folder>, which
// backups leave out. Each model has its own staging folder, resume data and paused bytes. A dropped connection carries on
// from where it stopped, three times per file, and a stopped download, or one that failed after that, keeps the file it was in the middle of
// (NSURLSession's resume data, kept beside the staging folder) for the next one to carry on from. A resumed request is
// answered 206, with the whole file handed over all the same.
//
// The requests are iOS's to run (a background session, set up in SGModelBackground.x), all made at the start, so a download
// goes on while Spotify is suspended or iOS has closed it; closed by a swipe, it goes on at the next launch. What runs is
// written down in the store's folder: a launch, by the listener or by iOS once the files are in, picks it up from there
// (SGModelCarryOn, SGModelBackgroundEvents).
//
// Threading: main thread, but for `isComplete:`; the session's delegate runs on a queue of its own and hands back to the
// main thread.
#import <Foundation/Foundation.h>

typedef struct {
    NSString *__unsafe_unretained path;
    long long size;
    const char *sha256;
} SGModelFile;

typedef struct {
    NSString *__unsafe_unretained folder;      // the model, in the repo and in the store's folder
    NSString *__unsafe_unretained staging;     // its download's folder in the store's, and its resume data's prefix
    NSString *__unsafe_unretained pausedKey;   // bytes a stopped download kept, for the row that offers to carry on
    const SGModelFile *files;                  // the big ones last, so the small ones fail first
    int count;
    // For a choice made of others: how many, and their indexes in the store. It has no files, no staging and no pausedKey,
    // and `folder` is what the log calls it.
    int partCount;
    const int *parts;
} SGModelFiles;

typedef NS_ENUM(NSInteger, SGModelState) {
    SGModelMissing,
    SGModelDownloading,
    SGModelReady,
};

@interface SGModelStore : NSObject
// `models` stays the caller's. `repo` is an address that ends in a slash; `folder` the store's in Application
// Support/Vitrine; `key` the setting that holds the chosen model's index, the first until one is chosen.
- (instancetype)initWithModels:(const SGModelFiles *)models count:(NSInteger)count repo:(NSString *)repo folder:(NSString *)folder key:(NSString *)key;
@property (nonatomic, copy) NSString *notification;   // posted on the main thread whenever anything below changes
@property (nonatomic, copy) NSString *tag;            // the log lines' prefix
@property (nonatomic, copy) NSString *owner, *noun;   // as an error names them: "Karaoke", "the voice model"
// More files that belong to a model, removed and counted with it; and what runs once a download is in place, before
// the notification.
@property (nonatomic, copy) NSArray<NSURL *> *(^more)(NSInteger model);
@property (nonatomic, copy) void (^installed)(void);

@property (nonatomic, readonly) NSURL *folder;
@property (nonatomic, readonly) NSInteger count;
// Counts the changes to what is on the iPhone, for whoever keeps an answer.
@property (nonatomic, readonly) NSUInteger generation;
// Another one chosen stops a running download, which keeps what came in for when its model is chosen again.
@property (nonatomic) NSInteger chosen;
- (NSString *)sizeTextOf:(NSInteger)model;
// The indexes of the models that have files: the parts of a choice made of others, else the model itself.
- (NSArray<NSNumber *> *)partsOf:(NSInteger)model;
// Whether every file of a model, or of all its parts, is there at its size. Any thread.
- (BOOL)isComplete:(NSInteger)model;
// The bytes the models neither chosen nor a part of the choice take on the iPhone, downloaded or partly, and their removal.
@property (nonatomic, readonly) long long otherBytes;
- (void)removeOthers;

// Everything below is about the chosen model.
// Its folder, nil until it is downloaded. On a FLEX build a copy put in <store>/dev/<folder> by hand comes first, unchecked.
@property (nonatomic, readonly) NSURL *url;
// The same of each of its parts, in their order; one for a model of its own, nil until all are downloaded.
@property (nonatomic, readonly) NSArray<NSURL *> *urls;
// The parts not on the iPhone, a FLEX build's copies counted as there.
@property (nonatomic, readonly) NSArray<NSNumber *> *missing;
@property (nonatomic, readonly) SGModelState state;
@property (nonatomic, readonly) BOOL downloading;
@property (nonatomic, readonly) double progress;   // 0 to 1
// Held until the iPhone is online again, or on Wi-Fi unless cellular is allowed.
@property (nonatomic, readonly) BOOL waiting;
@property (nonatomic, readonly) BOOL overCellular;
// A big file's checksum being read.
@property (nonatomic, readonly) BOOL checking;
// Bytes a stopped download kept for the next one to carry on from.
@property (nonatomic, readonly) long long pausedBytes;
// The last download's failure, nil when there was none. Too little free space is one: the download does not start then.
@property (nonatomic, readonly) NSString *error;
@property (nonatomic, readonly) NSString *sizeText;
// The size of what the running download brings, or the next one would: the whole model, or a choice's missing parts.
@property (nonatomic, readonly) NSString *downloadText;
- (void)download;
// Over cellular and Low Data Mode networks too, which it otherwise waits out; for this launch.
- (void)downloadOverCellular;
- (void)cancel;
// The download that ran when Spotify was last closed, picked up again; nothing if there was none.
- (void)carryOn;
// The model with all its parts, or what came in of the ones missing while any is.
- (void)remove;
@end

// Has iOS run the downloads made from now on. Without it they are the app's own and stop with it.
extern BOOL SGModelInBackground;
// Names the store kept in `folder`, for the two below; `store` makes it. Called before the app has launched.
void SGModelRegister(NSString *folder, SGModelStore *(*store)(void));
// Picks up every store's download, making only the stores that have one.
void SGModelCarryOn(void);
// What iOS hands the app's delegate as the requests of a session are done. NO for a session that is not a store's;
// `done` is then the caller's to run, and otherwise runs once the models that came in are in place.
BOOL SGModelBackgroundEvents(NSString *identifier, void (^done)(void));

// Deletes what of `urls` is there, adding the bytes freed to `freed`; whether there was any. Any thread.
BOOL SGModelRemoveFiles(NSArray<NSURL *> *urls, long long *freed);
// Whether every file of `files` is in `folder` at its size.
BOOL SGModelFilesIn(NSURL *folder, const SGModelFile *files, int count);
NSString *SGModelBytes(long long bytes);
