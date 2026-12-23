// The Picture in Picture window's lyrics drawn by the tweak's own SGLyricsPiPFrame.m: what each scene shows, when the
// next picture is due, where the skip buttons land, how far the sweep has come in the pixels, and what a picture costs
// to draw. Each scene is kept as a PNG in build/ to look at. Exits 1 on any failure. The lines are made up.
#import <time.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Shared/Lyrics/KaraokeLines.h"
#import "Shared/LyricsPiP/SGLyricsPiPFrame.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("  %s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

// KaraokeLines.m's, copied so its views and all they build on stay out of this build.
BOOL SGKaraokeReadsRightToLeft(NSString *text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (c >= 0x0590 && c < 0x0900) return YES;
        if ([NSCharacterSet.letterCharacterSet characterIsMember:c]) return NO;
    }
    return NO;
}
BOOL SGKaraokeAlignsRight(SGKaraokeLine *line) {
    return (line.align == SGKaraokeAlignTrailing) != SGKaraokeReadsRightToLeft(SGKaraokeLineText(line));
}

// `text` sung evenly from `start` to `end`, a word at a time.
static SGKaraokeLine *sung(NSString *text, NSInteger start, NSInteger end) {
    NSArray<NSString *> *parts = [text componentsSeparatedByString:@" "];
    NSMutableArray<SGKaraokeWord *> *words = [NSMutableArray array];
    for (NSUInteger i = 0; i < parts.count; i++) {
        SGKaraokeWord *word = [SGKaraokeWord new];
        word.text = parts[i];
        word.start = start + (end - start) * (NSInteger)i / (NSInteger)parts.count;
        word.end = start + (end - start) * (NSInteger)(i + 1) / (NSInteger)parts.count;
        [words addObject:word];
    }
    SGKaraokeLine *line = [SGKaraokeLine new];
    line.words = words;
    line.start = start;
    line.end = end;
    return line;
}

static NSInteger toDraw(NSArray<SGKaraokeLine *> *lines, NSArray<SGKaraokeWord *> *words, NSInteger ms, NSInteger step) {
    return SGLyricsPiPMsToDraw(SGKaraokeMsToChange(lines, ms, -1), words, ms, step);
}

static CGImageRef coverAt(NSString *path) CF_RETURNS_RETAINED {
    if (path) {
        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
        CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
        if (source) CFRelease(source);
        return image;
    }
    // Mostly white with some color: the hardest one for white words.
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, 600, 600, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGContextSetRGBFillColor(context, 1, 1, 1, 1);
    CGContextFillRect(context, CGRectMake(0, 0, 600, 600));
    CGContextSetRGBFillColor(context, 0.9, 0.35, 0.2, 1);
    CGContextFillEllipseInRect(context, CGRectMake(20, 40, 360, 360));
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return image;
}

static CGImageRef sg_cover;

typedef struct { double white; double brightest, background; } Measure;

// Draws a scene, keeps it as build/<name>.png, and says how much of it is full white and how bright its corner is.
static Measure draw(NSString *name, SGLyricsPiPScene *scene, NSInteger ms, SGLyricsPiPShape shape, SGLyricsPiPBackground background, CGFloat scale) {
    CGSize size = SGLyricsPiPSize(shape, 720);
    CGImageRef backdrop = SGLyricsPiPBackdrop(sg_cover, size, background);
    SGLyricsPiPFrame *frame = [[SGLyricsPiPFrame alloc] initWithScene:scene size:size textScale:scale contrast:NO backdrop:backdrop];
    size_t row = (size_t)size.width * 4 + 64;   // padded, as a pixel buffer's rows are
    NSMutableData *pixels = [NSMutableData dataWithLength:row * (size_t)size.height];
    [frame drawAt:ms smooth:YES into:pixels.mutableBytes bytesPerRow:row];
    CGImageRelease(backdrop);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, (size_t)size.width, (size_t)size.height, 8, row, space,
                                                 kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    NSURL *file = [NSURL fileURLWithPath:[NSString stringWithFormat:@"build/%@.png", name]];
    CGImageDestinationRef out = CGImageDestinationCreateWithURL((__bridge CFURLRef)file, (__bridge CFStringRef)UTTypePNG.identifier, 1, NULL);
    CGImageDestinationAddImage(out, image, NULL);
    CGImageDestinationFinalize(out);
    CFRelease(out);
    CGImageRelease(image);
    Measure measure = {0};
    const uint8_t *bytes = pixels.bytes;
    for (size_t y = 0; y < (size_t)size.height; y++) for (size_t x = 0; x < (size_t)size.width; x++) {
        const uint8_t *p = bytes + y * row + x * 4;
        if (MIN(p[0], MIN(p[1], p[2])) > 250) measure.white++;
    }
    for (size_t x = 0; x < (size_t)size.width; x++) {   // the top row, which no words reach
        const uint8_t *p = bytes + x * 4;
        double light = 0.2126 * pow(p[2] / 255.0, 2.2) + 0.7152 * pow(p[1] / 255.0, 2.2) + 0.0722 * pow(p[0] / 255.0, 2.2);
        measure.background = MAX(measure.background, light);
    }
    return measure;
}

// This thread's own time, in ms: what else the Mac does is not in it.
static double cpu(void) { return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) / 1e6; }

int main(int argc, const char **argv) {
    @autoreleasepool {
        sg_cover = coverAt(argc > 1 ? @(argv[1]) : nil);
        NSArray<SGKaraokeLine *> *lines = @[
            sung(@"Paper lanterns by the station", 4000, 6000),
            sung(@"All the windows learn my name", 6500, 9500),
            sung(@"And I keep a little summer in the pocket of my winter coat again", 10000, 15000),
            sung(@"قمر فوق البحر", 30000, 33000),
            sung(@"雨の駅で待つ", 34000, 37000),
            sung(@"Answer me", 38000, 39000),
        ];
        lines[1].translation = @"Todas las ventanas aprenden mi nombre";
        lines[1].pronunciation = sung(@"ol dha windoz lurn mai neim", 6500, 9500);
        lines[5].align = SGKaraokeAlignTrailing;
        NSDictionary *plain = @{@"order": @[@0, @1, @2], @"pronunciation": @NO, @"translation": @NO};
        NSDictionary *both = @{@"order": @[@0, @1, @2], @"pronunciation": @YES, @"translation": @YES};
        NSDictionary *translationFirst = @{@"order": @[@2, @0, @1], @"pronunciation": @NO, @"translation": @YES};
        SGLyricsPiPTexts none = {0};

        printf("scenes\n");
        SGLyricsPiPScene *scene = SGLyricsPiPSceneFor(lines, 1, NO, plain, none);
        check([scene.main isEqualToString:@"All the windows learn my name"] && [scene.previous hasPrefix:@"Paper"] && [scene.next hasPrefix:@"And I"]
              && !scene.under.count && scene.words.count == 6, @"a line has its neighbors and its words, and nothing under it with both off");
        scene = SGLyricsPiPSceneFor(lines, 1, NO, both, none);
        check(scene.under.count == 2 && [scene.under[0] hasPrefix:@"ol dha"] && [scene.under[1] hasPrefix:@"Todas"], @"pronunciation and translation follow in the page's order");
        scene = SGLyricsPiPSceneFor(lines, 1, NO, translationFirst, none);
        check([scene.main hasPrefix:@"Todas"] && !scene.words && [scene.under isEqual:@[@"All the windows learn my name"]], @"a translation put first is the large text, lit whole");
        scene = SGLyricsPiPSceneFor(lines, -1, YES, plain, none);
        check(scene.resting && [scene.next hasPrefix:@"Paper"] && !scene.previous, @"before the first line: a note and the line coming");
        check(SGLyricsPiPSceneFor(lines, 5, NO, plain, none).right && SGLyricsPiPSceneFor(lines, 3, NO, plain, none).right
              && !SGLyricsPiPSceneFor(lines, 1, NO, plain, none).right, @"a second voice and a right to left line lie against the right edge");
        SGKaraokeLine *byLine = sung(@"Timed by the line alone", 0, 2000);
        byLine.timing = SGKaraokeTimingLine;
        check(!SGLyricsPiPSceneFor(@[byLine], 0, NO, plain, none).words
              && SGLyricsPiPSceneFor(@[byLine], 0, NO, plain, (SGLyricsPiPTexts){.estimates = YES}).words, @"a line timed by the line is swept only on estimates");

        printf("when\n");
        NSArray<SGKaraokeWord *> *words = lines[1].words;   // 500 ms each from 6500
        check(toDraw(lines, words, 6100, 66) == 400, @"nothing between two lines until the next one");
        check(toDraw(lines, words, 6600, 66) == 66, @"a step while a word is sung");
        check(toDraw(lines, words, 6980, 66) == 20, @"the last step ends with the word");
        check(toDraw(lines, words, 6600, 0) == 400, @"whole words: nothing until the next word");
        check(toDraw(lines, nil, 6600, 66) == 2900, @"no words: nothing until the line is over");
        check(toDraw(lines, nil, 60000, 66) == -1, @"nothing after the last line");

        printf("skip\n");
        check(SGLyricsPiPSkipTarget(lines, 5000, 10000, 60000) == 10000, @"forward lands on the start of the line there");
        check(SGLyricsPiPSkipTarget(lines, 12000, 15000, 60000) == 27000, @"forward into a break goes as far as the button says");
        check(SGLyricsPiPSkipTarget(lines, 36000, -10000, 60000) == 10000, @"back lands on the start of the line there");
        check(SGLyricsPiPSkipTarget(lines, 12000, -10000, 60000) == 0, @"back past the first line is the song's start");
        check(SGLyricsPiPSkipTarget(lines, 55000, 15000, 60000) == 60000, @"not past the song's end");
        check(SGLyricsPiPSkipTarget(nil, 20000, -15000, 60000) == 5000, @"with no lines, just the time");

        printf("pictures\n");
        scene = SGLyricsPiPSceneFor(lines, 1, NO, plain, none);
        Measure start = draw(@"wide-start", scene, 6500, SGLyricsPiPWide, SGLyricsPiPCover, 1);
        Measure half = draw(@"wide-half", scene, 8250, SGLyricsPiPWide, SGLyricsPiPCover, 1);
        Measure done = draw(@"wide-done", scene, 9500, SGLyricsPiPWide, SGLyricsPiPCover, 1);
        check(start.white == 0 && half.white > 0.35 * done.white && half.white < 0.75 * done.white, @"the sweep lights the words sung so far");
        check((1.05) / (done.background + 0.05) >= 4.5, [NSString stringWithFormat:@"white words over a white cover: %.1f:1", 1.05 / (done.background + 0.05)]);
        SGLyricsPiPScene *arabic = SGLyricsPiPSceneFor(lines, 3, NO, plain, none);
        Measure rtl = draw(@"right-to-left", arabic, 31500, SGLyricsPiPWide, SGLyricsPiPBlack, 1), rtlDone = draw(@"right-to-left-done", arabic, 33000, SGLyricsPiPWide, SGLyricsPiPBlack, 1);
        check(rtl.white > 0.2 * rtlDone.white && rtl.white < 0.8 * rtlDone.white, @"and those written right to left");
        draw(@"wide-texts", SGLyricsPiPSceneFor(lines, 1, NO, both, none), 8250, SGLyricsPiPWide, SGLyricsPiPColor, 1);
        draw(@"wide-long-large", SGLyricsPiPSceneFor(lines, 2, NO, plain, none), 12500, SGLyricsPiPWide, SGLyricsPiPBlack, 1.25);
        draw(@"slim", scene, 8250, SGLyricsPiPSlim, SGLyricsPiPCover, 1);
        draw(@"square", SGLyricsPiPSceneFor(lines, 2, NO, plain, none), 12500, SGLyricsPiPSquare, SGLyricsPiPCover, 1);
        draw(@"japanese", SGLyricsPiPSceneFor(lines, 4, NO, plain, (SGLyricsPiPTexts){.romanised = YES}), 35500, SGLyricsPiPWide, SGLyricsPiPColor, 1);
        draw(@"duet", SGLyricsPiPSceneFor(lines, 5, NO, plain, none), 38600, SGLyricsPiPWide, SGLyricsPiPColor, 1);
        draw(@"break", SGLyricsPiPSceneFor(lines, 2, YES, plain, none), 25000, SGLyricsPiPWide, SGLyricsPiPCover, 1);
        SGLyricsPiPScene *message = [SGLyricsPiPScene new];
        message.main = @"Paper Lanterns";
        message.under = @[@"The Made Up Band", @"No lyrics for this song"];
        Measure told = draw(@"no-lyrics", message, 0, SGLyricsPiPWide, SGLyricsPiPCover, 1);
        check(told.white > 0, @"a song without lyrics shows its name");

        printf("cost on this Mac's CPU, not a phone's\n");
        for (NSNumber *width in @[@320, @720, @1080]) {
            CGSize size = SGLyricsPiPSize(SGLyricsPiPWide, width.doubleValue);
            double from = cpu();
            CGImageRef backdrop = SGLyricsPiPBackdrop(sg_cover, size, SGLyricsPiPCover);
            double once = cpu() - from;
            from = cpu();
            SGLyricsPiPFrame *frame;
            for (int i = 0; i < 100; i++) frame = [[SGLyricsPiPFrame alloc] initWithScene:scene size:size textScale:1 contrast:NO backdrop:backdrop];
            double line = (cpu() - from) / 100;
            NSMutableData *pixels = [NSMutableData dataWithLength:(size_t)(size.width * size.height) * 4];
            from = cpu();
            for (int i = 0; i < 1000; i++) [frame drawAt:6500 + i * 3 smooth:YES into:pixels.mutableBytes bytesPerRow:(size_t)size.width * 4];
            double each = (cpu() - from) / 1000;
            printf("  %4d wide: backdrop, once a song %.2f ms; layout, once a line %.2f ms; a step of the sweep %.3f ms, %.2f %% of a core at 15 a second\n",
                   width.intValue, once, line, each, each * 1.5);
            CGImageRelease(backdrop);
        }
    }
    printf(failures ? "FAILED: %d\n" : "all passed\n", failures);
    return failures ? 1 : 0;
}
