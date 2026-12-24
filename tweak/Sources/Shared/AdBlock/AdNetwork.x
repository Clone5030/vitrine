// Spotify's responses on their way in, through the URLSession delegates it reads them by:
// SPTDataLoaderService and HttpClientURLSession for the app's own requests, and
// SPTCoreURLSessionDataDelegate for the C++ core's, which fetch the ad config (ads/v2/config and
// ad-logic/state/config, device 2026-10-10, and ad-logic/v3/config). A request for an ad is answered
// empty, and v3/config with a config that has no ad slots (adReply). With Spoof Premium on, the bootstrap and customize bodies are rewritten by Premium.m
// before the client sees them, the endpoints the server would use to log the account out are
// answered as if they succeeded, and past the first thirty seconds of a login the re-fetches that could bring
// the real state back are canceled before they leave. Feeds go through Feeds.m. Everything here is
// EeveeSpotify's, less its Ably hooks, which it does not turn on for 9.1 either.
// With Hide upsells on, an in-app message that links to the purchase page is answered empty; that rule is the mod's.
#import "Core/SGSpotifyBuild.h"
#import "Core/SGCore.h"
#import "Core/SGUIMode.h"
#import "AdBlock.h"
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <stdatomic.h>

void SGActivateProductStateForce(void);

static BOOL ads, premium, upsells;
// Pixie's rewrite of the 9.2+ account attributes. Pixie rewrites bootstrap and customize itself, but the
// nebula attributes reach Spotify only through these hooks, so they run for it with every switch off.
static NSData *(*pixieAttributes)(NSData *);
// Pixie's build patched Spotify for Offline Backup, so the core property that turns it on is safe to force.
static BOOL offlineBackup;
// When Spotify opened the session the thirty seconds below belong to. INFINITY while nobody is signed in, from launch or
// from a logout on, which leaves those seconds open however long the login takes: its page needs the requests they let by.
static _Atomic(CFAbsoluteTime) started;
static NSObject *cacheLock;
static NSData *cachedCustomize;         // the last rewritten customize body, for a 304 and re-fetches
static NSData *cachedNebulaAttributes;  // the last rewritten nebula body, replayed for 304s on 9.2+
static NSData *cachedRemoteConfiguration;  // the last rewritten remote configuration, replayed the same way
static char kBufferKey, kServedKey, kPassKey, kCoreAdKey, kKindKey;

typedef NS_ENUM(NSInteger, SGNet) { SGNetPass, SGNetBlock, SGNetPatch };

static NSTimeInterval elapsed(void) {
    return CFAbsoluteTimeGetCurrent() - started;
}

static BOOL has(NSString *text, NSString *needle) {
    return [text containsString:needle];
}

static BOOL isBootstrap(NSString *path) { return has(path, @"v1/bootstrap"); }
static BOOL isCustomize(NSString *path) { return has(path, @"v1/customize"); }
// 9.2+: account attributes that drive the C++ product-state core. Normally answered
// 304; we strip the validators so the server always responds with a full body.
static BOOL isNebulaAttributes(NSString *path) { return SGSpotifyUses92Architecture() && has(path, @"nebula/v1/configuration/attributes"); }
// 9.2+: remote-config that bootstrap/customize rewrites no longer reach on 9.2.
static BOOL isRemoteConfiguration(NSString *path) { return SGSpotifyUses92Architecture() && has(path, @"remote-config-resolver/v3/configuration"); }

// The feeds Home, Search and the page under the player are built from. casita/v1/feeds is the flat
// list of tab chips, not sections.
static BOOL isFeed(NSString *path) {
    if (has(path, @"/casita/v1/feeds")) return NO;
    return has(path, @"/browsita/") || has(path, @"/casita/") || has(path, @"/scrollsita/");
}

static BOOL isLogout(NSString *path) {
    return has(path, @"logout") || has(path, @"sign-out") || has(path, @"session/purge") || has(path, @"token/revoke")
        || has(path, @"auth/expire") || (has(path, @"melody") && has(path, @"check")) || has(path, @"product-state")
        || (has(path, @"license") && has(path, @"check")) || has(path, @"deletetoken");
}

// One in-app message, fetched when Spotify decides to show it: a banner, sheet or tooltip built from
// the HTML in the reply. The ones that sell Premium link to the purchase page (simulator 2026-11-30,
// 9.1.78: "Get 2 months of Premium" over the open page, from pendragon's FetchMessage).
static BOOL isMessage(NSString *path) { return [path hasSuffix:@"clientmessageservice/fetchmessage"]; }

static BOOL sellsPremium(NSData *message) {
    NSData *link = [@"spotify.com/purchase" dataUsingEncoding:NSASCIIStringEncoding];
    return [message rangeOfData:link options:0 range:NSMakeRange(0, message.length)].location != NSNotFound;
}

static NSString *const adPaths[] = {
    @"/ads/", @"/ad-logic/", @"/dac/view/v1/", @"/ad-slot/", @"/ad-inventory/", @"/ad-on-app-open", @"/sponsored/",
    @"/promoted/", @"/upsell/", @"/premium-upsell", @"/upsell-banner", @"/upsell-card", @"/referrals/upsell",
    @"/campaign/", @"/billboard/", @"/banner/", @"/interstitial/", @"/overlay/", @"/popup/", @"/pop-up/",
    @"/search-ad/", @"/home-ad/", @"/marquee/", @"/leavebehind", @"/leave-behind", @"/display-ad/", @"/fullbleed/",
    @"/leaderboard/", @"/ad-card/", @"/sponsored-content/", @"/sponsored-ad/", @"/native-ad/", @"/sponsored-shelf/",
    @"/sponsored-row/", @"/ad-shelf/", @"/ad-row/", @"/sponsored-item/", @"/ad-item/", @"/merchandising/",
    @"/upgrade-component/", @"/marketing/", @"/home-ads/", @"/search-ads/",
};

// Esperanto service names use dot/underscore-separated identifiers as well as URL
// path segments. A word-boundary regex alone would not split underscores. Match
// whole ad/slot tokens after /esperanto/, never the "ad" inside load or metadata.
static BOOL isEsperantoAd(NSString *path) {
    NSRange marker = [path rangeOfString:@"/esperanto/"];
    if (marker.location == NSNotFound) return NO;
    static NSRegularExpression *tokens;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        tokens = [NSRegularExpression regularExpressionWithPattern:@"(?:^|[/._-])(?:ads?|slots?)(?=$|[/._-])"
                                                          options:0 error:NULL];
    });
    NSString *route = [path substringFromIndex:NSMaxRange(marker)];
    return [tokens firstMatchInString:route options:0 range:NSMakeRange(0, route.length)] != nil;
}

static BOOL isAd(NSURL *url, NSString *path) {
    for (size_t i = 0; i < sizeof(adPaths) / sizeof(adPaths[0]); i++) {
        if (has(path, adPaths[i])) return YES;
    }
    if (isEsperantoAd(path)) return YES;
    NSString *host = url.host.lowercaseString ?: @"";
    return has(host, @"doubleclick") || has(host, @"googlesyndication") || [host hasPrefix:@"aet."]
        || [host isEqualToString:@"ad.spotify.com"] || [host isEqualToString:@"ads.spotify.com"]
        || [host isEqualToString:@"aet.spotify.com"];
}

// The login page and a fresh login need these: without pses/screenconfig the page says that the phone is offline, and
// answering signup/public and customize broke first launch.
static BOOL isRefetch(NSString *path) {
    return has(path, @"signup/public") || has(path, @"select-ondemand-set") || has(path, @"trials-facade/start-trial")
        || has(path, @"premium-marketing/upselloffer") || (has(path, @"pendragon") && has(path, @"fetchmessagelist"))
        || has(path, @"pushka-tokens") || has(path, @"apresolve") || has(path, @"pses/screenconfig") || isCustomize(path);
}

// What a request's URL makes it, worked out once per task: its data comes in many chunks.
enum { kBlocked = 1, kRefetch = 2, kPatched = 4 };

static unsigned kindOf(NSURL *url) {
    NSString *path = url.path.lowercaseString ?: @"";
    return ((premium && isLogout(path)) || (ads && isAd(url, path)) ? kBlocked : 0)
         | (premium && isRefetch(path) ? kRefetch : 0)
         | ((premium && (isBootstrap(path) || isCustomize(path)
              || isNebulaAttributes(path) || isRemoteConfiguration(path)))
             || (pixieAttributes && isNebulaAttributes(path)) || (offlineBackup && isRemoteConfiguration(path))
             || (ads && isFeed(path)) || SGHomeHidesFeedSections(url) || (upsells && isMessage(path)) ? kPatched : 0);
}

// The thirty seconds are read at each call, as the task's data and its end arrive.
// The kind is worked out once per URL the task is on: a redirect moves it to another, which is classified again.
static SGNet classify(NSURLSessionTask *task) {
    NSURL *url = task.currentRequest.URL;
    NSArray *stored = objc_getAssociatedObject(task, &kKindKey);   // @[url, kind]
    if (!stored || (stored[0] != url && ![stored[0] isEqual:url])) {
        stored = @[url ?: NSNull.null, @(kindOf(url))];
        objc_setAssociatedObject(task, &kKindKey, stored, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    unsigned kind = [stored[1] unsignedIntValue];
    if ((kind & kBlocked) || ((kind & kRefetch) && elapsed() > 30)) return SGNetBlock;
    return kind & kPatched ? SGNetPatch : SGNetPass;
}

static NSData *cached(void) {
    @synchronized (cacheLock) { return cachedCustomize; }
}

static NSData *cachedNebula(void) {
    @synchronized (cacheLock) { return cachedNebulaAttributes; }
}
static NSData *cachedRemote(void) {
    @synchronized (cacheLock) { return cachedRemoteConfiguration; }
}
// The rewritten body a 304 for this path is answered with.
static NSData *replayBody(NSString *path) {
    return isNebulaAttributes(path) ? cachedNebula() : isRemoteConfiguration(path) ? cachedRemote() : cached();
}

static NSData *json(NSString *text) {
    return [text dataUsingEncoding:NSUTF8StringEncoding];
}

// An ad request's answer. The core takes an empty ad config for a broken one and asks again and again, with growing
// pauses, waking the radio each time (read in 9.1.90's and 9.2.10's binaries). The one here passes its check: a
// UnifiedConfigResponse with one request_triggers (field 1), a name Spotify has no trigger for, and no active_slots.
static NSData *adReply(NSString *path) {
    if (![path hasSuffix:@"/ad-logic/v3/config"]) return [NSData data];
    static const uint8_t config[] = {0x0A, 4, 'n', 'o', 'n', 'e'};
    return [NSData dataWithBytes:config length:sizeof config];
}

// The body a blocked request is answered with: what its reader parses for, so that nothing is
// retried and no logout path taken.
static NSData *blockedReply(NSString *path) {
    if (has(path, @"signup/public")) return json(@"{\"status\":1,\"country\":\"US\",\"is_country_launched\":true}");
    if (has(path, @"trials-facade")) return json(@"{\"result\":\"NOT_ELIGIBLE\"}");
    if (has(path, @"premium-marketing") || has(path, @"pses/screenconfig")) return json(@"{}");
    if (isLogout(path) || has(path, @"apresolve")) return json(@"{\"status\":\"OK\"}");
    if (isCustomize(path) && cached()) return cached();
    return adReply(path);
}

static NSData *patched(NSURL *url, NSData *body) {
    NSString *path = url.path.lowercaseString ?: @"";
    if (isFeed(path)) return SGStripFeed(url, body, ads);
    if (isMessage(path)) {
        if (!sellsPremium(body)) return body;
        SGAdBlockCountOne(@"Requests");
        SGLog(@"answered %@ empty: the message sells Premium", path);
        return [NSData data];
    }
    SGAdBlockSawOne(@"Config rewrites");
    NSData *result = nil;
    if (isBootstrap(path)) {
        result = SGPatchBootstrap(body);
    } else if (isCustomize(path)) {
        result = SGPatchCustomize(body);
    } else if (isNebulaAttributes(path)) {
        // AccountAttributesResponse: field 1 = repeated { 1=key, 2=AccountAttribute }.
        // SGPatchNebulaAttributes rewrites it in-place using the same attribute table as Premium.m.
        NSData *attributes = pixieAttributes ? pixieAttributes(body) ?: body : body;
        result = premium ? SGPatchNebulaAttributes(attributes) : attributes;
    } else if (isRemoteConfiguration(path)) {
        // ResolveResponse: field 1 = ResolveConfiguration { field 3 = repeated AssignedValue }.
        // SGPatchRemoteConfiguration applies the same rule set as patchConfiguration().
        result = premium ? SGPatchRemoteConfiguration(body) : body;
        if (result && offlineBackup) result = SGForceRemoteBool(result, @"core-offline", @"offline_playable_cache");
    }
    if (!result) {
        SGLog(@"could not rewrite %@, passed through", path);
        return nil;
    }
    if (isCustomize(path)) {
        @synchronized (cacheLock) { cachedCustomize = result; }
    }
    if (isNebulaAttributes(path)) {
        @synchronized (cacheLock) { cachedNebulaAttributes = result; }
    }
    if (isRemoteConfiguration(path)) {
        @synchronized (cacheLock) { cachedRemoteConfiguration = result; }
    }
    SGAdBlockCountOne(@"Config rewrites");
    SGLog(@"rewrote %@, %lu -> %lu bytes", path, (unsigned long)body.length, (unsigned long)result.length);
    return result;
}

#pragma mark - the delegate's three calls

// Data handed to the delegate by the mod goes through its hooked didReceiveData like Spotify's own,
// with the pass mark on the task so the hook lets it by.
static void deliver(id<NSURLSessionDataDelegate> delegate, NSURLSession *session, NSURLSessionTask *task, NSData *data) {
    objc_setAssociatedObject(task, &kPassKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [delegate URLSession:session dataTask:(NSURLSessionDataTask *)task didReceiveData:data];
    objc_setAssociatedObject(task, &kPassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// A customize or nebula the server says has not changed, answered with the rewritten one from last time.
// For nebula/remoteConfig we unconditionally strip cache validators on the way out (see
// unconditional() below), so the server always sends a full 200. The 304 guard here is a safety
// net for the edge case where a validator somehow slips through.
static NSHTTPURLResponse *replayFor(NSURLSessionTask *task, NSURLResponse *response) {
    if (!(premium || pixieAttributes) || ![response isKindOfClass:NSHTTPURLResponse.class] || ((NSHTTPURLResponse *)response).statusCode != 304) return nil;
    NSURL *url = task.currentRequest.URL;
    NSString *path = url.path.lowercaseString ?: @"";
    if (premium && isCustomize(path) && cached()) {
        objc_setAssociatedObject(task, &kServedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return [[NSHTTPURLResponse alloc] initWithURL:url statusCode:200 HTTPVersion:@"HTTP/2.0" headerFields:@{}];
    }
    // Nebula 304: replay the cached patched attributes body. If we have no cached
    // copy yet (first ever launch) let the 304 through — the core will use its own
    // disk cache, which is better than handing it an empty attributes body.
    if ((isNebulaAttributes(path) && cachedNebula()) || (isRemoteConfiguration(path) && cachedRemote())) {
        objc_setAssociatedObject(task, &kServedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return [[NSHTTPURLResponse alloc] initWithURL:url statusCode:200 HTTPVersion:@"HTTP/2.0" headerFields:@{}];
    }
    return nil;
}

// YES when the data is not the delegate's to see yet: dropped for a blocked request, kept back for
// one whose reply is rewritten when it finishes.
static BOOL holds(NSURLSessionTask *task, NSData *data) {
    if (objc_getAssociatedObject(task, &kPassKey)) return NO;
    switch (classify(task)) {
        case SGNetBlock:
            return YES;
        case SGNetPatch: {
            NSMutableData *buffer = objc_getAssociatedObject(task, &kBufferKey);
            if (!buffer) objc_setAssociatedObject(task, &kBufferKey, (buffer = [NSMutableData data]), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [buffer appendData:data];
            return YES;
        }
        default:
            return NO;
    }
}

static void complete(id<NSURLSessionDataDelegate> delegate, NSURLSession *session, NSURLSessionTask *task, NSError *error, void (^finish)(NSError *)) {
    NSURL *url = task.currentRequest.URL;
    NSMutableData *buffer = objc_getAssociatedObject(task, &kBufferKey);
    objc_setAssociatedObject(task, &kBufferKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (objc_getAssociatedObject(task, &kServedKey)) {
        finish(nil);
        return;
    }
    SGAdBlockSawOne(@"Requests");
    SGNet kind = classify(task);
    // Only the two that touch the request read its path.
    NSString *path = kind == SGNetBlock || kind == SGNetPatch ? (url.path.lowercaseString ?: @"") : nil;
    switch (kind) {
        case SGNetBlock:
            SGAdBlockCountOne(@"Requests");
            SGLog(@"answered %@ without the server's body", path);
            deliver(delegate, session, task, blockedReply(path));
            finish(nil);
            return;
        case SGNetPatch:
            if (error) {
                finish(error);
                return;
            }
            // Nothing to rewrite: a 304, or a body of no bytes.
            if (!buffer) {
                if (isCustomize(path)) {
                    // Fall back to persisted patched copy so ad flags do not re-enable.
                    deliver(delegate, session, task, cached() ?: [NSData data]);
                } else if (isNebulaAttributes(path)) {
                    // NEVER hand the core an empty attributes body — that resets product
                    // state to Free. Fall back to the cached patched copy from last launch;
                    // if we have none yet, forward completion without a didReceiveData so
                    // the core can read its own disk-cached state undisturbed.
                    if (cachedNebula()) {
                        deliver(delegate, session, task, cachedNebula());
                    } else {
                        SGLog(@"nebula: no body and no cache, leaving untouched");
                        finish(error);
                        return;
                    }
                } else {
                    deliver(delegate, session, task, [NSData data]);
                }
                finish(nil);
                return;
            }
            deliver(delegate, session, task, patched(url, buffer) ?: buffer);
            finish(nil);
            return;
        default:
            finish(error);
    }
}

%group DataLoader
%hook SPTDataLoaderService
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))handler {
    NSHTTPURLResponse *replay = replayFor(task, response);
    %orig(session, task, replay ?: response, handler);
    if (replay) {
        NSString *path = task.currentRequest.URL.path.lowercaseString ?: @"";
        deliver((id)self, session, task, replayBody(path));
    }
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if (!holds(task, data)) %orig;
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    complete((id)self, session, task, error, ^(NSError *passed) { %orig(session, task, passed); });
}
%end
%end

%group HttpClient
%hook _TtC26Connectivity_HttpClientKit20HttpClientURLSession
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))handler {
    NSHTTPURLResponse *replay = replayFor(task, response);
    %orig(session, task, replay ?: response, handler);
    if (replay) {
        NSString *path = task.currentRequest.URL.path.lowercaseString ?: @"";
        deliver((id)self, session, task, replayBody(path));
    }
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if (!holds(task, data)) %orig;
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    complete((id)self, session, task, error, ^(NSError *passed) { %orig(session, task, passed); });
}
%end
%end

// The C++ core's requests: most of Spotify's traffic, the access point lookup among it. Only its ad
// requests are touched. Each gets a 200 of the mod's own (adReply) in place of the server's headers and
// body. Spoof Premium's rules stay off this path, and a failed request keeps its error.
%group CoreAdDelegate
%hook SPTCoreURLSessionDataDelegate
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))handler {
    NSURL *url = task.currentRequest.URL;
    if (ads && isAd(url, url.path.lowercaseString ?: @"")) {
        objc_setAssociatedObject(task, &kCoreAdKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        response = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:200 HTTPVersion:@"HTTP/2.0" headerFields:@{}];
    }
    %orig(session, task, response, handler);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if (!objc_getAssociatedObject(task, &kCoreAdKey) || objc_getAssociatedObject(task, &kPassKey)) %orig;
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (!error && objc_getAssociatedObject(task, &kCoreAdKey)) {
        SGAdBlockSawOne(@"Requests");
        SGAdBlockCountOne(@"Requests");
        NSString *path = task.currentRequest.URL.path.lowercaseString ?: @"";
        SGLog(@"answered the core's %@ without ads", path);
        deliver((id)self, session, task, adReply(path));
    }
    %orig;
}
%end
%end

#pragma mark - before a request leaves

// The re-fetches that could put the real product state back, or drop the push token, use sessions
// of their own that the delegate hooks do not see; they are canceled at the task. login5 and the
// Google token stay: blocking those was a crash loop.
%group Premium
%hook NSURLSessionTask
- (void)resume {
    // The host and path are lowercased only for the requests the tests below can cancel.
    NSURL *url = elapsed() > 30 ? (self.currentRequest.URL ?: self.originalRequest.URL) : nil;
    NSString *host = url.host.lowercaseString ?: @"";
    NSString *path = has(host, @"spotify") || has(host, @"spclient") ? (url.path.lowercaseString ?: @"") : nil;
    if (path && (has(path, @"deletetoken") || has(path, @"signup/public") || has(path, @"pses/screenconfig")
                 || isCustomize(path) || has(host, @"apresolve"))) {
        SGAdBlockSawOne(@"Requests");
        SGAdBlockCountOne(@"Requests");
        SGLog(@"canceled %@%@ before it left", host, path);
        [self cancel];
        return;
    }
    %orig;
}
%end
%end

// The config comes back 304 with no body when the app holds a copy of it and asks whether that is still
// current, and a copy taken while Spoof Premium was off is the server's own: the mod then has nothing to
// rewrite, and the account stays free until the server changes the config (device 2026-09-21). So the two
// go out without the question, and the server always answers in full.
static NSURLRequest *unconditional(NSURLRequest *request) {
    if (![request valueForHTTPHeaderField:@"If-None-Match"] && ![request valueForHTTPHeaderField:@"If-Modified-Since"]) return nil;
    NSString *host = request.URL.host.lowercaseString ?: @"";
    if (!(has(host, @"spotify") || has(host, @"spclient"))) return nil;
    NSString *path = request.URL.path.lowercaseString ?: @"";
    BOOL needsUnconditional = isNebulaAttributes(path)
        || ((premium || offlineBackup) && isRemoteConfiguration(path))
        || (premium && (isBootstrap(path) || isCustomize(path)));
    if (!needsUnconditional) return nil;
    NSMutableURLRequest *plain = [request mutableCopy];
    [plain setValue:nil forHTTPHeaderField:@"If-None-Match"];
    [plain setValue:nil forHTTPHeaderField:@"If-Modified-Since"];
    plain.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    SGLog(@"%@ sent without its validators", path);
    return plain;
}

// The kept replies are one account's, and the thirty seconds one login's. Every end of a session comes through the first
// call, a logout by the user or by the server (read in 9.1.90's binary); no launch that finds its account signed in does.
// Every start of one comes through the second, at such a launch as after a login, and not while the login page waits
// (such a launch seen on 9.1.90 and 9.2.10, the login page on 9.2.10).
%group Account
%hook SPTAuthSessionImplementation
- (void)callSessionDidLogoutOnDelegateWithReason:(NSInteger)reason {
    started = INFINITY;
    @synchronized (cacheLock) { cachedCustomize = cachedNebulaAttributes = cachedRemoteConfiguration = nil; }
    SGLog(@"signed out: the kept account replies are dropped");
    %orig;
}
// The replies kept since the logout are already the new account's.
- (void)setDelegate:(id)delegate on:(id)scheduler {
    CFAbsoluteTime nobody = INFINITY;
    if (atomic_compare_exchange_strong(&started, &nobody, CFAbsoluteTimeGetCurrent())) {
        SGLog(@"signed in: Spotify's account requests are held back in thirty seconds");
    }
    %orig;
}
%end
%end

%group PremiumRequests
%hook NSURLSession
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request {
    return %orig(unconditional(request) ?: request);
}
%end
%end

// The sessions Spotify makes are __NSURLSessionLocal; hooked as well only when that class answers
// dataTaskWithRequest: itself, since a hook on an inherited method would sit on NSURLSession's twice.
%group PremiumLocalRequests
%hook __NSURLSessionLocal
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request {
    return %orig(unconditional(request) ?: request);
}
%end
%end

// The core keeps the tracking requests of ads that did not get through, one file for each account, and sends them again
// at every launch and through it. On a network that blocks the trackers none ever does, and the radio wakes for each.
// Nothing has read the files yet when the %ctor runs.
static void dropSavedAdTracking(void) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    NSString *users = [support stringByAppendingPathComponent:@"Users"];
    NSUInteger dropped = 0;
    for (NSString *user in [files contentsOfDirectoryAtPath:users error:NULL]) {
        dropped += [files removeItemAtPath:[NSString pathWithComponents:@[users, user, @"pending-tracking.pb"]] error:NULL];
    }
    if (dropped) SGLog(@"dropped the saved ad tracking requests of %lu accounts", (unsigned long)dropped);
}

static Class checkedDelegate(NSString *name) {
    Class cls = NSClassFromString(name);
    SEL callbacks[] = {
        @selector(URLSession:dataTask:didReceiveResponse:completionHandler:),
        @selector(URLSession:dataTask:didReceiveData:),
        @selector(URLSession:task:didCompleteWithError:)
    };
    for (NSUInteger i = 0; i < sizeof callbacks / sizeof callbacks[0]; i++) {
        if (!cls || !class_getInstanceMethod(cls, callbacks[i])) return Nil;
    }
    return cls;
}

%ctor {
    SGHomeCheckSavedFeeds();
    ads = SGHidden(SGKeyHideAds);
    premium = SGHidden(SGKeyFakePremium);
    upsells = SGHidden(SGKeyHideUpsells);
    BOOL modern = SGSpotifyUses92Architecture();
    // dyld maps every image before running initializers, so Pixie's dylib is already in the list.
    for (uint32_t i = 0; modern && i < _dyld_image_count(); i++) {
        const char *imagePath = _dyld_get_image_name(i);
        if (!imagePath || strcmp(strrchr(imagePath, '/') ? strrchr(imagePath, '/') + 1 : imagePath, "SpotifyAudioProbe.dylib")) continue;
        void *handle = dlopen(imagePath, RTLD_LAZY | RTLD_NOLOAD);
        if (!handle) break;
        NSData *(*transform)(NSData *) = dlsym(handle, "SAPRewriteOfflineAccountAttributes");
        Dl_info info;
        if (transform && dladdr((void *)transform, &info) && info.dli_fbase == _dyld_get_image_header(i))
            pixieAttributes = transform;
        BOOL (*backup)(void) = dlsym(handle, "SAPOfflineBackupPatched");
        offlineBackup = pixieAttributes && backup && dladdr((void *)backup, &info) && info.dli_fbase == _dyld_get_image_header(i) && backup();
        dlclose(handle);
        break;
    }
    // Home takes its previews out of the feed whatever these switches say.
    if (!ads && !premium && !upsells && !SGRedesignedUI() && !SGHomeHidesPreviews() && !pixieAttributes) return;
    started = INFINITY;
    cacheLock = [NSObject new];
    Class dataLoader = modern ? checkedDelegate(@"SPTDataLoaderService") : objc_getClass("SPTDataLoaderService");
    if (dataLoader) {
        %init(DataLoader, SPTDataLoaderService = dataLoader);
    }
    NSString *httpName = @"_TtC26Connectivity_HttpClientKit20HttpClientURLSession";
    Class httpClient = modern ? checkedDelegate(httpName) : objc_getClass(httpName.UTF8String);
    if (httpClient) {
        %init(HttpClient, _TtC26Connectivity_HttpClientKit20HttpClientURLSession = httpClient);
    }
    // Only ad requests are touched on the core's path, so with Hide ads off its hooks would only pass every request on.
    if (ads) {
        dropSavedAdTracking();
        Class coreDelegate = modern ? checkedDelegate(@"SPTCoreURLSessionDataDelegate")
                                    : objc_getClass("SPTCoreURLSessionDataDelegate");
        if (coreDelegate) {
            %init(CoreAdDelegate, SPTCoreURLSessionDataDelegate = coreDelegate);
        }
    }
    if (!modern) SGRequireClasses(@[@"SPTDataLoaderService", httpName, @"SPTCoreURLSessionDataDelegate"]);
    if (premium) {
        %init(Premium);
        if (modern) SGActivateProductStateForce();
    }
    if (premium || pixieAttributes) {
        %init(Account);
        %init(PremiumRequests);
        SEL selector = @selector(dataTaskWithRequest:);
        Class local = objc_getClass("__NSURLSessionLocal");
        Method own = local ? class_getInstanceMethod(local, selector) : NULL;
        if (own && own != class_getInstanceMethod(NSURLSession.class, selector)) %init(PremiumLocalRequests);
    }
}
