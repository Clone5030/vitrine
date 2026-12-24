#import <os/lock.h>
#import <stdarg.h>
#import <stdio.h>
#import <sys/time.h>
#import <time.h>
#import "Core/SGLog.h"
#import "Core/SGLRU.h"
#import "Headers/SPTPlayer.h"
#import "Shared/AdBlock/Protobuf.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/PodcastChapters.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"

NSNotificationName const SGPodcastChaptersDidLoadNotification = @"SGPodcastChaptersDidLoadNotification";

static const NSUInteger kCachedEpisodes = 100;
static const NSUInteger kRequestTries = 2;
static const NSTimeInterval kRetryAfter = 3;
static const NSTimeInterval kFailedCooldown = 10.0;

// extended_metadata.proto & extension_kind.proto
static const uint64_t kExtensionPodcastSegments = 4;
static const uint64_t kExtensionEpisodeV4 = 12;
static const uint64_t kExtensionPodcastHtmlDescription = 13;
static const uint64_t kExtensionDisplaySegments = 38;

static const uint32_t kReplyArrays = 2;
static const uint32_t kArrayHeader = 1;
static const uint32_t kArrayStatus = 1;
static const uint32_t kArrayKind = 2;
static const uint32_t kArrayData = 3;
static const uint32_t kDataHeader = 1;
static const uint32_t kDataStatus = 1;
static const uint32_t kDataURI = 2;
static const uint32_t kDataAny = 3;
static const uint32_t kAnyType = 1;
static const uint32_t kAnyValue = 2;

static NSString *const kDisplaySegmentsSuffix = @"spotify.displaysegments.v1.DisplaySegmentsExtension";
static NSString *const kPodcastSegmentsSuffix = @"spotify.podcast_segments.PodcastSegments";
static NSString *const kEpisodeV4Suffix = @"spotify.metadata.Episode";
static NSString *const kPodcastHtmlDescSuffix = @"spotify.podcast.extensions.PodcastHtmlDescription";

@implementation SGPodcastChapter
@end

static const NSUInteger kTraceLimit = 120;
static os_unfair_lock sg_traceLock = OS_UNFAIR_LOCK_INIT;
static NSMutableArray<NSString *> *sg_traceLines;

// Lock-free POSIX timestamp (thread-safe across NSURLSession and main queue; avoids shared NSDateFormatter).
static NSString *traceTimestamp(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    struct tm tmBuf;
    localtime_r(&tv.tv_sec, &tmBuf);
    char buf[16];
    snprintf(buf, sizeof(buf), "%02d:%02d:%02d.%03d",
             tmBuf.tm_hour, tmBuf.tm_min, tmBuf.tm_sec, (int)(tv.tv_usec / 1000));
    return [NSString stringWithUTF8String:buf];
}

void SGPodcastChapterTrace(NSString *format, ...) {
    if (!format) return;
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    SGLog(@"%@", msg);
    NSString *entry = [NSString stringWithFormat:@"%@ %@", traceTimestamp(), msg];
    os_unfair_lock_lock(&sg_traceLock);
    if (!sg_traceLines) sg_traceLines = [NSMutableArray arrayWithCapacity:kTraceLimit];
    [sg_traceLines addObject:entry];
    if (sg_traceLines.count > kTraceLimit) [sg_traceLines removeObjectAtIndex:0];
    os_unfair_lock_unlock(&sg_traceLock);
}

static NSString *hexPrefix(NSData *data, NSUInteger maxBytes) {
    if (!data.length) return @"empty";
    const uint8_t *bytes = data.bytes;
    NSUInteger n = MIN(data.length, maxBytes);
    NSMutableString *out = [NSMutableString stringWithCapacity:n * 2];
    for (NSUInteger i = 0; i < n; i++) [out appendFormat:@"%02x", bytes[i]];
    return out;
}

static SGPBField *firstOf(NSArray<SGPBField *> *fields, uint32_t number, uint8_t wire) {
    for (SGPBField *field in fields) {
        if (field.number == number && field.wire == wire) return field;
    }
    return nil;
}

static NSArray<SGPBField *> *allOf(NSArray<SGPBField *> *fields, uint32_t number, uint8_t wire) {
    NSMutableArray<SGPBField *> *found = nil;
    for (SGPBField *field in fields) {
        if (field.number == number && field.wire == wire) {
            if (!found) found = [NSMutableArray array];
            [found addObject:field];
        }
    }
    return found ?: @[];
}

static NSArray<SGPBField *> *messageIn(NSArray<SGPBField *> *fields, uint32_t number) {
    SGPBField *field = firstOf(fields, number, 2);
    return field ? SGPBParse(field.payload) : nil;
}

static NSInteger int32Varint(SGPBField *field, BOOL *present) {
    if (!field) {
        if (present) *present = NO;
        return 0;
    }
    if (present) *present = YES;
    return (NSInteger)(int32_t)field.varint;
}

static NSInteger sint32Varint(SGPBField *field) {
    if (!field) return 0;
    uint32_t n = (uint32_t)field.varint;
    uint32_t mask = 0u - (n & 1u);
    return (NSInteger)(int32_t)((n >> 1) ^ mask);
}

static NSArray<SGPodcastChapter *> *finalizeChapters(NSMutableArray<SGPodcastChapter *> *chapters, NSInteger episodeDurationMs) {
    if (!chapters.count) return @[];
    [chapters sortUsingComparator:^NSComparisonResult(SGPodcastChapter *a, SGPodcastChapter *b) {
        if (a.startMs < b.startMs) return NSOrderedAscending;
        if (a.startMs > b.startMs) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    NSMutableArray<SGPodcastChapter *> *valid = [NSMutableArray arrayWithCapacity:chapters.count];
    for (NSUInteger i = 0; i < chapters.count; i++) {
        SGPodcastChapter *ch = chapters[i];
        if (i + 1 < chapters.count && chapters[i + 1].startMs > ch.startMs) {
            if (ch.endMs <= ch.startMs || ch.endMs > chapters[i + 1].startMs) {
                ch.endMs = chapters[i + 1].startMs;
            }
        } else if (ch.endMs <= ch.startMs && i + 1 == chapters.count) {
            if (episodeDurationMs > ch.startMs) ch.endMs = episodeDurationMs;
            else {
                ch.endMs = 0; // open-ended final chapter; resolved against state.duration
                [valid addObject:ch];
                continue;
            }
        }
        if (ch.endMs > ch.startMs) [valid addObject:ch];
    }
    // A single segment spanning the entire episode is indistinguishable from End of Episode
    // (or is a placeholder wrapper on a chapterless podcast); never show End of Chapter for it.
    if (valid.count == 1) {
        SGPodcastChapter *only = valid.firstObject;
        BOOL startsAtBeginning = only.startMs <= 1000;
        BOOL endsAtEpisodeEnd = only.endMs <= 0 || (episodeDurationMs > 0 && labs(only.endMs - episodeDurationMs) <= 2000);
        if (startsAtBeginning && endsAtEpisodeEnd) return @[];
    }
    return valid;
}

static NSArray<SGPodcastChapter *> *parseDisplaySegments(NSArray<SGPBField *> *fields, NSInteger epDurMs) {
    if (!fields) return @[];
    SGPBField *deco = SGPBFirst(fields, 5);
    BOOL hasChaptersDecoration = deco && (deco.wire != 0 || deco.varint != 0);
    NSMutableArray<SGPodcastChapter *> *explicitChapters = nil;
    NSMutableArray<SGPodcastChapter *> *fallbackChapters = nil;
    NSInteger cursorMs = 0;

    // Single pass over segments: collect explicit type=3 chapters and (only when decorated) type=0/1 candidates.
    for (SGPBField *segField in fields) {
        if (segField.number != 2 || segField.wire != 2) continue;
        NSArray<SGPBField *> *seg = SGPBParse(segField.payload);
        if (!seg) continue;
        uint64_t type = firstOf(seg, 2, 0).varint;
        BOOL hasDur = NO, hasStart = NO, hasStop = NO;
        NSInteger durMs = MAX((NSInteger)0, int32Varint(firstOf(seg, 3, 0), &hasDur));
        NSInteger rawStart = int32Varint(firstOf(seg, 4, 0), &hasStart);
        NSInteger rawStop = int32Varint(firstOf(seg, 5, 0), &hasStop);
        NSInteger startMs = (hasStart && rawStart >= 0) ? rawStart : cursorMs;
        NSInteger endMs = (hasStop && rawStop > startMs) ? rawStop : (hasDur && durMs > 0 ? startMs + durMs : 0);
        cursorMs = (endMs > startMs) ? endMs : (cursorMs + durMs);

        BOOL isExplicit = (type == 3);
        BOOL isCandidate = !isExplicit && !explicitChapters && hasChaptersDecoration && (type == 0 || type == 1);
        if (!isExplicit && !isCandidate) continue;

        NSString *title = SGPBText(firstOf(seg, 6, 2)) ?: @"";
        if (isCandidate && !title.length && !SGPBText(firstOf(seg, 10, 2)).length) continue;

        SGPodcastChapter *ch = [SGPodcastChapter new];
        ch.title = title;
        ch.startMs = MAX((NSInteger)0, startMs);
        ch.endMs = MAX((NSInteger)0, endMs);
        if (isExplicit) {
            if (!explicitChapters) explicitChapters = [NSMutableArray array];
            [explicitChapters addObject:ch];
            fallbackChapters = nil;
        } else {
            if (!fallbackChapters) fallbackChapters = [NSMutableArray array];
            [fallbackChapters addObject:ch];
        }
    }
    NSMutableArray<SGPodcastChapter *> *chosen = explicitChapters ?: fallbackChapters;
    return chosen.count ? finalizeChapters(chosen, epDurMs) : @[];
}

static NSArray<SGPodcastChapter *> *parsePodcastSegments(NSArray<SGPBField *> *fields, NSInteger epDurMs) {
    if (!fields) return @[];
    NSMutableArray<SGPodcastChapter *> *chapters = nil;
    NSInteger cursorMs = 0;
    for (SGPBField *segField in fields) {
        if (segField.number != 2 || segField.wire != 2) continue;
        NSArray<SGPBField *> *seg = SGPBParse(segField.payload);
        if (!seg) continue;
        uint64_t type = firstOf(seg, 5, 0).varint;
        BOOL hasStart = NO, hasStop = NO, hasDur = NO;
        NSInteger rawStart = int32Varint(firstOf(seg, 2, 0), &hasStart);
        NSInteger rawStop = int32Varint(firstOf(seg, 3, 0), &hasStop);
        NSInteger durMs = MAX((NSInteger)0, int32Varint(firstOf(seg, 4, 0), &hasDur));
        NSInteger startMs = (hasStart && rawStart >= 0) ? rawStart : cursorMs;
        NSInteger endMs = (hasStop && rawStop > startMs) ? rawStop : (hasDur && durMs > 0 ? startMs + durMs : 0);
        cursorMs = (endMs > startMs) ? endMs : (cursorMs + durMs);

        if (type != 4) continue; // SegmentType.PODCAST_CHAPTER
        SGPodcastChapter *ch = [SGPodcastChapter new];
        ch.title = SGPBText(firstOf(seg, 6, 2)) ?: @"";
        ch.startMs = MAX((NSInteger)0, startMs);
        ch.endMs = MAX((NSInteger)0, endMs);
        if (!chapters) chapters = [NSMutableArray array];
        [chapters addObject:ch];
    }
    return chapters.count ? finalizeChapters(chapters, epDurMs) : @[];
}

static NSString *decodeHTMLEntities(NSString *input) {
    if (!input.length || [input rangeOfString:@"&"].location == NSNotFound) return input;
    static NSRegularExpression *entityRe;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        entityRe = [NSRegularExpression regularExpressionWithPattern:@"&(amp|lt|gt|quot|apos|nbsp|#x[0-9a-fA-F]+|#[0-9]+);"
                                                             options:0 error:nil];
    });
    if (!entityRe) return input;
    NSMutableString *out = [input mutableCopy];
    NSArray<NSTextCheckingResult *> *matches = [entityRe matchesInString:out options:0 range:NSMakeRange(0, out.length)];
    for (NSTextCheckingResult *match in [matches reverseObjectEnumerator]) {
        NSString *token = [out substringWithRange:[match rangeAtIndex:1]];
        NSString *replacement = nil;
        if ([token isEqualToString:@"amp"]) replacement = @"&";
        else if ([token isEqualToString:@"lt"]) replacement = @"<";
        else if ([token isEqualToString:@"gt"]) replacement = @">";
        else if ([token isEqualToString:@"quot"]) replacement = @"\"";
        else if ([token isEqualToString:@"apos"]) replacement = @"'";
        else if ([token isEqualToString:@"nbsp"]) replacement = @" ";
        else if ([token hasPrefix:@"#"]) {
            BOOL isHex = [token hasPrefix:@"#x"] || [token hasPrefix:@"#X"];
            unsigned long cp = strtoul(token.UTF8String + (isHex ? 2 : 1), NULL, isHex ? 16 : 10);
            if (cp > 0 && cp <= 0x10FFFF && !(cp >= 0xD800 && cp <= 0xDFFF)) {
                UTF32Char ch = (UTF32Char)cp;
                replacement = [[NSString alloc] initWithBytes:&ch length:sizeof(ch) encoding:NSUTF32LittleEndianStringEncoding];
            }
        }
        if (replacement) [out replaceCharactersInRange:match.range withString:replacement];
    }
    return out;
}

static NSArray<NSString *> *plainLinesFromDescription(NSString *raw) {
    if (!raw.length) return @[];
    NSString *normalized = raw;
    if ([normalized rangeOfString:@"\r"].location != NSNotFound) {
        normalized = [[normalized stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]
                                  stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    }
    if ([normalized rangeOfString:@"<"].location != NSNotFound) {
        static NSRegularExpression *blockTagRe;
        static NSRegularExpression *anyTagRe;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            blockTagRe = [NSRegularExpression regularExpressionWithPattern:@"</?(?:p|div|li|tr|br|h[1-6]|blockquote)\\b[^>]*>"
                                                                   options:NSRegularExpressionCaseInsensitive error:nil];
            anyTagRe = [NSRegularExpression regularExpressionWithPattern:@"<[^>]+>" options:0 error:nil];
        });
        if (blockTagRe) {
            normalized = [blockTagRe stringByReplacingMatchesInString:normalized options:0
                                                                range:NSMakeRange(0, normalized.length) withTemplate:@"\n"];
        }
        if (anyTagRe) {
            normalized = [anyTagRe stringByReplacingMatchesInString:normalized options:0
                                                              range:NSMakeRange(0, normalized.length) withTemplate:@""];
        }
    }
    normalized = decodeHTMLEntities(normalized);
    return [normalized componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
}

// Allocation-free parser for MM:SS (up to 3-digit minutes) and HHH:MM:SS timestamps.
static NSInteger parseTimestampRangeMs(NSString *line, NSRange range) {
    NSInteger values[3] = {0, 0, 0};
    NSUInteger part = 0, digits = 0;
    NSUInteger end = NSMaxRange(range);
    for (NSUInteger i = range.location; i < end; i++) {
        unichar c = [line characterAtIndex:i];
        if (c == ':') {
            if (digits == 0 || part >= 2) return -1;
            part++;
            digits = 0;
        } else if (c >= '0' && c <= '9') {
            values[part] = values[part] * 10 + (c - '0');
            digits++;
        } else {
            return -1;
        }
    }
    if (digits == 0) return -1;
    if (part == 1) {
        if (values[1] >= 60) return -1;
        return (values[0] * 60 + values[1]) * 1000;
    }
    if (part == 2) {
        if (values[1] >= 60 || values[2] >= 60) return -1;
        return (values[0] * 3600 + values[1] * 60 + values[2]) * 1000;
    }
    return -1;
}

static NSString *cleanChapterTitle(NSString *raw) {
    if (!raw.length) return nil;
    NSString *clean = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!clean.length) return nil;
    BOOL needsCollapse = ([clean rangeOfString:@"  "].location != NSNotFound)
        || ([clean rangeOfString:@"\t"].location != NSNotFound)
        || ([clean rangeOfString:@"\n"].location != NSNotFound);
    if (needsCollapse) {
        static NSRegularExpression *wsRe;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            wsRe = [NSRegularExpression regularExpressionWithPattern:@"\\s+" options:0 error:nil];
        });
        if (wsRe) {
            clean = [wsRe stringByReplacingMatchesInString:clean options:0 range:NSMakeRange(0, clean.length) withTemplate:@" "];
        }
    }
    if ([clean rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location == NSNotFound) return nil;
    const NSUInteger kMaxTitle = 120;
    if (clean.length > kMaxTitle) {
        NSRange cut = [clean rangeOfComposedCharacterSequenceAtIndex:kMaxTitle - 1];
        NSUInteger end = cut.location ?: MIN(clean.length, kMaxTitle);
        clean = [[clean substringToIndex:end] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    }
    return clean.length ? clean : nil;
}

NSArray<SGPodcastChapter *> *SGPodcastChaptersInDescription(NSString *text, NSInteger episodeDurationMs) {
    if (!text.length || [text rangeOfString:@":"].location == NSNotFound) return @[];
    static NSRegularExpression *lineRe;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        lineRe = [NSRegularExpression regularExpressionWithPattern:
                  @"^(?:[-*•·—–]\\s*)?(?:\\[(\\d{1,3}:\\d{2}(?::\\d{2})?)\\]|\\((\\d{1,3}:\\d{2}(?::\\d{2})?)\\)|(\\d{1,3}:\\d{2}(?::\\d{2})?))(?=$|[\\s\\-–—:|·•])[\\s\\-–—:|·•]*(.+)$"
                                                         options:0 error:nil];
    });
    if (!lineRe) return @[];

    NSMutableArray<SGPodcastChapter *> *chapters = nil;
    for (NSString *rawLine in plainLinesFromDescription(text)) {
        if ([rawLine rangeOfString:@":"].location == NSNotFound) continue;
        NSString *line = [rawLine stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (line.length < 5) continue;
        NSTextCheckingResult *match = [lineRe firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
        if (!match) continue;
        NSRange stampRange = [match rangeAtIndex:1];
        if (stampRange.location == NSNotFound) stampRange = [match rangeAtIndex:2];
        if (stampRange.location == NSNotFound) stampRange = [match rangeAtIndex:3];
        if (stampRange.location == NSNotFound) continue;

        NSInteger startMs = parseTimestampRangeMs(line, stampRange);
        if (startMs < 0) continue;
        if (episodeDurationMs > 0 && startMs >= episodeDurationMs) continue;
        // Skip out-of-order creator typos (e.g. "03:45" placed after "06:52") instead of dropping or scrambling the list.
        if (chapters.count && startMs <= chapters.lastObject.startMs) continue;

        NSString *title = cleanChapterTitle([line substringWithRange:[match rangeAtIndex:4]]);
        if (!title.length) continue;

        SGPodcastChapter *ch = [SGPodcastChapter new];
        ch.title = title;
        ch.startMs = startMs;
        if (!chapters) chapters = [NSMutableArray array];
        [chapters addObject:ch];
    }
    if (chapters.count < 3) return @[];
    return finalizeChapters(chapters, episodeDurationMs);
}

static NSArray<SGPodcastChapter *> *tryDescriptionChapters(NSString *text, NSString *label, NSInteger epDurMs,
                                                           NSString *episodeURI, NSMutableArray<NSString *> *diag) {
    if (!text.length) return nil;
    NSArray<SGPodcastChapter *> *found = SGPodcastChaptersInDescription(text, epDurMs);
    if (found.count) {
        SGPodcastChapterTrace(@"chapters: %@ from %@ (%lu chapters, %luc)",
                              episodeURI, label, (unsigned long)found.count, (unsigned long)text.length);
        return found;
    }
    [diag addObject:[NSString stringWithFormat:@"%@=%luc(ts=0)", label, (unsigned long)text.length]];
    return nil;
}

NSData *SGPodcastChaptersRequest(NSString *episodeURI) {
    return SGMetadataRequest(@[episodeURI ?: @""], @[
        @(kExtensionDisplaySegments),
        @(kExtensionPodcastSegments),
        @(kExtensionEpisodeV4),
        @(kExtensionPodcastHtmlDescription),
    ]);
}

static NSString *describeFieldsCompact(NSArray<SGPBField *> *fields, NSUInteger limit) {
    NSMutableArray<NSString *> *tags = [NSMutableArray array];
    NSUInteger count = 0;
    for (SGPBField *f in fields ?: @[]) {
        if (count++ >= limit) {
            [tags addObject:@"…"];
            break;
        }
        if (f.wire == 0) [tags addObject:[NSString stringWithFormat:@"%u:v=%llu", f.number, f.varint]];
        else [tags addObject:[NSString stringWithFormat:@"%u:w%u(%lu)", f.number, f.wire, (unsigned long)f.payload.length]];
    }
    return [tags componentsJoinedByString:@","];
}

static NSString *describeSegmentsShape(NSArray<SGPBField *> *fields) {
    NSString *top = describeFieldsCompact(fields, 8);
    NSArray<SGPBField *> *raw = allOf(fields, 2, 2);
    if (!raw.count) return [NSString stringWithFormat:@"0 segs top=[%@]", top];
    NSArray<SGPBField *> *first = SGPBParse(raw.firstObject.payload);
    return [NSString stringWithFormat:@"%lu segs top=[%@] first=[%@]",
            (unsigned long)raw.count, top, describeFieldsCompact(first, 12)];
}

static BOOL typeURLMatches(NSString *typeURL, NSString *suffix) {
    if (!typeURL.length) return NO;
    return [typeURL isEqualToString:suffix] || [typeURL hasSuffix:[@"/" stringByAppendingString:suffix]];
}

NSArray<SGPodcastChapter *> *SGPodcastChaptersInReply(NSData *reply, NSString *episodeURI, BOOL *answered) {
    if (answered) *answered = NO;
    NSArray<SGPBField *> *root = SGPBParse(reply);
    if (!root) {
        SGPodcastChapterTrace(@"chapters: %@ bad protobuf (%luB, %@)", episodeURI, (unsigned long)reply.length, hexPrefix(reply, 16));
        return nil;
    }

    NSArray<SGPBField *> *arrays = allOf(root, kReplyArrays, 2);
    NSArray<SGPodcastChapter *> *displayChapters = nil;
    NSArray<SGPodcastChapter *> *podcastChapters = nil;
    NSData *ep4Payload = nil;
    NSData *htmlDescPayload = nil;
    NSInteger displayDurMs = 0, podcastDurMs = 0;
    BOOL anyAnswered = NO;
    BOOL sawError = NO;
    NSMutableArray<NSString *> *diag = [NSMutableArray array];

    for (SGPBField *arrayField in arrays) {
        NSArray<SGPBField *> *array = SGPBParse(arrayField.payload);
        if (!array) continue;
        NSArray<SGPBField *> *arrayHeader = messageIn(array, kArrayHeader);
        SGPBField *arrayStatusField = firstOf(arrayHeader, kArrayStatus, 0);
        uint64_t arrayKind = firstOf(array, kArrayKind, 0).varint;
        BOOL isPrimary = (arrayKind == kExtensionDisplaySegments || arrayKind == kExtensionPodcastSegments);
        BOOL isFallback = (arrayKind == kExtensionEpisodeV4 || arrayKind == kExtensionPodcastHtmlDescription);
        if (!isPrimary && !isFallback && arrayKind != 0) continue;
        if (arrayStatusField && arrayStatusField.varint != 0 && arrayStatusField.varint != 200) {
            if (isPrimary) sawError = YES;
            [diag addObject:[NSString stringWithFormat:@"k%llu:arrStatus=%llu", arrayKind, arrayStatusField.varint]];
            continue;
        }

        for (SGPBField *dataField in array) {
            if (dataField.number != kArrayData || dataField.wire != 2) continue;
            NSArray<SGPBField *> *data = SGPBParse(dataField.payload);
            if (!data) continue;
            NSString *uri = SGPBText(firstOf(data, kDataURI, 2));
            if (episodeURI.length && uri.length && ![uri isEqualToString:episodeURI]) {
                [diag addObject:[NSString stringWithFormat:@"k%llu:uriMismatch=%@", arrayKind, uri]];
                continue;
            }

            NSArray<SGPBField *> *dataHeader = messageIn(data, kDataHeader);
            uint64_t dataStatus = firstOf(dataHeader, kDataStatus, 0).varint;
            if (dataStatus == 204 || dataStatus == 404) {
                if (isPrimary) anyAnswered = YES;
                [diag addObject:[NSString stringWithFormat:@"k%llu:status=%llu", arrayKind, dataStatus]];
                continue;
            }
            if (dataStatus != 0 && dataStatus != 200) {
                if (isPrimary) sawError = YES;
                [diag addObject:[NSString stringWithFormat:@"k%llu:status=%llu", arrayKind, dataStatus]];
                continue;
            }

            NSArray<SGPBField *> *any = messageIn(data, kDataAny);
            if (!any) {
                if (isPrimary && dataStatus == 200) anyAnswered = YES;
                [diag addObject:[NSString stringWithFormat:@"k%llu:status=%llu(noAny)", arrayKind, dataStatus]];
                continue;
            }
            NSString *typeURL = SGPBText(firstOf(any, kAnyType, 2));
            SGPBField *value = firstOf(any, kAnyValue, 2);
            if (!value.payload.length) {
                if (typeURLMatches(typeURL, kDisplaySegmentsSuffix) || typeURLMatches(typeURL, kPodcastSegmentsSuffix)) {
                    anyAnswered = YES;
                }
                continue;
            }
            if (typeURLMatches(typeURL, kDisplaySegmentsSuffix)) {
                NSArray<SGPBField *> *inner = SGPBParse(value.payload);
                if (!inner) continue;
                anyAnswered = YES;
                displayDurMs = MAX((NSInteger)0, int32Varint(firstOf(inner, 3, 0), NULL));
                displayChapters = parseDisplaySegments(inner, displayDurMs);
                if (!displayChapters.count) {
                    [diag addObject:[NSString stringWithFormat:@"display:%@", describeSegmentsShape(inner)]];
                }
            } else if (typeURLMatches(typeURL, kPodcastSegmentsSuffix)) {
                NSArray<SGPBField *> *inner = SGPBParse(value.payload);
                if (!inner) continue;
                anyAnswered = YES;
                podcastDurMs = MAX((NSInteger)0, int32Varint(firstOf(inner, 7, 0), NULL));
                podcastChapters = parsePodcastSegments(inner, podcastDurMs);
                if (!podcastChapters.count) {
                    [diag addObject:[NSString stringWithFormat:@"podcast:%@", describeSegmentsShape(inner)]];
                }
            } else if (arrayKind == kExtensionEpisodeV4 || typeURLMatches(typeURL, kEpisodeV4Suffix)) {
                // Defer decoding large Episode payloads until primary segment extensions come back empty.
                ep4Payload = value.payload;
            } else if (arrayKind == kExtensionPodcastHtmlDescription || typeURLMatches(typeURL, kPodcastHtmlDescSuffix)) {
                htmlDescPayload = value.payload;
            } else {
                [diag addObject:[NSString stringWithFormat:@"k%llu:type=%@", arrayKind, typeURL ?: @"(nil)"]];
            }
        }
    }

    if (displayChapters.count) {
        if (answered) *answered = YES;
        return displayChapters;
    }
    if (podcastChapters.count) {
        if (answered) *answered = YES;
        return podcastChapters;
    }

    NSInteger episodeV4DurMs = 0;
    NSString *episodeDescription = nil;
    if (ep4Payload) {
        NSArray<SGPBField *> *ep4 = SGPBParse(ep4Payload);
        if (ep4) {
            episodeV4DurMs = MAX((NSInteger)0, sint32Varint(firstOf(ep4, 7, 0)));
            episodeDescription = SGPBText(firstOf(ep4, 64, 2));
            if (!episodeDescription.length) [diag addObject:@"ep4=0c"];
        }
    }
    NSInteger epDurMs = displayDurMs > 0 ? displayDurMs : (podcastDurMs > 0 ? podcastDurMs : episodeV4DurMs);
    NSArray<SGPodcastChapter *> *fromDesc = tryDescriptionChapters(episodeDescription, @"ep4", epDurMs, episodeURI, diag);
    if (!fromDesc.count && htmlDescPayload) {
        NSArray<SGPBField *> *htmlMsg = SGPBParse(htmlDescPayload);
        NSString *episodeHtmlDescription = htmlMsg ? SGPBText(firstOf(htmlMsg, 2, 2)) : nil;
        if (!episodeHtmlDescription.length) [diag addObject:@"html=0c"];
        else fromDesc = tryDescriptionChapters(episodeHtmlDescription, @"html", epDurMs, episodeURI, diag);
    }
    if (fromDesc.count) {
        if (answered) *answered = YES;
        return fromDesc;
    }

    if (!anyAnswered || sawError) {
        if (answered) *answered = NO;
        SGPodcastChapterTrace(@"chapters: %@ unanswered (%luB, %lu arr, %@)",
                              episodeURI, (unsigned long)reply.length, (unsigned long)arrays.count,
                              diag.count ? [diag componentsJoinedByString:@"; "] : [NSString stringWithFormat:@"root=[%@]", describeFieldsCompact(root, 6)]);
        return nil;
    }
    if (answered) *answered = YES;
    SGPodcastChapterTrace(@"chapters: %@ parsed 0 (%luB, %@)",
                          episodeURI, (unsigned long)reply.length,
                          diag.count ? [diag componentsJoinedByString:@"; "] : @"no diag");
    return @[];
}

static SGLRU<NSString *, NSArray<SGPodcastChapter *> *> *chaptersCache(void) {
    static SGLRU<NSString *, NSArray<SGPodcastChapter *> *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[SGLRU alloc] initWithLimit:kCachedEpisodes];
        cache.spare = ^BOOL(NSString *key, NSArray<SGPodcastChapter *> *obj) {
            return [key isEqualToString:SGURIString(SGPlayerState().track.URI)];
        };
    });
    return cache;
}

static NSMutableSet<NSString *> *inFlightURIs(void) {
    static NSMutableSet<NSString *> *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        set = [NSMutableSet set];
    });
    return set;
}

static NSMutableDictionary<NSString *, NSDate *> *failedUntilMap(void) {
    static NSMutableDictionary<NSString *, NSDate *> *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = [NSMutableDictionary dictionary];
    });
    return map;
}

static BOOL isCoolingDown(NSMutableDictionary<NSString *, NSDate *> *map, NSString *episodeURI) {
    NSDate *until = map[episodeURI];
    if (!until) return NO;
    if (until.timeIntervalSinceNow > 0) return YES;
    [map removeObjectForKey:episodeURI];
    return NO;
}

static void finishFetchOnMain(NSString *episodeURI, NSArray<SGPodcastChapter *> *chapters, BOOL cacheResult) {
    [inFlightURIs() removeObject:episodeURI];
    if (cacheResult && chapters) {
        chaptersCache()[episodeURI] = chapters;
        [failedUntilMap() removeObjectForKey:episodeURI];
    } else if (!cacheResult) {
        failedUntilMap()[episodeURI] = [NSDate dateWithTimeIntervalSinceNow:kFailedCooldown];
    }
    [NSNotificationCenter.defaultCenter postNotificationName:SGPodcastChaptersDidLoadNotification
                                                      object:episodeURI
                                                    userInfo:cacheResult ? nil : @{@"failed": @YES}];
}

static BOOL isOfflineError(NSError *error) {
    if (![error.domain isEqualToString:NSURLErrorDomain]) return NO;
    return error.code == NSURLErrorNotConnectedToInternet
        || error.code == NSURLErrorNetworkConnectionLost
        || error.code == NSURLErrorTimedOut;
}

static void askSpotify(NSString *episodeURI, NSUInteger triesLeft) {
    SGPodcastChapterTrace(@"chapters: requesting %@ (tries=%lu)", episodeURI, (unsigned long)triesLeft);
    SGSpotifyMetadata(SGPodcastChaptersRequest(episodeURI), ^(NSData *data, NSInteger status, NSError *error) {
        BOOL answered = NO;
        NSArray<SGPodcastChapter *> *chapters = (status == 200 && !error && data.length)
            ? SGPodcastChaptersInReply(data, episodeURI, &answered)
            : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (answered) {
                SGPodcastChapterTrace(@"chapters: %@ reply %ld (%luB) -> %lu chapters", episodeURI, (long)status, (unsigned long)data.length, (unsigned long)chapters.count);
                finishFetchOnMain(episodeURI, chapters ?: @[], YES);
                return;
            }
            if (triesLeft > 1 && !isOfflineError(error) && (status == 0 || status >= 500 || status == 401 || status == 429)) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRetryAfter * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    askSpotify(episodeURI, triesLeft - 1);
                });
                return;
            }
            SGPodcastChapterTrace(@"chapters: %@ unavailable (status %ld, %luB, %@)", episodeURI, (long)status, (unsigned long)data.length, SGErrorCode(error));
            finishFetchOnMain(episodeURI, nil, NO);
        });
    });
}

NSArray<SGPodcastChapter *> *SGPodcastChaptersForURI(NSString *episodeURI) {
    if (![episodeURI isKindOfClass:NSString.class] || ![episodeURI hasPrefix:@"spotify:episode:"]) return nil;
    return chaptersCache()[episodeURI];
}

BOOL SGPodcastChaptersFailedForURI(NSString *episodeURI) {
    if (![episodeURI isKindOfClass:NSString.class] || ![episodeURI hasPrefix:@"spotify:episode:"]) return NO;
    return isCoolingDown(failedUntilMap(), episodeURI);
}

void SGPodcastChaptersPrefetch(NSString *episodeURI) {
    if (![episodeURI isKindOfClass:NSString.class] || ![episodeURI hasPrefix:@"spotify:episode:"]) return;
    void (^runOnMain)(void) = ^{
        if (chaptersCache()[episodeURI]) return;
        if (isCoolingDown(failedUntilMap(), episodeURI)) return;
        if ([inFlightURIs() containsObject:episodeURI]) return;
        [inFlightURIs() addObject:episodeURI];
        askSpotify(episodeURI, kRequestTries);
    };
    if (NSThread.isMainThread) runOnMain();
    else dispatch_async(dispatch_get_main_queue(), runOnMain);
}

static NSInteger metadataIntMs(NSDictionary *metadata, NSString *key) {
    id value = metadata[key];
    if (!value) return -1;
    if ([value isKindOfClass:NSNumber.class] || [value isKindOfClass:NSString.class]) {
        return [value integerValue];
    }
    return -1;
}

SGPodcastChapter *SGPodcastChapterAt(SPTPlayerState *state, NSInteger positionMs) {
    SPTPlayerTrack *track = state.track;
    NSString *uri = SGURIString(track.URI);
    if (![uri hasPrefix:@"spotify:episode:"]) return nil;

    double duration = [state respondsToSelector:@selector(duration)] ? state.duration : 0;
    NSInteger durationMs = duration > 0 ? llround(duration * 1000.0) : 0;
    NSArray<SGPodcastChapter *> *cached = SGPodcastChaptersForURI(uri);
    if (cached != nil) {
        if (!cached.count) return nil;
        if (cached.count == 1 && durationMs > 0) {
            SGPodcastChapter *only = cached.firstObject;
            if (only.startMs <= 1000 && (only.endMs <= 0 || labs(only.endMs - durationMs) <= 2000)) {
                return nil;
            }
        }
        SGPodcastChapter *(^resolve)(SGPodcastChapter *) = ^SGPodcastChapter *(SGPodcastChapter *ch) {
            if (durationMs > ch.startMs && (ch.endMs <= 0 || ch.endMs > durationMs)) {
                SGPodcastChapter *copy = [SGPodcastChapter new];
                copy.title = ch.title;
                copy.startMs = ch.startMs;
                copy.endMs = durationMs;
                return copy;
            }
            return ch;
        };
        if (positionMs < 0 || positionMs < cached.firstObject.startMs) return resolve(cached.firstObject);
        // cached is sorted ascending by startMs (guaranteed by finalizeChapters).
        NSUInteger lo = 0, hi = cached.count;
        while (lo < hi) {
            NSUInteger mid = lo + (hi - lo) / 2;
            if (cached[mid].startMs <= positionMs) lo = mid + 1;
            else hi = mid;
        }
        if (lo == 0) return resolve(cached.firstObject);
        SGPodcastChapter *ch = cached[lo - 1];
        NSInteger endMs = ch.endMs > 0 ? ch.endMs : durationMs;
        BOOL isLast = (lo == cached.count);
        if (endMs <= 0 || positionMs < endMs || (isLast && positionMs == endMs)) return resolve(ch);
        return nil;
    }

    NSDictionary *metadata = [track respondsToSelector:@selector(metadata)] ? track.metadata : nil;
    if ([metadata isKindOfClass:NSDictionary.class]) {
        NSInteger startMs = metadataIntMs(metadata, @"chapter.start_position_in_milliseconds");
        NSInteger endMs = metadataIntMs(metadata, @"chapter.end_position_in_milliseconds");
        if (startMs >= 0 && endMs > startMs) {
            if (durationMs > startMs && endMs > durationMs) endMs = durationMs;
            BOOL spansWholeEpisode = startMs <= 1000 && durationMs > 0 && labs(endMs - durationMs) <= 2000;
            if (!spansWholeEpisode && (positionMs < 0 || (positionMs >= startMs && positionMs <= endMs))) {
                SGPodcastChapter *ch = [SGPodcastChapter new];
                id title = metadata[@"chapter.title"];
                ch.title = [title isKindOfClass:NSString.class] ? title : @"";
                ch.startMs = startMs;
                ch.endMs = endMs;
                return ch;
            }
        }
    }
    return nil;
}

NSString *SGPodcastChaptersDiagnosticsText(void) {
    // The report is written off the main thread; the player's state and the chapters are the main thread's.
    if (!NSThread.isMainThread) {
        __block NSString *text;
        dispatch_sync(dispatch_get_main_queue(), ^{ text = SGPodcastChaptersDiagnosticsText(); });
        return text;
    }
    NSMutableString *out = [NSMutableString string];
    SPTPlayerState *state = SGPlayerState();
    NSString *uri = SGURIString(state.track.URI);
    BOOL isEpisode = [uri hasPrefix:@"spotify:episode:"];
    NSInteger posMs = SGKaraokePositionMs();
    double duration = [state respondsToSelector:@selector(duration)] ? state.duration : 0;
    SPTSleepTimer *native = [state respondsToSelector:@selector(sleepTimer)] ? state.sleepTimer : nil;
    NSInteger nativeType = [native respondsToSelector:@selector(type)] ? native.type : -1;
    NSArray<SGPodcastChapter *> *cached = isEpisode ? SGPodcastChaptersForURI(uri) : nil;
    SGPodcastChapter *cur = isEpisode ? SGPodcastChapterAt(state, posMs) : nil;

    // A local file's address is its artist, album and title.
    [out appendFormat:@"track=%@ isEpisode=%d dur=%.1fs posMs=%ld paused=%d nativeTimer=%ld\n",
     isEpisode ? uri : uri ? @"(not an episode)" : @"(nil)", isEpisode, duration, (long)posMs, state.isPaused, (long)nativeType];
    [out appendFormat:@"cached=%@ currentChapter=%@\n",
     cached ? [NSString stringWithFormat:@"%lu", (unsigned long)cached.count] : @"nil",
     cur ? [NSString stringWithFormat:@"[%ld..%ld]", (long)cur.startMs, (long)cur.endMs] : @"nil"];

    NSDictionary *meta = [state.track respondsToSelector:@selector(metadata)] ? state.track.metadata : nil;
    if ([meta isKindOfClass:NSDictionary.class]) {
        NSMutableArray<NSString *> *keys = [NSMutableArray array];
        for (id key in meta.allKeys) {
            if (![key isKindOfClass:NSString.class]) continue;
            NSString *k = key;
            if ([k containsString:@"chapter"] || [k containsString:@"segment"] || [k containsString:@"creator_timestamp"]) {
                id v = meta[k];
                if ([v isKindOfClass:NSNumber.class] || ([v isKindOfClass:NSString.class] && [k containsString:@"position"])) {
                    [keys addObject:[NSString stringWithFormat:@"%@=%@", k, v]];
                } else {
                    [keys addObject:k];
                }
            }
        }
        [keys sortUsingSelector:@selector(compare:)];
        [out appendFormat:@"metadataKeys=[%@]\n", [keys componentsJoinedByString:@", "]];
    }
    [out appendFormat:@"optionsSheetClass=%@\n", NSClassFromString(@"_TtC30PlaybackControl_SleepTimerImpl21OptionsViewController") ? @"found" : @"MISSING"];

    os_unfair_lock_lock(&sg_traceLock);
    NSArray<NSString *> *lines = [sg_traceLines copy];
    os_unfair_lock_unlock(&sg_traceLock);
    if (lines.count) {
        [out appendString:[lines componentsJoinedByString:@"\n"]];
        [out appendString:@"\n"];
    } else {
        [out appendString:@"(no chapter/sleep-timer events recorded this launch)\n"];
    }
    return out;
}
