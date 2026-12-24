// What a restart from Vitrine's settings leaves on disk (SGRestartSpotify, Core/SGPrefs.m), which ends the process with no
// word from iOS that Spotify ends or leaves the front. A song of an album played in order plays for 100 s, is heard by
// ListeningStats.x and GoBack.x, and the process ends itself; build.sh runs `after` in a second one, which reads what is
// there. `reset` sweeps the settings as AboutSettings.m does.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Shared/AdBlock/AdBlock.h"
#import "Shared/AlbumQueue/AlbumQueue.h"
#import "Shared/ListeningStats/ListeningStats.h"
#import "Shared/ListeningStats/SGPlayLog.h"
#import "Shared/Player/SGAlbumPlaces.h"
#import "Shared/Player/SGAccount.h"
#import "Shared/Player/PlayerState.h"

#define CHECK(c, what) do { if (!(c)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, what); exit(1); } printf("  ok  %s\n", what); } while (0)

#pragma mark - the settings

// Kept in a file of the harness's own, as a Mac binary's are the Mac's: a write is on its way to the disk until
// synchronize, and an exit before that loses it.
static NSMutableDictionary *sg_store;
static NSString *storePath(void) { return [NSHomeDirectory() stringByAppendingPathComponent:@"settings.plist"]; }
static CFAbsoluteTime sg_skipped;   // the clock, moved on by hand
CFAbsoluteTime SGHarnessNow(void);
CFAbsoluteTime SGHarnessNow(void) { return NSDate.timeIntervalSinceReferenceDate + sg_skipped; }

__attribute__((constructor)) static void keepSettingsHere(void) {
    sg_store = [NSMutableDictionary dictionaryWithContentsOfFile:storePath()] ?: [NSMutableDictionary dictionary];
    void (^put)(SEL, id) = ^(SEL name, id block) {
        method_setImplementation(class_getInstanceMethod(NSUserDefaults.class, name), imp_implementationWithBlock(block));
    };
    put(@selector(objectForKey:), ^id(id self, NSString *key) { return sg_store[key]; });
    put(@selector(dictionaryForKey:), ^id(id self, NSString *key) { return sg_store[key]; });
    put(@selector(setObject:forKey:), ^(id self, id value, NSString *key) { sg_store[key] = [value copy]; });
    put(@selector(setBool:forKey:), ^(id self, BOOL value, NSString *key) { sg_store[key] = @(value); });
    put(@selector(removeObjectForKey:), ^(id self, NSString *key) { [sg_store removeObjectForKey:key]; });
    put(@selector(synchronize), ^BOOL(id self) { return [sg_store writeToFile:storePath() atomically:YES]; });
}

#pragma mark - Spotify's player, and what the two files reach outside themselves for

@implementation SPTPlayerTrack
@end
@implementation SPTPlayerOptions
@end
@implementation SPTPlayOrigin
@end
@implementation SPTPlayerState
- (double)position { return self.positionAsOfTimestamp; }
@end

static NSMutableArray<id<SGPlayerStateObserver>> *sg_observers;
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) {
    if (!sg_observers) sg_observers = [NSMutableArray array];
    [sg_observers addObject:observer];
}
static SPTPlayerState *sg_state;
SPTPlayerState *SGPlayerState(void) { return sg_state; }
NSString *SGURIString(id uri) { return uri; }
id SGPlayer(void) { return nil; }
NSNotificationName const SGAccountChanged = @"SGAccountChanged";
NSString *SGAccount(void) { return @"account"; }
NSString *SGL(NSString *english) { return english; }
BOOL SGPlaysElsewhere(void) { return NO; }
BOOL SGListeningCountsOthers(void) { return NO; }
void SGLogRemember(NSString *line) {}
void SGRequireClasses(NSArray<NSString *> *names) {}
@implementation SGAlbumQueueNotice
+ (void)hideTitled:(NSString *)title {}
+ (void)showTitle:(NSString *)title detail:(NSString *)detail spoken:(NSString *)spoken symbol:(NSString *)symbol action:(void (^)(void))action {}
+ (BOOL)shows:(NSString *)title { return NO; }
@end

static SPTPlayerTrack *song(int number) {
    SPTPlayerTrack *track = [SPTPlayerTrack new];
    [track setValue:[NSString stringWithFormat:@"spotify:track:%d", number] forKey:@"URI"];
    [track setValue:[NSString stringWithFormat:@"Song %d", number] forKey:@"trackTitle"];
    [track setValue:@{@"artist_name": @"Artist", @"album_title": @"Album"} forKey:@"metadata"];
    [track setValue:@"context" forKey:@"provider"];
    return track;
}

static void plays(int number, double position) {
    SPTPlayerState *state = [SPTPlayerState new];
    [state setValue:song(number) forKey:@"track"];
    [state setValue:@[song(number + 1)] forKey:@"future"];
    [state setValue:@"spotify:album:1" forKey:@"contextURI"];
    [state setValue:@YES forKey:@"isPlaying"];
    [state setValue:@200 forKey:@"duration"];
    [state setValue:@1 forKey:@"playbackSpeed"];
    [state setValue:@(position) forKey:@"positionAsOfTimestamp"];
    [state setValue:NSDate.date forKey:@"timestamp"];
    sg_state = state;
    for (id<SGPlayerStateObserver> observer in sg_observers) if ([observer respondsToSelector:@selector(playerStateDidReport:)]) [observer playerStateDidReport:state];
    for (id<SGPlayerStateObserver> observer in sg_observers) [observer playerStateDidChange:state];
}

static void sweep(void) {
    for (NSString *key in sg_store.allKeys) if ([key hasPrefix:@"spotifyglass."]) [sg_store removeObjectForKey:key];
    sg_store[SGKeyStock] = @YES;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *what = @(argv[1]);
        if (![what hasPrefix:@"after"]) {
            SGAdBlockSawOne(@"Requests");   // written at once, and the next ones not for 30 s
            SGAdBlockCountOne(@"Popups");
            SGAdBlockCountOne(@"Popups");
            plays(1, 199);
            plays(2, 0);
            sg_skipped = 100;
            for (id<SGPlayerStateObserver> observer in sg_observers) if ([observer respondsToSelector:@selector(playerStateDidReport:)]) {
                [sg_state setValue:@100 forKey:@"positionAsOfTimestamp"];
                [observer playerStateDidReport:sg_state];
            }
            if ([what isEqualToString:@"reset"]) SGRestartSpotifyAfter(^{ sweep(); });
            else SGRestartSpotify();
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:10]];
            CHECK(NO, "the process ends itself");
        }
        NSString *log = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Vitrine/Listening.tsv"];
        NSString *lines = [NSString stringWithContentsOfFile:log encoding:NSUTF8StringEncoding error:nil];
        CHECK([lines containsString:@"spotify:track:2"], "the song that played is in Listening stats");
        NSDictionary *place = [[sg_store[SGKeyAlbumPlaces] allValues] firstObject];
        if ([what isEqualToString:@"after-reset"]) {
            CHECK(sg_store.count == 1 && sg_store[SGKeyStock], "a reset leaves nothing but its mark in the settings");
        } else {
            CHECK([place[@"track"] isEqualToString:@"spotify:track:2"] && [place[@"seconds"] doubleValue] >= 99, "the album's place is where it was left");
            CHECK(SGAdBlockCount(@"Popups") == 2, "what was stopped since the last write is counted");
        }
    }
    return 0;
}
