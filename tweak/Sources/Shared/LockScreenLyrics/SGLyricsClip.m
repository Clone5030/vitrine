// The words are laid out once per clip and only the backdrop moves,
// so an animated clip costs a scaled image draw and an encode a frame.
#import <Accelerate/Accelerate.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#import <CoreText/CoreText.h>
#import "SGLyricsClip.h"

// The lock screen fills the screen with a 3:4 clip, so a phone's taller screen cuts its sides off: the
// words keep to this middle share of the width. The center of the words sits this far down, clear of
// the clock above and the controls below.
// ponytail: guessed from the screen's shape, not measured on a lock screen; tune both on a device.
static const CGFloat kColumn = 0.56;
static const CGFloat kCentreY = 0.5;
// The words' size as a share of the width, made smaller down to kSmallest of it while they run taller
// than kTallest of the height.
static const CGFloat kFont = 0.05;
static const CGFloat kSmallest = 0.6;
static const CGFloat kTallest = 0.4;
static const CGFloat kNextAlpha = 0.4;
// The record: its width as a share of the clip's, its top and the words' top as shares of the height.
static const CGFloat kDisc = 0.4, kDiscTop = 0.21, kRecordWordsTop = 0.545;
// A still is one frame held this long; an animated clip breathes once over kLoopSeconds, which is all it
// plays before the lock screen loops it.
static const int32_t kStillSeconds = 2;
static const int32_t kLoopSeconds = 4;
static const int32_t kFPS = 15;   // the breath is slow; at 24 a line took about 4 s to write on the CPU
static const CGFloat kBreath = 0.06;   // how much bigger the cover grows at the top of a breath
// Over moving artwork, judged on bright, busy and dark clips in harness/lyrics-clip: the picture is dimmed by
// kMotionDim, and by kBandDim where the words sit, fading between the two over kBandReach of the height above
// and below the middle, so white in it stays under 0.4 of the words' white there; behind the words it is
// blurred, a tent kSoftWidth of the width across, so its edges do not cross the letters; the words carry a
// tight dark shadow kShadowBlur of the font size wide, and the dimmed lines are kMotionNextAlpha white.
static const CGFloat kMotionDim = 0.25, kBandDim = 0.6, kBandReach = 0.3, kSoftWidth = 0.06;
static const CGFloat kShadowAlpha = 0.9, kShadowBlur = 0.15, kMotionNextAlpha = 0.55;
// A faster video keeps only this many frames a second: each costs a draw on the CPU.
static const double kMotionFPS = 30;

CGSize SGLyricsClipSize(CGFloat pixels) {
    CGFloat width = MAX(floor(pixels / 16) * 16, 16);
    return CGSizeMake(width, round(width * 4 / 3 / 16) * 16);
}

static CGContextRef newContext(CGSize size, void *data, size_t bytesPerRow) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(data, (size_t)size.width, (size_t)size.height, 8, bytesPerRow, space,
                                                 kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    return context;
}

// The width the cover is blurred at, before it is drawn at the clip's size.
static const CGFloat kBackdropWidth = 128;

// The cover's color for a flat field, brought to a luminance that white words read on (about 5.8:1). The hue the
// cover has most of, not the mix of all of them, which can be one it has nowhere: the colorful pixels are put in
// twelve hue buckets, and the heaviest one is averaged with its two neighbors. A gray for a cover without color,
// a dim violet for a NULL one.
static void tintOf(CGImageRef cover, CGFloat out[3]) {
    if (!cover) {
        out[0] = 0.25, out[1] = 0.22, out[2] = 0.36;
        return;
    }
    CGContextRef context = newContext(CGSizeMake(16, 16), NULL, 0);
    CGContextDrawImage(context, CGRectMake(0, 0, 16, 16), cover);
    const uint8_t *data = CGBitmapContextGetData(context);
    double sums[12][3] = {{0}}, weights[12] = {0};
    size_t colorful = 0;
    for (size_t y = 0; y < 16; y++) {
        const uint8_t *p = data + y * CGBitmapContextGetBytesPerRow(context);
        for (size_t x = 0; x < 16; x++, p += 4) {
            double r = p[2] / 255.0, g = p[1] / 255.0, b = p[0] / 255.0;   // the context is BGRA
            double most = MAX(r, MAX(g, b)), chroma = most - MIN(r, MIN(g, b));
            // Grays, off-whites and the noise in near black have no hue to speak of.
            if (chroma < 0.06 || chroma < 0.25 * most) continue;
            double sixth = most == r ? fmod((g - b) / chroma + 6, 6) : most == g ? (b - r) / chroma + 2 : (r - g) / chroma + 4;
            int bucket = (int)(sixth * 2) % 12;
            sums[bucket][0] += pow(r, 2.2) * chroma;
            sums[bucket][1] += pow(g, 2.2) * chroma;
            sums[bucket][2] += pow(b, 2.2) * chroma;
            weights[bucket] += chroma;
            colorful++;
        }
    }
    CGContextRelease(context);
    double sum[3] = {1, 1, 1}, weight = 1;
    // Fewer than 8 of the 256 is a speck, not the cover's color.
    if (colorful >= 8) {
        int heaviest = 0;
        for (int i = 1; i < 12; i++) if (weights[i] > weights[heaviest]) heaviest = i;
        sum[0] = sum[1] = sum[2] = weight = 0;
        for (int near = 11; near <= 13; near++) {
            int bucket = (heaviest + near) % 12;
            for (int i = 0; i < 3; i++) sum[i] += sums[bucket][i];
            weight += weights[bucket];
        }
    }
    // A little of every channel, so none is left at nothing.
    for (int i = 0; i < 3; i++) sum[i] = sum[i] / weight + 0.002;
    double scale = 0.13 / (0.2126 * sum[0] + 0.7152 * sum[1] + 0.0722 * sum[2]);
    for (int i = 0; i < 3; i++) out[i] = pow(MIN(sum[i] * scale, 1), 1 / 2.2);
}

static void fill(CGContextRef context, CGSize size, CGFloat red, CGFloat green, CGFloat blue) {
    CGContextSetRGBFillColor(context, red, green, blue, 1);
    CGContextFillRect(context, (CGRect){CGPointZero, size});
}

static CGRect circle(CGPoint centre, CGFloat radius) {
    return CGRectMake(centre.x - radius, centre.y - radius, 2 * radius, 2 * radius);
}

// A black record with the cover as its label.
static void drawRecord(CGContextRef context, CGImageRef cover, CGSize size) {
    fill(context, size, 0.045, 0.045, 0.055);
    CGFloat radius = size.width * kDisc / 2;
    CGPoint centre = CGPointMake(size.width / 2, size.height * (1 - kDiscTop) - radius);
    CGContextSetRGBFillColor(context, 0.09, 0.09, 0.1, 1);
    CGContextFillEllipseInRect(context, circle(centre, radius));
    CGContextSetLineWidth(context, MAX(radius * 0.008, 1));
    CGContextSetRGBStrokeColor(context, 1, 1, 1, 0.16);
    CGContextStrokeEllipseInRect(context, circle(centre, radius));
    CGContextSetRGBStrokeColor(context, 1, 1, 1, 0.06);
    for (CGFloat groove = 0.95; groove > 0.68; groove -= 0.045) CGContextStrokeEllipseInRect(context, circle(centre, radius * groove));
    CGRect label = circle(centre, radius * 0.62);
    CGContextSaveGState(context);
    CGContextAddEllipseInRect(context, label);
    CGContextClip(context);
    if (cover) {
        CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
        CGFloat scale = MAX(label.size.width / CGImageGetWidth(cover), label.size.height / CGImageGetHeight(cover));
        CGSize drawn = CGSizeMake(CGImageGetWidth(cover) * scale, CGImageGetHeight(cover) * scale);
        CGContextDrawImage(context, CGRectMake(centre.x - drawn.width / 2, centre.y - drawn.height / 2, drawn.width, drawn.height), cover);
    } else {
        CGFloat tint[3];
        tintOf(NULL, tint);
        CGContextSetRGBFillColor(context, tint[0], tint[1], tint[2], 1);
        CGContextFillRect(context, label);
    }
    CGContextRestoreGState(context);
    CGContextSetRGBFillColor(context, 0.045, 0.045, 0.055, 1);
    CGContextFillEllipseInRect(context, circle(centre, radius * 0.05));
}

CGImageRef SGLyricsClipBackdrop(CGImageRef cover, CGSize size, SGLyricsClipStyle style) {
    CGContextRef context = newContext(size, NULL, 0);
    CGRect bounds = {CGPointZero, size};
    fill(context, size, 0.11, 0.11, 0.12);
    if (style == SGLyricsClipPoster) {
        CGFloat tint[3];
        tintOf(cover, tint);
        fill(context, size, tint[0], tint[1], tint[2]);
    } else if (style == SGLyricsClipRecord) {
        drawRecord(context, cover, size);
    } else if (style == SGLyricsClipChat) {
        fill(context, size, 0.045, 0.045, 0.055);
    } else if (cover) {
        static CIContext *renderer;
        static dispatch_once_t once;
        // On the CPU: the lock screen asks while Spotify is in the background, where GPU work gets it killed.
        dispatch_once(&once, ^{ renderer = [CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer: @YES}]; });
        // Blurred small and drawn large: a blur this wide looks the same either way, and on the CPU at full size it
        // took 12 to 20 s for a song's first line.
        CGSize small = CGSizeMake(kBackdropWidth, round(kBackdropWidth * size.height / size.width));
        // Filled the way the lock screen fills the screen, the square cover's sides overflowing.
        CIImage *image = [CIImage imageWithCGImage:cover];
        CGFloat scale = MAX(small.width / image.extent.size.width, small.height / image.extent.size.height);
        image = [image imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
        image = [image imageByApplyingTransform:CGAffineTransformMakeTranslation((small.width - image.extent.size.width) / 2,
                                                                                 (small.height - image.extent.size.height) / 2)];
        // Clamped first, so the blur does not pull the dark in from past the edges.
        image = [[image imageByClampingToExtent] imageByApplyingGaussianBlurWithSigma:small.width * 0.05];
        CGImageRef blurred = [renderer createCGImage:image fromRect:(CGRect){CGPointZero, small}];
        CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
        if (blurred) CGContextDrawImage(context, bounds, blurred);
        CGImageRelease(blurred);
        // Darkened, so white words read over a light cover.
        CGContextSetRGBFillColor(context, 0, 0, 0, 0.45);
        CGContextFillRect(context, bounds);
    }
    CGImageRef backdrop = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return backdrop;
}

// How a design sets its words: the font's size and the column's width as shares of the clip's, how tall they
// may run as a share of its height, and how small the font goes (as a share of its size) to make them fit.
typedef struct { CGFloat font, column, tallest, smallest, nextSize, nextAlpha; } Layout;

static Layout layoutFor(SGLyricsClipStyle style) {
    if (style == SGLyricsClipPoster) return (Layout){0.085, 0.52, 0.42, 0.35, 0.5, 0.7};
    if (style == SGLyricsClipRecord) return (Layout){0.052, 0.52, 0.2, 0.45, 0.8, 0.5};
    return (Layout){kFont, kColumn, kTallest, kSmallest, 1, kNextAlpha};
}

// The system's bold, heavier for Poster; Georgia for Record (CJK and Arabic fall back to the system's faces).
static CTFontRef newFont(SGLyricsClipStyle style, BOOL lit, CGFloat size) CF_RETURNS_RETAINED {
    if (style == SGLyricsClipRecord) return CTFontCreateWithName(lit ? CFSTR("Georgia-Bold") : CFSTR("Georgia"), size, NULL);
    CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontEmphasizedSystem, size, NULL);
    if (style != SGLyricsClipPoster) return font;
    CTFontDescriptorRef heavy = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)
        @{(id)kCTFontTraitsAttribute: @{(id)kCTFontWeightTrait: @0.56}});
    CTFontRef heavier = CTFontCreateCopyWithAttributes(font, size, NULL, heavy);
    CFRelease(heavy);
    CFRelease(font);
    return heavier;
}

static NSDictionary *attributesFor(SGLyricsClipStyle style, BOOL lit, CGFloat size, CGFloat alpha) {
    CTFontRef font = newFont(style, lit, size);
    CGFloat spacing = size * 0.6;
    CTTextAlignment alignment = style == SGLyricsClipRecord ? kCTTextAlignmentCenter : kCTTextAlignmentNatural;
    CTParagraphStyleSetting settings[] = {
        {kCTParagraphStyleSpecifierParagraphSpacingBefore, sizeof(spacing), &spacing},
        {kCTParagraphStyleSpecifierAlignment, sizeof(alignment), &alignment},
    };
    CTParagraphStyleRef paragraph = CTParagraphStyleCreate(settings, 2);
    CGColorRef color = CGColorCreateSRGB(1, 1, 1, alpha);
    NSDictionary *attributes = @{(id)kCTFontAttributeName: (__bridge id)font, (id)kCTParagraphStyleAttributeName: (__bridge id)paragraph,
                                 (id)kCTForegroundColorAttributeName: (__bridge id)color};
    CFRelease(font);
    CFRelease(paragraph);
    CGColorRelease(color);
    return attributes;
}

static NSAttributedString *wordsAt(NSString *previous, NSString *line, NSString *next, CGFloat fontSize, CGFloat dimAlpha,
                                   SGLyricsClipStyle style) {
    CGFloat nextSize = fontSize * layoutFor(style).nextSize;
    NSMutableAttributedString *words = [NSMutableAttributedString new];
    NSString *texts[] = {previous, line, next};
    for (int i = 0; i < 3; i++) {
        if (!texts[i].length) continue;
        NSDictionary *attributes = attributesFor(style, i == 1, i == 1 ? fontSize : nextSize, i == 1 ? 1 : dimAlpha);
        NSString *text = words.length ? [@"\n" stringByAppendingString:texts[i]] : texts[i];
        [words appendAttributedString:[[NSAttributedString alloc] initWithString:text attributes:attributes]];
    }
    return words;
}

// Whether a word of `text` is wider than the column, which Core Text would break in two: at Poster's size a
// long word is.
static BOOL breaksAWord(NSString *text, NSDictionary *attributes, CGFloat width) {
    __block BOOL breaks = NO;
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByWords
                          usingBlock:^(NSString *word, NSRange range, NSRange enclosing, BOOL *stop) {
        CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)
            [[NSAttributedString alloc] initWithString:word attributes:attributes]);
        breaks = *stop = CTLineGetTypographicBounds(line, NULL, NULL, NULL) > width;
        CFRelease(line);
    }];
    return breaks;
}

// A rounded rect with one corner (the bottom one on the sender's side) drawn tight.
static void fillBubble(CGContextRef context, CGRect box, CGFloat radius, BOOL sent) {
    CGFloat tail = radius * 0.25, left = sent ? radius : tail, right = sent ? tail : radius;
    CGFloat minX = CGRectGetMinX(box), maxX = CGRectGetMaxX(box), minY = CGRectGetMinY(box), maxY = CGRectGetMaxY(box);
    CGContextMoveToPoint(context, CGRectGetMidX(box), minY);
    CGContextAddArcToPoint(context, maxX, minY, maxX, maxY, right);
    CGContextAddArcToPoint(context, maxX, maxY, minX, maxY, radius);
    CGContextAddArcToPoint(context, minX, maxY, minX, minY, radius);
    CGContextAddArcToPoint(context, minX, minY, maxX, minY, left);
    CGContextFillPath(context);
}

// Chat: the line as a sent bubble on the right, the next one received on the left, about the middle. With
// neither (a break after the last line) the three dots of someone typing.
static CGImageRef newChat(NSString *line, NSString *next, CGSize size) CF_RETURNS_RETAINED {
    CGFloat fontSize = size.width * 0.048, column = round(size.width * 0.54);
    CGFloat padX = size.width * 0.032, padY = size.width * 0.022, gap = size.width * 0.03;
    NSString *texts[] = {line, next};
    CTFramesetterRef setters[2] = {NULL, NULL};
    CGSize fits[2];
    CGFloat total = 0;
    for (CGFloat scale = 1; scale >= 0.45; scale -= 0.1) {
        total = 0;
        for (int i = 0; i < 2; i++) {
            if (setters[i]) CFRelease(setters[i]);
            setters[i] = NULL;
            if (!texts[i].length) continue;
            NSDictionary *attributes = attributesFor(SGLyricsClipChat, i == 0, fontSize * scale, i == 0 ? 1 : 0.6);
            setters[i] = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)
                [[NSAttributedString alloc] initWithString:texts[i] attributes:attributes]);
            CGSize text = CTFramesetterSuggestFrameSizeWithConstraints(setters[i], CFRangeMake(0, 0), NULL,
                                                                       CGSizeMake(column * 0.9 - 2 * padX, CGFLOAT_MAX), NULL);
            fits[i] = CGSizeMake(ceil(text.width) + 1, ceil(text.height) + 1);
            total += fits[i].height + 2 * padY + (total ? gap : 0);
        }
        if (total <= size.height * kTallest) break;
    }
    // Past the smallest size each bubble keeps to its share of the height and loses the lines that do not fit.
    if (total > size.height * kTallest) {
        for (int i = 0; i < 2; i++) if (setters[i]) fits[i].height = MIN(fits[i].height, size.height * (i ? 0.08 : 0.24));
        total = size.height * kTallest;
    }
    CGContextRef context = newContext(size, NULL, 0);
    CGFloat left = (size.width - column) / 2, right = left + column, top = round((size.height + total) / 2);
    if (!setters[0] && !setters[1]) {
        CGFloat dot = fontSize * 0.2;
        CGRect box = CGRectMake(left, size.height / 2 - fontSize, fontSize * 4, fontSize * 2);
        CGContextSetRGBFillColor(context, 0.15, 0.15, 0.17, 1);
        fillBubble(context, box, fontSize, NO);
        CGContextSetRGBFillColor(context, 1, 1, 1, 0.4);
        for (int i = -1; i <= 1; i++) CGContextFillEllipseInRect(context, circle(CGPointMake(CGRectGetMidX(box) + i * fontSize * 0.75, CGRectGetMidY(box)), dot));
    }
    for (int i = 0; i < 2; i++) {
        if (!setters[i]) continue;
        CGFloat width = fits[i].width + 2 * padX, height = fits[i].height + 2 * padY;
        CGRect box = CGRectMake(i == 0 ? right - width : left, top - height, width, height);
        // Indigo for what is sent, dark gray for what is received.
        if (i == 0) CGContextSetRGBFillColor(context, 0.33, 0.32, 0.78, 1);
        else CGContextSetRGBFillColor(context, 0.15, 0.15, 0.17, 1);
        fillBubble(context, box, MIN(height / 2, fontSize * 1.1), i == 0);
        CGPathRef path = CGPathCreateWithRect(CGRectInset(box, padX, padY), NULL);
        CTFrameRef frame = CTFramesetterCreateFrame(setters[i], CFRangeMake(0, 0), path, NULL);
        CTFrameDraw(frame, context);
        CFRelease(frame);
        CGPathRelease(path);
        CFRelease(setters[i]);
        top -= height + gap;
    }
    CGImageRef words = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return words;
}

// The words alone on a clear image the size of the clip, nil when there are none. Over moving artwork (`drawn`
// set, always in Still's design) they carry a shadow, the dimmed lines are less dim, and the image is only the
// words' box, which `drawn` gets the place of in the clip.
static CGImageRef newWords(NSString *previous, NSString *line, NSString *next, CGSize size, CGRect *drawn,
                           SGLyricsClipStyle style) CF_RETURNS_RETAINED {
    if (style == SGLyricsClipChat) return newChat(line, next, size);
    if (!previous.length && !line.length && !next.length) return NULL;
    Layout layout = layoutFor(style);
    CGFloat width = round(size.width * layout.column);
    CGFloat fontSize = size.width * layout.font;
    CTFramesetterRef setter = NULL;
    CGSize fits = CGSizeZero;
    // A long line is set smaller until the two lines fit.
    for (CGFloat scale = 1; scale >= layout.smallest - 0.01; scale -= 0.1) {
        if (setter) CFRelease(setter);
        setter = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)wordsAt(previous, line, next, fontSize * scale, drawn ? kMotionNextAlpha : layout.nextAlpha, style));
        fits = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRangeMake(0, 0), NULL, CGSizeMake(width, CGFLOAT_MAX), NULL);
        if (fits.height <= size.height * layout.tallest
            // Poster also shrinks to keep a long word whole, but no further than 0.6 for it.
            && !(style == SGLyricsClipPoster && scale > 0.65 && breaksAWord(line, attributesFor(style, YES, fontSize * scale, 1), width))) break;
    }
    // Past the smallest size Still's words run taller; a design's lose what does not fit, to stay off the controls.
    BOOL still = style == SGLyricsClipStill || style == SGLyricsClipAnimated;
    CGFloat height = ceil(still ? fits.height : MIN(fits.height, size.height * layout.tallest)) + 1;
    // Core Graphics counts up from the bottom. Record's words start under the record, the others sit about the middle.
    CGFloat bottom = style == SGLyricsClipRecord ? size.height * (1 - kRecordWordsTop) - height : size.height * (1 - kCentreY) - height / 2;
    CGRect box = CGRectMake(round((size.width - width) / 2), round(bottom), width, height);
    CGPathRef path = CGPathCreateWithRect(box, NULL);
    CTFrameRef frame = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, NULL);
    CGContextRef context = newContext(size, NULL, 0);
    if (drawn) {
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGFloat shade[] = {0, 0, 0, kShadowAlpha};
        CGColorRef color = CGColorCreate(space, shade);
        CGContextSetShadowWithColor(context, CGSizeZero, fontSize * kShadowBlur, color);
        CGColorRelease(color);
        CGColorSpaceRelease(space);
    }
    CTFrameDraw(frame, context);
    CGImageRef words = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (drawn) {
        // Out to the shadow's reach, inside the clip; an image is cut from the top, Core Graphics counts from the bottom.
        *drawn = CGRectIntersection(CGRectIntegral(CGRectInset(box, -fontSize, -fontSize)), (CGRect){CGPointZero, size});
        CGImageRef cut = CGImageCreateWithImageInRect(words, CGRectMake(drawn->origin.x, size.height - CGRectGetMaxY(*drawn),
                                                                        drawn->size.width, drawn->size.height));
        CGImageRelease(words);
        words = cut;
    }
    CFRelease(frame);
    CGPathRelease(path);
    CFRelease(setter);
    return words;
}

// A frame `phase` of the way through the loop, 0 to 1, into `context`.
static void drawFrame(CGContextRef context, CGImageRef backdrop, CGImageRef words, CGSize size, double phase) {
    CGFloat grow = kBreath * (1 - cos(2 * M_PI * phase)) / 2;
    CGRect bounds = {CGPointZero, size};
    CGContextDrawImage(context, CGRectInset(bounds, -size.width * grow / 2, -size.height * grow / 2), backdrop);
    if (words) CGContextDrawImage(context, bounds, words);
}

CGImageRef SGLyricsClipFrame(CGImageRef backdrop, NSString *line, NSString *next, CGSize size, SGLyricsClipStyle style) {
    CGImageRef words = newWords(nil, line, next, size, NULL, style);
    CGContextRef context = newContext(size, NULL, 0);
    drawFrame(context, backdrop, words, size, 0);
    CGImageRef frame = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    CGImageRelease(words);
    return frame;
}

BOOL SGLyricsClipWrite(NSURL *file, CGImageRef backdrop, NSString *line, NSString *next, CGSize size, SGLyricsClipStyle style) {
    // Written beside the file and moved over it once whole, so a clip cut off halfway is never found.
    NSURL *partial = [file URLByAppendingPathExtension:@"partial"];
    [NSFileManager.defaultManager removeItemAtURL:partial error:nil];
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:partial fileType:AVFileTypeMPEG4 error:nil];
    if (!writer) return NO;
    int32_t frames = style == SGLyricsClipAnimated ? kLoopSeconds * kFPS : 1;
    CMTime length = CMTimeMake(style == SGLyricsClipAnimated ? kLoopSeconds : kStillSeconds, 1);
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey: AVVideoCodecTypeH264,
        AVVideoWidthKey: @(size.width),
        AVVideoHeightKey: @(size.height),
        AVVideoCompressionPropertiesKey: @{AVVideoAverageBitRateKey: @(2000000), AVVideoMaxKeyFrameIntervalKey: @(kFPS)},
    }];
    AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input
        sourcePixelBufferAttributes:@{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
            (id)kCVPixelBufferWidthKey: @(size.width),
            (id)kCVPixelBufferHeightKey: @(size.height),
        }];
    if (![writer canAddInput:input]) return NO;
    [writer addInput:input];
    if (![writer startWriting]) return NO;
    [writer startSessionAtSourceTime:kCMTimeZero];
    CGImageRef words = newWords(nil, line, next, size, NULL, style);
    BOOL ok = YES;
    for (int32_t i = 0; i < frames && ok; i++) {
        while (!input.readyForMoreMediaData && writer.status == AVAssetWriterStatusWriting) [NSThread sleepForTimeInterval:0.002];
        CVPixelBufferRef buffer = NULL;
        ok = writer.status == AVAssetWriterStatusWriting && adaptor.pixelBufferPool
            && CVPixelBufferPoolCreatePixelBuffer(NULL, adaptor.pixelBufferPool, &buffer) == kCVReturnSuccess;
        if (!ok) break;
        CVPixelBufferLockBaseAddress(buffer, 0);
        CGContextRef context = newContext(size, CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetBytesPerRow(buffer));
        drawFrame(context, backdrop, words, size, (double)i / frames);
        CGContextRelease(context);
        CVPixelBufferUnlockBaseAddress(buffer, 0);
        ok = [adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeMake(i, kFPS)];
        CVPixelBufferRelease(buffer);
    }
    CGImageRelease(words);
    if (!ok) {
        [writer cancelWriting];
        return NO;
    }
    [input markAsFinished];
    // The last frame, or a still's only one, is held to the end of the loop.
    [writer endSessionAtSourceTime:length];
    dispatch_semaphore_t written = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(written); }];
    dispatch_semaphore_wait(written, DISPATCH_TIME_FOREVER);
    if (writer.status != AVAssetWriterStatusCompleted) return NO;
    [NSFileManager.defaultManager removeItemAtURL:file error:nil];
    return [NSFileManager.defaultManager moveItemAtURL:partial toURL:file error:nil];
}

// Over moving artwork. The video is read as BGRA, the dimming and the words are drawn into each frame where
// it lies, at the video's own size, and the encoder cuts the 3:4 middle out as SGMotionClip.m's cut does,
// so the picture is never scaled on the CPU: a frame costs a fill, a gradient and one image draw.

typedef struct {
    CGSize stored, cut;   // the video's size, and the 3:4 middle of it the clip keeps
    double length;        // the video's, in seconds
} Motion;

// The video's track, nil when it has none or a transform turns it.
static AVAssetTrack *motionTrack(AVURLAsset *asset, Motion *motion) {
    __block AVAssetTrack *track = nil;
    dispatch_semaphore_t loaded = dispatch_semaphore_create(0);
    [asset loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *error) {
        track = tracks.firstObject;
        dispatch_semaphore_signal(loaded);
    }];
    dispatch_semaphore_wait(loaded, DISPATCH_TIME_FOREVER);
    // shortcut: a turned video (none seen among Canvases or Apple Music's covers) falls back to the blurred
    // cover; drawing the words turned with it is the step up if one turns up.
    if (!track || !CGAffineTransformIsIdentity(track.preferredTransform)) return nil;
    // Whole pixels: the decoded frames are, and drawOver checks each against this.
    CGSize stored = CGSizeMake(round(track.naturalSize.width), round(track.naturalSize.height));
    double length = CMTimeGetSeconds(track.timeRange.duration);
    if (stored.width < 16 || stored.height < 16 || !(length > 0)) return nil;
    CGSize cut = stored.width / stored.height > 0.75 ? CGSizeMake(stored.height * 0.75, stored.height)
                                                     : CGSizeMake(stored.width, stored.width / 0.75);
    // H.264 takes even sides, rounded down so the cut stays inside the picture.
    *motion = (Motion){stored, CGSizeMake(floor(cut.width / 2) * 2, floor(cut.height / 2) * 2), length};
    return track;
}

// The cut's place in the stored frame, which Core Graphics counts from the bottom; it is the middle, so the
// same from the top.
static CGRect cutIn(Motion motion) {
    return CGRectMake(round((motion.stored.width - motion.cut.width) / 2), round((motion.stored.height - motion.cut.height) / 2),
                      motion.cut.width, motion.cut.height);
}

// What is drawn over every frame of a clip, made once for it.
typedef struct {
    CGImageRef words;     // the words' box, NULL for none
    CGRect drawn;         // where it goes in the cut
    uint16_t *keep;       // how much of the picture each row of the cut keeps, of 256, from the top: the dimming
    CGRect soft;          // the rows behind the words, across the cut, in the stored frame
    uint8_t *blurred;     // those rows blurred, NULL with no words
    uint16_t *feather;    // how much of the blurred rows each row takes, of 256, fading in and out at the top and bottom
    void *blurScratch;    // temporary buffer for vImageTentConvolve_ARGB8888, freed in freeOver
} Over;

// How dark row `y` of `height` (from the top) is made: kBandDim across the middle 40% of the band about the
// words, kMotionDim past it, straight between.
static CGFloat dimAt(size_t y, size_t height) {
    CGFloat reach = height * kBandReach, t = (y - (height * kCentreY - reach)) / (2 * reach);
    if (t <= 0 || t >= 1) return kMotionDim;
    CGFloat edge = MIN(MIN(t, 1 - t) / 0.3, 1);
    return kMotionDim + (kBandDim - kMotionDim) * edge;
}

static Over makeOver(Motion motion, NSString *previous, NSString *line, NSString *next) {
    Over over = {0};
    over.words = newWords(previous, line, next, motion.cut, &over.drawn, SGLyricsClipStill);
    size_t rows = (size_t)motion.cut.height;
    over.keep = malloc(rows * sizeof(uint16_t));
    for (size_t y = 0; y < rows; y++) over.keep[y] = (uint16_t)round(256 * (1 - dimAt(y, rows)));
    if (!over.words) return over;
    CGRect cut = cutIn(motion);
    over.soft = CGRectMake(cut.origin.x, cut.origin.y + over.drawn.origin.y, cut.size.width, over.drawn.size.height);
    // Faded over the margin newWords leaves about the words, a font size, so every line is on blurred picture.
    size_t width = (size_t)over.soft.size.width, height = (size_t)over.soft.size.height;
    size_t fade = MAX(MIN((size_t)(motion.cut.width * kFont), height / 2), 1);
    over.blurred = malloc(width * height * 4);
    over.feather = malloc(height * sizeof(uint16_t));
    for (size_t y = 0; y < height; y++) over.feather[y] = (uint16_t)(256 * MIN(1.0, MIN(y, height - 1 - y) / (double)fade));
    uint32_t kernel = (uint32_t)(width * kSoftWidth) | 1;
    vImage_Buffer probe = {NULL, height, width, width * 4};
    vImage_Error scratchSize = vImageTentConvolve_ARGB8888(&probe, &probe, NULL, 0, 0, kernel, kernel, NULL, kvImageEdgeExtend | kvImageGetTempBufferSize);
    if (scratchSize > 0) over.blurScratch = malloc((size_t)scratchSize);
    return over;
}

static void freeOver(Over over) {
    CGImageRelease(over.words);
    free(over.keep);
    free(over.blurred);
    free(over.feather);
    free(over.blurScratch);
}

// The softening, the dimming and the words, drawn into `buffer`, a BGRA frame of the video: the rows behind
// the words blurred (Accelerate's tent blur) and faded in, every row of the cut darkened by its share in one
// pass, and one image the size of the words. All on the CPU. NO, with the frame left as it is, for a frame of
// another size or format than the track states, so the clip is not written without its words.
static BOOL drawOver(CVPixelBufferRef buffer, Motion motion, Over over) {
    CVPixelBufferLockBaseAddress(buffer, 0);
    uint8_t *base = CVPixelBufferGetBaseAddress(buffer);
    size_t bytesPerRow = CVPixelBufferGetBytesPerRow(buffer);
    CGRect cut = cutIn(motion);
    // Every write below is placed by the track's natural size, which the file states: a decoded frame of another
    // size or format is left as it is rather than written past its end.
    size_t frameWidth = CVPixelBufferGetWidth(buffer), frameHeight = CVPixelBufferGetHeight(buffer);
    CGRect frame = CGRectMake(0, 0, frameWidth, frameHeight);
    if (!base || CVPixelBufferIsPlanar(buffer) || CVPixelBufferGetPixelFormatType(buffer) != kCVPixelFormatType_32BGRA
        || frameWidth != (size_t)motion.stored.width || frameHeight != (size_t)motion.stored.height || bytesPerRow < frameWidth * 4
        || !CGRectContainsRect(frame, cut) || (over.blurred && !CGRectContainsRect(frame, over.soft))) {
        CVPixelBufferUnlockBaseAddress(buffer, 0);
        return NO;
    }
    if (over.blurred) {
        // An image counts its rows from the top, Core Graphics from the bottom.
        size_t top = (size_t)(motion.stored.height - CGRectGetMaxY(over.soft)), height = (size_t)over.soft.size.height;
        size_t width = (size_t)over.soft.size.width, rowBytes = width * 4;
        uint8_t *rows = base + top * bytesPerRow + (size_t)over.soft.origin.x * 4;
        vImage_Buffer from = {rows, height, width, bytesPerRow}, to = {over.blurred, height, width, rowBytes};
        uint32_t kernel = (uint32_t)(width * kSoftWidth) | 1;
        if (vImageTentConvolve_ARGB8888(&from, &to, over.blurScratch, 0, 0, kernel, kernel, NULL, kvImageEdgeExtend) == kvImageNoError) {
            for (size_t y = 0; y < height; y++) {
                uint8_t *sharp = rows + y * bytesPerRow;
                const uint8_t *soft = over.blurred + y * rowBytes;
                uint16_t share = over.feather[y];
                if (share == 256) memcpy(sharp, soft, rowBytes);
                else if (share) for (size_t i = 0; i < rowBytes; i++) sharp[i] += (uint8_t)(((soft[i] - sharp[i]) * share) >> 8);
            }
        }
    }
    // Blue and red, then green, each scaled in its own lane of the pixel; alpha is left as it is.
    size_t top = (size_t)cut.origin.y, width = (size_t)cut.size.width;
    for (size_t y = 0; y < (size_t)cut.size.height; y++) {
        uint32_t *pixel = (uint32_t *)(base + (top + y) * bytesPerRow) + (size_t)cut.origin.x, keep = over.keep[y];
        for (size_t x = 0; x < width; x++) {
            uint32_t v = pixel[x];
            pixel[x] = (((v & 0x00FF00FFu) * keep >> 8) & 0x00FF00FFu) | (((v & 0x0000FF00u) * keep >> 8) & 0x0000FF00u) | (v & 0xFF000000u);
        }
    }
    if (over.words) {
        CGContextRef context = newContext(motion.stored, base, bytesPerRow);
        CGContextDrawImage(context, CGRectOffset(over.drawn, cut.origin.x, cut.origin.y), over.words);
        CGContextRelease(context);
    }
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    return YES;
}

// Each frame of the video from `from` seconds (taken round its length) for `seconds`, round its end as often
// as needed, timed from 0, to `each`, which returns NO to stop. NO when a read failed.
static BOOL eachFrame(AVURLAsset *asset, AVAssetTrack *track, Motion motion, double from, double seconds,
                      BOOL (^each)(CMSampleBufferRef sample)) {
    int32_t scale = 600;   // a tick that 24, 25, 30 and 60 fps all land on
    double at = fmod(MAX(from, 0), motion.length), done = 0;
    // When the next frame is due: kMotionFPS on a schedule, so a 60 fps video keeps every other frame.
    double due = 0;
    while (seconds - done > 0.01) {
        double take = MIN(motion.length - at, seconds - done);
        AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:asset error:nil];
        AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
        }];
        // Copies, so drawing into one never touches a frame the decoder still refers to.
        output.alwaysCopiesSampleData = YES;
        if (!reader || ![reader canAddOutput:output]) return NO;
        [reader addOutput:output];
        reader.timeRange = CMTimeRangeMake(CMTimeMakeWithSeconds(at, scale), CMTimeMakeWithSeconds(take, scale));
        if (![reader startReading]) return NO;
        CMSampleBufferRef sample;
        while ((sample = [output copyNextSampleBuffer])) {
            // The first frame may start before `at`; it shows from the start of this stretch.
            CMTime time = CMTimeMakeWithSeconds(done + MAX(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample)) - at, 0), scale);
            CMSampleBufferRef timed = NULL;
            CMSampleTimingInfo timing = {kCMTimeInvalid, time, kCMTimeInvalid};
            BOOL keep = CMTimeGetSeconds(time) >= due - 0.002 && CMTimeGetSeconds(time) < done + take
                && CMSampleBufferGetImageBuffer(sample)
                && CMSampleBufferCreateCopyWithNewTiming(NULL, sample, 1, &timing, &timed) == noErr;
            CFRelease(sample);
            if (!keep) continue;
            // A jump in the video (its loop) starts the schedule again rather than keeping a burst of frames.
            due = due + 1.0 / kMotionFPS < CMTimeGetSeconds(time) ? CMTimeGetSeconds(time) + 0.5 / kMotionFPS : due + 1.0 / kMotionFPS;
            BOOL more = each(timed);
            CFRelease(timed);
            if (!more) {
                [reader cancelReading];
                return YES;
            }
        }
        if (reader.status != AVAssetReaderStatusCompleted) return NO;
        done += take;
        at = 0;
    }
    return YES;
}

CGImageRef SGLyricsClipMotionFrame(NSURL *motionFile, NSString *previous, NSString *line, NSString *next, double from) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:motionFile options:nil];
    Motion motion;
    AVAssetTrack *track = motionTrack(asset, &motion);
    if (!track) return NULL;
    Over over = makeOver(motion, previous, line, next);
    __block CGImageRef frame = NULL;
    eachFrame(asset, track, motion, from, motion.length, ^BOOL(CMSampleBufferRef sample) {
        CVPixelBufferRef buffer = CMSampleBufferGetImageBuffer(sample);
        if (!drawOver(buffer, motion, over)) return NO;
        CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
        CGContextRef context = newContext(motion.stored, CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetBytesPerRow(buffer));
        CGImageRef whole = CGBitmapContextCreateImage(context);
        CGContextRelease(context);
        CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
        frame = CGImageCreateWithImageInRect(whole, cutIn(motion));
        CGImageRelease(whole);
        return NO;
    });
    freeOver(over);
    return frame;
}

BOOL SGLyricsClipWriteOverMotion(NSURL *file, NSURL *motionFile, NSString *previous, NSString *line, NSString *next,
                                 double from, double seconds) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:motionFile options:nil];
    Motion motion;
    AVAssetTrack *track = motionTrack(asset, &motion);
    if (!track) return NO;
    // No longer than the video, which is then written whole and loops as it was made to.
    seconds = MIN(seconds, motion.length);
    NSURL *partial = [file URLByAppendingPathExtension:@"partial"];
    [NSFileManager.defaultManager removeItemAtURL:partial error:nil];
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:partial fileType:AVFileTypeMPEG4 error:nil];
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey: AVVideoCodecTypeH264,
        AVVideoWidthKey: @(motion.cut.width),
        AVVideoHeightKey: @(motion.cut.height),
        AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
        // As SGMotionClip.m's cut: about 2 Mbit/s at a Canvas's 720 x 960.
        AVVideoCompressionPropertiesKey: @{AVVideoAverageBitRateKey: @(motion.cut.width * motion.cut.height * 3)},
    }];
    if (!writer || ![writer canAddInput:input]) return NO;
    [writer addInput:input];
    if (![writer startWriting]) return NO;
    [writer startSessionAtSourceTime:kCMTimeZero];
    Over over = makeOver(motion, previous, line, next);
    __block BOOL ok = YES, any = NO;
    BOOL read = eachFrame(asset, track, motion, from, seconds, ^BOOL(CMSampleBufferRef sample) {
        if (!drawOver(CMSampleBufferGetImageBuffer(sample), motion, over)) {
            ok = NO;
            return NO;
        }
        while (!input.readyForMoreMediaData && writer.status == AVAssetWriterStatusWriting) [NSThread sleepForTimeInterval:0.002];
        ok = writer.status == AVAssetWriterStatusWriting && [input appendSampleBuffer:sample];
        any = YES;
        return ok;
    });
    freeOver(over);
    if (!read || !ok || !any) {
        [writer cancelWriting];
        return NO;
    }
    [input markAsFinished];
    [writer endSessionAtSourceTime:CMTimeMakeWithSeconds(seconds, 600)];
    dispatch_semaphore_t written = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(written); }];
    dispatch_semaphore_wait(written, DISPATCH_TIME_FOREVER);
    if (writer.status != AVAssetWriterStatusCompleted) return NO;
    [NSFileManager.defaultManager removeItemAtURL:file error:nil];
    return [NSFileManager.defaultManager moveItemAtURL:partial toURL:file error:nil];
}

NSString *SGLyricsClipLook(NSURL *motion, SGLyricsClipStyle style) {
    if (!motion) return [NSString stringWithFormat:@"%ld", (long)style];
    NSString *name = motion.lastPathComponent.stringByDeletingPathExtension;
    return [NSString stringWithFormat:@"m%@s%ld", name.length > 16 ? [name substringToIndex:16] : name, (long)style];
}
