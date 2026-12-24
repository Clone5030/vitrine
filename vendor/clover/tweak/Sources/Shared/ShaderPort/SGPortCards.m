#import "SGPortCards.h"
#import "SGPortCard.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerState.h"
#import "Core/SGCore.h"
#import <WebKit/WebKit.h>

// Compatibility renderer for imported HTML/CSS only. The user must enable
// the original design for this file. Prepare the playing track in the foreground,
// current cue first, keeping only compressed images and a single reusable document.
@interface SGPortCards : NSObject <WKNavigationDelegate>
@property SGPortShader *pick;
@property NSArray<SGKaraokeLine *> *lines;
@property UIImage *cover;
@property WKWebView *web;
@property NSDictionary *setup, *meta;
@property NSMutableDictionary<NSNumber *, NSData *> *images;
@property NSMutableOrderedSet<NSNumber *> *pending;
@property (copy) void (^refresh)(void);
@property NSInteger current;
@property NSUInteger bytes;
@property BOOL ready, busy;
- (void)draw;
@end

static SGPortCards *cards;

BOOL SGPortHasCachedCards(void) { return cards.images.count > 0; }

void SGPortCardsReset(void) {
    cards.pick.clipStatus = nil;
    cards.web.navigationDelegate = nil;
    [cards.web stopLoading];
    cards = nil;
}

static NSDictionary *setupFor(NSDictionary *style, UIImage *image) {
    NSMutableString *css = [NSMutableString string];
    NSArray *fonts = style[@"fonts"];
    if ([fonts isKindOfClass:NSArray.class] && fonts.count) {
        NSMutableSet<NSString *> *seen = [NSMutableSet set]; // the same font can be in the IPA too
        for (NSURL *root in SGShaderPortFontFolders())
        for (NSURL *url in [NSFileManager.defaultManager enumeratorAtURL:root includingPropertiesForKeys:nil options:0 errorHandler:nil]) {
            if (![@[@"ttf",@"otf"] containsObject:url.pathExtension.lowercaseString]) continue;
            NSString *file = url.lastPathComponent.stringByDeletingPathExtension;
            for (NSString *family in fonts) {
                if (![family isKindOfClass:NSString.class] || !family.length ||
                    ![[file componentsSeparatedByString:@"-"].firstObject isEqual:[family stringByReplacingOccurrencesOfString:@" " withString:@""]]) continue;
                if ([seen containsObject:file]) break;
                NSData *font = [NSData dataWithContentsOfURL:url];
                if (!font.length) continue;
                [seen addObject:file];
                [css appendFormat:@"@font-face{font-family:'%@';font-weight:%@;font-style:%@;src:url(data:font/ttf;base64,%@)}",
                    family, [file containsString:@"Bold"] ? @"700" : [file containsString:@"Regular"] ? @"400" : @"100 900",
                    [file containsString:@"Italic"] ? @"italic" : @"normal", [font base64EncodedStringWithOptions:0]];
                break;
            }
        }
    }
    [css appendString:style[@"css"]];
    NSString *markup = [style[@"template"] isKindOfClass:NSString.class] ? style[@"template"] : nil;
    return @{@"css":css, @"template":markup.length ? markup : SGCardTemplate,
             @"cover":image ? [UIImageJPEGRepresentation(image,.87) base64EncodedStringWithOptions:0] ?: @"" : @""};
}

static NSString *stamp(SGKaraokeLine *line) {
    if (!line) return @"";
    long seconds = MAX(0,line.start/1000);
    return [NSString stringWithFormat:@"%ld:%02ld",seconds/60,seconds%60];
}

@implementation SGPortCards
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation {
    self.ready = YES;
    [self draw];
}

- (void)failed:(NSError *)error {
    if (cards != self) return;
    _pick.clipStatus = @"Card unavailable";
    SGLog(@"shader port: card %@ failed: %@ %ld", SGShaderPortLogName(_pick), error.domain, (long)error.code);
    _web = nil;
    _ready = NO;
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)web { [self failed:nil]; }
- (void)webView:(WKWebView *)web didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error { [self failed:error]; }

- (void)draw {
    if (cards != self || !_ready || _busy || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    if (SGCloverPaused() || !SGPortUsesWebLayout(_pick)) return;
    // Paused playback only needs the current preview. Resume filling the
    // cache from the transport observer when the song starts again.
    if (_pending.count && _pending.firstObject.integerValue != _current &&
        (SGPlayerState().isPaused || !SGPlayerState().isPlaying ||
         NSProcessInfo.processInfo.thermalState >= NSProcessInfoThermalStateFair)) return;
    if (!_pending.count || _bytes >= 24*1024*1024) {
        _pick.clipStatus = _pending.count ? @"Partial cache" : @"Cards ready";
        _web = nil;
        _ready = NO;
        return;
    }
    _busy = YES;
    NSNumber *key = _pending.firstObject;
    [_pending removeObjectAtIndex:0];
    NSInteger n = key.integerValue, i = n < 0 ? -n-2 : n;
    SGKaraokeLine *line = n >= 0 ? _lines[i] : nil;
    SGKaraokeLine *prev = i > 0 || (n < 0 && i == 0) ? _lines[line ? i-1 : i] : nil;
    SGKaraokeLine *next = i+1 < (NSInteger)_lines.count ? _lines[i+1] : nil;
    NSMutableDictionary *d = _meta.mutableCopy;
    [d addEntriesFromDictionary:@{@"index":@(i+1),@"count":@(_lines.count),
        @"kind":line ? @"line" : i < 0 ? @"intro" : next ? @"gap" : @"outro",
        @"line":line ? SGKaraokeLineText(line) ?: @"" : @"",
        @"prev":prev ? SGKaraokeLineText(prev) ?: @"" : @"", @"next":next ? SGKaraokeLineText(next) ?: @"" : @"",
        @"translation":line.translation ?: @"", @"time":stamp(line),@"prevTime":stamp(prev),@"nextTime":stamp(next)}];
    __weak SGPortCards *weak = self;
    [_web callAsyncJavaScript:SGCardDraw arguments:@{@"setup":_setup ?: NSNull.null,@"d":d}
        inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld completionHandler:^(id height,NSError *error) {
        SGPortCards *job = weak;
        if (!job || job != cards) return;
        if (error || [height integerValue] <= 0) { [job failed:error]; return; }
        job.setup = nil;
        if (SGCloverPaused() || !SGPortUsesWebLayout(job.pick) ||
            UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
            job.busy = NO;
            [job.pending insertObject:key atIndex:0];
            return;
        }
        WKSnapshotConfiguration *config = [WKSnapshotConfiguration new];
        config.snapshotWidth = @(480 / MAX(1,job.web.traitCollection.displayScale));
        [job.web takeSnapshotWithConfiguration:config completionHandler:^(UIImage *image,NSError *failure) {
            if (job != cards) return;
            if (!image) { [job failed:failure]; return; }
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
                NSData *jpeg = UIImageJPEGRepresentation(image,.9);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (job != cards) return;
                    if (!jpeg) { [job failed:nil]; return; }
                    job.images[key] = jpeg;
                    job.bytes += jpeg.length;
                    job.busy = NO;
                    if (job.current == n) job.refresh();
                    [job draw];
                });
            });
        }];
    }];
}
@end

NSData *SGPortCardFor(SGPortShader *pick, NSArray<SGKaraokeLine *> *lines, UIImage *cover,
                      NSInteger index, BOOL resting, void (^refresh)(void)) {
    if (!SGPortUsesWebLayout(pick) || !lines.count) { SGPortCardsReset(); return nil; }
    NSInteger key = resting ? -index-2 : index;
    // Keep a usable snapshot set if another artwork variant arrives while locked.
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive)
        return cards.pick == pick && cards.lines == lines ? cards.images[@(key)] : nil;
    if (cards.pick != pick || cards.lines != lines || cards.cover != cover) {
        SGPortCardsReset();
        SGPortCards *job = cards = [SGPortCards new];
        job.pick = pick;
        job.lines = lines;
        job.cover = cover;
        job.refresh = refresh;
        job.images = [NSMutableDictionary dictionary];
        job.pending = [NSMutableOrderedSet orderedSetWithObject:@(key)];
        SPTPlayerTrack *track = SGPlayerState().track;
        job.meta = @{@"title":track.trackTitle ?: @"", @"artist":track.artistName ?: @"",
                     @"album":[track.metadata[@"album_title"] description] ?: @"", @"dir":@"auto",
                     @"lang":NSLocale.preferredLanguages.firstObject ?: @"en"};
        for (NSInteger j=0; j<(NSInteger)lines.count; j++) {
            NSInteger i = (MAX(0,index)+j)%lines.count;
            [job.pending addObject:@(i)];
            if (i+1 == lines.count || lines[i+1].start > SGKaraokeSungEnd(lines[i])+2*SGKaraokeBreakMs)
                [job.pending addObject:@(-i-2)];
        }
        [job.pending addObject:@(-1)];
        pick.clipStatus = @"Preparing cards";
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
            NSDictionary *setup = setupFor(pick.lockStyle,cover);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (job != cards) return;
                if (!SGPortUsesWebLayout(pick) || SGCloverPaused() || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
                    SGPortCardsReset();
                    return;
                }
                job.setup = setup;
                WKWebViewConfiguration *config = [WKWebViewConfiguration new];
                config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
                config.defaultWebpagePreferences.allowsContentJavaScript = NO;
                job.web = [[WKWebView alloc] initWithFrame:CGRectMake(0,0,480,640) configuration:config];
                job.web.navigationDelegate = job;
                [job.web loadHTMLString:SGCardDocument baseURL:nil];
            });
        });
    }
    cards.current = key;
    NSUInteger position = [cards.pending indexOfObject:@(key)];
    if (position != NSNotFound && position) [cards.pending moveObjectsAtIndexes:[NSIndexSet indexSetWithIndex:position] toIndex:0];
    [cards draw];
    return cards.images[@(key)];
}
