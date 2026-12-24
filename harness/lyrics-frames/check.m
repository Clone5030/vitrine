// Checks that a sung line looks the same with the work its resting words are spared (KaraokeLines.m's trim) as without
// it: every frame of made-up lines is drawn twice by Core Animation's own renderer, as the code left it and with every
// word lit behind its mask, and the pixels compared. Prints how many masks a frame has and what a frame costs. Exits
// non-zero on the first frame that differs.
#import <Metal/Metal.h>
#import <QuartzCore/CARenderer.h>
#import <UIKit/UIKit.h>
#import "Shared/Lyrics/KaraokeLines.h"

#define CHECK(cond, ...) do { if (!(cond)) { fprintf(stderr, "FAILED line %d: ", __LINE__); fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); exit(1); } } while (0)

static const NSUInteger kWide = 1206, kHigh = 1200;
static const CGFloat kScale = 3;
static const int kSame = 2;   // of 255: a layer drawn through a mask is rounded once more

static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static id<MTLTexture> texture;
static CARenderer *renderer;

static void render(CFTimeInterval at) {
    [CATransaction flush];
    [renderer beginFrameAtTime:at timeStamp:NULL];
    [renderer addUpdateRect:renderer.bounds];
    [renderer render];
    [renderer endFrame];
}

static NSData *pixels(void) {
    id<MTLCommandBuffer> last = [queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [last blitCommandEncoder];
    id<MTLBuffer> copy = [device newBufferWithLength:kWide * kHigh * 4 options:MTLResourceStorageModeShared];
    [blit copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(kWide, kHigh, 1)
                 toBuffer:copy destinationOffset:0 destinationBytesPerRow:kWide * 4 destinationBytesPerImage:kWide * kHigh * 4];
    [blit endEncoding];
    [last commit];
    [last waitUntilCompleted];
    return [NSData dataWithBytes:copy.contents length:copy.length];
}

static int difference(NSData *a, NSData *b) {
    const uint8_t *x = a.bytes, *y = b.bytes;
    int most = 0;
    for (NSUInteger i = 0; i < a.length; i++) most = MAX(most, abs(x[i] - y[i]));
    return most;
}

static int brightest(NSData *a) {
    const uint8_t *x = a.bytes;
    int most = 0;
    for (NSUInteger i = 0; i < a.length; i += 4) most = MAX(most, x[i + 1]);
    return most;
}

// The words of a line view and its backing row, by the names KaraokeLines.m has for them.
static NSArray<UIView *> *wordsOf(UIView *line) {
    if (!line) return @[];
    return [[line valueForKey:@"_words"] arrayByAddingObjectsFromArray:wordsOf([line valueForKey:@"_backing"])];
}

static UIView *litOf(UIView *word) { return [word valueForKey:@"_lit"]; }

// Every word lit behind its own mask, as if none were at rest.
static void maskAll(NSArray<UIView *> *words) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (UIView *word in words) {
        litOf(word).hidden = NO;
        litOf(word).layer.mask = [word valueForKey:@"_fill"];
    }
    [CATransaction commit];
}

static NSUInteger masksOf(NSArray<UIView *> *words) {
    NSUInteger masks = 0;
    for (UIView *word in words) masks += !litOf(word).hidden && litOf(word).layer.mask;
    return masks;
}

static SGKaraokeLine *line(NSArray<NSArray *> *words) {   // @[text, start, end, joined]
    SGKaraokeLine *line = [SGKaraokeLine new];
    NSMutableArray<SGKaraokeWord *> *made = [NSMutableArray array];
    for (NSArray *w in words) {
        SGKaraokeWord *word = [SGKaraokeWord new];
        word.text = w[0];
        word.start = [w[1] integerValue];
        word.end = [w[2] integerValue];
        word.joined = w.count > 3;
        [made addObject:word];
    }
    line.words = made;
    line.start = made.firstObject.start;
    line.end = made.lastObject.end;
    return line;
}

static UIView *stage;

static SGKaraokeLineView *show(SGKaraokeLine *line, SGKaraokeStyle *style) {
    SGKaraokeLineView *view = [[SGKaraokeLineView alloc] initWithLine:line width:kWide / kScale - 2 * SGKaraokeMargin style:style under:nil blurred:YES sweepsEstimates:NO];
    [stage addSubview:view];
    view.center = CGPointMake(view.right ? kWide / kScale - SGKaraokeMargin : SGKaraokeMargin, 60 + view.bounds.size.height / 2);
    for (UIView *word in wordsOf(view)) {
        for (UIView *part in word.subviews) {
            part.layer.contentsScale = kScale;
            for (UIView *letter in part.subviews) letter.layer.contentsScale = kScale;
        }
    }
    return view;
}

// The frame of the media time `at` as it is and with every word masked: the same.
static void checkAt(const char *name, const char *when, NSArray<UIView *> *words, CFTimeInterval at) {
    NSMutableArray<NSArray *> *kept = [NSMutableArray array];
    for (UIView *word in words) [kept addObject:@[@(litOf(word).hidden), litOf(word).layer.mask ?: NSNull.null]];
    render(at);
    NSData *as = pixels();
    maskAll(words);
    render(at);
    int off = difference(as, pixels());
    CHECK(off <= kSame, "%s: %s a pixel is %d off the line with every word masked", name, when, off);
    for (NSUInteger i = 0; i < words.count; i++) {
        litOf(words[i]).hidden = [kept[i][0] boolValue];
        litOf(words[i]).layer.mask = kept[i][1] == NSNull.null ? nil : kept[i][1];
    }
}

// The line sung out or left by a seek at `ms`, its words fading and sinking back, then sung again before they have.
static void checkLeaving(const char *name, SGKaraokeLine *line, SGKaraokeStyle *style, NSInteger ms) {
    SGKaraokeLineView *view = show(line, style);
    NSArray<UIView *> *words = wordsOf(view);
    view.active = YES;
    for (NSInteger at = line.start; at <= ms; at += 8) [view showTime:at];
    [CATransaction flush];
    CFTimeInterval left = CACurrentMediaTime();
    render(left);
    NSData *lit = pixels();
    view.active = NO;
    [CATransaction flush];
    CHECK(litOf(words.firstObject).layer.animationKeys.count, "%s: the first word does not fade", name);
    for (double after = 0; after < 1; after += 0.09) checkAt(name, "fading", words, left + after);
    render(left + 0.25);
    int faded = difference(lit, pixels());
    CHECK(faded > 20, "%s: nothing fades (%d)", name, faded);
    view.active = YES;
    [view showTime:line.start + 200];
    checkAt(name, "sung again", words, CACurrentMediaTime());
    [view removeFromSuperview];
}

static void checkLine(const char *name, SGKaraokeLine *line, SGKaraokeStyle *style) {
    SGKaraokeLineView *view = show(line, style);
    NSArray<UIView *> *words = wordsOf(view);
    // Twice, the second time from a seek back out of the middle of the line.
    NSUInteger frames = 0, masks = 0, all = 0;
    int most = 0;
    view.active = YES;
    NSInteger from = line.start - 100, to = MAX(line.end, line.backing.end) + 1500;
    for (int pass = 0; pass < 2; pass++) {
        for (NSInteger ms = from; ms < (pass ? to : (from + to) / 2); ms += 41) {
            [view showTime:ms];
            NSMutableArray<NSArray *> *kept = [NSMutableArray array];
            for (UIView *word in words) [kept addObject:@[@(litOf(word).hidden), litOf(word).layer.mask ?: NSNull.null]];
            frames++;
            masks += masksOf(words);
            [CATransaction flush];
            CFTimeInterval now = CACurrentMediaTime();   // one for both, for the aside that is fading in
            render(now);
            NSData *as = pixels();
            maskAll(words);
            all += masksOf(words);
            render(now);
            int off = difference(as, pixels());
            most = MAX(most, off);
            for (UIView *word in words) CHECK(![[word valueForKey:@"_fill"] animationKeys].count, "%s: a mask moves by an animation", name);
            CHECK(off <= kSame, "%s: at %ld ms a pixel is %d off the line with every word masked", name, (long)ms, off);
            if (ms > line.words.firstObject.end) CHECK(brightest(as) > 240, "%s: nothing lit at %ld ms", name, (long)ms);
            for (NSUInteger i = 0; i < words.count; i++) {
                litOf(words[i]).hidden = [kept[i][0] boolValue];
                litOf(words[i]).layer.mask = kept[i][1] == NSNull.null ? nil : kept[i][1];
            }
        }
    }
    // The last word too, where the sweep rests: a mask left on it is drawn until the next line.
    CHECK(!masksOf(words), "%s: %lu words keep their mask once the line is sung", name, (unsigned long)masksOf(words));
    printf("%-10s %3lu frames the same (at most %d of 255 off), masks a frame %.1f of %.1f\n", name, (unsigned long)frames, most, masks / (double)frames, all / (double)frames);
    [view removeFromSuperview];
}

// What the frames of a line cost: the time setting them and the time drawing them.
static void timeLine(SGKaraokeLine *line, SGKaraokeStyle *style) {
    SGKaraokeLineView *view = show(line, style);
    view.active = YES;
    double set = 0, drawn = 0;
    NSUInteger frames = 0;
    for (double ms = line.start; ms < line.end + 1000; ms += 1000 / 120.0) {
        CFTimeInterval a = CACurrentMediaTime();
        [view showTime:ms];
        [CATransaction flush];
        set += CACurrentMediaTime() - a;
        CFTimeInterval b = CACurrentMediaTime();
        render(b);
        id<MTLCommandBuffer> last = [queue commandBuffer];
        [last commit];
        [last waitUntilCompleted];
        drawn += CACurrentMediaTime() - b;
        frames++;
    }
    printf("time: %lu frames, %.1f us to set and commit one, %.0f us to draw one\n", (unsigned long)frames, set / frames * 1e6, drawn / frames * 1e6);
    [view removeFromSuperview];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        device = MTLCreateSystemDefaultDevice();
        CHECK(device, "no Metal device");
        queue = [device newCommandQueue];
        MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:kWide height:kHigh mipmapped:NO];
        descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        descriptor.storageMode = MTLStorageModePrivate;
        texture = [device newTextureWithDescriptor:descriptor];
        renderer = [CARenderer rendererWithMTLTexture:texture options:@{kCARendererMetalCommandQueue: queue}];
        CALayer *root = [CALayer layer];
        root.frame = CGRectMake(0, 0, kWide, kHigh);
        root.geometryFlipped = YES;
        root.backgroundColor = UIColor.blackColor.CGColor;
        stage = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kWide / kScale, kHigh / kScale)];
        stage.layer.anchorPoint = CGPointZero;
        stage.layer.position = CGPointZero;
        stage.layer.transform = CATransform3DMakeScale(kScale, kScale, 1);
        stage.backgroundColor = [UIColor colorWithRed:0.35 green:0.15 blue:0.3 alpha:1];
        [root addSublayer:stage.layer];
        renderer.layer = root;
        renderer.bounds = root.bounds;

        NSArray<NSNumber *> *order = @[@(SGKaraokeTextLyrics), @(SGKaraokeTextPronunciation), @(SGKaraokeTextTranslation)];
        SGKaraokeStyle *(^style)(void) = ^{ return [[SGKaraokeStyle alloc] initWithSize:32 order:order pronunciation:YES translation:YES romanised:NO]; };

        SGKaraokeLine *words = line(@[@[@"Paper", @1000, @1300], @[@"boats", @1300, @1650], @[@"are", @1650, @1800], @[@"drifting", @1800, @2300],
                                      @[@"under", @2500, @2800], @[@"every", @2800, @3000], @[@"yellow", @3000, @3400], @[@"lamp", @3400, @3900]]);
        checkLine("words", words, style());
        checkLine("held", line(@[@[@"Oh", @1000, @1300], @[@"holding", @1300, @3900], @[@"off", @3900, @5400]]), style());
        // The sweep is past the held word with its glow, here the strongest the page's slider gives, still fading.
        SGKaraokeSetGlowAndWave(2, 1);
        checkLine("glowing", line(@[@[@"hold", @1000, @3600], @[@"it", @3600, @4000], @[@"there", @4000, @4200]]), style());
        SGKaraokeSetGlowAndWave(1, 1);
        checkLine("syllables", line(@[@[@"wa", @1000, @1200], @[@"ter", @1200, @1500, @YES], @[@"melon", @1500, @1500, @YES], @[@"fff", @1500, @2100]]), style());
        checkLine("rtl", line(@[@[@"שלום", @1000, @1500], @[@"לכל", @1500, @2700], @[@"העולם", @2700, @3200]]), style());
        SGKaraokeLine *backed = line(@[@[@"Call", @1000, @1400], @[@"me", @1400, @1800]]);
        backed.backing = line(@[@[@"(call", @1500, @1900], @[@"me)", @1900, @3100]]);
        backed.translation = @"A second line of it";
        checkLine("backing", backed, style());
        SGKaraokeLine *kanji = line(@[@[@"東京", @1000, @2200], @[@"の", @2200, @2400, @YES], @[@"空", @2400, @2800, @YES], @[@"を", @2800, @3000, @YES], @[@"見た", @3000, @4200, @YES]]);
        kanji.pronunciation = line(@[@[@"tōkyō", @1000, @2200], @[@"no", @2200, @2400], @[@"sora", @2400, @2800], @[@"o", @2800, @3000], @[@"mita", @3000, @4200]]);
        SGKaraokeStyle *read = style();
        read.readings = SGLyricsFurigana(@[kanji]);
        CHECK(read.readings.count, "no furigana");
        checkLine("furigana", kanji, read);
        checkLeaving("words", words, style(), 2650);
        checkLeaving("words", words, style(), 4400);
        checkLeaving("furigana", kanji, read, 3900);
        printf("leaving    the same\n");
        timeLine(words, style());
        printf("lyrics-frames: all checks passed\n");
    }
    return 0;
}
