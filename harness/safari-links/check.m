// Reads "address link expected" lines: `link` is what the extension's open.js made of the address ("-" for nothing), and
// Links.x has to turn it into `expected`.
#include "Links.m"

void SGLog(NSString *format, ...) {}
void SGRequireClasses(NSArray *names) {}

int main(void) {
    @autoreleasepool {
        char line[1024];
        int failed = 0, count = 0;
        while (fgets(line, sizeof line, stdin)) {
            NSArray<NSString *> *part = [[@(line) stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsSeparatedByString:@" "];
            NSString *opened = [part[1] isEqualToString:@"-"] ? @"-" : rewrittenURI(part[1]).absoluteString;
            BOOL ok = part.count == 3 && [opened isEqualToString:part[2]];
            count++;
            failed += !ok;
            printf("%s %s -> %s\n", ok ? "ok  " : "FAIL", part[0].UTF8String, opened.UTF8String ?: "(nil)");
        }
        // What the log says of a link holds no key and no name.
        NSDictionary<NSString *, NSString *> *shown = @{
            @"spotify:playlist:37i9dQZF1DXcBWIGoYBM5M?pt=secret": @"spotify:playlist", @"spotify:user:someone": @"spotify:user",
            @"spotify:socialsession:secret": @"spotify:socialsession", @"https://spotify.link/secret?x=1": @"spotify.link",
        };
        for (NSString *link in shown) {
            NSString *said = logged([NSURL URLWithString:link]);
            BOOL ok = [said isEqualToString:shown[link]];
            count++;
            failed += !ok;
            printf("%s in the log: %s\n", ok ? "ok  " : "FAIL", said.UTF8String ?: "(nil)");
        }
        printf("%d checks, %d failed\n", count, failed);
        return failed || !count;
    }
}
