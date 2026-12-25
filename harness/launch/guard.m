// The guard that turns an untested redesign off after a launch that hung (startsUntested, Core/SGUIMode.m). Each launch is
// a process of its own: it asks for the look, as the first constructor does, and ends the way the check names.
#import <UIKit/UIKit.h>
#import <spawn.h>
#import "Core/SGPrefs.h"
#import "Core/SGUIMode.h"

extern char **environ;

static void run(double seconds) {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false);
}

// 0 when the launch was the redesign's, 1 when it was native with the notice of a hang to show, 2 when it was native without.
static int launch(NSString *how) {
    BOOL redesigned = SGRedesignedUI();
    if ([how containsString:@"later"]) usleep(500000);   // iOS goes on with a prewarmed launch after more than the guard's time
    if ([how containsString:@"hang"]) run(0.05);         // the run loop starts, and then nothing answers
    if ([how containsString:@"well"]) run(0.6);
    if ([how containsString:@"background"]) {
        run(0.05);
        [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationDidEnterBackgroundNotification object:nil];
    }
    [NSUserDefaults.standardUserDefaults synchronize];
    _exit(redesigned ? 0 : SGRedesignFellBack() ? 1 : 2);
}

static int look(const char *self, NSString *how, BOOL prewarmed) {
    if (prewarmed) setenv("ActivePrewarm", "1", 1); else unsetenv("ActivePrewarm");
    pid_t child;
    int status = -1;
    char *arguments[] = {(char *)self, (char *)how.UTF8String, NULL};
    if (posix_spawn(&child, self, NULL, NULL, arguments, environ) || waitpid(child, &status, 0) < 0 || !WIFEXITED(status) || WEXITSTATUS(status) > 2) {
        printf("a launch did not run\n");
        exit(1);
    }
    return WEXITSTATUS(status);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1) return launch(@(argv[1]));
        struct { const char *what; NSString *how; BOOL prewarmed, nextRedesigned; } cases[] = {
            {"a launch that goes well", @"well", NO, YES},
            {"a launch that hangs before its run loop", @"dies", NO, NO},
            {"a launch that hangs in its run loop", @"hang", NO, NO},
            {"a launch that goes to the background", @"background", NO, YES},
            {"a prewarmed process that iOS ends", @"dies", YES, YES},
            {"a prewarmed launch that goes well", @"later well", YES, YES},
            {"a prewarmed launch that hangs", @"hang", YES, NO},
            {"a prewarmed launch that hangs, gone on with late", @"later hang", YES, NO},
            {"a prewarmed launch that goes to the background", @"background", YES, YES},
        };
        NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
        int wrong = 0;
        for (size_t i = 0; i < sizeof cases / sizeof *cases; i++) {
            [store removeObjectForKey:SGKeyRedesignStarting];
            [store setBool:YES forKey:SGKeyRedesign];
            [store setBool:YES forKey:SGKeyRedesignUntested];
            [store synchronize];
            [store removeObjectForKey:SGKeyRedesignFellBack];
            [store synchronize];
            int first = look(argv[0], cases[i].how, cases[i].prewarmed), next = look(argv[0], @"well", NO);
            BOOL right = first == 0 && next == (cases[i].nextRedesigned ? 0 : 1);
            printf("%s: %s, the next one is %s\n", right ? "ok" : "WRONG", cases[i].what, next == 0 ? "redesigned" : next == 1 ? "native and says why" : "native");
            wrong += !right;
        }
        // A hang, and the launch that turns the redesign off is a prewarmed one that iOS ends.
        [store setBool:YES forKey:SGKeyRedesign];
        [store setBool:YES forKey:SGKeyRedesignUntested];
        [store synchronize];
        look(argv[0], @"hang", NO);
        look(argv[0], @"dies", YES);
        BOOL says = look(argv[0], @"well", NO) == 1;
        printf("%s: a hang, then a prewarmed process that iOS ends, the next one is native and says why\n", says ? "ok" : "WRONG");
        return wrong || !says ? 1 : 0;
    }
}
