#import <CoreText/CoreText.h>
#import "SGLyricsPiPFrame.h"
#import "Shared/Lyrics/KaraokeLines.h"
#import "Shared/LockScreenLyrics/SGLyricsClip.h"

const CGFloat SGLyricsPiPTextScales[3] = {0.85, 1, 1.25};

// The line's font as a share of the window's width, about 15 pt in the smallest window an iPhone gives (155 pt wide),
// and what is around it as shares of that font. A line too tall for the window is set smaller, down to kSmallest.
static const CGFloat kFont = 0.1, kSmall = 0.72, kLeading = 1.16, kGap = 0.42, kUnderGap = 0.16, kSmallest = 0.6;
static const CGFloat kMargin = 0.055;
static const NSUInteger kMainLines = 4, kSideLines = 2;
// White over the backdrop for what is not being sung and the texts under the line; higher under Increase Contrast.
static const CGFloat kDim = 0.5, kUnder = 0.78, kDimContrast = 0.75, kUnderContrast = 0.95;
// Over the lock screen's backdrop, which only has to carry full white.
static const CGFloat kCoverShade = 0.35;
static NSString *const kNote = @"♪";

CGSize SGLyricsPiPSize(SGLyricsPiPShape shape, CGFloat width) {
    CGFloat ratio = shape == SGLyricsPiPSquare ? 1 : shape == SGLyricsPiPSlim ? 8.0 / 3 : 16.0 / 9;
    return CGSizeMake(round(width / 2) * 2, round(width / ratio / 2) * 2);
}

@implementation SGLyricsPiPScene
@end

SGLyricsPiPScene *SGLyricsPiPSceneFor(NSArray<SGKaraokeLine *> *lines, NSInteger index, BOOL resting, NSDictionary *look, SGLyricsPiPTexts texts) {
    BOOL japanese = texts.romanised && SGLyricsLooksJapanese(lines);
    SGKaraokeLine *(^latin)(SGKaraokeLine *) = ^(SGKaraokeLine *line) { return texts.romanised ? SGLyricsRomanisedLine(line, japanese) : nil; };
    NSString *(^neighbor)(NSInteger) = ^NSString *(NSInteger at) {
        if (at < 0 || at >= (NSInteger)lines.count) return nil;
        SGKaraokeLine *line = lines[(NSUInteger)at];
        return SGKaraokeLineText(texts.replace ? latin(line) ?: line : line);
    };
    SGLyricsPiPScene *scene = [SGLyricsPiPScene new];
    scene.next = neighbor(index + 1);
    if (index < 0 || resting) {
        scene.main = kNote;
        scene.resting = YES;
        scene.right = index + 1 < (NSInteger)lines.count && SGKaraokeAlignsRight(lines[(NSUInteger)(index + 1)]);
        return scene;
    }
    SGKaraokeLine *line = lines[(NSUInteger)index], *spelled = latin(line);
    scene.previous = neighbor(index - 1);
    scene.right = SGKaraokeAlignsRight(line);
    SGKaraokeLine *sung = texts.replace && spelled ? spelled : line;
    SGKaraokeLine *spoken = [look[@"pronunciation"] boolValue] ? line.pronunciation : nil;
    if (!spoken && !texts.replace) spoken = spelled;
    NSString *translation = [look[@"translation"] boolValue] ? line.translation : nil;

    // The first text of the lyrics page's order that this line has is the large one. One that reads the same as a text
    // already there is left out.
    NSMutableArray<NSString *> *under = [NSMutableArray array];
    NSMutableSet<NSString *> *read = [NSMutableSet set];
    for (NSNumber *text in look[@"order"]) {
        SGKaraokeLine *worded = text.integerValue == SGKaraokeTextLyrics ? sung : text.integerValue == SGKaraokeTextPronunciation ? spoken : nil;
        NSString *shown = worded ? SGKaraokeLineText(worded) : text.integerValue == SGKaraokeTextTranslation ? translation : nil;
        NSString *bare = shown.length ? SGLyricsBareText(shown) : nil;
        if (!bare || [read containsObject:bare]) continue;
        [read addObject:bare];
        if (scene.main) {
            [under addObject:shown];
            continue;
        }
        scene.main = shown;
        if (worded && (line.timing == SGKaraokeTimingWords || texts.estimates)) scene.words = worded.words;
    }
    scene.under = under;
    return scene;
}

CGImageRef SGLyricsPiPBackdrop(CGImageRef cover, CGSize size, SGLyricsPiPBackground background) {
    CGImageRef backdrop = background == SGLyricsPiPBlack ? NULL
        : SGLyricsClipBackdrop(cover, size, background == SGLyricsPiPColor ? SGLyricsClipPoster : SGLyricsClipStill);
    if (background == SGLyricsPiPColor) return backdrop;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, (size_t)size.width, (size_t)size.height, 8, 0, space,
                                                 kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    CGRect bounds = {CGPointZero, size};
    if (backdrop) CGContextDrawImage(context, bounds, backdrop);
    CGContextSetRGBFillColor(context, 0, 0, 0, backdrop ? kCoverShade : 1);
    CGContextFillRect(context, bounds);
    CGImageRelease(backdrop);
    CGImageRef shaded = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return shaded;
}

#pragma mark - the frame

// A text broken into lines of a column, drawn in the context's own fill color.
@interface SGLyricsPiPBlock : NSObject {
@public
    NSArray *_lines;       // CTLine
    CGFloat _font, _height;
    BOOL _broken;          // a word cut in two, or a text cut short
}
@end
@implementation SGLyricsPiPBlock
@end

static SGLyricsPiPBlock *blockOf(NSString *text, CGFloat fontSize, CGFloat width, NSUInteger most) {
    if (!text.length) return nil;
    CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontEmphasizedSystem, fontSize, NULL);
    NSDictionary *attributes = @{(id)kCTFontAttributeName: (__bridge id)font, (id)kCTForegroundColorFromContextAttributeName: @YES};
    CFRelease(font);
    NSAttributedString *string = [[NSAttributedString alloc] initWithString:text attributes:attributes];
    CTTypesetterRef setter = CTTypesetterCreateWithAttributedString((__bridge CFAttributedStringRef)string);
    SGLyricsPiPBlock *block = [SGLyricsPiPBlock new];
    NSMutableArray *lines = [NSMutableArray array];
    NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    for (NSUInteger start = 0; start < text.length;) {
        NSUInteger count = (NSUInteger)CTTypesetterSuggestLineBreak(setter, (CFIndex)start, width), end = start + count;
        BOOL last = lines.count + 1 == most;
        if (end < text.length && last) {
            block->_broken = YES;
            CTLineRef rest = CTTypesetterCreateLine(setter, CFRangeMake((CFIndex)start, 0));
            CTLineRef dots = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)[[NSAttributedString alloc] initWithString:@"…" attributes:attributes]);
            CTLineRef cut = CTLineCreateTruncatedLine(rest, width, kCTLineTruncationEnd, dots);
            if (cut) [lines addObject:CFBridgingRelease(cut)];
            CFRelease(rest);
            CFRelease(dots);
            break;
        }
        if (end < text.length && ![spaces characterIsMember:[text characterAtIndex:end - 1]] && ![spaces characterIsMember:[text characterAtIndex:end]]
            && !SGKaraokeUnspacedScript([text substringWithRange:NSMakeRange(end - 1, 2)])) block->_broken = YES;
        [lines addObject:CFBridgingRelease(CTTypesetterCreateLine(setter, CFRangeMake((CFIndex)start, (CFIndex)count)))];
        start = end;
    }
    CFRelease(setter);
    block->_lines = lines;
    block->_font = fontSize;
    block->_height = lines.count * fontSize * kLeading;
    return block;
}

@implementation SGLyricsPiPFrame {
    NSMutableData *_still;       // the picture without its lit words
    size_t _row;
    NSArray<NSValue *> *_ranges; // each word's place in the line's text
    SGLyricsPiPBlock *_main;
    CGFloat _top;                // the line's top edge, from the picture's bottom
    BOOL _right;
}

static CGContextRef contextOver(void *pixels, CGSize size, size_t bytesPerRow) CF_RETURNS_RETAINED {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(pixels, (size_t)size.width, (size_t)size.height, 8, bytesPerRow, space,
                                                 kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    return context;
}

- (instancetype)initWithScene:(SGLyricsPiPScene *)scene size:(CGSize)size textScale:(CGFloat)scale contrast:(BOOL)contrast backdrop:(CGImageRef)backdrop {
    if (!(self = [super init])) return nil;
    _size = size;
    _row = (size_t)size.width * 4;
    _still = [NSMutableData dataWithLength:_row * (size_t)size.height];
    _words = scene.words;
    _right = scene.right;
    NSMutableArray<NSValue *> *ranges = [NSMutableArray array];
    NSUInteger at = 0;
    for (SGKaraokeWord *word in _words) {
        if (at && !word.joined) at++;   // the space SGKaraokeLineText puts there
        [ranges addObject:[NSValue valueWithRange:NSMakeRange(at, word.text.length)]];
        at += word.text.length;
    }
    _ranges = ranges;

    CGFloat margin = size.width * kMargin, column = size.width - 2 * margin, room = size.height - 2 * margin;
    CGFloat font = size.width * kFont * scale, small = font * kSmall;
    NSMutableArray<SGLyricsPiPBlock *> *under = [NSMutableArray array];
    __block CGFloat height = 0;
    for (CGFloat share = 1; share > kSmallest - 0.01; share -= 0.1) {
        _main = blockOf(scene.main, font * share, column, kMainLines);
        [under removeAllObjects];
        height = _main->_height;
        BOOL broken = _main->_broken;
        for (NSString *text in scene.under) {
            SGLyricsPiPBlock *block = blockOf(text, small * share, column, kSideLines);
            if (!block) continue;
            [under addObject:block];
            height += block->_height + font * kUnderGap;
            broken |= block->_broken;
        }
        if (height <= room && !broken) break;
    }
    // At the smallest size, the last of the small texts go first.
    while (height > room && under.count) {
        height -= under.lastObject->_height + font * kUnderGap;
        [under removeLastObject];
    }
    // The line coming is worth more than the one gone by, so it gets what room is left first.
    SGLyricsPiPBlock *(^side)(NSString *) = ^SGLyricsPiPBlock *(NSString *text) {
        for (NSUInteger most = kSideLines; most > 0; most--) {
            SGLyricsPiPBlock *block = blockOf(text, small, column, most);
            if (block && height + block->_height + font * kGap <= room) return block;
        }
        return nil;
    };
    SGLyricsPiPBlock *next = side(scene.next);
    if (next) height += next->_height + font * kGap;
    SGLyricsPiPBlock *previous = side(scene.previous);
    if (previous) height += previous->_height + font * kGap;

    CGContextRef context = contextOver(_still.mutableBytes, size, _row);
    if (backdrop) CGContextDrawImage(context, (CGRect){CGPointZero, size}, backdrop);
    CGFloat dim = contrast ? kDimContrast : kDim, y = (size.height + height) / 2;
    if (previous) {
        [self draw:previous top:y alpha:dim in:context];
        y -= previous->_height + font * kGap;
    }
    _top = y;
    [self draw:_main top:y alpha:_words || scene.resting ? dim : 1 in:context];
    y -= _main->_height;
    for (SGLyricsPiPBlock *block in under) {
        y -= font * kUnderGap;
        [self draw:block top:y alpha:contrast ? kUnderContrast : kUnder in:context];
        y -= block->_height;
    }
    if (next) [self draw:next top:y - font * kGap alpha:dim in:context];
    CGContextRelease(context);
    return self;
}

- (CGPoint)originOf:(NSUInteger)index in:(SGLyricsPiPBlock *)block top:(CGFloat)top {
    CTLineRef line = (__bridge CTLineRef)block->_lines[index];
    CGFloat margin = _size.width * kMargin;
    CGFloat width = CTLineGetTypographicBounds(line, NULL, NULL, NULL) - CTLineGetTrailingWhitespaceWidth(line);
    // The baseline as far down its line as the system font's ascent, with the leading shared above and below.
    return CGPointMake(_right ? _size.width - margin - width : margin, top - block->_font * (kLeading * index + 0.93));
}

- (void)draw:(SGLyricsPiPBlock *)block top:(CGFloat)top alpha:(CGFloat)alpha in:(CGContextRef)context {
    CGContextSetRGBFillColor(context, 1, 1, 1, alpha);
    for (NSUInteger i = 0; i < block->_lines.count; i++) {
        CGPoint origin = [self originOf:i in:block top:top];
        CGContextSetTextPosition(context, origin.x, origin.y);
        CTLineDraw((__bridge CTLineRef)block->_lines[i], context);
    }
}

- (void)drawAt:(NSInteger)ms smooth:(BOOL)smooth into:(void *)pixels bytesPerRow:(size_t)bytesPerRow {
    for (size_t y = 0; y < (size_t)_size.height; y++) memcpy((uint8_t *)pixels + y * bytesPerRow, (const uint8_t *)_still.bytes + y * _row, _row);
    if (!_words) return;
    CGContextRef context = contextOver(pixels, _size, bytesPerRow);
    CGContextSetRGBFillColor(context, 1, 1, 1, 1);
    for (NSUInteger i = 0; i < _main->_lines.count; i++) {
        CTLineRef line = (__bridge CTLineRef)_main->_lines[i];
        CFRange whole = CTLineGetStringRange(line);
        CGPoint origin = [self originOf:i in:_main top:_top];
        NSMutableData *lit = [NSMutableData data];
        for (NSUInteger w = 0; w < _words.count; w++) {
            SGKaraokeWord *word = _words[w];
            NSRange range = NSIntersectionRange(_ranges[w].rangeValue, NSMakeRange((NSUInteger)whole.location, (NSUInteger)whole.length));
            if (ms < word.start || !range.length) continue;
            CGFloat sung = smooth && word.end > word.start ? MIN((ms - word.start) / (CGFloat)(word.end - word.start), 1) : 1;
            CGFloat from = CTLineGetOffsetForStringIndex(line, (CFIndex)range.location, NULL);
            CGFloat to = CTLineGetOffsetForStringIndex(line, (CFIndex)NSMaxRange(range), NULL);
            // `to` is left of `from` in text written right to left, which fills from the right.
            CGFloat edge = from + (to - from) * sung;
            CGRect rect = CGRectMake(origin.x + MIN(from, edge), origin.y - _main->_font * 0.4, fabs(edge - from), _main->_font * 1.6);
            [lit appendBytes:&rect length:sizeof rect];
        }
        if (!lit.length) continue;
        CGContextSaveGState(context);
        CGContextClipToRects(context, lit.bytes, lit.length / sizeof(CGRect));
        CGContextSetTextPosition(context, origin.x, origin.y);
        CTLineDraw(line, context);
        CGContextRestoreGState(context);
    }
    CGContextRelease(context);
}

@end

#pragma mark - when

NSInteger SGLyricsPiPMsToDraw(NSInteger line, NSArray<SGKaraokeWord *> *words, NSInteger ms, NSInteger step) {
    NSInteger wait = line;
    for (SGKaraokeWord *word in words) {
        NSInteger change = ms < word.start ? word.start - ms : step > 0 && ms < word.end ? MIN(step, word.end - ms) : -1;
        if (change > 0 && (wait < 0 || change < wait)) wait = change;
    }
    return wait;
}

NSInteger SGLyricsPiPSkipTarget(NSArray<SGKaraokeLine *> *lines, NSInteger ms, NSInteger delta, NSInteger duration) {
    NSInteger target = MAX(ms + delta, 0), start = -1;
    if (duration > 0) target = MIN(target, duration);
    for (SGKaraokeLine *line in lines) if (line.start <= target && line.start > start) start = line.start;
    // Forward, a line already begun is no place to go; back, before the first line is the song's start.
    if (delta > 0) return start > ms ? start : target;
    return start >= 0 ? start : lines ? 0 : target;
}
