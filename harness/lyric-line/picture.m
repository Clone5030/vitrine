// Draws the player's lyrics line (SGRLyricLine.m) at chosen moments of made-up songs, on the Mac, with Core Animation's own
// renderer, and checks where it is bright. The picture is build/line.png. Exits non-zero on the first wrong answer.
#import <Metal/Metal.h>
#import <QuartzCore/CARenderer.h>
#import "SGRLyricLine.m"

#pragma mark - what the row asks of the mod

static BOOL sg_still, sg_simulated;
NSNotificationName const SGKaraokeLinesKeptNotification = @"kept";
NSNotificationName const SGRCoveringWindowDidChangeNotification = @"covering";
BOOL SGRReduceMotion(void) { return sg_still; }
BOOL SGRIncreaseContrast(void) { return NO; }
BOOL SGRCoveredByWindow(UIView *view) { return NO; }
void SGRPlayerToggleLyrics(void) {}
BOOL SGRPlayerLyricsOpen(void) { return NO; }
BOOL SGRPlayerStageOpen(void) { return NO; }
UIFont *SGRFont(UIFontTextStyle style, UIFontWeight weight, UIContentSizeCategory largest) { return [UIFont systemFontOfSize:16 weight:weight]; }
BOOL SGFlag(NSString *key, BOOL fallback) { return [key isEqualToString:SGKeyLyricsSimulateWords] && sg_simulated; }
NSInteger SGInt(NSString *key, NSInteger fallback) { return fallback; }
NSString *SGL(NSString *text) { return text; }
SPTPlayerState *SGPlayerState(void) { return nil; }
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) {}
NSString *SGKaraokeTrackIn(SPTPlayerState *state) { return nil; }
NSArray<SGKaraokeLine *> *SGKaraokeLinesForTrack(NSString *track) { return nil; }
NSInteger SGLyricsDelayMs(void) { return 0; }
NSInteger SGLyricsTrackOffsetMs(NSString *track) { return 0; }

#pragma mark - pictures

static const CGFloat kScale = 2, kPad = 24;
static const CGSize kRow = {354, 20};

static SGKaraokeLine *song(NSString *text, SGKaraokeTiming timing) {
    NSMutableArray *words = [NSMutableArray array];
    NSInteger at = 1000;
    for (NSString *part in [text componentsSeparatedByString:@" "]) {
        SGKaraokeWord *word = [SGKaraokeWord new];
        word.text = part;
        word.start = at;
        word.end = at += 500;
        [words addObject:word];
    }
    SGKaraokeLine *line = [SGKaraokeLine new];
    line.words = words;
    line.start = 1000;
    line.end = at;
    line.timing = timing;
    return line;
}

// The row on black `seconds` into its line, with the player's margin at either side.
static UIImage *shot(SGKaraokeLine *line, double seconds, BOOL leftward) {
    static id<MTLDevice> device;
    if (!device) device = MTLCreateSystemDefaultDevice();
    CGSize size = CGSizeMake(kRow.width + 2 * kPad, kRow.height + 16);
    UIView *host = [[UIView alloc] initWithFrame:(CGRect){CGPointZero, size}];
    host.backgroundColor = UIColor.blackColor;
    SGRLyricRun *run = [[SGRLyricRun alloc] initWithLine:line text:line font:SGRFont(nil, UIFontWeightSemibold, nil) size:kRow leftward:leftward];
    run.frame = CGRectOffset(run.frame, kPad, 8);
    [host addSubview:run];
    [run showMs:line.start + seconds * 1000 speed:0];
    [host layoutIfNeeded];
    for (UIView *view in @[host]) SGForEachView(view, ^(UIView *each) { each.contentScaleFactor = kScale; [each.layer displayIfNeeded]; });

    NSUInteger width = size.width * kScale, height = size.height * kScale;
    MTLTextureDescriptor *made = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:width height:height mipmapped:NO];
    made.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    made.storageMode = MTLStorageModeShared;
    id<MTLTexture> texture = [device newTextureWithDescriptor:made];
    CALayer *root = [CALayer layer];
    root.frame = CGRectMake(0, 0, width, height);
    host.layer.anchorPoint = CGPointZero;
    host.layer.position = CGPointZero;
    host.layer.transform = CATransform3DMakeScale(kScale, kScale, 1);
    [root addSublayer:host.layer];
    CARenderer *renderer = [CARenderer rendererWithMTLTexture:texture options:nil];
    renderer.layer = root;
    renderer.bounds = root.bounds;
    [CATransaction flush];
    [renderer beginFrameAtTime:CACurrentMediaTime() timeStamp:NULL];
    [renderer addUpdateRect:renderer.bounds];
    [renderer render];
    [renderer endFrame];
    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLCommandBuffer> wait = [queue commandBuffer];
    [wait commit];
    [wait waitUntilCompleted];
    [NSThread sleepForTimeInterval:0.05];

    NSMutableData *pixels = [NSMutableData dataWithLength:width * height * 4];
    [texture getBytes:pixels.mutableBytes bytesPerRow:width * 4 fromRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, width, height, 8, width * 4, space, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGImageRef image = CGBitmapContextCreateImage(context);
    UIImage *picture = [UIImage imageWithCGImage:image scale:kScale orientation:UIImageOrientationUp];
    CGImageRelease(image);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    return picture;
}

// The first and the last column, in points from the row's start, with a pixel at least `least` bright.
static void reach(UIImage *picture, int least, CGFloat *from, CGFloat *to) {
    CFDataRef data = CGDataProviderCopyData(CGImageGetDataProvider(picture.CGImage));
    const UInt8 *bytes = CFDataGetBytePtr(data);
    size_t row = CGImageGetBytesPerRow(picture.CGImage), width = CGImageGetWidth(picture.CGImage), height = CGImageGetHeight(picture.CGImage);
    *from = 1e6;
    *to = -1e6;
    for (size_t x = 0; x < width; x++) {
        for (size_t y = 0; y < height; y++) {
            if (bytes[y * row + x * 4 + 1] < least) continue;
            CGFloat at = x / kScale - kPad;
            *from = MIN(*from, at);
            *to = MAX(*to, at);
        }
    }
    CFRelease(data);
}

static NSMutableArray<UIImage *> *sg_shots;
static int sg_wrong;

// What is lit in it, and what is there at all.
static void expect(NSString *name, UIImage *picture, CGFloat litFrom, CGFloat litTo, CGFloat anyFrom, CGFloat anyTo) {
    [sg_shots addObject:picture];
    CGFloat a, b, c, d;
    reach(picture, 215, &a, &b);
    reach(picture, 40, &c, &d);
    BOOL right = (litTo < 0 ? b < 0 : fabs(a - litFrom) < 12 && fabs(b - litTo) < 14) && fabs(c - anyFrom) < 12 && fabs(d - anyTo) < 12;
    printf("%s %s: lit %.0f to %.0f, there %.0f to %.0f\n", right ? "ok   " : "WRONG", name.UTF8String, a, b, c, d);
    if (!right) sg_wrong++;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        sg_shots = [NSMutableArray array];
        UIFont *font = SGRFont(nil, UIFontWeightSemibold, nil);
        CGFloat (^wide)(NSString *) = ^CGFloat(NSString *text) { return [text sizeWithAttributes:@{NSFontAttributeName: font}].width; };
        NSString *few = @"paper boats on water", *many = @"paper boats on quiet water drift along until the lanterns over there go out one by one";
        SGKaraokeLine *fits = song(few, SGKaraokeTimingWords), *isLong = song(many, SGKaraokeTimingWords);
        CGFloat end = wide(few) + 8 + 9, row = kRow.width;
        expect(@"before", shot(fits, 0, NO), 0, -1, 0, end);
        expect(@"two words in", shot(fits, 1, NO), 0, wide(@"paper boats"), 0, end);
        expect(@"sung out", shot(fits, 2.4, NO), 0, wide(few), 0, end);
        expect(@"a line timed as one", shot(song(few, SGKaraokeTimingLine), 0.2, NO), 0, wide(few), 0, end);
        sg_simulated = YES;
        expect(@"the same with estimated words", shot(song(few, SGKaraokeTimingLine), 1, NO), 0, wide(@"paper boats"), 0, end);
        sg_simulated = NO;
        expect(@"right to left app", shot(fits, 1, YES), row - wide(few), row - wide(few) + wide(@"paper boats"), row - end, row);
        expect(@"long, begun", shot(isLong, 0, NO), 0, -1, 0, row);
        expect(@"long, half way", shot(isLong, 4, NO), 0, (row - 19 - 24) * 0.45, 0, row);
        expect(@"long, sung out", shot(isLong, 9, NO), 0, row - 19 - 24, 0, row);
        sg_still = YES;
        expect(@"long in parts, begun", shot(isLong, 1, NO), 0, wide(@"paper boats"), 0, row);
        sg_still = NO;
        NSString *hebrew = @"סירות נייר על המים";
        CGFloat there = wide(hebrew);
        expect(@"right to left line", shot(song(hebrew, SGKaraokeTimingWords), 1, NO), there - wide(@"סירות נייר"), there, 0, there + 17);

        UIGraphicsImageRenderer *sheet = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(kRow.width + 2 * kPad, sg_shots.count * 40)];
        NSData *png = [sheet PNGDataWithActions:^(UIGraphicsImageRendererContext *context) {
            [sg_shots enumerateObjectsUsingBlock:^(UIImage *picture, NSUInteger i, BOOL *stop) { [picture drawAtPoint:CGPointMake(0, i * 40)]; }];
        }];
        [png writeToFile:[@(argv[1]) stringByAppendingPathComponent:@"line.png"] atomically:YES];
        puts(sg_wrong ? "lyric line pictures: FAILED" : "lyric line pictures: all right");
        return sg_wrong != 0;
    }
}
