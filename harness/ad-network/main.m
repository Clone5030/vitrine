// AdNetwork.x with Spoof Premium and Hide ads on, over a clock, tasks, delegates and a session of this file's: which
// account requests leave, what Spotify reads for the ones that do, and what its core reads for an ad request. Nothing
// leaves the Mac. Exits 1 on any failure.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "AdBlock.h"

static CFAbsoluteTime now = 1000;
CFAbsoluteTime CFAbsoluteTimeGetCurrent(void) { return now; }   // SGHarnessNow, by the build's -D

#pragma mark - the tweak around it

BOOL SGHidden(NSString *key) { return [key isEqualToString:SGKeyFakePremium] || [key isEqualToString:SGKeyHideAds]; }
void SGRequireClasses(NSArray<NSString *> *names) {}
BOOL SGRedesignedUI(void) { return NO; }
BOOL SGHomeHidesPreviews(void) { return NO; }
BOOL SGHomeHidesFeedSections(NSURL *url) { return NO; }
void SGHomeCheckSavedFeeds(void) {}
void SGActivateProductStateForce(void) {}
void SGAdBlockCountOne(NSString *label) {}
void SGAdBlockSawOne(NSString *label) {}
NSData *SGStripFeed(NSURL *url, NSData *body, BOOL adsOff) { return nil; }
NSData *SGForceRemoteBool(NSData *body, NSString *scope, NSString *name) { return nil; }
// A rewritten body is the server's with "premium:" before it.
static NSData *rewritten(NSData *body) {
    NSMutableData *data = [[@"premium:" dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [data appendData:body];
    return data;
}
NSData *SGPatchCustomize(NSData *body) { return rewritten(body); }
NSData *SGPatchBootstrap(NSData *body) { return rewritten(body); }
NSData *SGPatchNebulaAttributes(NSData *body) { return rewritten(body); }
NSData *SGPatchRemoteConfiguration(NSData *body) { return rewritten(body); }

#pragma mark - Spotify around it

static BOOL left;   // the last task resumed went out

@interface Task : NSURLSessionDataTask
@property (nonatomic, strong) NSURLRequest *asked;
@end
@implementation Task
- (NSURLRequest *)currentRequest { return self.asked; }
- (NSURLRequest *)originalRequest { return self.asked; }
- (void)cancel {}
@end

@interface SPTAuthSessionImplementation : NSObject
- (void)setDelegate:(id)delegate on:(id)scheduler;
- (void)callSessionDidLogoutOnDelegateWithReason:(NSInteger)reason;
@end
@implementation SPTAuthSessionImplementation
- (void)setDelegate:(id)delegate on:(id)scheduler {}
- (void)callSessionDidLogoutOnDelegateWithReason:(NSInteger)reason {}
@end

@interface SPTDataLoaderService : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, strong) NSMutableData *read;
@property (nonatomic, strong) NSError *failure;
@end
@implementation SPTDataLoaderService
// Before the %ctor puts its hook on it.
+ (void)load {
    class_replaceMethod(NSURLSessionTask.class, @selector(resume), imp_implementationWithBlock(^(id task) { left = YES; }), "v@:");
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))handler {}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data { [self.read appendData:data]; }
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error { self.failure = error; }
@end

@interface SPTCoreURLSessionDataDelegate : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, strong) NSMutableData *read;
@property (nonatomic, strong) NSHTTPURLResponse *response;
@end
@implementation SPTCoreURLSessionDataDelegate
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))handler { self.response = (NSHTTPURLResponse *)response; }
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data { [self.read appendData:data]; }
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {}
@end

#pragma mark - the checks

static int failures;
static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

static SPTDataLoaderService *loader;
static NSURLSession *urlSession;

static Task *task(NSString *address) {
    Task *made = class_createInstance(Task.class, 0);
    made.asked = [NSURLRequest requestWithURL:[NSURL URLWithString:address]];
    return made;
}

static BOOL leaves(NSString *address) {
    left = NO;
    [task(address) resume];
    return left;
}

static void data(Task *of, NSString *body) {
    [loader URLSession:urlSession dataTask:of didReceiveData:[body dataUsingEncoding:NSUTF8StringEncoding]];
}
static NSString *end(Task *of) {
    loader.read = [NSMutableData data];
    [loader URLSession:urlSession task:of didCompleteWithError:nil];
    return [[NSString alloc] initWithData:loader.read encoding:NSUTF8StringEncoding];
}
// What Spotify has read of a reply when the request is over.
static NSString *reads(NSString *address, NSString *body) {
    Task *made = task(address);
    loader.read = [NSMutableData data];
    data(made, body);
    NSString *early = [[NSString alloc] initWithData:loader.read encoding:NSUTF8StringEncoding];
    return [early stringByAppendingString:end(made)];
}

// What the core has read of a reply of the server's, a 503 with a body, when the request is over.
static NSData *coreReads(NSString *address, NSInteger *status) {
    SPTCoreURLSessionDataDelegate *core = [SPTCoreURLSessionDataDelegate new];
    core.read = [NSMutableData data];
    Task *made = task(address);
    NSHTTPURLResponse *sent = [[NSHTTPURLResponse alloc] initWithURL:made.asked.URL statusCode:503 HTTPVersion:@"HTTP/2.0" headerFields:@{}];
    [core URLSession:urlSession dataTask:made didReceiveResponse:sent completionHandler:^(NSURLSessionResponseDisposition disposition) {}];
    [core URLSession:urlSession dataTask:made didReceiveData:[@"an ad" dataUsingEncoding:NSUTF8StringEncoding]];
    [core URLSession:urlSession task:made didCompleteWithError:nil];
    *status = core.response.statusCode;
    return core.read;
}

#define HOST @"https://gue1-spclient.spotify.com"
static NSString *const page = HOST @"/v1/pses/screenconfig", *const signup = HOST @"/signup/public/v2/account/validate",
    *const customize = HOST @"/user-customization-service/v1/customize", *const accessPoint = @"https://apresolve.spotify.com/",
    *const login5 = @"https://login5.spotify.com/v3/login", *const pushToken = HOST @"/notifs/v1/deletetoken";

static void letBy(NSString *when) {
    for (NSString *address in @[page, signup, customize, accessPoint, login5])
        check(leaves(address), [NSString stringWithFormat:@"%@: %@ leaves", when, address]);
    check([reads(page, @"{\"a\":1}") isEqualToString:@"{\"a\":1}"], [when stringByAppendingString:@": the login page's configuration is the server's"]);
    check([reads(signup, @"{\"a\":1}") isEqualToString:@"{\"a\":1}"], [when stringByAppendingString:@": the sign up reply is the server's"]);
}

static void held(NSString *when) {
    for (NSString *address in @[page, signup, customize, accessPoint, pushToken])
        check(!leaves(address), [NSString stringWithFormat:@"%@: %@ is canceled", when, address]);
    check(leaves(login5), [when stringByAppendingString:@": login5 leaves"]);
    check([reads(page, @"{\"a\":1}") isEqualToString:@"{}"], [when stringByAppendingString:@": the login page's configuration is answered empty"]);
}

int main(void) {
    @autoreleasepool {
        loader = [SPTDataLoaderService new];
        urlSession = NSURLSession.sharedSession;
        SPTAuthSessionImplementation *session = [SPTAuthSessionImplementation new];

        letBy(@"at launch, signed out");
        now += 600;
        letBy(@"ten minutes later, signed out");

        [session setDelegate:nil on:nil];
        now += 29;
        letBy(@"29 s after the login");
        check([reads(customize, @"first") isEqualToString:@"premium:first"], @"the login's customize is rewritten");
        now += 2;
        held(@"31 s after the login");
        check([reads(customize, @"free") isEqualToString:@"premium:first"], @"signed in: a later customize gets the kept reply, not the server's");
        [session setDelegate:nil on:nil];
        held(@"a session set up again does not open them");

        [session callSessionDidLogoutOnDelegateWithReason:1];
        letBy(@"signed out again");
        now += 600;
        letBy(@"ten minutes after the logout");
        check([reads(customize, @"second") isEqualToString:@"premium:second"], @"the next login's customize is its own, rewritten");
        [session setDelegate:nil on:nil];
        now += 31;
        held(@"31 s after the next login");
        check([reads(customize, @"free") isEqualToString:@"premium:second"], @"the next account's customize is kept");

        NSString *users = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"Users"];
        for (NSString *user in @[@"a-user", @"b-user"]) {
            NSArray *left = [NSFileManager.defaultManager contentsOfDirectoryAtPath:[users stringByAppendingPathComponent:user] error:NULL];
            check([left isEqualToArray:@[@"prefs"]], [NSString stringWithFormat:@"the ad tracking the core saved is gone at launch, and nothing else of %@'s", user]);
        }

        NSInteger status = 0;
        // Field 1 has to be there, once, and field 4, the ad slots, must not: the core asks again and again otherwise.
        const uint8_t config[] = {0x0A, 4, 'n', 'o', 'n', 'e'};
        NSData *read = coreReads(HOST @"/ad-logic/v3/config", &status);
        check(status == 200 && [read isEqualToData:[NSData dataWithBytes:config length:sizeof config]], @"the core's ad config is one it takes, with no slot");
        read = coreReads(HOST @"/ads/v3/ads", &status);
        check(status == 200 && !read.length, @"the core's ads are answered empty");
        read = coreReads(HOST @"/metadata/4/track/1", &status);
        check(status == 503 && [read isEqualToData:[@"an ad" dataUsingEncoding:NSUTF8StringEncoding]], @"any other of the core's requests is left alone");
    }
    printf("%d failures\n", failures);
    return failures > 0;
}
