// The web player's token, which the catalog is asked with (SGMotionCatalog.m), with Apple answered here: a page or script
// that comes without one is not read again for the next album, and one lost on the way is. Also that the log has the names
// of an album on Spotify and none of a local file's.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"

#define CHECK(c, what) do { if (!(c)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, what); exit(1); } printf("  ok  %s\n", what); } while (0)

static NSMutableString *sg_logged;
void SGLogRemember(NSString *line) { @synchronized (sg_logged) { [sg_logged appendFormat:@"%@\n", line]; } }

// What the catalog reaches outside itself for.
BOOL SGFlag(NSString *key, BOOL fallback) { return fallback; }
void SGMotionFile(NSURL *remote, BOOL ahead, void (^done)(NSURL *file)) { done(nil); }

// The token is kept here: a Mac binary's preferences are the Mac's own, whatever its home.
static void keepPreferencesHere(void) {
    NSMutableDictionary *kept = [NSMutableDictionary dictionary];
    void (^put)(SEL, id) = ^(SEL name, id block) {
        method_setImplementation(class_getInstanceMethod(NSUserDefaults.class, name), imp_implementationWithBlock(block));
    };
    put(@selector(stringForKey:), ^NSString *(id self, NSString *key) { return kept[key]; });
    put(@selector(setObject:forKey:), ^(id self, id value, NSString *key) { kept[key] = value; });
    put(@selector(removeObjectForKey:), ^(id self, NSString *key) { [kept removeObjectForKey:key]; });
}

static NSString *sg_page, *sg_script;   // nil: lost on the way
static NSUInteger sg_pages, sg_scripts, sg_searches;

@interface SGFakeApple : NSURLProtocol
@end
@implementation SGFakeApple
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)stopLoading {}
- (void)startLoading {
    NSString *path = self.request.URL.path, *body = @"{\"results\":{}}";
    if ([path hasSuffix:@"/browse"]) sg_pages++, body = sg_page;
    else if ([path hasSuffix:@".js"]) sg_scripts++, body = sg_script;
    else sg_searches++;
    if (!body) {
        [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]];
        return;
    }
    [self.client URLProtocol:self didReceiveResponse:[[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:200 HTTPVersion:nil headerFields:nil]
          cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[body dataUsingEncoding:NSUTF8StringEncoding]];
    [self.client URLProtocolDidFinishLoading:self];
}
@end

static void ask(NSString *uri, NSString *album) {
    __block BOOL answered = NO;
    SGMotionAlbumCover(uri, @"Secretband", album, SGMotionTall, 600, NO, ^(NSURL *file) { answered = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!answered && deadline.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    if (!answered) CHECK(answered, "an answer for each album");
}

static NSString *part(NSString *json) {
    NSString *base = [[json dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
    return [base stringByReplacingOccurrencesOfString:@"=" withString:@""];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        sg_logged = [NSMutableString string];
        keepPreferencesHere();
        [NSURLProtocol registerClass:SGFakeApple.class];
        NSString *linked = @"<script src=\"/assets/index-1.js\">", *which = @(argv[1]);
        if ([which isEqualToString:@"lost"]) {
            ask(nil, @"One");
            ask(nil, @"Two");
            CHECK(sg_pages == 2 && !sg_scripts, "a page lost on the way is asked for again");
            sg_page = linked;
            ask(nil, @"Three");
            ask(nil, @"Four");
            CHECK(sg_pages == 4 && sg_scripts == 2, "so is a script");
            sg_script = [NSString stringWithFormat:@"t=\"%@.%@.c2ln\"", part(@"{\"alg\":\"none\"}"), part(@"{\"iss\":\"AMPWebPlay\",\"exp\":4102444800}")];
            [sg_logged setString:@""];
            ask(@"spotify:local:Secretband:Hiddenalbum:Song:200", @"Hiddenalbum");
            CHECK(sg_searches == 1 && sg_logged.length && ![sg_logged containsString:@"Hiddenalbum"] && ![sg_logged containsString:@"Secretband"],
                  "a local file's album is looked up and not named in the log");
            [sg_logged setString:@""];
            SGLog(@"cover %@ of %@", @"spotify:localfileimage:%2FDocuments%2FHiddensong.mp3", @"spotify:local:Secretband:::200");
            CHECK([sg_logged isEqualToString:@"cover spotify:local:(file) of spotify:local:(file)\n"], "nor is the path in its cover's address");
            ask(@"spotify:track:4uLU6hMCjMI75M1A2tKUQC", @"Openalbum");
            CHECK(sg_searches == 2 && [sg_logged containsString:@"Openalbum by Secretband"], "one of Spotify's is named");
            __block int nothing = 0;
            void (^counted)(NSURL *, BOOL) = ^(NSURL *file, BOOL answered) { nothing += !file && answered; };
            SGMotionSmallCover(nil, @"Openalbum", counted);
            SGMotionSmallCover(@"!!!", @"!!!", counted);
            CHECK(nothing == 2 && sg_searches == 2, "names there is nothing to look up by are answered with no cover, and not asked about");
        } else {
            BOOL script = [which isEqualToString:@"script"];
            sg_page = script ? linked : @"<html>";
            sg_script = @"nothing";
            ask(nil, @"One");
            ask(nil, @"Two");
            CHECK(sg_pages == 1 && sg_scripts == script && !sg_searches, script ? "a script without a token is read once" : "a page without the script is read once");
        }
    }
    return 0;
}
