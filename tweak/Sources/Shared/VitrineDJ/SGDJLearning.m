#import <AVFoundation/AVFoundation.h>
#import "Core/SGCore.h"
#import "PlayerQueue.h"
#import "SGDJLearning.h"
#import "SGDJMemory.h"

NSString *SGDJLearningFolder;
static BOOL sBegun;
static NSString *sAccount;                               // whose the rest is, nil while none is known
static SGDJNotebook *sHistory;
static SGDJTaste *sTaste;
static NSMutableArray<SGDJNote *> *sSince;               // written down while the file is read, nil when it is not
static NSUInteger sReads;                                // only the last one started counts
static NSMutableArray<dispatch_block_t> *sReady;
static NSString *sOutput;

NSString *SGDJOutput(void) { return sOutput; }
SGDJTaste *SGDJTasteNow(void) { return sTaste; }

#pragma mark - The account's own

NSDictionary<NSString *, id> *SGDJOwn(void) { return (sAccount ? SGDJKept()[@"accounts"][sAccount] : nil) ?: @{}; }
void SGDJKeepOwn(NSDictionary<NSString *, id> *changes) {
    if (!sAccount) return;
    NSMutableDictionary *own = [SGDJOwn() mutableCopy];
    [own addEntriesFromDictionary:changes];
    [own removeObjectsForKeys:[changes allKeysForObject:NSNull.null]];
    NSMutableDictionary *accounts = [NSMutableDictionary dictionaryWithDictionary:SGDJKept()[@"accounts"]];
    accounts[sAccount] = own;
    SGDJKeep(@{@"accounts": accounts});
}
NSDictionary<NSString *, NSDictionary *> *SGDJTold(void) { return SGDJOwn()[@"told"] ?: @{}; }

// Up to 1.0.0-beta.26 the scores and taps were one set for the phone. They go to the first account that is seen.
static void adopt(void) {
    NSDictionary *kept = SGDJKept();
    NSMutableDictionary *old = [NSMutableDictionary dictionary], *gone = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"taste", @"taps"]) if (kept[key]) {
        old[key] = kept[key];
        gone[key] = NSNull.null;
    }
    if (!old.count) return;
    SGDJKeepOwn(old);
    SGDJKeep(gone);
}

#pragma mark - The history

static SGDJTaste *made(NSDictionary *own, NSArray<SGDJNote *> *notes) {
    SGDJTaste *taste = [[SGDJTaste alloc] initWithTold:own[@"told"] forgot:own[@"forgot"]];
    for (SGDJNote *note in notes) [taste take:note];
    return taste;
}

static void readOutput(void) {
    NSString *output = AVAudioSession.sharedInstance.currentRoute.outputs.firstObject.portType;
    dispatch_async(dispatch_get_main_queue(), ^{ sOutput = output; });
}

static void readHistory(void) {
    SGDJTaste *before = sTaste;
    NSUInteger number = ++sReads;
    sSince = [NSMutableArray array];
    NSDictionary *own = SGDJOwn();
    [sHistory read:^id(NSArray<SGDJNote *> *notes) {
        SGLog(@"vitrine dj: learned from %lu lines", (unsigned long)notes.count);
        return made(own, notes);
    } then:^(SGDJTaste *taste) {
        if (number != sReads) return;           // another account since, or another song was taken back
        if (sTaste == before) sTaste = taste;   // else all of it was forgotten meanwhile
        sTaste.told = SGDJTold();               // the listener can have told it more meanwhile
        for (SGDJNote *note in sSince) [sTaste take:note];
        sSince = nil;
        NSArray<dispatch_block_t> *waiting = sReady;
        sReady = nil;
        for (dispatch_block_t one in waiting) one();
    }];
}

void SGDJLearningTurns(void) {
    NSString *account = SGDJAccount();
    if (!sBegun || account == sAccount || [account isEqualToString:sAccount]) return;
    sAccount = [account copy];
    sHistory = nil;   // what it was still told to write is written
    sTaste = nil;
    sSince = nil;
    sReads++;
    if (!account) return;
    adopt();
    NSString *folder = SGDJLearningFolder ?: [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"Vitrine"];
    sHistory = [[SGDJNotebook alloc] initWithPath:[folder stringByAppendingPathComponent:[NSString stringWithFormat:@"DJ-%@.tsv", account]]];
    readHistory();
}

void SGDJLearningBegin(void (^ready)(void)) {
    if (sTaste && !sSince) { if (ready) ready(); return; }
    if (ready) [sReady = sReady ?: [NSMutableArray array] addObject:ready];
    if (sBegun) return;
    sBegun = YES;
    SGDJLearningTurns();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ readOutput(); });
    // On the thread that posts it, which is not the main one.
    [NSNotificationCenter.defaultCenter addObserverForName:AVAudioSessionRouteChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) { readOutput(); }];
}

BOOL SGDJLearnsNow(void) {
    NSTimeZone *zone = NSTimeZone.localTimeZone;
    return sHistory && SGEnabled(SGKeyVitrineDJLearns) && !SGDJNightEnds(SGDJNightsAt(SGDJKept()[@"nights"], NSDate.date.timeIntervalSince1970, zone, NO), zone);
}

void SGDJLearn(SGDJNote *note) {
    if (!SGEnabled(SGKeyVitrineDJLearns) || !sHistory) return;
    [sHistory add:note];
    if (sSince) [sSince addObject:note];
    else [sTaste take:note];
}

void SGDJTell(NSString *subject, NSString *name, SGDJWord word) {
    if (!sAccount) return;
    NSDictionary *told = SGDJToldAlso(SGDJTold(), subject, name, word, NSDate.date.timeIntervalSince1970);
    sTaste.told = told;
    SGDJKeepOwn(@{@"told": told});
}

void SGDJForget(NSString *subject) {
    if (!sAccount) return;
    double now = NSDate.date.timeIntervalSince1970;
    NSMutableDictionary *forgot = [NSMutableDictionary dictionaryWithDictionary:SGDJOwn()[@"forgot"]];
    forgot[subject] = @(now);
    SGDJKeepOwn(@{@"forgot": forgot});
    [sTaste forget:subject at:now];
    SGDJTell(subject, nil, SGDJWordNone);
    if (sSince) readHistory();   // the scores that are being made do not know of it
}

// What a song taught cannot be taken off the scores, on which each later one rests. They are made again without it.
void SGDJTakeBack(NSString *song, void (^done)(void)) {
    if (!sHistory) return;
    [sHistory takeBack:song];
    if (done) [sReady = sReady ?: [NSMutableArray array] addObject:done];
    readHistory();
}

// The account's own, and no other's. The songs played lately stay known, or they would all come again.
void SGDJForgetAll(void) {
    if (!sAccount) return;
    [sHistory erase];
    sTaste = [[SGDJTaste alloc] initWithTold:nil forgot:nil];
    if (sSince) sSince = [NSMutableArray array];
    SGDJKeepOwn(@{@"told": NSNull.null, @"forgot": NSNull.null, @"taste": NSNull.null, @"taps": NSNull.null, @"holiday": NSNull.null});
    SGDJKeep(@{@"request": NSNull.null});
}

void SGDJLearningFlush(void) { [SGDJNotebook flush]; }
