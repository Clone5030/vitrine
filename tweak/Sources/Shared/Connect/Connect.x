// Connect receivers found with Bonjour for the relay (Connect.h), and Spotify's imports of sendto,
// sendmsg and recvfrom rebound to it. The browse runs from launch on the main thread, so the receivers
// are known by the time Spotify asks; each one found is resolved to its addresses, kept with the mDNS
// port in place of the service's own, and forgotten when Bonjour says it went.
#import <arpa/inet.h>
#import <netinet/in.h>
#import <UIKit/UIKit.h>
#import "Core/SGLog.h"
#import "Core/SGRebind.h"
#import "Connect.h"

// A resolve that fails or finds nothing to send to is tried again kFirstRetry later, doubling up to
// kLastRetry, and waits while Spotify is in the background. A browse that fails is tried
// again after kFirstBrowseRetry, doubling up to kLastBrowseRetry, and then not until Spotify next comes to the front:
// with Local Network denied it fails each time.
static const NSTimeInterval kResolveTimeout = 5, kFirstRetry = 2, kLastRetry = 30, kFirstBrowseRetry = 3, kLastBrowseRetry = 48;

// The address with the mDNS port, or nil for one no query can go to: unspecified, loopback, multicast.
static NSData *queryAddress(NSData *data) {
    if (data.length >= sizeof(struct sockaddr_in) && ((const struct sockaddr *)data.bytes)->sa_family == AF_INET) {
        struct sockaddr_in v4;
        memcpy(&v4, data.bytes, sizeof v4);
        uint32_t ip = ntohl(v4.sin_addr.s_addr);
        if (ip == INADDR_ANY || ip >> 24 == IN_LOOPBACKNET || IN_MULTICAST(ip)) return nil;
        v4.sin_len = sizeof v4;
        v4.sin_port = htons(SGMDNSPort);
        return [NSData dataWithBytes:&v4 length:sizeof v4];
    }
    if (data.length >= sizeof(struct sockaddr_in6) && ((const struct sockaddr *)data.bytes)->sa_family == AF_INET6) {
        struct sockaddr_in6 v6;
        memcpy(&v6, data.bytes, sizeof v6);
        if (IN6_IS_ADDR_UNSPECIFIED(&v6.sin6_addr) || IN6_IS_ADDR_LOOPBACK(&v6.sin6_addr) || IN6_IS_ADDR_MULTICAST(&v6.sin6_addr)) return nil;
        v6.sin6_len = sizeof v6;
        v6.sin6_port = htons(SGMDNSPort);
        return [NSData dataWithBytes:&v6 length:sizeof v6];
    }
    return nil;
}

@interface SGConnectBrowser : NSObject <NSNetServiceBrowserDelegate, NSNetServiceDelegate>
- (void)start;
- (void)cameToFront;
@end

@implementation SGConnectBrowser {
    NSNetServiceBrowser *_browser;
    BOOL _failed;
    NSTimeInterval _browseRetry;
    NSMutableDictionary<NSString *, NSNetService *> *_services;
    NSMutableDictionary<NSString *, NSNumber *> *_retries;
    NSMutableSet<NSString *> *_waiting; // the receivers whose retry came due in the background
}

- (void)start {
    _failed = NO;
    _services = [NSMutableDictionary dictionary];
    _retries = [NSMutableDictionary dictionary];
    _waiting = [NSMutableSet set];
    _browser = [NSNetServiceBrowser new];
    _browser.delegate = self;
    [_browser searchForServicesOfType:@"_spotify-connect._tcp." inDomain:@"local."];
}

- (void)cameToFront {
    _browseRetry = 0;
    if (_failed) {
        [self start];
        return;
    }
    NSSet<NSString *> *waiting = _waiting;
    _waiting = [NSMutableSet set];
    for (NSString *name in waiting) [self resolveAgain:_services[name]];
}

- (void)forget:(NSString *)name {
    NSNetService *service = _services[name];
    service.delegate = nil;
    [service stop];
    [_services removeObjectForKey:name];
    [_retries removeObjectForKey:name];
    [_waiting removeObject:name];
    SGConnectSetReceiver(name, nil);
}

- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didFindService:(NSNetService *)service moreComing:(BOOL)moreComing {
    if (_services[service.name] == service) return;
    [self forget:service.name];
    _services[service.name] = service;
    service.delegate = self;
    [service resolveWithTimeout:kResolveTimeout];
}

- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didRemoveService:(NSNetService *)service moreComing:(BOOL)moreComing {
    [self forget:service.name];
}

- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didNotSearch:(NSDictionary<NSString *, NSNumber *> *)error {
    _browseRetry = _browseRetry ? _browseRetry * 2 : kFirstBrowseRetry;
    SGLog(@"connect: Bonjour browse failed (%@), again %@", error[NSNetServicesErrorCode], _browseRetry > kLastBrowseRetry
          ? @"when Spotify next comes to the front" : [NSString stringWithFormat:@"in %.0f s", _browseRetry]);
    _browser.delegate = nil;
    [_browser stop];
    _failed = YES;
    for (NSString *name in _services.allKeys) [self forget:name];
    if (_browseRetry > kLastBrowseRetry) return;
    __weak SGConnectBrowser *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(_browseRetry * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGConnectBrowser *browser = weakSelf;
        if (browser && browser->_failed && UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) [browser start];
    });
}

// Called again as more of a receiver's addresses come in, each time with all of them.
- (void)netServiceDidResolveAddress:(NSNetService *)service {
    if (_services[service.name] != service) return;
    NSMutableArray<NSData *> *addresses = [NSMutableArray array];
    for (NSData *data in service.addresses) {
        NSData *address = queryAddress(data);
        if (!address || [addresses containsObject:address]) continue;
        [addresses addObject:address];
    }
    if (!addresses.count) {
        [self retry:service];
        return;
    }
    [_retries removeObjectForKey:service.name];
    SGConnectSetReceiver(service.name, addresses);
    SGLog(@"connect: a receiver resolved, %lu addresses, %lu receivers known", (unsigned long)addresses.count, (unsigned long)_services.count);
}

- (void)netService:(NSNetService *)service didNotResolve:(NSDictionary<NSString *, NSNumber *> *)error {
    if (_services[service.name] == service) [self retry:service];
}

- (void)retry:(NSNetService *)service {
    NSString *name = service.name;
    NSNumber *last = _retries[name];
    NSTimeInterval delay = last ? MIN(last.doubleValue * 2, kLastRetry) : kFirstRetry;
    _retries[name] = @(delay);
    __weak SGConnectBrowser *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGConnectBrowser *browser = weakSelf;
        if (!browser || browser->_services[name] != service) return;
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) [browser->_waiting addObject:name];
        else [browser resolveAgain:service];
    });
}

- (void)resolveAgain:(NSNetService *)service {
    [service stop];
    [service resolveWithTimeout:kResolveTimeout];
}

@end

static SGConnectBrowser *sg_browser;

%ctor {
    // recvfrom first: without it the receivers' answers would reach Spotify from loopback, so nothing
    // is relayed at all.
    if (!SGRebindImport("recvfrom", SGConnectRecvfrom, (void **)&SGConnectRealRecvfrom) || !SGConnectRealRecvfrom) {
        SGLog(@"connect: Spotify does not import recvfrom, Connect discovery is Spotify's own");
        return;
    }
    BOOL sends = SGRebindImport("sendto", SGConnectSendto, (void **)&SGConnectRealSendto);
    BOOL messages = SGRebindImport("sendmsg", SGConnectSendmsg, (void **)&SGConnectRealSendmsg);
    if (!sends && !messages) {
        SGLog(@"connect: Spotify imports neither sendto nor sendmsg, Connect discovery is Spotify's own");
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        sg_browser = [SGConnectBrowser new];
        [sg_browser start];
        SGConnectSetBehind(UIApplication.sharedApplication.applicationState == UIApplicationStateBackground);
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(__unused NSNotification *note) {
            SGConnectSetBehind(YES);
        }];
        // Active, not only in front: the answer to iOS's Local Network question comes without leaving the app.
        [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(__unused NSNotification *note) {
            SGConnectSetBehind(NO);
            [sg_browser cameToFront];
        }];
    });
}
