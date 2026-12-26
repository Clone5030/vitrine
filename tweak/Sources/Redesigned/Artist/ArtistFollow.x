// Whether the user follows the page's artist, read from Spotify's collection state (following saves the
// artist to the collection) rather than the Follow button, whose only state is its localized title.
// The provider is the one Spotify's own code uses, kept weakly.
#import <os/lock.h>
#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "Redesigned/Kit/SGRPhotoPick.h"
#import "Artist.h"

@protocol SGRCollectionState <NSObject>
+ (id<SGRCollectionState>)saved;
- (NSInteger)rawValue;
@end

@protocol SGRCollectionStateProvider <NSObject>
- (id)subscribeCollectionStateForURL:(NSURL *)url completion:(void (^)(id state, NSError *error))completion;
@end

static __weak id sg_provider;
// Guards sg_provider and keepProvider's `logged`; a lock of this file's own, so Spotify's threads binding rows
// never queue behind another file's.
static os_unfair_lock sg_providerLock = OS_UNFAIR_LOCK_INIT;

// Called from wherever Spotify reaches for its provider, any thread.
static void keepProvider(id provider) {
    if (!provider || ![provider respondsToSelector:@selector(subscribeCollectionStateForURL:completion:)]) return;
    // Nearly every call brings the provider already kept; a weak load is atomic, and the lock below decides.
    if (provider == sg_provider) return;
    static NSMutableSet<NSString *> *logged;
    NSString *name = nil;
    os_unfair_lock_lock(&sg_providerLock);
    if (provider != sg_provider) {
        sg_provider = provider;
        if (!logged) logged = [NSMutableSet set];
        name = NSStringFromClass([provider class]);
        if ([logged containsObject:name]) name = nil;
        else [logged addObject:name];
    }
    os_unfair_lock_unlock(&sg_providerLock);
    if (name) SGLog(@"redesign artist: collection state from %@", name);
}

static __weak id sg_platform;

static id currentProvider(void) {
    os_unfair_lock_lock(&sg_providerLock);
    id provider = sg_provider;
    os_unfair_lock_unlock(&sg_providerLock);
    if (!provider && [sg_platform respondsToSelector:@selector(stateProvider)]) {
        provider = [sg_platform performSelector:@selector(stateProvider)];
        keepProvider(provider);
    }
    return provider;
}

%hook SPTCollectionPlatformImplementation
- (id)initWithCosmosDataLoader:(id)loader isGatedEntityRelationsEnabled:(BOOL)gated {
    id platform = %orig;
    sg_platform = platform;
    return platform;
}
- (id)stateProvider {
    id provider = %orig;
    keepProvider(provider);
    return provider;
}
%end

%hook _TtC23Collection_PlatformImpl22CollectionPlatformImpl
- (id)stateProvider {
    id provider = %orig;
    keepProvider(provider);
    return provider;
}
%end

%hook _TtC23Collection_PlatformImpl27CollectionPlatformMigration
- (id)stateProvider {
    id provider = %orig;
    keepProvider(provider);
    return provider;
}
%end

%hook _TtC26AlignedCuration_CommonImpl21ACUCollectionPlatform
- (id)stateProvider {
    id provider = %orig;
    keepProvider(provider);
    return provider;
}
%end

%hook _TtC23Collection_PlatformImpl35CollectionPlatformStateProviderImpl
- (id)subscribeCollectionStateForURL:(id)url completion:(id)completion {
    keepProvider(self);
    return %orig;
}
- (id)subscribeCollectionStateForURLs:(id)urls completion:(id)completion {
    keepProvider(self);
    return %orig;
}
- (id)subscribeCollectionStateForURL:(id)url inContextURL:(id)context completion:(id)completion {
    keepProvider(self);
    return %orig;
}
- (id)subscribeCollectionStateForURLs:(id)urls inContextURL:(id)context completion:(id)completion {
    keepProvider(self);
    return %orig;
}
%end

%hook _TtC26AlignedCuration_CommonImpl25ACUEsperantoStateProvider
- (id)subscribeCollectionStateForURL:(id)url completion:(id)completion {
    keepProvider(self);
    return %orig;
}
- (id)subscribeCollectionStateForURLs:(id)urls completion:(id)completion {
    keepProvider(self);
    return %orig;
}
- (id)subscribeCollectionStateForURL:(id)url inContextURL:(id)context completion:(id)completion {
    keepProvider(self);
    return %orig;
}
- (id)subscribeCollectionStateForURLs:(id)urls inContextURL:(id)context completion:(id)completion {
    keepProvider(self);
    return %orig;
}
%end

// The Follow element asks Curation's provider, which wraps the collection one.
%hook _TtC21Curation_PlatformImpl30CUPStateProviderImplementation
- (id)subscribeCollectionStateForURL:(id)url inContext:(id)context completion:(id)completion {
    Ivar ivar = class_getInstanceVariable(object_getClass(self), "collectionPlatformStateProvider");
    if (ivar) keepProvider(object_getIvar(self, ivar));
    return %orig;
}
%end

#pragma mark - one subscription per page

// Held by the page, so the subscription ends with it.
@interface SGRFollowWatch : NSObject
@property (nonatomic, copy) NSURL *uri;
@property (nonatomic, strong) id token;
@property (nonatomic) BOOL subscribed;
@property (nonatomic) NSInteger following;   // -1 until the first state arrives
@property (nonatomic, copy) void (^changed)(void);
@end

@implementation SGRFollowWatch
- (void)dealloc {
    if ([_token respondsToSelector:@selector(cancel)]) [_token cancel];
}
@end

static char kWatchKey;

// The artist the page is for. The artist page's controllers carry no URI, but the header's ⋯ does:
// Components.UI.ContextMenuButton-<artist id>.
static NSURL *artistURI(UIView *page, NSString *moreIdentifier) {
    for (UIResponder *responder = page; responder; responder = responder.nextResponder) {
        if (![responder isKindOfClass:UIViewController.class] || ![responder respondsToSelector:@selector(spt_pageURI)]) continue;
        id uri = [(id)responder performSelector:@selector(spt_pageURI)];
        if ([uri isKindOfClass:NSURL.class] && [[uri absoluteString] hasPrefix:@"spotify:artist:"]) return uri;
    }
    NSString *prefix = @"Components.UI.ContextMenuButton-";
    if (![moreIdentifier hasPrefix:prefix]) return nil;
    NSString *identifier = [moreIdentifier substringFromIndex:prefix.length];
    NSCharacterSet *base62 = [NSCharacterSet alphanumericCharacterSet].invertedSet;
    if (identifier.length != 22 || [identifier rangeOfCharacterFromSet:base62].location != NSNotFound) return nil;
    return [NSURL URLWithString:[@"spotify:artist:" stringByAppendingString:identifier]];
}

NSURL *SGRArtistURI(UIView *page, NSString *moreIdentifier) {
    SGRFollowWatch *watch = objc_getAssociatedObject(page, &kWatchKey);
    return watch.uri ?: artistURI(page, moreIdentifier);
}
BOOL SGRArtistPlaying(UIView *page, NSString *moreIdentifier) {
    SPTPlayerState *state = SGPlayerState();
    NSString *artist = SGRArtistURI(page, moreIdentifier).absoluteString;
    if (!state || !artist) return NO;
    NSString *context = SGURIString(state.contextURI);
    // The header's play starts the artist's popular tracks, a list named for the artist
    // (spotify:list:popular-release-segments-main-roles:artist_<id> on 9.1.78), or the artist itself. Not any context
    // that ends in the id: the artist's radio does too, and a tap on Pause there would start the top tracks.
    NSString *artistID = [artist componentsSeparatedByString:@":"].lastObject;
    BOOL ours = [context isEqualToString:artist] || [context hasSuffix:[@"artist_" stringByAppendingString:artistID]];
    BOOL playing = state.isPlaying && !state.isPaused && artistID.length && ours;
    static NSString *loggedContext;
    if (state.isPlaying && !state.isPaused && ![context isEqualToString:loggedContext]) {
        loggedContext = context;
        SGLog(@"redesign artist: playing context %@, this page's artist %@ -> %@", context, artist, playing ? @"pause" : @"play");
    }
    return playing;
}
NSString *SGRArtistID(UIView *page, NSString *moreIdentifier) {
    NSString *uri = artistURI(page, moreIdentifier).absoluteString;
    return SGRPlainID([uri substringFromIndex:@"spotify:artist:".length]);
}

static void subscribe(SGRFollowWatch *watch, id provider) {
    Class stateClass = NSClassFromString(@"SPTCollectionPlatformState");
    if (![stateClass respondsToSelector:@selector(saved)]) return;
    // The state is a set of bits. Read as a number, since 9.2.10 no longer has -contains:.
    NSInteger saved = [[(Class<SGRCollectionState>)stateClass saved] rawValue];
    __weak SGRFollowWatch *weakWatch = watch;
    NSURL *uri = watch.uri;
    watch.subscribed = YES;
    SGLog(@"redesign artist: follow subscribes for %@ on %@", uri.absoluteString, NSStringFromClass([provider class]));
    watch.token = [(id<SGRCollectionStateProvider>)provider subscribeCollectionStateForURL:uri completion:^(id state, NSError *error) {
        if (error || ![state respondsToSelector:@selector(rawValue)]) {
            SGLog(@"redesign artist: follow state for %@ unreadable: %@ %@", uri.absoluteString, [state class], SGErrorCode(error));
            return;
        }
        NSInteger raw = [(id<SGRCollectionState>)state rawValue];
        BOOL following = (raw & saved) == saved;
        dispatch_async(dispatch_get_main_queue(), ^{
            SGRFollowWatch *current = weakWatch;
            if (!current || current.following == following) return;
            SGLog(@"redesign kit: follow state %ld for %@", (long)raw, uri.absoluteString);
            current.following = following;
            if (current.changed) current.changed();
        });
    }];
}

static SGRFollowWatch *watchOn(UIView *owner, NSURL *uri) {
    SGRFollowWatch *watch = [SGRFollowWatch new];
    watch.uri = uri;
    watch.following = -1;
    objc_setAssociatedObject(owner, &kWatchKey, watch, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return watch;
}

// Subscribes on the first call that finds a provider; NO until the answer is in.
static BOOL readWatch(SGRFollowWatch *watch, BOOL *following, void (^changed)(void)) {
    watch.changed = changed;
    id provider = watch.subscribed ? nil : currentProvider();
    if (provider) subscribe(watch, provider);
    if (watch.following < 0) return NO;
    if (following) *following = watch.following == 1;
    return YES;
}

BOOL SGRFollowingArtist(UIView *owner, NSURL *artist, BOOL *following, void (^changed)(void)) {
    if (!owner || !artist) return NO;
    SGRFollowWatch *watch = objc_getAssociatedObject(owner, &kWatchKey);
    if (![watch.uri isEqual:artist]) watch = watchOn(owner, artist);
    return readWatch(watch, following, changed);
}

BOOL SGRArtistFollowing(UIView *page, NSString *moreIdentifier, BOOL *following, void (^changed)(void)) {
    if (!page) return NO;
    SGRFollowWatch *watch = objc_getAssociatedObject(page, &kWatchKey);
    if (!watch) {
        NSURL *uri = artistURI(page, moreIdentifier);
        if (!uri) {
            static __weak UIView *loggedPage;
            if (loggedPage != page) {
                loggedPage = page;
                SGLog(@"redesign artist: follow has no artist URI, more is %@", moreIdentifier);
            }
            return NO;
        }
        watch = watchOn(page, uri);
    }
    return readWatch(watch, following, changed);
}

%ctor {
    if (!SGRedesignedUI()) return;
    %init(_TtC23Collection_PlatformImpl27CollectionPlatformMigration = SGFindClass(@"_TtC23Collection_PlatformImpl27CollectionPlatformMigration"));   // not in 9.2
    SGRequireClasses(@[@"SPTCollectionPlatformState", @"_TtC23Collection_PlatformImpl35CollectionPlatformStateProviderImpl"]);
}
