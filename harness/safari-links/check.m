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
        printf("%d checks, %d failed\n", count, failed);
        return failed || !count;
    }
}
