#import <dlfcn.h>
#import <objc/message.h>
#import "Core/SGCore.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/AlbumQueue/AlbumQueue.h"
#import "Shared/SpotifyMetadata/SGAlbumTracks.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "LyricsTranslation.h"
#import "BatchTranslation.h"

@interface SGEntityPage : NSObject
+ (NSString *)entityURI:(id)controller;
+ (NSString *)playlistURI:(id)controller;
@end

@interface SGBatchCandidateSong : NSObject
@property (nonatomic, copy) NSString *trackID;
@property (nonatomic, copy) NSString *trackURI;
@property (nonatomic, strong) NSArray<SGKaraokeLine *> *lines;
@property (nonatomic, strong) NSArray<NSString *> *texts;
@end
@implementation SGBatchCandidateSong
@end

static char kURIKey, kRowKey, kSeenKey;
static NSString *sg_pendingURI;
static CFTimeInterval sg_markedAt;
static BOOL sg_translating;

static UIWindow *normalAppWindow(UIWindow *preferred) {
    if (preferred && !preferred.hidden && preferred.windowLevel == UIWindowLevelNormal &&
        !SGClassIs(preferred.class, @"SGR26SheetWindow")) {
        return preferred;
    }
    for (UIWindow *w in preferred.windowScene.windows) {
        if (!w.hidden && w.windowLevel == UIWindowLevelNormal &&
            !SGClassIs(w.class, @"SGR26SheetWindow")) {
            return w;
        }
    }
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive &&
            scene.activationState != UISceneActivationStateForegroundInactive) continue;
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (!w.hidden && w.windowLevel == UIWindowLevelNormal &&
                !SGClassIs(w.class, @"SGR26SheetWindow")) {
                return w;
            }
        }
    }
    return preferred;
}

static NSString *SGExtractEntityURI(id object) {
    if (!object || [object isKindOfClass:UIView.class]) return nil;
    Class entityPage = NSClassFromString(@"SGEntityPage");
    if (entityPage && [entityPage respondsToSelector:@selector(entityURI:)]) {
        NSString *str = [entityPage performSelector:@selector(entityURI:) withObject:object];
        NSString *clean = SGSanitizeEntityURI(str);
        if (clean) return clean;
    }
    for (NSString *name in @[@"pageURI", @"playlistURI", @"playlistURL", @"entityURI", @"uri"]) {
        SEL sel = NSSelectorFromString(name);
        if ([object respondsToSelector:sel]) {
            id val = ((id (*)(id, SEL))objc_msgSend)(object, sel);
            NSString *str = [val isKindOfClass:NSURL.class] ? ((NSURL *)val).absoluteString : ([val isKindOfClass:NSString.class] ? (NSString *)val : nil);
            NSString *clean = SGSanitizeEntityURI(str);
            if (clean) return clean;
        }
    }
    return nil;
}

static NSString *SGResolveEntityURIForView(UIView *view) {
    for (UIResponder *r = view; r; r = r.nextResponder) {
        if (![r isKindOfClass:UIViewController.class]) continue;
        UIViewController *vc = (UIViewController *)r;
        NSString *uri = SGExtractEntityURI(vc);
        if (uri) return uri;
        if (vc.parentViewController) {
            uri = SGExtractEntityURI(vc.parentViewController);
            if (uri) return uri;
        }
    }
    return nil;
}

void SGBatchTranslationMarkSource(UIView *view) {
    NSString *resolved = SGResolveEntityURIForView(view);
    if (!SGIsValidEntityURI(resolved)) {
        sg_pendingURI = nil;
        return;
    }
    NSString *entityID = [resolved componentsSeparatedByString:@":"].lastObject;
    NSString *expectedIdent = entityID.length ? [SGAlbumQueueButtonPrefix stringByAppendingString:entityID] : nil;
    BOOL isEntitySource = ![view isKindOfClass:UIControl.class];
    if (!isEntitySource && expectedIdent && [view.accessibilityIdentifier isEqualToString:expectedIdent]) {
        isEntitySource = YES;
    }
    if (!isEntitySource) {
        BOOL inCell = NO, inHeader = NO;
        for (UIView *v = view; v; v = v.superview) {
            if ([v isKindOfClass:UITableViewCell.class] || [v isKindOfClass:UICollectionViewCell.class]) {
                inCell = YES;
                break;
            }
            if ([v.accessibilityIdentifier isEqualToString:@"CreativeWorkPlatform.Header"] ||
                [v.accessibilityIdentifier isEqualToString:@"PL.Header"]) {
                inHeader = YES;
                break;
            }
        }
        if (inHeader && !inCell) isEntitySource = YES;
    }
    if (isEntitySource) {
        sg_pendingURI = resolved;
        sg_markedAt = CACurrentMediaTime();
    } else {
        sg_pendingURI = nil;
    }
}

static NSArray<NSString *> *textsOfLines(NSArray<SGKaraokeLine *> *lines) {
    NSMutableArray *texts = [NSMutableArray arrayWithCapacity:lines.count];
    for (SGKaraokeLine *line in lines) {
        NSString *text = SGKaraokeLineText(line);
        [texts addObject:text ?: @""];
    }
    return texts;
}

#pragma mark - Track resolution

// `cut`: a page after the first did not load, so the songs are not all there.
static void resolveTracks(NSString *uri, void (^completion)(NSArray<NSString *> *trackIDs, BOOL cut, NSString *error)) {
    SGSpclientHeaders(^(NSDictionary<NSString *, NSString *> *headers) {
        if (!headers) {
            completion(nil, NO, @"Spotify is not ready");
            return;
        }
        NSMutableArray<NSString *> *collected = [NSMutableArray array];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        __block void (^fetchPage)(NSURL *);
        fetchPage = ^(NSURL *address) {
            NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:address];
            req.timeoutInterval = 15;
            req.allHTTPHeaderFields = headers;
            [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
            [[NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *err) {
                NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
                id json = (status == 200 && data.length) ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
                NSArray<NSDictionary *> *pages = SGContextPagesIn(json);
                NSString *next = nil;
                for (NSDictionary *page in pages) {
                    id address = page[@"next_page_url"];
                    if ([address isKindOfClass:NSString.class] && [address length]) next = address;
                    id tracks = page[@"tracks"];
                    if (![tracks isKindOfClass:NSArray.class]) continue;
                    for (id entry in tracks) {
                        if (![entry isKindOfClass:NSDictionary.class]) continue;
                        NSString *tURI = entry[@"uri"];
                        if (![tURI isKindOfClass:NSString.class] || ![tURI hasPrefix:@"spotify:track:"]) continue;
                        NSString *tID = [tURI substringFromIndex:@"spotify:track:".length];
                        if (tID.length == 22 && ![seen containsObject:tID]) {
                            [seen addObject:tID];
                            [collected addObject:tID];
                        }
                    }
                }
                NSURL *nextURL = next ? SGContextPageURL(next) : nil;
                if (next) SGLog(@"batch translation: the next page is at %@://%@", [NSURL URLWithString:next].scheme, [NSURL URLWithString:next].host);
                if (nextURL) {
                    fetchPage(nextURL);
                    return;
                }
                BOOL cut = !pages || next;
                if (cut) SGLog(@"batch translation: a page of songs did not load, status %ld, %lu songs before it", (long)status, (unsigned long)collected.count);
                fetchPage = nil;
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(collected, cut, cut && !collected.count ? @"Could not load songs" : nil);
                });
            }] resume];
        };
        fetchPage([NSURL URLWithString:[@"https://spclient.wg.spotify.com/context-resolve/v1/" stringByAppendingString:uri]]);
    });
}

#pragma mark - Lyrics fetching for candidates

// `failed`: no lines, and the server did not say that the song has none.
// Main queue. The headers are read for each song: a long playlist outlasts the sign-in in them.
static void fetchSpotifyColorLyrics(NSString *trackID, void (^completion)(NSArray<SGKaraokeLine *> *lines, BOOL failed)) {
    SGSpclientHeaders(^(NSDictionary<NSString *, NSString *> *headers) {
        NSString *address = [NSString stringWithFormat:@"https://spclient.wg.spotify.com/color-lyrics/v2/track/%@?format=json&vocalRemoval=false&market=from_token", trackID];
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address]];
        req.timeoutInterval = 15;
        req.allHTTPHeaderFields = headers;
        [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
        [NSURLProtocol setProperty:@YES forKey:SGLyricsOwnRequestKey inRequest:req];
        [[NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *body, NSURLResponse *response, NSError *error) {
            NSArray<SGKaraokeLine *> *lines = SGKaraokeLinesFromBody(body);
            NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
            completion(lines, !lines.count && status != 200 && status != 404);
        }] resume];
    });
}

// The lines go to nobody but the batch: kept for the player (SGKaraokeKeepLines), each song of a playlist would have
// Musixmatch asked for its translations as well, one to six requests, and push the lines of songs played out.
static void fetchLyricsForTrack(NSString *trackID, void (^completion)(NSArray<SGKaraokeLine *> *lines, BOOL failed)) {
    NSArray *cached = SGKaraokeLinesForTrack(trackID);
    // While the sources are asked the kept ones can be the first that came, and others take their place.
    if (cached.count && !SGLyricsFetching(trackID)) {
        completion(cached, NO);
        return;
    }
    if (!SGLyricsEnabled()) {
        fetchSpotifyColorLyrics(trackID, completion);
        return;
    }
    SGLyricsFetchFilled(trackID, ^(SGLyricsResult *result) {
        NSArray<SGKaraokeLine *> *providerLines = result.karaokeLines;
        // The sources keep "no lyrics" only when each of them was asked and answered.
        BOOL sourcesFailed = !result && !SGLyricsKeptAnswer(trackID);
        if (providerLines.count && SGKaraokeLinesTiming(providerLines) != SGKaraokeTimingNone) {
            completion(providerLines, NO);
            return;
        }
        fetchSpotifyColorLyrics(trackID, ^(NSArray<SGKaraokeLine *> *spotifyLines, BOOL failed) {
            BOOL timed = spotifyLines.count && SGKaraokeLinesTiming(spotifyLines) != SGKaraokeTimingNone;
            NSArray<SGKaraokeLine *> *lines = timed || !providerLines.count ? spotifyLines : providerLines;
            completion(lines.count ? lines : nil, !lines.count && (failed || sourcesFailed));
        });
    });
}

// A playlist can hold thousands of songs, and each asks the sources and then Spotify with the account's token.
static const NSUInteger kLyricsAtOnce = 4;
// Songs named with one request. With the four still out, under the 64 names LyricsSources.m keeps.
static const NSUInteger kNamedAtOnce = 48;

// spotify.metadata.Track: its name, its artists, and an artist's name.
enum { kTrackName = 2, kTrackArtist = 4, kArtistName = 2 };

// Most sources search by name, and the player names only what it plays: without this each song waits 1.5 s for a name
// and then counts as one whose lyrics did not load. Main queue, `done` too, never before this returns.
static void nameSongs(NSArray<NSString *> *trackIDs, dispatch_block_t done) {
    if (!SGLyricsEnabled()) {
        dispatch_async(dispatch_get_main_queue(), done);
        return;
    }
    NSMutableArray<NSString *> *uris = [NSMutableArray arrayWithCapacity:trackIDs.count];
    for (NSString *trackID in trackIDs) [uris addObject:[@"spotify:track:" stringByAppendingString:trackID]];
    SGSpotifyMetadata(SGMetadataRequest(uris, @[@(SGMetadataTrack)]), ^(NSData *data, NSInteger status, NSError *error) {
        NSMutableDictionary<NSString *, NSArray<NSString *> *> *names = [NSMutableDictionary dictionary];
        if (status == 200) SGMetadataEach(data, ^(NSString *uri, uint64_t kind, NSArray<SGPBField *> *track) {
            NSString *title = SGPBText(SGPBFirst(track, kTrackName));
            NSString *artist = SGPBText(SGPBFirst(SGPBParse(SGPBFirst(track, kTrackArtist).payload), kArtistName));
            if (title.length && artist.length) names[uri] = @[title, artist];
        });
        if (names.count < uris.count) SGLog(@"batch translation: Spotify named %lu of %lu songs, status %ld", (unsigned long)names.count, (unsigned long)uris.count, (long)status);
        dispatch_async(dispatch_get_main_queue(), ^{
            for (NSString *uri in names) SGLyricsNoteTrackNames([uri componentsSeparatedByString:@":"].lastObject, names[uri][0], names[uri][1]);
            done();
        });
    });
}

static void filterCandidateSongs(NSArray<NSString *> *trackIDs, NSString *targetLang,
                                 void (^completion)(NSArray<SGBatchCandidateSong *> *candidates, NSUInteger savedCount, NSUInteger sameLangCount, NSUInteger failedCount)) {
    BOOL skipSaved = SGLyricsBatchSkipSaved();
    BOOL translateAny = SGHidden(SGKeyLyricsTranslateEverySong);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSMutableArray<SGBatchCandidateSong *> *candidates = [NSMutableArray array];
        __block NSUInteger savedCount = 0;
        __block NSUInteger sameLangCount = 0;
        __block NSUInteger failedCount = 0;
        // Kept lines and a source's come in on main, where a language recognizer over each song's lines would hold it.
        dispatch_queue_t checks = dispatch_queue_create("vitrine.batchtranslation.checks", DISPATCH_QUEUE_SERIAL);
        // The songs up to `named` have been asked their names.
        __block NSUInteger at = 0, out = 0, named = 0;
        __block BOOL naming = NO;
        __block void (^more)(void);   // main queue
        more = ^{
            while (!naming && out < kLyricsAtOnce && at < trackIDs.count) {
                NSString *trackID = trackIDs[at++];
                if (skipSaved && SGLyricsHasSavedTranslation(trackID, targetLang)) {
                    savedCount++;
                    continue;
                }
                if (at > named) {
                    at--;
                    NSArray<NSString *> *next = [trackIDs subarrayWithRange:NSMakeRange(at, MIN(kNamedAtOnce, trackIDs.count - at))];
                    named = at + next.count;
                    naming = YES;
                    nameSongs(next, ^{
                        naming = NO;
                        more();
                    });
                    break;
                }
                out++;
                fetchLyricsForTrack(trackID, ^(NSArray<SGKaraokeLine *> *lines, BOOL failed) { dispatch_async(checks, ^{
                    if (failed) failedCount++;
                    if (lines.count) {
                        BOOL hasActualWords = NO;
                        for (SGKaraokeLine *l in lines) {
                            NSString *t = SGKaraokeLineText(l);
                            if (t.length && ![t isEqualToString:@"♪"]) { hasActualWords = YES; break; }
                        }
                        if (hasActualWords) {
                            if (translateAny || SGKaraokeInAnotherLanguage(lines, targetLang)) {
                                SGBatchCandidateSong *song = [SGBatchCandidateSong new];
                                song.trackID = trackID;
                                song.trackURI = [@"spotify:track:" stringByAppendingString:trackID];
                                song.lines = lines;
                                song.texts = textsOfLines(lines);
                                [candidates addObject:song];
                            } else {
                                sameLangCount++;
                            }
                        }
                    }
                    dispatch_async(dispatch_get_main_queue(), ^{
                        out--;
                        more();
                    });
                }); });
            }
            if (out || naming) return;
            completion(candidates, savedCount, sameLangCount, failedCount);
            more = nil;   // last: it frees this block and what it captured
        };
        more();
    });
}

#pragma mark - Batch translation execution

// What a batch left out, nil for nothing. `why` stands in for the count of songs not translated, which the title has too.
static NSString *missedText(NSUInteger untranslated, NSString *why, NSUInteger partly, NSUInteger unloaded, BOOL cut) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (untranslated) [parts addObject:why ? SGL(why) : [NSString stringWithFormat:SGL(@"%lu not translated"), (unsigned long)untranslated]];
    if (partly) [parts addObject:[NSString stringWithFormat:SGL(@"%lu partly translated"), (unsigned long)partly]];
    if (unloaded) [parts addObject:[NSString stringWithFormat:SGL(@"lyrics of %lu did not load"), (unsigned long)unloaded]];
    if (cut) [parts addObject:SGL(@"some songs did not load")];
    if (!parts.count) return nil;
    NSString *text = [parts componentsJoinedByString:@", "];
    return [[text substringToIndex:1].uppercaseString stringByAppendingString:[text substringFromIndex:1]];
}

static void showBatchErrorAlert(NSString *error) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *title = SGL(SGLyricsErrorTitle(error));
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                       message:SGL(error) preferredStyle:UIAlertControllerStyleAlert];
        if ([error hasPrefix:@"Download "]) {
            [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
            UIAlertAction *open = [UIAlertAction actionWithTitle:SGL(@"Open Settings") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                [SGOnDeviceTranslation openTranslateSettings];
            }];
            [alert addAction:open];
            alert.preferredAction = open;
        } else {
            [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Dismiss") style:UIAlertActionStyleCancel handler:nil]];
            UIAlertAction *open = [UIAlertAction actionWithTitle:SGL(@"Open Settings") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                SGOpenModSettings(nil);
            }];
            [alert addAction:open];
            alert.preferredAction = open;
        }
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    });
}

void SGBatchTranslateURI(NSString *uri, SGBatchTranslationEngine engine, UIWindow *window) {
    window = normalAppWindow(window);
    if (sg_translating) {
        [SGAlbumQueueNotice showIn:window title:SGL(@"Already Translating") detail:SGL(@"Wait for this batch") symbol:@"exclamationmark.circle" persistent:NO];
        return;
    }
    sg_translating = YES;
    BOOL isAlbum = SGAlbumQueueIsAlbumURI(uri);
    NSString *translatingTitle = SGL(isAlbum ? @"Translating Album" : @"Translating Playlist");
    NSString *targetLang = SGLyricsTranslationTarget();

    [SGAlbumQueueNotice showIn:window title:translatingTitle detail:SGL(@"Resolving songs…") symbol:SGTranslateSymbol() persistent:YES];

    resolveTracks(uri, ^(NSArray<NSString *> *trackIDs, BOOL cut, NSString *resolveError) {
        if (resolveError || !trackIDs.count) {
            sg_translating = NO;
            [SGAlbumQueueNotice showIn:window title:SGL(isAlbum ? @"Could Not Load Album" : @"Could Not Load Playlist") detail:SGL(resolveError ?: @"No songs found") symbol:@"exclamationmark.circle" persistent:NO];
            return;
        }
        [SGAlbumQueueNotice showIn:window title:translatingTitle detail:SGL(@"Checking lyrics…") symbol:SGTranslateSymbol() persistent:YES];
        filterCandidateSongs(trackIDs, targetLang, ^(NSArray<SGBatchCandidateSong *> *candidates, NSUInteger savedCount, NSUInteger sameLangCount, NSUInteger unloaded) {
            if (!candidates.count) {
                sg_translating = NO;
                NSString *missed = missedText(0, nil, 0, unloaded, cut);
                if (missed) {
                    NSString *title = SGL(savedCount || sameLangCount ? @"Nothing New to Translate" : @"Could Not Load Lyrics");
                    [SGAlbumQueueNotice showIn:window title:title detail:missed symbol:@"exclamationmark.circle" persistent:NO];
                } else if (savedCount > 0 && sameLangCount == 0) {
                    NSString *detail = savedCount == 1 ? SGL(@"1 song saved") : [NSString stringWithFormat:SGL(@"%lu songs saved"), (unsigned long)savedCount];
                    [SGAlbumQueueNotice showIn:window title:SGL(@"Already Translated") detail:detail symbol:@"checkmark.circle" persistent:NO];
                } else if (sameLangCount > 0 && savedCount == 0) {
                    [SGAlbumQueueNotice showIn:window title:SGL(@"Already in Your Language") detail:nil symbol:@"checkmark.circle" persistent:NO];
                } else if (savedCount > 0) {
                    [SGAlbumQueueNotice showIn:window title:SGL(@"Already Translated") detail:nil symbol:@"checkmark.circle" persistent:NO];
                } else {
                    [SGAlbumQueueNotice showIn:window title:SGL(@"No Lyrics Found") detail:nil symbol:@"exclamationmark.circle" persistent:NO];
                }
                return;
            }
            NSUInteger total = candidates.count;
            __block NSUInteger completed = 0, partly = 0, unsaved = 0;
            // `stopped`: why the run ended before its last song; `why`: what the last song not translated said.
            void (^ended)(NSString *, NSString *) = ^(NSString *stopped, NSString *why) { SGLyricsWhenTranslationsSaved(^{
                sg_translating = NO;
                NSString *reason = stopped ?: why ?: unsaved ? @"Could not save the translations" : nil;
                if (!completed) {
                    [SGAlbumQueueNotice hideTitled:translatingTitle];
                    showBatchErrorAlert(reason ?: @"Could not translate songs");
                    return;
                }
                NSString *missed = missedText(total - completed, reason, partly, unloaded, cut);
                NSString *title = completed == total && !unloaded && !cut ? SGL(isAlbum ? @"Album Translated" : @"Playlist Translated")
                    : [NSString stringWithFormat:SGL(@"Translated %lu of %lu"), (unsigned long)completed, (unsigned long)(total + unloaded)];
                NSString *saved = completed == 1 ? SGL(@"1 song saved") : [NSString stringWithFormat:SGL(@"%lu songs saved"), (unsigned long)completed];
                [SGAlbumQueueNotice showIn:window title:title detail:missed ?: saved symbol:missed ? @"exclamationmark.circle" : @"checkmark.circle" persistent:NO];
                [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsTranslationsDidChangeNotification object:nil];
            }); };
            // Counted as it is asked for, and taken back if it does not reach the disk.
            BOOL (^save)(SGBatchCandidateSong *, SGTranslationSource *, BOOL) = ^BOOL(SGBatchCandidateSong *song, SGTranslationSource *source, BOOL part) {
                if (!SGLyricsSaveTranslation(song.trackID, targetLang, song.lines, source, ^(BOOL written) {
                    if (written) return;
                    completed--;
                    if (part) partly--;
                    unsaved++;
                })) return NO;
                completed++;
                if (part) partly++;
                return YES;
            };

            if (engine == SGBatchTranslationEngineAI) {
                NSUInteger batchSize = MIN(SGLyricsBatchRequestSize(), total);

                NSMutableArray<NSArray<SGBatchCandidateSong *> *> *chunks = [NSMutableArray array];
                for (NSUInteger i = 0; i < total; i += batchSize) {
                    NSUInteger len = MIN(batchSize, total - i);
                    [chunks addObject:[candidates subarrayWithRange:NSMakeRange(i, len)]];
                }

                NSMutableSet<NSString *> *savedTrackIDs = [NSMutableSet set];
                SGTranslationSource *source = SGAITranslatorSource();
                NSString *providerName = SGAITranslatorName() ?: @"AI";

                void (^saveSongTranslation)(SGBatchCandidateSong *, NSArray<NSString *> *) = ^(SGBatchCandidateSong *song, NSArray<NSString *> *trans) {
                    if (!song || trans.count != song.lines.count || [savedTrackIDs containsObject:song.trackID]) return;
                    for (NSUInteger idx = 0; idx < song.lines.count; idx++) {
                        SGKaraokeLine *line = song.lines[idx];
                        NSString *t = trans[idx];
                        if (t.length) {
                            line.translation = t;
                            line.translationMade = YES;
                        }
                    }
                    [savedTrackIDs addObject:song.trackID];
                    save(song, source, NO);
                };

                __block NSString *lastError = nil;
                __block BOOL lastEmpty = NO;
                __block void (^processChunk)(NSUInteger);
                processChunk = ^(NSUInteger chunkIndex) {
                    if (chunkIndex >= chunks.count) {
                        // One batch's error says how many of that batch's songs came, not of all: it stands only when none did.
                        ended(nil, completed ? nil : lastError);
                        processChunk = nil;   // last: it frees this block and what it captured
                        return;
                    }
                    NSArray<SGBatchCandidateSong *> *chunk = chunks[chunkIndex];
                    NSMutableDictionary<NSString *, NSArray<NSString *> *> *songsMap = [NSMutableDictionary dictionary];
                    NSMutableDictionary<NSString *, SGBatchCandidateSong *> *lookup = [NSMutableDictionary dictionary];
                    for (SGBatchCandidateSong *song in chunk) {
                        songsMap[song.trackURI] = song.texts;
                        lookup[song.trackURI] = song;
                        lookup[song.trackID] = song;
                    }
                    NSString *askDetail = completed > 0
                        ? [NSString stringWithFormat:SGL(@"%lu of %lu songs…"), (unsigned long)completed, (unsigned long)total]
                        : [NSString stringWithFormat:SGL(@"Asking %@…"), providerName];
                    [SGAlbumQueueNotice showIn:window title:translatingTitle detail:askDetail symbol:@"sparkles" persistent:YES];

                    SGLyricsTranslateBatchWithAI(songsMap, targetLang, ^(NSString *phase) {
                        if (!sg_translating) return;
                        if ([phase isEqualToString:@"Thinking…"]) {
                            NSString *thinkDetail = completed > 0
                                ? [NSString stringWithFormat:SGL(@"Thinking • %lu/%lu…"), (unsigned long)completed, (unsigned long)total]
                                : SGL(@"Thinking…");
                            [SGAlbumQueueNotice showIn:window title:translatingTitle detail:thinkDetail symbol:@"sparkles" persistent:YES];
                        } else if ([phase isEqualToString:@"Writing"]) {
                            NSString *writeDetail = [NSString stringWithFormat:SGL(@"%lu of %lu songs…"), (unsigned long)MIN(completed + 1, total), (unsigned long)total];
                            [SGAlbumQueueNotice showIn:window title:translatingTitle detail:writeDetail symbol:@"sparkles" persistent:YES];
                        }
                    }, ^(NSString *trackKey, NSArray<NSString *> *lines) {
                        if (!sg_translating) return;
                        SGBatchCandidateSong *song = lookup[trackKey];
                        if (!song) {
                            for (SGBatchCandidateSong *c in chunk) {
                                if ([c.trackURI caseInsensitiveCompare:trackKey] == NSOrderedSame ||
                                    [c.trackID caseInsensitiveCompare:trackKey] == NSOrderedSame) {
                                    song = c;
                                    break;
                                }
                            }
                        }
                        if (song && lines.count == song.lines.count && ![savedTrackIDs containsObject:song.trackID]) {
                            saveSongTranslation(song, lines);
                            NSString *progressDetail = [NSString stringWithFormat:SGL(@"%lu of %lu songs…"), (unsigned long)MIN(completed + 1, total), (unsigned long)total];
                            [SGAlbumQueueNotice showIn:window title:translatingTitle detail:progressDetail symbol:@"sparkles" persistent:YES];
                        }
                    }, ^(NSDictionary<NSString *, NSArray<NSString *> *> *results, NSString *error, BOOL everyBatch) {
                        if (results.count) {
                            for (SGBatchCandidateSong *song in chunk) {
                                NSArray<NSString *> *trans = results[song.trackURI] ?: results[song.trackID];
                                if (trans.count == song.lines.count) {
                                    saveSongTranslation(song, trans);
                                }
                            }
                        }
                        if (error) lastError = error;
                        // A key turned down or no connection ends the run, also with some of the batch's songs done. Some songs
                        // missing ends nothing. A batch with none at all can be its own songs' fault (a filter, a length
                        // limit), so the next one is still asked, but not a third: each is paid for.
                        if (everyBatch || (!results.count && lastEmpty)) {
                            ended(error ?: @"Could not read reply", nil);
                            processChunk = nil;
                            return;
                        }
                        lastEmpty = !results.count;
                        processChunk(chunkIndex + 1);
                    });
                };
                processChunk(0);
            } else {
                BOOL isAI = (engine == SGBatchTranslationEngineAppleIntelligence);
                // symbol: Apple Intelligence translates from iOS 26 on
                NSString *symbol = isAI ? @"apple.intelligence" : SGTranslateSymbol();
                NSString *by = isAI ? SGTranslatedByAppleIntelligence : SGTranslatedOnDevice;
                __block NSString *lastError = nil;
                __block void (^translateNext)(NSUInteger);
                translateNext = ^(NSUInteger idx) {
                    if (idx >= total) {
                        ended(nil, lastError);
                        translateNext = nil;   // last, as processChunk above
                        return;
                    }
                    SGBatchCandidateSong *song = candidates[idx];
                    [SGAlbumQueueNotice showIn:window title:translatingTitle detail:[NSString stringWithFormat:SGL(@"%lu of %lu songs…"), (unsigned long)(idx + 1), (unsigned long)total] symbol:symbol persistent:YES];
                    void (^onDone)(NSArray<NSString *> *, NSString *) = ^(NSArray<NSString *> *translations, NSString *err) {
                        // Apple Intelligence gives the lines it did translate together with a note on those it left.
                        if (translations.count == song.lines.count) {
                            for (NSUInteger lIdx = 0; lIdx < song.lines.count; lIdx++) {
                                NSString *t = translations[lIdx];
                                if (t.length) {
                                    song.lines[lIdx].translation = t;
                                    song.lines[lIdx].translationMade = YES;
                                }
                            }
                            // Every line can come back empty, with a note that says so.
                            if (!save(song, [SGTranslationSource by:by model:nil made:nil], err.length > 0) && err.length) lastError = err;
                        } else if (err.length) {
                            lastError = err;
                            if ([err hasPrefix:@"Download "] ||
                                [err containsString:@"needs iOS 26"] ||
                                [err containsString:@"does not work in this language"]) {
                                ended(err, nil);
                                translateNext = nil;
                                return;
                            }
                        }
                        translateNext(idx + 1);
                    };
                    if (isAI) {
                        [SGOnDeviceTranslation translateWithAppleIntelligence:song.texts to:targetLang song:SGLyricsSongName(song.trackID) progress:^(NSArray<NSString *> *soFar) {} done:onDone];
                    } else {
                        [SGOnDeviceTranslation translate:song.texts to:targetLang from:window done:onDone];
                    }
                };
                translateNext(0);
            }
        });
    });
}

#pragma mark - Menu & Row UI

@interface SGBatchTranslateRow : UIButton
@property (nonatomic, copy) NSString *uri;
@property (nonatomic, weak) UIViewController *menuController;
@property (nonatomic, weak) UIWindow *configuredWindow;   // the menu's window when its actions were made
@end

@implementation SGBatchTranslateRow {
    UILabel *_title;
    UIImageView *_icon;
    UIImageView *_chevron;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    _title = [UILabel new];
    _title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    _title.adjustsFontForContentSizeCategory = YES;
    _title.textColor = UIColor.whiteColor;

    _icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:SGTranslateSymbol()]];
    _icon.tintColor = [UIColor colorWithWhite:1 alpha:0.65];
    _icon.contentMode = UIViewContentModeScaleAspectFit;

    _chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.forward"]];
    _chevron.tintColor = [UIColor colorWithWhite:1 alpha:0.35];
    _chevron.contentMode = UIViewContentModeScaleAspectFit;

    for (UIView *v in @[_title, _icon, _chevron]) {
        v.userInteractionEnabled = NO;
        [self addSubview:v];
    }
    self.isAccessibilityElement = YES;
    self.showsMenuAsPrimaryAction = YES;
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat h = self.bounds.size.height, w = self.bounds.size.width;
    _icon.frame = CGRectMake(16, (h - 24) / 2, 24, 24);
    _chevron.frame = CGRectMake(MAX(0, w - 32), (h - 16) / 2, 16, 16);
    _title.frame = CGRectMake(56, 0, MAX(0, w - 96), h);
    if (self.effectiveUserInterfaceLayoutDirection != UIUserInterfaceLayoutDirectionRightToLeft) return;
    for (UIView *view in @[_icon, _chevron, _title]) {
        CGRect frame = view.frame;
        frame.origin.x = w - CGRectGetMaxX(frame);
        view.frame = frame;
    }
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.backgroundColor = [UIColor colorWithWhite:1 alpha:highlighted ? 0.08 : 0];
}

- (void)configureForURI:(NSString *)uri menuController:(UIViewController *)menu {
    _uri = [uri copy];
    _menuController = menu;
    _configuredWindow = menu.viewIfLoaded.window;
    BOOL isAlbum = SGAlbumQueueIsAlbumURI(uri);
    NSString *rowTitle = SGL(isAlbum ? @"Translate Album" : @"Translate Playlist");
    _title.text = rowTitle;
    self.accessibilityLabel = rowTitle;
    self.accessibilityIdentifier = @"spotifyglass.batchTranslate";

    UIWindow *window = normalAppWindow(menu.viewIfLoaded.window);

    NSString *targetLang = SGLyricsTranslationTarget();
    BOOL onDevice = SGFlag(SGKeyLyricsTranslateOnDevice, YES) && SGOnDeviceTranslation.translationAvailable;
    BOOL intelligence = SGFlag(SGKeyLyricsAppleIntelligence, YES) && [SGOnDeviceTranslation appleIntelligenceAvailable:targetLang];
    BOOL ai = SGAITranslatorReady();

    NSMutableArray<UIMenuElement *> *items = [NSMutableArray array];
    __weak UIViewController *weakMenu = menu;
    UIWindow *strongWindow = window;

    if (onDevice) {
        UIAction *action = [UIAction actionWithTitle:SGL(@"Translate on iPhone") image:[UIImage systemImageNamed:SGTranslateSymbol()] identifier:nil handler:^(UIAction *a) {
            [weakMenu dismissViewControllerAnimated:YES completion:nil];
            SGBatchTranslateURI(uri, SGBatchTranslationEngineOnDevice, strongWindow);
        }];
        action.subtitle = SGL(@"Apple's Translate, on this iPhone");
        [items addObject:action];
    }
    if (intelligence) {
        // symbol: Apple Intelligence translates from iOS 26 on
        UIAction *action = [UIAction actionWithTitle:SGL(@"Translate with Apple Intelligence") image:[UIImage systemImageNamed:@"apple.intelligence"] identifier:nil handler:^(UIAction *a) {
            [weakMenu dismissViewControllerAnimated:YES completion:nil];
            SGBatchTranslateURI(uri, SGBatchTranslationEngineAppleIntelligence, strongWindow);
        }];
        action.subtitle = SGL(@"On this iPhone");
        [items addObject:action];
    }
    if (ai) {
        NSString *title = [NSString stringWithFormat:SGL(@"Translate with %@"), SGAITranslatorName()];
        NSString *subtitle = [NSString stringWithFormat:SGL(@"Sends the lyrics to %@"), SGAITranslatorRecipient()];
        UIAction *action = [UIAction actionWithTitle:title image:[UIImage systemImageNamed:@"sparkles"] identifier:nil handler:^(UIAction *a) {
            [weakMenu dismissViewControllerAnimated:YES completion:nil];
            SGBatchTranslateURI(uri, SGBatchTranslationEngineAI, strongWindow);
        }];
        action.subtitle = subtitle;
        [items addObject:action];
    }
    if (!onDevice && !intelligence && !ai) {
        UIAction *action = [UIAction actionWithTitle:SGL(@"No Translator Configured") image:[UIImage systemImageNamed:@"exclamationmark.circle"] identifier:nil handler:^(UIAction *a) {}];
        action.attributes = UIMenuElementAttributesDisabled;
        action.subtitle = SGL(@"Add an API key in Vitrine settings > API keys");
        [items addObject:action];
    }
    self.menu = [UIMenu menuWithTitle:rowTitle image:[UIImage systemImageNamed:SGTranslateSymbol()] identifier:nil options:0 children:items];
    self.enabled = YES;
}
@end

static UITableView *tableInView(UIView *view, NSUInteger depth) {
    if ([view isKindOfClass:UITableView.class]) return (UITableView *)view;
    if (depth > 6) return nil;
    for (UIView *child in view.subviews) {
        UITableView *table = tableInView(child, depth + 1);
        if (table) return table;
    }
    return nil;
}

void SGBatchTranslationInstall(UIViewController *menu) {
    NSString *uri = objc_getAssociatedObject(menu, &kURIKey);
    if (!uri && !objc_getAssociatedObject(menu, &kSeenKey)) {
        objc_setAssociatedObject(menu, &kSeenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (CACurrentMediaTime() - sg_markedAt <= 1.5 && SGIsValidEntityURI(sg_pendingURI)) {
            uri = SGSanitizeEntityURI(sg_pendingURI);
        }
        sg_pendingURI = nil;
        if (!uri) {
            typedef UIView *(*RecentPageFn)(void);
            static RecentPageFn recentPage;
            static dispatch_once_t once;
            dispatch_once(&once, ^{ recentPage = (RecentPageFn)dlsym(RTLD_DEFAULT, "SGRPinnedMoreRecentPage"); });
            UIView *page = recentPage ? recentPage() : nil;
            if (page) uri = SGResolveEntityURIForView(page);
        }
        if (SGIsValidEntityURI(uri)) {
            uri = SGSanitizeEntityURI(uri);
            objc_setAssociatedObject(menu, &kURIKey, uri, OBJC_ASSOCIATION_COPY_NONATOMIC);
        }
    }
    if (!SGIsValidEntityURI(uri)) return;

    UITableView *table = tableInView(menu.viewIfLoaded, 0);
    if (!table) return;

    SGBatchTranslateRow *row = objc_getAssociatedObject(menu, &kRowKey);
    if (!row) {
        row = [[SGBatchTranslateRow alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(menu, &kRowKey, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // The menu lays out many times while it shows; its actions are made again only for another track, menu or
    // window, as the settings they read cannot change while the menu covers the app.
    if (![row.uri isEqualToString:uri] || row.menuController != menu || row.configuredWindow != menu.viewIfLoaded.window) {
        [row configureForURI:uri menuController:menu];
    }

    CGFloat rowHeight = MAX(56, [UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight + 24);
    CGFloat width = table.bounds.size.width;
    if (width <= 0) width = menu.viewIfLoaded.bounds.size.width;
    if (width <= 0) width = UIScreen.mainScreen.bounds.size.width;

    UIView *existingFooter = table.tableFooterView;
    if (existingFooter == row) {
        if (!CGSizeEqualToSize(row.bounds.size, CGSizeMake(width, rowHeight))) {
            [UIView performWithoutAnimation:^{
                row.frame = CGRectMake(0, 0, width, rowHeight);
                table.tableFooterView = row;
                [table invalidateIntrinsicContentSize];
                [table layoutIfNeeded];
            }];
        }
        return;
    }

    if (existingFooter && ![existingFooter isKindOfClass:UIControl.class] && [existingFooter.subviews containsObject:row]) {
        return;
    }
    if (existingFooter && existingFooter.bounds.size.height > 0) {
        NSArray<UIView *> *existingRows = [existingFooter isKindOfClass:UIControl.class] ? @[existingFooter] : [existingFooter.subviews copy];
        UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, existingFooter.bounds.size.height + rowHeight)];
        container.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        CGFloat y = 0;
        for (UIView *sub in existingRows) {
            if (sub == row) continue;
            sub.frame = CGRectMake(0, y, width, sub.bounds.size.height);
            y += sub.bounds.size.height;
            [container addSubview:sub];
        }
        row.frame = CGRectMake(0, y, width, rowHeight);
        y += rowHeight;
        [container addSubview:row];
        container.frame = CGRectMake(0, 0, width, y);
        [UIView performWithoutAnimation:^{
            table.tableFooterView = container;
            [table invalidateIntrinsicContentSize];
            [table layoutIfNeeded];
        }];
        return;
    }

    [UIView performWithoutAnimation:^{
        row.frame = CGRectMake(0, 0, width, rowHeight);
        table.tableFooterView = row;
        [table invalidateIntrinsicContentSize];
        [table layoutIfNeeded];
    }];
}

%hook _TtC24ContextMenu_InternalImpl25ContextMenuViewController
- (void)viewWillAppear:(BOOL)animated {
    SGBatchTranslationInstall((UIViewController *)self);
    %orig;
}
- (void)viewDidLayoutSubviews {
    %orig;
    SGBatchTranslationInstall((UIViewController *)self);
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtC24ContextMenu_InternalImpl25ContextMenuViewController"]);
}
