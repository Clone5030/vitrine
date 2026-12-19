// An artist's own logo: a picture the user picks for one artist, its background taken off with Vision, kept as a PNG
// with alpha at Application Support/Vitrine/Logos/<artist id>.png (the base-62 id of its spotify:artist: URI, from
// SGRArtistID), cropped to what is drawn and its longest side at most kLogoSide pixels. ArtistHeader.x shows it in
// place of Apple Music's logo.
//
// Threading: main thread; the pick is scaled, cut out and written on the picker's queue, the file decoded on a global queue.
#import <Vision/Vision.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Artist.h"

static const CGFloat kLogoSide = 1024;
// Vision's mask is soft; a pixel fainter than this is not part of the logo's bounds.
static const uint8_t kAlphaFloor = 8;

static NSURL *logoURL(NSString *artistID) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *folder = [support URLByAppendingPathComponent:@"Vitrine/Logos" isDirectory:YES];
    return [folder URLByAppendingPathComponent:[artistID stringByAppendingString:@".png"]];
}

BOOL SGRArtistHasLogo(NSString *artistID) {
    return [NSFileManager.defaultManager fileExistsAtPath:logoURL(artistID).path];
}

// The artists whose logo is shown in white: a dark logo does not read on the page. The file keeps its colors.
static NSString *const kWhiteKey = @"spotifyglass.redesign.artist.logo.white";

BOOL SGRArtistLogoIsWhite(NSString *artistID) {
    return [SGArray(kWhiteKey) containsObject:artistID];
}

void SGRArtistSetLogoWhite(NSString *artistID, BOOL white) {
    if (SGRArtistLogoIsWhite(artistID) == white) return;
    NSMutableArray *ids = [SGArray(kWhiteKey) mutableCopy] ?: [NSMutableArray array];
    [ids removeObject:artistID];
    if (white) [ids addObject:artistID];
    [NSUserDefaults.standardUserDefaults setObject:ids.count ? ids : nil forKey:kWhiteKey];
    SGPrefsChanged();
}

// The logo's shape in white: its alpha kept, every color replaced.
static UIImage *whitened(UIImage *logo) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = logo.scale;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:logo.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGRect all = {CGPointZero, logo.size};
        [logo drawInRect:all];
        [UIColor.whiteColor setFill];
        UIRectFillUsingBlendMode(all, kCGBlendModeSourceIn);
    }];
}

void SGRArtistLoadLogo(NSString *artistID, void (^done)(UIImage *logo)) {
    NSURL *url = logoURL(artistID);
    BOOL white = SGRArtistLogoIsWhite(artistID);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *logo = [UIImage imageWithContentsOfFile:url.path];
        // The white one is drawn just now, so it is decoded already.
        logo = white && logo ? whitened(logo) : [logo imageByPreparingForDisplay];
        dispatch_async(dispatch_get_main_queue(), ^{ done(logo); });
    });
}

// The picture with everything but its main subject made transparent. The picture itself when iOS is before 17 or
// Vision finds no subject.
static CGImageRef cutOut(CGImageRef picture) {
    if (@available(iOS 17, *)) {
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:picture options:@{}];
        VNGenerateForegroundInstanceMaskRequest *request = [VNGenerateForegroundInstanceMaskRequest new];
        NSError *failure = nil;
        if (![handler performRequests:@[request] error:&failure]) {
            SGLog(@"redesign artist: no subject found for the logo: %@", failure.localizedDescription);
            return CGImageRetain(picture);
        }
        VNInstanceMaskObservation *mask = request.results.firstObject;
        if (!mask.allInstances.count) return CGImageRetain(picture);
        CVPixelBufferRef masked = [mask generateMaskedImageOfInstances:mask.allInstances fromRequestHandler:handler croppedToInstancesExtent:NO error:&failure];
        if (!masked) {
            SGLog(@"redesign artist: logo not cut out: %@", failure.localizedDescription);
            return CGImageRetain(picture);
        }
        static CIContext *context;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ context = [CIContext contextWithOptions:nil]; });
        CIImage *image = [CIImage imageWithCVPixelBuffer:masked];
        CGImageRef cut = [context createCGImage:image fromRect:image.extent];
        CVPixelBufferRelease(masked);
        if (cut) return cut;
    }
    return CGImageRetain(picture);
}

// The bounds of what is not transparent; the whole picture when nothing is drawn. `picture` is not retained.
static CGImageRef cropToDrawn(CGImageRef picture) {
    size_t width = CGImageGetWidth(picture), height = CGImageGetHeight(picture);
    NSMutableData *pixels = [NSMutableData dataWithLength:width * height * 4];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, width, height, 8, width * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), picture);
    CGContextRelease(context);
    const uint8_t *bytes = pixels.bytes;
    size_t left = width, right = 0, top = height, bottom = 0;
    for (size_t y = 0; y < height; y++) {
        for (size_t x = 0; x < width; x++) {
            if (bytes[(y * width + x) * 4 + 3] <= kAlphaFloor) continue;
            left = MIN(left, x); right = MAX(right, x); top = MIN(top, y); bottom = MAX(bottom, y);
        }
    }
    if (left > right) return CGImageRetain(picture);
    return CGImageCreateWithImageInRect(picture, CGRectMake(left, top, right - left + 1, bottom - top + 1));
}

// Off the main thread. Nil when the PNG could not be made.
static NSData *encodeLogo(UIImage *scaled) {
    CGImageRef cut = cutOut(scaled.CGImage);
    CGImageRef cropped = cropToDrawn(cut);
    CGImageRelease(cut);
    NSData *png = UIImagePNGRepresentation([UIImage imageWithCGImage:cropped]);
    CGImageRelease(cropped);
    return png;
}

void SGRArtistPickLogo(NSString *artistID, void (^done)(void)) {
    SGRPickPhotoAs(logoURL(artistID), kLogoSide, ^NSData *(UIImage *scaled) { return encodeLogo(scaled); }, ^(UIImage *scaled) { done(); });
}

void SGRArtistRemoveLogo(NSString *artistID) {
    SGRRemovePhoto(logoURL(artistID));
    SGRArtistSetLogoWhite(artistID, NO);
}
