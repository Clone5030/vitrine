// What ListeningStats.x takes from Shared/Player/PlayerState.x and Spotify: the observer is kept so main.m can
// report states to it, and the player's classes are plain objects main.m fills through KVC.
#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"

@implementation SPTPlayerTrack
+ (instancetype)trackWithURI:(NSURL *)uri andUID:(NSString *)uid {
    SPTPlayerTrack *track = [self new];
    [track setValue:uri forKey:@"URI"];
    return track;
}
@end

// What SGPlace.m makes to play something, and the player that is told: it says what it would play.
@interface SPTPlayerContextPage : NSObject
@property (nonatomic, copy) NSArray<SPTPlayerTrack *> *tracks;
@end
@implementation SPTPlayerContextPage
@end
@interface SPTPlayerContext : NSObject
@property (nonatomic, copy) NSURL *URI;
@property (nonatomic, copy) NSArray<SPTPlayerContextPage *> *pages;
@end
@implementation SPTPlayerContext
@end
@interface SPTPlayOptions : NSObject
@end
@implementation SPTPlayOptions
@end
@interface SGHarnessPlayer : NSObject
@end
@implementation SGHarnessPlayer
- (id)playContext:(SPTPlayerContext *)context options:(SPTPlayOptions *)options {
    NSMutableArray<NSString *> *songs = [NSMutableArray array];
    for (SPTPlayerContextPage *page in context.pages) for (SPTPlayerTrack *track in page.tracks) [songs addObject:[track.URI absoluteString]];
    NSLog(@"[harness] told to play %@ with %@", context.URI.absoluteString, [songs componentsJoinedByString:@", "]);
    return nil;
}
@end
id SGPlayer(void) {
    static SGHarnessPlayer *player;
    return player ?: (player = [SGHarnessPlayer new]);
}

@implementation SPTPlayerState
@end

@implementation SPTPlayerOptions
@end

id<SGPlayerStateObserver> SGHarnessObserver;

void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) {
    SGHarnessObserver = observer;
}

SPTPlayerState *SGPlayerState(void) { return nil; }

NSString *SGURIString(id uri) {
    return [uri isKindOfClass:NSURL.class] ? [uri absoluteString] : [uri isKindOfClass:NSString.class] ? uri : nil;
}

NSString *SGLanguageInUse(void) { return @"en"; }
NSLocale *SGLanguageLocale(void) { return [NSLocale localeWithLocaleIdentifier:@"en_US"]; }

// Spotify's server never answers here: what a reply comes to is for the Mac harness, and the asking for Spotify itself.
void SGSpotifyList(NSString *list, void (^done)(NSData *reply, NSInteger status)) { NSLog(@"[harness] asked for the list %@", list); done(nil, 0); }
// Songs whose address ends in "bare" have no cover, and with -fails YES every request fails.
void SGSpotifyMetadata(NSData *body, void (^done)(NSData *data, NSInteger status, NSError *error)) {
    NSMutableArray<SGPBField *> *entries = [NSMutableArray arrayWithObject:SGPBVarint(2, SGMetadataTrack)];
    for (SGPBField *entity in SGPBParse(body)) {
        NSString *uri = SGPBText(SGPBFirst(SGPBParse(entity.payload), 1));
        uint8_t file[20] = {0};
        NSUInteger hash = uri.hash;
        memcpy(file, &hash, sizeof hash);
        NSData *covers = SGPBSerialize(@[SGPBBytes(1, SGPBSerialize(@[SGPBBytes(1, [NSData dataWithBytes:file length:20])]))]);
        NSData *track = [uri hasSuffix:@"bare"] ? SGPBSerialize(@[SGPBString(2, @"Song")]) : SGPBSerialize(@[SGPBBytes(3, SGPBSerialize(@[SGPBBytes(17, covers)]))]);
        [entries addObject:SGPBBytes(3, SGPBSerialize(@[SGPBBytes(1, SGPBSerialize(@[SGPBVarint(1, 200)])), SGPBString(2, uri), SGPBBytes(3, SGPBSerialize(@[SGPBBytes(2, track)]))]))];
    }
    BOOL fails = [NSUserDefaults.standardUserDefaults boolForKey:@"fails"];
    NSLog(@"[harness] asked for the covers of %lu songs%s", (unsigned long)entries.count - 1, fails ? ", and fails" : "");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        done(fails ? nil : SGPBSerialize(@[SGPBBytes(2, SGPBSerialize(entries))]), fails ? 500 : 200, nil);
    });
}

// i.scdn.co, answered here: two colors made up from the picture's id.
@interface SGHarnessPictures : NSURLProtocol
@end
@implementation SGHarnessPictures
+ (void)load { [NSURLProtocol registerClass:self]; }
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return [request.URL.host isEqualToString:@"i.scdn.co"]; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    unsigned hue = 0;
    [[NSScanner scannerWithString:[self.request.URL.lastPathComponent substringToIndex:6]] scanHexInt:&hue];
    NSData *png = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(100, 100)] PNGDataWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor colorWithHue:hue % 360 / 360.0 saturation:0.55 brightness:0.75 alpha:1] setFill];
        [context fillRect:CGRectMake(0, 0, 100, 100)];
        [[UIColor colorWithHue:(hue / 360) % 360 / 360.0 saturation:0.5 brightness:0.4 alpha:1] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(hue % 40, hue % 30, 70, 70)] fill];
    }];
    [self.client URLProtocol:self didReceiveResponse:[[NSURLResponse alloc] initWithURL:self.request.URL MIMEType:@"image/png" expectedContentLength:(NSInteger)png.length textEncodingName:nil] cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:png];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {}
@end

BOOL SGPlaysElsewhere(void) { return NO; }
