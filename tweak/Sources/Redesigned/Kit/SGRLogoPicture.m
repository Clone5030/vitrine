#import <ImageIO/ImageIO.h>
#import <sys/stat.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <Vision/Vision.h>
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "SGRLogoPicture.h"

const CGFloat SGRLogoSmallest = 0.5, SGRLogoLargest = 1.75;
const SGRLogoLook SGRLogoPlainLook = {{{INFINITY, INFINITY}, {0, 0}}, SGRLogoOriginal, 1, 0, NO};

// The longest side a still picture is kept at, so that a small part of it is still sharp, and the one it is drawn at.
static const CGFloat kKeptSide = 2048, kDrawnSide = 1024;
// A frame's: the header never shows a logo larger, and a phone decodes one in a few milliseconds.
static const CGFloat kFrameSide = 720;
static const NSTimeInterval kShortestFrame = 1.0 / 30;
static const NSUInteger kMostFrames = 300;
// A picture of more pixels is refused before it is decoded, as ImageIO decodes some formats whole before scaling; of a
// moving one, a frame of more, or more of them in all, which would take a phone half a minute to read.
static const double kMostPixels = 100e6, kMostFramePixels = 20e6, kMostMovingPixels = 800e6;
static const unsigned long long kMostMovingBytes = 40 << 20;   // the picked file's, and what its frames take
// Vision's mask is soft; a pixel fainter than this is not part of the logo.
static const uint8_t kAlphaFloor = 8;
// How far a channel of a flat border may be from the corner's, and from there on it is the logo.
static const int kFlat = 12, kDrawn = 32;
static const CGFloat kLeastTrim = 0.02;

#pragma mark - the look

static double held(NSDictionary *stored, NSString *key, double least, double most, double otherwise) {
    id value = stored[key];
    double number = [value isKindOfClass:NSNumber.class] ? [value doubleValue] : NAN;
    return isfinite(number) ? MIN(most, MAX(least, number)) : otherwise;
}

NSDictionary *SGRLogoLookStored(SGRLogoLook look) {
    NSMutableDictionary *stored = [NSMutableDictionary dictionary];
    if (!CGRectIsNull(look.trim)) {
        stored[@"x"] = @(look.trim.origin.x);
        stored[@"y"] = @(look.trim.origin.y);
        stored[@"w"] = @(look.trim.size.width);
        stored[@"h"] = @(look.trim.size.height);
    }
    if (look.color != SGRLogoOriginal) stored[@"color"] = @(look.color);
    if (look.size != 1) stored[@"size"] = @(look.size);
    if (look.place != 0) stored[@"place"] = @(look.place);
    if (look.background) stored[@"background"] = @1;
    return stored;
}

SGRLogoLook SGRLogoLookFrom(NSDictionary *stored) {
    SGRLogoLook look = SGRLogoPlainLook;
    if (![stored isKindOfClass:NSDictionary.class]) return look;
    double x = held(stored, @"x", 0, 1 - kLeastTrim, -1), y = held(stored, @"y", 0, 1 - kLeastTrim, -1);
    double w = held(stored, @"w", kLeastTrim, 1, -1), h = held(stored, @"h", kLeastTrim, 1, -1);
    if (x >= 0 && y >= 0 && w > 0 && h > 0) look.trim = CGRectMake(x, y, MIN(w, 1 - x), MIN(h, 1 - y));
    look.color = (NSInteger)held(stored, @"color", SGRLogoAccent, 0xFFFFFF, SGRLogoOriginal);
    look.size = held(stored, @"size", SGRLogoSmallest, SGRLogoLargest, 1);
    look.place = held(stored, @"place", -1, 1, 0);
    look.background = held(stored, @"background", 0, 1, 0) == 1;
    return look;
}

#pragma mark - the files

@implementation SGRLogoFiles

- (instancetype)initWithFolder:(NSURL *)folder name:(NSString *)name {
    if (!(self = [super init])) return nil;
    _picture = [folder URLByAppendingPathComponent:[name stringByAppendingString:@".png"] isDirectory:NO];
    _whole = [folder URLByAppendingPathComponent:[name stringByAppendingString:@".whole"] isDirectory:NO];
    _moving = [folder URLByAppendingPathComponent:[name stringByAppendingString:@".moving"] isDirectory:YES];
    return self;
}

- (BOOL)hasWhole {
    return [NSFileManager.defaultManager fileExistsAtPath:_whole.path];
}

- (BOOL)isMoving {
    return [NSFileManager.defaultManager fileExistsAtPath:_moving.path];
}

- (void)remove {
    for (NSURL *url in @[_picture, _whole, _moving]) [NSFileManager.defaultManager removeItemAtURL:url error:nil];
}

// The picture last: it alone says that there is a logo, so a move cut short leaves none rather than half of two.
- (BOOL)carryTo:(SGRLogoFiles *)other {
    NSFileManager *files = NSFileManager.defaultManager;
    NSError *failure = nil;
    BOOL moved = [files createDirectoryAtURL:other.picture.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&failure];
    if (moved && self.hasWhole) moved = [files moveItemAtURL:_whole toURL:other.whole error:&failure];
    if (moved && self.isMoving) moved = [files moveItemAtURL:_moving toURL:other.moving error:&failure];
    if (moved) moved = [files moveItemAtURL:_picture toURL:other.picture error:&failure];
    if (!moved) SGLog(@"redesign logo: not moved: %@", SGErrorCode(failure));
    return moved;
}

// Files of a name nobody else has, in the temporary folder.
+ (instancetype)temporary {
    NSURL *folder = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
    return [[self alloc] initWithFolder:[folder URLByAppendingPathComponent:@"VitrineLogo" isDirectory:YES] name:NSUUID.UUID.UUIDString];
}

- (void)removeLater {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [self remove]; });
}

- (BOOL)moveTo:(SGRLogoFiles *)other {
    SGRLogoFiles *old = [SGRLogoFiles temporary];
    if ([NSFileManager.defaultManager fileExistsAtPath:other.picture.path] && ![other carryTo:old]) return NO;
    BOOL moved = [self carryTo:other];
    if (!moved) {
        [other remove];
        [old carryTo:other];
    }
    [old removeLater];
    return moved;
}

- (void)discard {
    SGRLogoFiles *old = [SGRLogoFiles temporary];
    if ([self carryTo:old]) [old removeLater];
    else [self remove];
}

@end

#pragma mark - pixels

// The picture's pixels, 4 bytes each with the alpha last, the top row first.
static NSData *pixelsOf(CGImageRef picture) {
    size_t width = CGImageGetWidth(picture), height = CGImageGetHeight(picture);
    NSMutableData *pixels = [NSMutableData dataWithLength:width * height * 4];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, width, height, 8, width * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), picture);
    CGContextRelease(context);
    return pixels;
}

typedef struct {
    CGRect box;     // the visible part, in shares of the picture; CGRectNull with nothing in it
    BOOL clear;     // it has see-through parts
    double drawn;   // the share of its pixels that are not see-through
} Scan;

static BOOL differs(const uint8_t *a, const uint8_t *b, int by) {
    return abs(a[0] - b[0]) > by || abs(a[1] - b[1]) > by || abs(a[2] - b[2]) > by;
}

// The visible part is what is not see-through, or, in a picture with no see-through parts whose corners are one color,
// what is not that color. All of any other picture.
static Scan scan(CGImageRef picture) {
    size_t width = CGImageGetWidth(picture), height = CGImageGetHeight(picture), count = width * height, faint = 0;
    NSData *pixels = pixelsOf(picture);
    const uint8_t *bytes = pixels.bytes;
    for (size_t i = 0; i < count; i++) faint += bytes[i * 4 + 3] <= kAlphaFloor;
    Scan found = {CGRectMake(0, 0, 1, 1), faint > 0, 1 - (double)faint / count};
    const uint8_t *corner = bytes;
    if (!found.clear) {
        const uint8_t *others[] = {bytes + (width - 1) * 4, bytes + (count - width) * 4, bytes + (count - 1) * 4};
        for (int i = 0; i < 3; i++) if (differs(corner, others[i], kFlat)) return found;
    }
    size_t left = width, right = 0, top = height, bottom = 0;
    for (size_t y = 0; y < height; y++) {
        for (size_t x = 0; x < width; x++) {
            const uint8_t *pixel = bytes + (y * width + x) * 4;
            if (found.clear ? pixel[3] <= kAlphaFloor : !differs(pixel, corner, kDrawn)) continue;
            left = MIN(left, x); right = MAX(right, x); top = MIN(top, y); bottom = MAX(bottom, y);
        }
    }
    found.box = left > right ? CGRectNull : CGRectMake((double)left / width, (double)top / height,
                                                       (double)(right - left + 1) / width, (double)(bottom - top + 1) / height);
    return found;
}

// The part of the picture inside `trim`, its longest side at most `side`, its shape in `color` when there is one.
static CGImageRef newDrawn(CGImageRef picture, CGRect trim, UIColor *color, CGFloat side) CF_RETURNS_RETAINED {
    CGFloat width = CGImageGetWidth(picture), height = CGImageGetHeight(picture);
    CGRect part = CGRectIntersection(CGRectMake(round(trim.origin.x * width), round(trim.origin.y * height),
                                                MAX(1, round(trim.size.width * width)), MAX(1, round(trim.size.height * height))),
                                     CGRectMake(0, 0, width, height));
    CGImageRef cut = CGRectIsEmpty(part) ? CGImageRetain(picture) : CGImageCreateWithImageInRect(picture, part);
    CGFloat scale = MIN(1, side / MAX(CGImageGetWidth(cut), CGImageGetHeight(cut)));
    size_t across = MAX(1, (size_t)round(CGImageGetWidth(cut) * scale)), down = MAX(1, (size_t)round(CGImageGetHeight(cut) * scale));
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    // The layout the screen takes as it is, so nothing converts it on the main thread.
    CGContextRef context = CGBitmapContextCreate(NULL, across, down, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    CGRect all = CGRectMake(0, 0, across, down);
    CGContextDrawImage(context, all, cut);
    CGImageRelease(cut);
    if (color) {
        CGContextSetBlendMode(context, kCGBlendModeSourceIn);
        CGContextSetFillColorWithColor(context, color.CGColor);
        CGContextFillRect(context, all);
    }
    CGImageRef drawn = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return drawn;
}

static CGImageRef newPictureAt(NSURL *url) CF_RETURNS_RETAINED {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return NULL;
    CGImageRef picture = CGImageSourceCreateImageAtIndex(source, 0, (__bridge CFDictionaryRef)@{(id)kCGImageSourceShouldCache: @NO});
    CFRelease(source);
    return picture;
}

static NSData *encoded(CGImageRef picture, UTType *type) {
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data, (__bridge CFStringRef)type.identifier, 1, NULL);
    if (!destination) return nil;
    CGImageDestinationAddImage(destination, picture, (__bridge CFDictionaryRef)@{(id)kCGImageDestinationLossyCompressionQuality: @0.9});
    BOOL done = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    return done ? data : nil;
}

#pragma mark - reading a pick

// The picture with everything but its main subject made transparent, the same size. NULL when iOS is before 17 or Vision
// finds no subject.
static CGImageRef newCutOut(CGImageRef picture) CF_RETURNS_RETAINED {
    if (@available(iOS 17, *)) {
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:picture options:@{}];
        VNGenerateForegroundInstanceMaskRequest *request = [VNGenerateForegroundInstanceMaskRequest new];
        NSError *failure = nil;
        if (![handler performRequests:@[request] error:&failure]) {
            SGLog(@"redesign logo: no subject found: %@", SGErrorCode(failure));
            return NULL;
        }
        VNInstanceMaskObservation *mask = request.results.firstObject;
        if (!mask.allInstances.count) return NULL;
        CVPixelBufferRef masked = [mask generateMaskedImageOfInstances:mask.allInstances fromRequestHandler:handler croppedToInstancesExtent:NO error:&failure];
        if (!masked) {
            SGLog(@"redesign logo: not cut out: %@", SGErrorCode(failure));
            return NULL;
        }
        static CIContext *context;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ context = [CIContext contextWithOptions:nil]; });
        CIImage *image = [CIImage imageWithCVPixelBuffer:masked];
        CGImageRef cut = [context createCGImage:image fromRect:image.extent];
        CVPixelBufferRelease(masked);
        return cut;
    }
    return NULL;
}

// How long frame `index` stays, 0 when the file does not say, as a still picture of several (a TIFF's pages) does not.
static NSTimeInterval delayAt(CGImageSourceRef source, size_t index) {
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, index, NULL));
    NSArray<NSArray *> *kinds = @[
        @[(id)kCGImagePropertyGIFDictionary, (id)kCGImagePropertyGIFUnclampedDelayTime, (id)kCGImagePropertyGIFDelayTime],
        @[(id)kCGImagePropertyPNGDictionary, (id)kCGImagePropertyAPNGUnclampedDelayTime, (id)kCGImagePropertyAPNGDelayTime],
        @[(id)kCGImagePropertyWebPDictionary, (id)kCGImagePropertyWebPUnclampedDelayTime, (id)kCGImagePropertyWebPDelayTime],
        @[(id)kCGImagePropertyHEICSDictionary, (id)kCGImagePropertyHEICSUnclampedDelayTime, (id)kCGImagePropertyHEICSDelayTime],
    ];
    for (NSArray *kind in kinds) {
        NSDictionary *own = properties[kind[0]];
        NSNumber *delay = own[kind[1]] ?: own[kind[2]];
        if (!delay) continue;
        // Browsers show a frame of 10 ms or less, which a file means as "no matter", for 100 ms.
        return delay.doubleValue <= 0.011 ? 0.1 : delay.doubleValue;
    }
    return 0;
}

static NSURL *frameURL(NSURL *folder, NSUInteger index) {
    return [folder URLByAppendingPathComponent:[NSString stringWithFormat:@"%lu.png", (unsigned long)index]];
}

static NSURL *infoURL(NSURL *folder) {
    return [folder URLByAppendingPathComponent:@"info.plist"];
}

// Every frame is written on its own, whole, so that playing one needs neither the file nor the frames before it.
static SGRLogoFault importMoving(CGImageSourceRef source, SGRLogoFiles *files, BOOL (^stopped)(void)) {
    size_t count = CGImageSourceGetCount(source);
    if (![NSFileManager.defaultManager createDirectoryAtURL:files.moving withIntermediateDirectories:YES attributes:nil error:nil]) return SGRLogoFaultUnreadable;
    NSMutableArray<NSNumber *> *delays = [NSMutableArray array];
    CGRect box = CGRectNull;
    BOOL clear = NO;
    double most = -1;
    NSUInteger best = 0;
    unsigned long long bytes = 0;
    // What the frames so far have in hand beyond the time their predecessors take: one that would come sooner than a
    // 30th of a second after the last is left out, and its time goes to that one.
    NSTimeInterval since = kShortestFrame;
    for (size_t i = 0; i < count; i++) {
        if (stopped()) return SGRLogoFaultUnreadable;
        NSTimeInterval delay = delayAt(source, i) ?: 0.1;
        if (delays.count && since < kShortestFrame - 0.001) {
            delays[delays.count - 1] = @(delays.lastObject.doubleValue + delay);
            since += delay;
            continue;
        }
        if (delays.count >= kMostFrames) return SGRLogoFaultTooLarge;
        @autoreleasepool {
            CGImageRef frame = CGImageSourceCreateImageAtIndex(source, i, (__bridge CFDictionaryRef)@{(id)kCGImageSourceShouldCache: @NO});
            if (!frame) return SGRLogoFaultUnreadable;
            CGImageRef small = newDrawn(frame, CGRectMake(0, 0, 1, 1), nil, kFrameSide);
            CGImageRelease(frame);
            Scan found = scan(small);
            NSData *data = encoded(small, UTTypePNG);
            CGImageRelease(small);
            if (![data writeToURL:frameURL(files.moving, delays.count) atomically:NO]) return SGRLogoFaultUnreadable;
            bytes += data.length;
            if (bytes > kMostMovingBytes) return SGRLogoFaultTooLarge;
            clear |= found.clear;
            if (!CGRectIsNull(found.box)) box = CGRectUnion(box, found.box);
            // Stands for the logo when it stands still: the frame with the most in it, the first of equals, as many begin empty.
            double drawn = found.clear ? found.drawn : CGRectIsNull(found.box) ? 0 : 1;
            if (drawn > most + 0.001) {
                most = drawn;
                best = delays.count;
            }
        }
        [delays addObject:@(delay)];
        since = delay;
    }
    NSFileManager *manager = NSFileManager.defaultManager;
    if (![manager copyItemAtURL:frameURL(files.moving, best) toURL:files.picture error:nil]) return SGRLogoFaultUnreadable;
    if (delays.count < 2) {
        [manager removeItemAtURL:files.moving error:nil];
        return SGRLogoFaultNone;
    }
    if (CGRectIsNull(box)) box = CGRectMake(0, 0, 1, 1);
    NSDictionary *info = @{@"delays": delays, @"clear": @(clear), @"best": @(best),
                           @"box": @[@(box.origin.x), @(box.origin.y), @(box.size.width), @(box.size.height)]};
    SGLog(@"redesign logo: %lu of %zu frames kept, %.1f MB", (unsigned long)delays.count, count, bytes / 1e6);
    return [info writeToURL:infoURL(files.moving) error:nil] ? SGRLogoFaultNone : SGRLogoFaultUnreadable;
}

static SGRLogoFault importStill(CGImageSourceRef source, SGRLogoFiles *files) {
    CGImageRef picture = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)@{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @(kKeptSide),
    });
    if (!picture) return SGRLogoFaultUnreadable;
    // One that comes with see-through parts has had its background taken off by whoever made it, and Vision could take a letter.
    CGImageRef cut = scan(picture).clear ? NULL : newCutOut(picture);
    BOOL written = [encoded(cut ?: picture, UTTypePNG) writeToURL:files.picture atomically:NO];
    if (cut && written) written = [encoded(picture, UTTypeJPEG) writeToURL:files.whole atomically:NO];
    CGImageRelease(cut);
    CGImageRelease(picture);
    return written ? SGRLogoFaultNone : SGRLogoFaultUnreadable;
}

SGRLogoFault SGRLogoImport(NSURL *picked, SGRLogoFiles *files, BOOL (^stopped)(void)) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)picked, NULL);
    if (!source) return SGRLogoFaultUnreadable;
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    double pixels = [properties[(id)kCGImagePropertyPixelWidth] doubleValue] * [properties[(id)kCGImagePropertyPixelHeight] doubleValue];
    if (pixels == 0) {   // ImageIO gives no frame of a GIF as large as this, only the size it says it has
        NSDictionary *gif = ((NSDictionary *)CFBridgingRelease(CGImageSourceCopyProperties(source, NULL)))[(id)kCGImagePropertyGIFDictionary];
        pixels = [gif[(id)kCGImagePropertyGIFCanvasPixelWidth] doubleValue] * [gif[(id)kCGImagePropertyGIFCanvasPixelHeight] doubleValue];
    }
    size_t count = CGImageSourceGetCount(source);
    BOOL moves = count > 1 && (!properties.count || delayAt(source, 0) > 0);
    NSNumber *size = nil;
    [picked getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    BOOL large = moves ? pixels > kMostFramePixels || pixels * count > kMostMovingPixels || size.unsignedLongLongValue > kMostMovingBytes
                       : pixels > kMostPixels;
    SGRLogoFault fault = SGRLogoFaultUnreadable;
    [NSFileManager.defaultManager createDirectoryAtURL:files.picture.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    if (large) fault = SGRLogoFaultTooLarge;
    else if (pixels > 0) fault = moves ? importMoving(source, files, stopped) : importStill(source, files);
    CFRelease(source);
    if (fault) SGLog(@"redesign logo: a pick of %.1f MP in %zu frames not kept, %@", pixels / 1e6, count, fault == SGRLogoFaultTooLarge ? @"too large" : @"not read or written");
    return fault;
}

#pragma mark - drawing

@implementation SGRLogoFrames {
    NSURL *_folder;
    CGRect _trim;
    UIColor *_color;
    ino_t _own;   // the folder's, which one put in its place later does not have
}

static ino_t inodeOf(NSURL *folder) {
    struct stat found;
    return stat(folder.fileSystemRepresentation, &found) ? 0 : found.st_ino;
}

- (instancetype)initWithFolder:(NSURL *)folder delays:(NSArray<NSNumber *> *)delays trim:(CGRect)trim color:(UIColor *)color {
    if (!(self = [super init])) return nil;
    _folder = folder;
    _delays = delays;
    _trim = trim;
    _color = color;
    _own = inodeOf(folder);
    return self;
}

- (CGImageRef)newFrame:(NSUInteger)index {
    if (inodeOf(_folder) != _own) return NULL;
    CGImageRef whole = newPictureAt(frameURL(_folder, index));
    if (!whole) return NULL;
    CGImageRef frame = newDrawn(whole, _trim, _color, kFrameSide);
    CGImageRelease(whole);
    return frame;
}

@end

@implementation SGRLogo

- (instancetype)initWithImage:(UIImage *)image frames:(SGRLogoFrames *)frames clear:(BOOL)clear trim:(CGRect)trim {
    if (!(self = [super init])) return nil;
    _still = image;
    _frames = frames;
    _clear = clear;
    _trim = trim;
    _size = 1;
    return self;
}

+ (instancetype)logoWithImage:(UIImage *)image {
    return [[self alloc] initWithImage:image frames:nil clear:NO trim:CGRectMake(0, 0, 1, 1)];
}

@end

SGRLogo *SGRLogoMake(SGRLogoFiles *files, SGRLogoLook look, UIColor *accent) {
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:infoURL(files.moving) error:nil];
    CGImageRef picture = newPictureAt(!info && look.background && files.hasWhole ? files.whole : files.picture);
    if (!picture) return nil;
    // Decoded once, for the scan and the drawing.
    CGImageRef decoded = newDrawn(picture, CGRectMake(0, 0, 1, 1), nil, kKeptSide);
    CGImageRelease(picture);
    picture = decoded;
    BOOL clear = NO;
    CGRect box;
    if (info) {
        NSArray<NSNumber *> *kept = info[@"box"];
        box = CGRectMake(kept[0].doubleValue, kept[1].doubleValue, kept[2].doubleValue, kept[3].doubleValue);
        clear = [info[@"clear"] boolValue];
    } else {
        Scan found = scan(picture);
        box = CGRectIsNull(found.box) ? CGRectMake(0, 0, 1, 1) : found.box;
        clear = found.clear;
    }
    CGRect trim = CGRectIsNull(look.trim) ? box : look.trim;
    // With no see-through parts there is no shape to draw: it would be a block of the color.
    UIColor *color = !clear || look.color == SGRLogoOriginal ? nil : look.color == SGRLogoAccent ? accent : SGColorRGB(look.color);
    CGImageRef drawn = newDrawn(picture, trim, color, kDrawnSide);
    CGImageRelease(picture);
    SGRLogoFrames *frames = info ? [[SGRLogoFrames alloc] initWithFolder:files.moving delays:info[@"delays"] trim:trim color:color] : nil;
    SGRLogo *logo = [[SGRLogo alloc] initWithImage:[UIImage imageWithCGImage:drawn] frames:frames clear:clear trim:trim];
    CGImageRelease(drawn);
    logo.size = look.size;
    logo.place = look.place;
    return logo;
}

UIImage *SGRLogoUntrimmed(SGRLogoFiles *files, BOOL background) {
    CGImageRef picture = newPictureAt(background && files.hasWhole ? files.whole : files.picture);
    if (!picture) return nil;
    CGImageRef drawn = newDrawn(picture, CGRectMake(0, 0, 1, 1), nil, kDrawnSide);
    CGImageRelease(picture);
    UIImage *image = [UIImage imageWithCGImage:drawn];
    CGImageRelease(drawn);
    return image;
}
