// Renders lines of lyrics through the tweak's own SGLyricsClip.m, every style, and reads every file back
// with AVFoundation: its length, its size, its frames, and that the words came out where they should.
// Each clip's first frame is kept beside it as a PNG to look at. Exits 1 on any failure.
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Shared/LockScreenLyrics/SGLyricsClip.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("  %s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

// A stand-in cover: two colored halves and a light disc, so the blur and the darkening show.
static CGImageRef newCover(void) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, 640, 640, 8, 0, space, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGContextSetRGBFillColor(context, 0.9, 0.3, 0.2, 1);
    CGContextFillRect(context, CGRectMake(0, 0, 640, 320));
    CGContextSetRGBFillColor(context, 0.2, 0.4, 0.9, 1);
    CGContextFillRect(context, CGRectMake(0, 320, 640, 320));
    CGContextSetRGBFillColor(context, 0.95, 0.9, 0.7, 1);
    CGContextFillEllipseInRect(context, CGRectMake(200, 200, 240, 240));
    CGImageRef cover = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    return cover;
}

static CGImageRef newImageAt(NSString *path) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!source) return NULL;
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    CFRelease(source);
    return image;
}

// A square cover of two flat colors, `share` of it the first.
static CGImageRef newHalves(const CGFloat one[3], const CGFloat two[3], CGFloat share) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, 640, 640, 8, 0, space, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGContextSetRGBFillColor(context, one[0], one[1], one[2], 1);
    CGContextFillRect(context, CGRectMake(0, 0, 640, 640 * share));
    CGContextSetRGBFillColor(context, two[0], two[1], two[2], 1);
    CGContextFillRect(context, CGRectMake(0, 640 * share, 640, 640 * (1 - share)));
    CGImageRef cover = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    return cover;
}

// The hue, in degrees, and the chroma of an RGB color.
static double hueOf(double r, double g, double b, double *chroma) {
    double most = MAX(r, MAX(g, b)), c = most - MIN(r, MIN(g, b));
    *chroma = c;
    if (c <= 0) return 0;
    double sixth = most == r ? fmod((g - b) / c + 6, 6) : most == g ? (b - r) / c + 2 : (r - g) / c + 4;
    return sixth * 60;
}

// Poster's field is a color the cover has, not the mix of its colors, and gray for a cover without one.
static void checkPosterColor(CGSize size) {
    const CGFloat colors[][3] = {{0.9, 0.2, 0.15}, {0.15, 0.3, 0.9}, {0.1, 0.7, 0.3}, {0.7, 0.2, 0.8}, {0.8, 0.8, 0.8}, {0.2, 0.2, 0.2}, {0.05, 0.05, 0.14}};
    // name, the two colors, the first one's share
    NSArray *covers = @[@[@"red and blue", @0, @1, @0.6], @[@"green and purple", @2, @3, @0.45], @[@"dark navy and gray", @6, @5, @0.5],
                        @[@"gray", @4, @5, @0.5]];
    for (NSArray *c in covers) {
        const CGFloat *one = colors[[c[1] intValue]], *two = colors[[c[2] intValue]];
        CGImageRef cover = newHalves(one, two, [c[3] doubleValue]);
        CGImageRef field = SGLyricsClipBackdrop(cover, size, SGLyricsClipPoster);
        uint8_t pixel[4] = {0};
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef context = CGBitmapContextCreate(pixel, 1, 1, 8, 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGContextDrawImage(context, CGRectMake(0, 0, 1, 1), field);
        CGContextRelease(context);
        CGColorSpaceRelease(space);
        double chroma, first, second, got = hueOf(pixel[0] / 255.0, pixel[1] / 255.0, pixel[2] / 255.0, &chroma);
        double a = hueOf(one[0], one[1], one[2], &first), b = hueOf(two[0], two[1], two[2], &second);
        double from = 360;
        if (first > 0) from = MIN(from, fabs(remainder(got - a, 360)));
        if (second > 0) from = MIN(from, fabs(remainder(got - b, 360)));
        NSString *color = [NSString stringWithFormat:@"%@ cover: the field is #%02X%02X%02X", c[0], pixel[0], pixel[1], pixel[2]];
        if (first > 0 || second > 0) check(chroma > 0.1 && from <= 30, [color stringByAppendingFormat:@", %.0f degrees from one of its hues", from]);
        else check(chroma < 0.02, [color stringByAppendingString:@", a gray"]);
        CGImageRelease(field);
        CGImageRelease(cover);
    }
}

static void savePNG(CGImageRef image, NSURL *url) {
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, (__bridge CFStringRef)UTTypePNG.identifier, 1, NULL);
    CGImageDestinationAddImage(destination, image, NULL);
    CGImageDestinationFinalize(destination);
    CFRelease(destination);
}

// The share of pixels in a band of rows lighter than the backdrop's by 30 of 255 a channel or more:
// the words, white or dimmed, and not the cover. `backdrop` NULL counts near-white pixels instead.
static double wordsIn(CGImageRef image, CGImageRef backdrop, CGFloat fromY, CGFloat toY) {
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
    const uint8_t *pixels = CGBitmapContextGetData(context);
    CGContextRef under = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    if (backdrop) CGContextDrawImage(under, CGRectMake(0, 0, width, height), backdrop);
    const uint8_t *base = CGBitmapContextGetData(under);
    size_t white = 0, all = 0;
    // Rows counted from the top.
    for (size_t y = (size_t)(fromY * height); y < (size_t)(toY * height); y++) {
        for (size_t x = 0; x < width; x++) {
            const uint8_t *p = pixels + y * width * 4 + x * 4;
            const uint8_t *b = base + y * width * 4 + x * 4;
            BOOL lit = backdrop ? p[0] + p[1] + p[2] > b[0] + b[1] + b[2] + 90 : p[0] > 230 && p[1] > 230 && p[2] > 230;
            if (lit) white++;
            all++;
        }
    }
    CGContextRelease(context);
    CGContextRelease(under);
    CGColorSpaceRelease(space);
    return all ? (double)white / all : 0;
}

// What differs from the backdrop outside the box every design keeps to: the lock screen cuts the clip's sides
// off (a phone shows about the middle 0.61), and the clock and the player's controls take the top and bottom.
static double outside(CGImageRef image, CGImageRef backdrop) {
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    CGRect left = CGRectMake(0, 0, round(width * 0.2), height), right = CGRectMake(round(width * 0.8), 0, width - round(width * 0.8), height);
    double most = MAX(wordsIn(image, backdrop, 0, 0.17), wordsIn(image, backdrop, 0.8, 1));
    for (int i = 0; i < 2; i++) {
        CGRect side = i ? right : left;
        CGImageRef a = CGImageCreateWithImageInRect(image, side), b = CGImageCreateWithImageInRect(backdrop, side);
        most = MAX(most, wordsIn(a, b, 0, 1));
        CGImageRelease(a);
        CGImageRelease(b);
    }
    return most;
}

static void verify(NSURL *url, CGImageRef backdrop, CGSize size, SGLyricsClipStyle style, NSString *line, NSString *next) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
    AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    double seconds = CMTimeGetSeconds(asset.duration);
    double wanted = style == SGLyricsClipAnimated ? 4 : 2;
    check(track != nil, @"has a video track");
    if (!track) return;
    check(fabs(seconds - wanted) < 0.05, [NSString stringWithFormat:@"lasts %.3f s (want %.0f)", seconds, wanted]);
    check(CGSizeEqualToSize(track.naturalSize, size), [NSString stringWithFormat:@"is %.0fx%.0f (want %.0fx%.0f)",
        track.naturalSize.width, track.naturalSize.height, size.width, size.height]);
    FourCharCode codec = CMFormatDescriptionGetMediaSubType((__bridge CMFormatDescriptionRef)track.formatDescriptions.firstObject);
    check(codec == kCMVideoCodecType_H264, @"is H.264");

    AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:asset error:nil];
    AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:nil];
    [reader addOutput:output];
    [reader startReading];
    int samples = 0;
    CMSampleBufferRef sample;
    while ((sample = [output copyNextSampleBuffer])) {
        if (CMSampleBufferGetNumSamples(sample)) samples++;
        CFRelease(sample);
    }
    int wantedSamples = style == SGLyricsClipAnimated ? 60 : 1;
    check(samples == wantedSamples, [NSString stringWithFormat:@"holds %d frames (want %d)", samples, wantedSamples]);

    AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
    generator.requestedTimeToleranceBefore = generator.requestedTimeToleranceAfter = kCMTimeZero;
    CGImageRef first = [generator copyCGImageAtTime:kCMTimeZero actualTime:NULL error:nil];
    CGImageRef late = [generator copyCGImageAtTime:CMTimeMakeWithSeconds(wanted - 0.1, 600) actualTime:NULL error:nil];
    check(first && late, @"frames read back at the start and the end");
    if (first) {
        savePNG(first, [url URLByAppendingPathExtension:@"png"]);
        double middle = wordsIn(first, backdrop, 0.3, 0.76), top = wordsIn(first, NULL, 0, 0.15), bottom = wordsIn(first, NULL, 0.85, 1);
        // Chat marks a line-less moment with three dim dots, which are not words.
        if (!line.length && !next.length && style == SGLyricsClipChat) middle = wordsIn(first, NULL, 0.3, 0.76);
        if (line.length || next.length) check(middle > 0.003, [NSString stringWithFormat:@"words in the middle band (%.2f%% lit)", middle * 100]);
        else check(middle < 0.001, [NSString stringWithFormat:@"no words when there are none (%.2f%% lit)", middle * 100]);
        if (line.length) {
            double white = wordsIn(first, NULL, 0.3, 0.76);
            check(white > 0.002, [NSString stringWithFormat:@"the line is white (%.2f%%)", white * 100]);
        }
        check(top < 0.001 && bottom < 0.001, @"nothing white under the clock or the controls");
        double out = outside(first, backdrop);
        check(out < 0.0005, [NSString stringWithFormat:@"nothing drawn outside the screen's safe box (%.3f%%)", out * 100]);
    }
    if (first && late) {
        // A still holds its frame to the end; it is the frame the preview image shows too.
        double a = wordsIn(first, NULL, 0.3, 0.7), b = wordsIn(late, NULL, 0.3, 0.7);
        check(fabs(a - b) < 0.002, [NSString stringWithFormat:@"the words hold still to the end (%.3f%% / %.3f%%)", a * 100, b * 100]);
    }
    CGImageRelease(first);
    CGImageRelease(late);
}

int motionMain(NSURL *out, int argc, char **argv);

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *here = [[NSString stringWithUTF8String:argv[0]] stringByDeletingLastPathComponent];
        if (argc > 1 && !strcmp(argv[1], "motion")) {
            NSURL *motionOut = [NSURL fileURLWithPath:[here stringByAppendingPathComponent:@"motion"] isDirectory:YES];
            [NSFileManager.defaultManager createDirectoryAtURL:motionOut withIntermediateDirectories:YES attributes:nil error:nil];
            return motionMain(motionOut, argc - 2, argv + 2);
        }
        NSURL *out = [NSURL fileURLWithPath:[here stringByAppendingPathComponent:@"clips"] isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:nil];
        CGImageRef cover = argc > 1 ? newImageAt([NSString stringWithUTF8String:argv[1]]) : newCover();
        // 1206 pixels wide, an iPhone 17 Pro, at SGMotionPixels' three quarters.
        CGSize size = SGLyricsClipSize(round(1206 * 0.75));
        NSArray<NSString *> *styles = @[@"still", @"animated", @"poster", @"record", @"chat"];
        NSArray *cases = @[
            @[@"short", @"Hold on", @"we're almost there"],
            @[@"long", @"And every word I never said keeps ringing out across the quiet of the night", @"until the morning finds us"],
            @[@"cjk", @"夜空に光る星を数えながら", @"君の名前を呼んだ"],
            @[@"arabic", @"أحبك أكثر من كل الكلمات التي قلتها", @"حتى يأتي الصباح"],
            @[@"word", @"Unforgettable supercalifragilisticexpialidocious", @"Extraordinarily"],
            @[@"break", @"", @"The first line, coming up"],
            @[@"last", @"The very last line", @""],
            @[@"empty", @"", @""],
            @[@"nocover", @"Hold on", @"we're almost there"],
        ];
        for (NSArray *c in cases) {
            for (SGLyricsClipStyle style = SGLyricsClipStill; style <= SGLyricsClipChat; style++) @autoreleasepool {
                CGImageRef backdrop = SGLyricsClipBackdrop([c[0] isEqual:@"empty"] || [c[0] isEqual:@"nocover"] ? NULL : cover, size, style);
                NSString *name = [NSString stringWithFormat:@"%@-%@.mp4", c[0], styles[style]];
                NSURL *url = [out URLByAppendingPathComponent:name];
                CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
                BOOL written = SGLyricsClipWrite(url, backdrop, c[1], c[2], size, style);
                double ms = (CFAbsoluteTimeGetCurrent() - start) * 1000;
                printf("%s\n", name.UTF8String);
                check(written, [NSString stringWithFormat:@"written in %.0f ms", ms]);
                if (written) {
                    NSNumber *bytes = nil;
                    [url getResourceValue:&bytes forKey:NSURLFileSizeKey error:nil];
                    printf("  %.0f KB\n", bytes.doubleValue / 1024);
                    verify(url, backdrop, size, style, c[1], c[2]);
                }
                CGImageRelease(backdrop);
            }
        }
        checkPosterColor(size);
        // No design drops the end of a long line: with another last word of the same shape the picture is another one.
        for (SGLyricsClipStyle style = SGLyricsClipStill; style <= SGLyricsClipChat; style++) @autoreleasepool {
            CGImageRef under = SGLyricsClipBackdrop(cover, size, style);
            CGImageRef whole = SGLyricsClipFrame(under, cases[1][1], cases[1][2], size, style);
            CGImageRef other = SGLyricsClipFrame(under, [cases[1][1] stringByReplacingOccurrencesOfString:@"night" withString:@"sight"], cases[1][2], size, style);
            NSData *a = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(whole)));
            NSData *b = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(other)));
            check(![a isEqual:b], [NSString stringWithFormat:@"%@ draws the long line's last word", styles[style]]);
            CGImageRelease(under);
            CGImageRelease(whole);
            CGImageRelease(other);
        }
        // A clip kept under one style's ID is never taken for another's.
        NSMutableSet *looks = [NSMutableSet set];
        for (SGLyricsClipStyle style = SGLyricsClipStill; style <= SGLyricsClipChat; style++) [looks addObject:SGLyricsClipLook(nil, style)];
        check(looks.count == styles.count, @"each style has its own artwork ID ending");
        CGImageRef backdrop = SGLyricsClipBackdrop(cover, size, SGLyricsClipStill);
        CGImageRef preview = SGLyricsClipFrame(backdrop, @"Hold on", @"we're almost there", size, SGLyricsClipStill);
        check(preview && CGImageGetWidth(preview) == size.width && CGImageGetHeight(preview) == size.height, @"the preview frame is the clip's size");
        savePNG(preview, [out URLByAppendingPathComponent:@"preview.png"]);
        CGImageRelease(preview);
        CGImageRelease(backdrop);
        // What a track's first line costs in each style: the backdrop, made once a track, and one clip. The median of 7.
        printf("time, median of 7: backdrop / clip\n");
        for (SGLyricsClipStyle style = SGLyricsClipStill; style <= SGLyricsClipChat; style++) @autoreleasepool {
            NSMutableArray<NSNumber *> *backdrops = [NSMutableArray array], *clips = [NSMutableArray array];
            for (int i = 0; i < 7; i++) {
                CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
                CGImageRef under = SGLyricsClipBackdrop(cover, size, style);
                [backdrops addObject:@((CFAbsoluteTimeGetCurrent() - start) * 1000)];
                start = CFAbsoluteTimeGetCurrent();
                SGLyricsClipWrite([out URLByAppendingPathComponent:@"timed.mp4"], under, @"Hold on", @"we're almost there", size, style);
                [clips addObject:@((CFAbsoluteTimeGetCurrent() - start) * 1000)];
                CGImageRelease(under);
            }
            [backdrops sortUsingSelector:@selector(compare:)];
            [clips sortUsingSelector:@selector(compare:)];
            printf("  %-8s %5.1f ms / %5.1f ms\n", styles[style].UTF8String, backdrops[3].doubleValue, clips[3].doubleValue);
        }
        CGImageRelease(cover);
        printf("%s, clips in %s\n", failures ? "FAILED" : "all passed", out.path.UTF8String);
        return failures ? 1 : 0;
    }
}
