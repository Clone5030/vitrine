// Checks the corrections remembered per output (AutoEq.m) on the Mac, through the real settings: what a route
// change to each kind of output does to the Graphic EQ, with AVAudioSession's part played by direct calls.
//
//     ./build.sh route
//
// Every line prints ok or FAIL; the exit status is the number of failures. The settings live in the check's
// own defaults domain, cleared before and after.
#import <Foundation/Foundation.h>
#import <spawn.h>
#import <sys/wait.h>
#import "AudioEffects.h"
#import "AudioEffectsApply.h"
#import "AudioEffectsPresets.h"

extern char **environ;

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    fflush(stdout);
    failures += !ok;
}

// Core/SGLanguage.m: English only, without the translation tables.
NSString *SGL(NSString *english) { return english; }

// The engine is not here.
void SGDSPApply(NSString *effect) {
}

static void clearDefaults(void) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    for (NSString *key in store.dictionaryRepresentation) {
        if ([key hasPrefix:@"spotifyglass."]) [store removeObjectForKey:key];
    }
}

static NSString *const kAirPods = @"AA-BB-tacl", *const kSony = @"CC-DD-tacl", *const kSpeaker = @"Speaker";
static NSString *const kLine = @"GraphicEQ: 20 -1.0; 1000 0.0; 20000 2.0";
static NSString *const kSonyLine = @"GraphicEQ: 20 3.0; 1000 0.0; 20000 -2.0";

// What the Graphic EQ plays: the headphone's folder, or "" for nothing; "off" when its switch is off.
static NSString *playing(void) {
    if (!SGDSPSwitch(SGKeyDSPGraphicEq)) return @"off";
    return SGDSPString(SGKeyDSPGraphicEqHeadphone);
}

// Each launch is a process of its own, over the same settings.
static int launch(const char *self, const char *phase) {
    pid_t child;
    char *const arguments[] = {(char *)self, (char *)phase, NULL};
    int status = 1;
    [NSUserDefaults.standardUserDefaults synchronize];
    if (posix_spawn(&child, self, NULL, NULL, arguments, environ) || waitpid(child, &status, 0) < 0) return 1;
    return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}

static NSString *const kOwn = @"GraphicEQ: 60 4.0; 8000 -1.0";

static BOOL plays(NSString *nodes, NSString *headphone, BOOL on) {
    return [SGDSPString(SGKeyDSPGraphicEqNodes) isEqualToString:nodes] && [SGDSPString(SGKeyDSPGraphicEqHeadphone) isEqualToString:headphone]
        && SGDSPSwitch(SGKeyDSPGraphicEq) == on;
}

// The user's own Graphic EQ around a remembered correction, over launches.
static void phase(NSString *name) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    if ([name isEqualToString:@"own"]) {
        clearDefaults();
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        SGAutoEqApplyText(@"crinacle/AirPods%20Pro", kLine);
        SGAutoEqRememberOutput(YES);
        SGAutoEqOutputChanged(kSony, @"WH-1000XM5");
        SGAutoEqRememberOutput(YES);
        SGAutoEqApplyText(@"oratory1990/Sony%20WH-1000XM5", kSonyLine);
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        SGDSPSetString(SGKeyDSPGraphicEqNodes, kOwn);
        SGDSPSetSwitch(SGKeyDSPGraphicEq, YES);
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        check(plays(kLine, @"crinacle/AirPods%20Pro", YES), @"AirPods: their correction over the user's own text");
        SGAutoEqOutputChanged(kSony, @"WH-1000XM5");
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        check(plays(kOwn, @"", YES), @"speaker, after two remembered outputs: the user's own text and switch are back");
        SGDSPSetSwitch(SGKeyDSPGraphicEq, NO);
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        check(plays(kOwn, @"", NO), @"switched off, it comes back switched off");
        SGDSPSetSwitch(SGKeyDSPGraphicEq, YES);
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
    } else if ([name isEqualToString:@"same"]) {
        SGDSPSetSwitch(SGKeyDSPGraphicEq, NO);
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        check(plays(kLine, @"crinacle/AirPods%20Pro", NO), @"a launch on the same output leaves a Graphic EQ turned off alone");
        SGAutoEqTakeOff();
        check(plays(kOwn, @"", YES), @"None on the AirPods: the user's own text is back");
        SGAutoEqApplyText(@"crinacle/AirPods%20Pro", kLine);
    } else if ([name isEqualToString:@"moved"]) {
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        check(plays(kOwn, @"", YES), @"a launch on the speaker: the user's own text is back");
        // A correction the user picked for everywhere is their own as well.
        SGAutoEqApplyText(@"someone/Speaker%20Fix", kOwn);
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        check(plays(kOwn, @"someone/Speaker%20Fix", YES), @"a pick made on the speaker is back with its headphone");
        // Text written over the correction is the user's and stays.
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        SGDSPSetString(SGKeyDSPGraphicEqNodes, @"GraphicEQ: 100 6.0");
        SGDSPSetString(SGKeyDSPGraphicEqHeadphone, @"");
    } else if ([name isEqualToString:@"edited"]) {
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        check(plays(@"GraphicEQ: 100 6.0", @"", YES), @"a launch on the same output leaves the user's text alone");
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        check(plays(@"GraphicEQ: 100 6.0", @"", YES), @"text written over a correction stays on the speaker");
        // Forgotten, the correction is a plain pick; None still finds what it replaced.
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        SGAutoEqForgetOutput(kAirPods);
        SGAutoEqTakeOff();
        check(plays(@"GraphicEQ: 100 6.0", @"", YES), @"None after forgetting the output: the user's own text is back");
    } else if ([name isEqualToString:@"broken"]) {
        [store setObject:@{kAirPods: @"text", kSony: @{@"name": @1, @"path": @[], @"nodes": @2}} forKey:SGKeyDSPOutputs];
        [store setObject:@[@1] forKey:SGKeyDSPOutputOwn];
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        SGAutoEqOutputChanged(kSony, @"WH-1000XM5");
        check(!SGAutoEqOutputRemembered(kAirPods) && SGAutoEqRememberedOutputs().count == 1, @"entries of the wrong type are no entries");
        clearDefaults();
    }
}

// AutoEq's server, holding each headphone's file back until the check lets it go.
static NSMutableDictionary<NSString *, NSURLProtocol *> *held;

@interface HeldFile : NSURLProtocol
@end

@implementation HeldFile
+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    return YES;
}
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}
- (void)startLoading {
    @synchronized(held) {
        held[self.request.URL.lastPathComponent] = self;
    }
}
- (void)stopLoading {
}
@end

static void spin(BOOL (^until)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!until() && end.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
}

// Taps a headphone. The block it returns lets the file arrive.
static void (^pick(NSString *path, NSString *line))(void) {
    SGAutoEqHeadphone *headphone = [SGAutoEqHeadphone new];
    headphone.path = path;
    __block BOOL answered = NO;
    SGAutoEqApply(headphone, ^(NSString *error) { answered = !error; });
    NSString *file = [SGAutoEqNameOf(path) stringByAppendingString:@" GraphicEQ.txt"];
    __block NSURLProtocol *load;
    spin(^BOOL{
        @synchronized(held) {
            load = held[file];
            [held removeObjectForKey:file];
        }
        return load != nil;
    });
    return ^{
        NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:load.request.URL statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:nil];
        [load.client URLProtocol:load didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
        [load.client URLProtocol:load didLoadData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [load.client URLProtocolDidFinishLoading:load];
        spin(^BOOL{ return answered; });
        check(answered, [NSString stringWithFormat:@"the file of %@ arrived and was answered", SGAutoEqNameOf(path)]);
    };
}

// Files that arrive late: after a move to another output, and after another pick.
static void late(void) {
    held = [NSMutableDictionary dictionary];
    [NSURLProtocol registerClass:HeldFile.class];

    clearDefaults();
    SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
    SGAutoEqRememberOutput(YES);
    void (^arrive)(void) = pick(@"crinacle/AirPods%20Pro", kLine);
    SGAutoEqOutputChanged(kSony, @"WH-1000XM5");
    arrive();
    check([playing() isEqualToString:@"off"], [NSString stringWithFormat:@"picked for the AirPods, arrived on the Sony: not on there (%@)", playing()]);
    check(SGDSPSwitch(SGKeyDSP), @"and Audio effects are on, as after any pick");
    SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
    check([playing() isEqualToString:@"crinacle/AirPods%20Pro"] && [SGDSPString(SGKeyDSPGraphicEqNodes) isEqualToString:kLine], @"the AirPods have it once they are back");

    // Picked where nothing is remembered: the user's own, as after a pick that came in time.
    clearDefaults();
    SGAutoEqOutputChanged(kSony, @"WH-1000XM5");
    SGAutoEqRememberOutput(YES);
    SGAutoEqApplyText(@"oratory1990/Sony%20WH-1000XM5", kSonyLine);
    SGAutoEqOutputChanged(kSpeaker, @"Speaker");
    arrive = pick(@"someone/Speaker%20Fix", kLine);
    SGAutoEqOutputChanged(kSony, @"WH-1000XM5");
    arrive();
    check([playing() isEqualToString:@"oratory1990/Sony%20WH-1000XM5"], [NSString stringWithFormat:@"picked on the speaker, arrived on the Sony: the Sony's stays (%@)", playing()]);
    check([SGAutoEqRememberedOutputs().firstObject[@"path"] isEqualToString:@"oratory1990/Sony%20WH-1000XM5"], @"and stays remembered for it");
    SGAutoEqOutputChanged(kSpeaker, @"Speaker");
    check(plays(kLine, @"someone/Speaker%20Fix", YES), @"the speaker plays the pick");

    arrive = pick(@"someone/Speaker%20Fix", kLine);
    SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
    arrive();
    check([playing() isEqualToString:@"someone/Speaker%20Fix"], @"with neither output remembered the pick plays on both");

    void (^first)(void) = pick(@"crinacle/First", kLine), (^second)(void) = pick(@"crinacle/Second", kSonyLine);
    second();
    first();
    check(plays(kSonyLine, @"crinacle/Second", YES), [NSString stringWithFormat:@"two picks: the newer one stays, whichever comes last (%@)", playing()]);
    first = pick(@"crinacle/First", kLine);
    SGAutoEqTakeOff();
    first();
    check([playing() isEqualToString:@"off"], @"None picked while a file is on its way stays None");

    // The Sony brings a preset of the user's with a curve of its own.
    for (NSNumber *none in @[@NO, @YES]) {
        clearDefaults();
        SGAutoEqOutputChanged(kSony, @"WH-1000XM5");
        SGDSPSetString(SGKeyDSPGraphicEqNodes, kSonyLine);
        SGDSPSetSwitch(SGKeyDSPGraphicEq, YES);
        SGDSPSaveUserPreset(@"Curve");
        SGAutoEqSetOutputPreset(@"Curve");
        if (none.boolValue) {
            SGAutoEqTakeOff();
            SGAutoEqRememberOutput(YES);
        }
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        arrive = pick(@"someone/Speaker%20Fix", kLine);
        SGAutoEqOutputChanged(kSony, @"WH-1000XM5");
        check(plays(kSonyLine, @"", YES), @"the Sony came with its preset's curve");
        arrive();
        check(plays(kSonyLine, @"", YES), [NSString stringWithFormat:@"which a file picked on the speaker leaves on%@ (%@)", none.boolValue ? @", with None remembered too" : @"", playing()]);
    }

    [NSURLProtocol unregisterClass:HeldFile.class];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1) {
            phase(@(argv[1]));
            [NSUserDefaults.standardUserDefaults synchronize];
            return failures;
        }
        for (NSString *name in @[@"own", @"same", @"moved", @"edited", @"broken"]) failures += launch(argv[0], name.UTF8String);
        clearDefaults();

        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        check([playing() isEqualToString:@"off"], @"launch on the speaker: the Graphic EQ stays off");

        // AirPods connect, the user picks a correction and turns Use for AirPods on.
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        SGAutoEqApplyText(@"crinacle/AirPods%20Pro", kLine);
        check(!SGAutoEqOutputRemembered(kAirPods), @"a pick alone remembers nothing");
        SGAutoEqRememberOutput(YES);
        check(SGAutoEqOutputRemembered(kAirPods), @"Use for AirPods Pro remembers it");
        check(SGDSPSwitch(SGKeyDSP), @"the pick turned Audio effects on");

        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        check([playing() isEqualToString:@"off"], [NSString stringWithFormat:@"speaker: the AirPods' correction is off (%@)", playing()]);
        check([SGDSPString(SGKeyDSPGraphicEqHeadphone) isEqualToString:@""], @"speaker: no headphone named");

        // AirPods again: their correction comes back, nodes and all, with no download.
        SGDSPSetString(SGKeyDSPGraphicEqNodes, @"GraphicEQ: 20 0.0");
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        check([playing() isEqualToString:@"crinacle/AirPods%20Pro"], [NSString stringWithFormat:@"AirPods again: their correction is on (%@)", playing()]);
        check([SGDSPString(SGKeyDSPGraphicEqNodes) isEqualToString:kLine], @"AirPods again: their own curve");

        // The same output again (a category change, not a new route): nothing happens.
        SGDSPSetSwitch(SGKeyDSPGraphicEq, NO);
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        check([playing() isEqualToString:@"off"], @"the same output again changes nothing");
        SGDSPSetSwitch(SGKeyDSPGraphicEq, YES);

        // Another pair, remembered with its own correction, then the AirPods: each gets its own.
        SGAutoEqOutputChanged(kSony, @"WH-1000XM5");
        check([playing() isEqualToString:@"off"], @"a new pair with nothing remembered: the AirPods' correction goes off");
        SGAutoEqRememberOutput(YES);
        SGAutoEqApplyText(@"oratory1990/Sony%20WH-1000XM5", kSonyLine);
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        check([playing() isEqualToString:@"crinacle/AirPods%20Pro"], @"AirPods: theirs");
        SGAutoEqOutputChanged(kSony, @"WH-1000XM5");
        check([playing() isEqualToString:@"oratory1990/Sony%20WH-1000XM5"] && [SGDSPString(SGKeyDSPGraphicEqNodes) isEqualToString:kSonyLine],
              @"Sony: its own pick, not the AirPods'");

        SGAutoEqTakeOff();
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        SGAutoEqOutputChanged(kSony, @"WH-1000XM5");
        check([playing() isEqualToString:@"off"], @"None picked for the Sony stays None for it");

        // A correction picked on the speaker, with nothing remembered there, is the user's: it stays everywhere.
        SGAutoEqForgetOutput(kSony);
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        SGAutoEqApplyText(@"someone/Speaker%20Fix", kLine);
        SGAutoEqOutputChanged(kSony, @"WH-1000XM5");
        check([playing() isEqualToString:@"someone/Speaker%20Fix"], @"a pick made with nothing remembered is not taken off");

        // A curve of the user's own is never taken off by a route change.
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        SGDSPSetString(SGKeyDSPGraphicEqNodes, @"GraphicEQ: 100 6.0");
        SGDSPSetString(SGKeyDSPGraphicEqHeadphone, @"");
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        check(SGDSPSwitch(SGKeyDSPGraphicEq) && [SGDSPString(SGKeyDSPGraphicEqNodes) isEqualToString:@"GraphicEQ: 100 6.0"],
              @"a hand-made curve stays on the speaker");

        // A route change never turns the effects on.
        SGDSPSetSwitch(SGKeyDSP, NO);
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        check(!SGDSPSwitch(SGKeyDSP) && [playing() isEqualToString:@"crinacle/AirPods%20Pro"], @"AirPods with Audio effects off: correction set, effects left off");

        // Forgetting the AirPods: listed no more, and their correction stays until the next change.
        NSUInteger before = SGAutoEqRememberedOutputs().count;
        SGAutoEqRememberOutput(NO);
        check(!SGAutoEqOutputRemembered(kAirPods) && SGAutoEqRememberedOutputs().count == before - 1, @"Use for AirPods Pro off forgets them");
        check([playing() isEqualToString:@"crinacle/AirPods%20Pro"], @"forgetting leaves what plays");
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        check([playing() isEqualToString:@"crinacle/AirPods%20Pro"], @"once forgotten, the speaker keeps it: it is a plain pick now");

        SGAutoEqOutputChanged(kSony, @"WH-1000XM5");
        SGAutoEqRememberOutput(YES);
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        SGAutoEqOutputChanged(kSony, @"Sony at work");
        check([SGAutoEqRememberedOutputs().firstObject[@"name"] isEqualToString:@"Sony at work"], @"a renamed output is listed by its new name");

        // A preset per output: loaded on a route change to it, only then, and the effects' switch stays as it was.
        SGDSPSetSwitch(SGKeyDSPBass, YES);
        SGDSPSaveUserPreset(@"Bassy");
        SGDSPSetSwitch(SGKeyDSPBass, NO);
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        SGAutoEqSetOutputPreset(@"Bassy");
        check([SGAutoEqOutputPreset() isEqualToString:@"Bassy"] && SGDSPSwitch(SGKeyDSPBass), @"choosing a preset keeps it and loads it now");
        SGDSPSetSwitch(SGKeyDSPBass, NO);
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        check(!SGDSPSwitch(SGKeyDSPBass), @"an output with no preset changes nothing");
        SGDSPSetSwitch(SGKeyDSP, NO);
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        check(SGDSPSwitch(SGKeyDSPBass) && !SGDSPSwitch(SGKeyDSP), @"back on the speaker its preset loads, the effects stay off");
        SGDSPSetSwitch(SGKeyDSPBass, NO);
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        check(!SGDSPSwitch(SGKeyDSPBass), @"the same output again loads nothing");
        SGDSPDeleteUserPreset(@"Bassy");
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        check(!SGDSPSwitch(SGKeyDSPBass) && !SGAutoEqOutputPreset() && ![NSUserDefaults.standardUserDefaults dictionaryForKey:SGKeyDSPOutputPresets].count,
              @"a deleted preset is ignored and its entry removed");

        NSString *builtIn = SGDSPBuiltInPresetNames().firstObject;
        SGAutoEqSetOutputPreset(builtIn);
        check([SGAutoEqOutputPreset() isEqualToString:builtIn], @"a built-in preset is kept for an output too");

        // The Graphic EQ after a preset loads on an output with no correction remembered: one of the user's keeps
        // its own, with a built-in one the user's own from before the last output's correction is back.
        clearDefaults();
        SGAutoEqOutputChanged(kSony, @"WH-1000XM5");
        SGAutoEqApplyText(@"mine/curve", kSonyLine);
        SGDSPSaveUserPreset(@"Curve");
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        SGAutoEqApplyText(@"crinacle/AirPods%20Pro", kLine);
        SGAutoEqRememberOutput(YES);
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        SGAutoEqSetOutputPreset(@"Curve");
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        check([playing() isEqualToString:@"mine/curve"], [NSString stringWithFormat:@"the user's preset keeps its own Graphic EQ (%@)", playing()]);
        SGAutoEqSetOutputPreset(builtIn);
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        check([playing() isEqualToString:@"mine/curve"], [NSString stringWithFormat:@"after a built-in preset the AirPods' correction gives way to the user's own (%@)", playing()]);

        // A pick on an output with a remembered correction leaves that correction on, as a move to it does.
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        SGAutoEqSetOutputPreset(@"Curve");
        check([playing() isEqualToString:@"crinacle/AirPods%20Pro"], [NSString stringWithFormat:@"a preset picked on a remembered output keeps its correction (%@)", playing()]);
        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        SGAutoEqOutputChanged(kAirPods, @"AirPods Pro");
        check([playing() isEqualToString:@"crinacle/AirPods%20Pro"], [NSString stringWithFormat:@"and after a move back (%@)", playing()]);

        SGAutoEqOutputChanged(kSpeaker, @"Speaker");
        SGDSPSetSwitch(SGKeyDSP, NO);
        SGAutoEqSetOutputPreset(builtIn);
        check(!SGDSPSwitch(SGKeyDSP), @"a preset picked with the effects off leaves them off");
        SGAutoEqSetOutputPreset(@"Curve");
        check(!SGDSPSwitch(SGKeyDSP), @"and one of the user's too");

        late();

        clearDefaults();
        printf("%d failed\n", failures);
    }
    return failures;
}
