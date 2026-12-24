// A picture the user picks, its background taken off with Vision, kept as a PNG with alpha at
// Application Support/Vitrine/Logos/<id>.png, cropped to what is drawn and its longest side at most kLogoSide pixels.
// Artists and albums share the folder and the list of white ones: Spotify's ids do not repeat between them.
#import <Vision/Vision.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"

static const CGFloat kLogoSide = 1024;
// Vision's mask is soft; a pixel fainter than this is not part of the logo's bounds.
static const uint8_t kAlphaFloor = 8;

static NSURL *logoURL(NSString *itemID) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *folder = [support URLByAppendingPathComponent:@"Vitrine/Logos" isDirectory:YES];
    return [folder URLByAppendingPathComponent:[itemID stringByAppendingString:@".png"]];
}

BOOL SGRHasLogo(NSString *itemID) {
    return [NSFileManager.defaultManager fileExistsAtPath:logoURL(itemID).path];
}

// The artists and albums whose logo is shown in white: a dark logo does not read on the page. The file keeps its colors.
// The key says artist because albums came later.
static NSString *const kWhiteKey = @"spotifyglass.redesign.artist.logo.white";

static BOOL isWhite(NSString *itemID) {
    return [SGArray(kWhiteKey) containsObject:itemID];
}

static void setWhite(NSString *itemID, BOOL white) {
    if (isWhite(itemID) == white) return;
    NSMutableArray *ids = [SGArray(kWhiteKey) mutableCopy] ?: [NSMutableArray array];
    [ids removeObject:itemID];
    if (white) [ids addObject:itemID];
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

// The picture's pixels, 4 bytes each with the alpha last.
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

// Takes the image and not its CGImage, which goes with it.
static BOOL seeThrough(UIImage *logo) {
    if (!logo.CGImage) return NO;
    NSData *pixels = pixelsOf(logo.CGImage);
    const uint8_t *bytes = pixels.bytes;
    for (NSUInteger i = 3; i < pixels.length; i += 4) if (bytes[i] <= kAlphaFloor) return YES;
    return NO;
}

void SGRLoadLogo(NSString *itemID, void (^done)(UIImage *logo)) {
    NSURL *url = logoURL(itemID);
    BOOL white = isWhite(itemID);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *logo = [UIImage imageWithContentsOfFile:url.path];
        // The white one is drawn just now, so it is decoded already. A picture with no background taken off has no shape
        // to draw: it would be a white block.
        logo = white && seeThrough(logo) ? whitened(logo) : [logo imageByPreparingForDisplay];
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
            SGLog(@"redesign logo: no subject found: %@", failure.localizedDescription);
            return CGImageRetain(picture);
        }
        VNInstanceMaskObservation *mask = request.results.firstObject;
        if (!mask.allInstances.count) return CGImageRetain(picture);
        CVPixelBufferRef masked = [mask generateMaskedImageOfInstances:mask.allInstances fromRequestHandler:handler croppedToInstancesExtent:NO error:&failure];
        if (!masked) {
            SGLog(@"redesign logo: not cut out: %@", failure.localizedDescription);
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
    NSData *pixels = pixelsOf(picture);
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

UIMenu *SGRLogoMenu(NSString *itemID, void (^changed)(void)) {
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray arrayWithObject:
        [UIAction actionWithTitle:@"Choose logo" image:[UIImage systemImageNamed:@"photo"] identifier:nil handler:^(UIAction *action) {
            SGRPickPhotoAs(logoURL(itemID), kLogoSide, ^NSData *(UIImage *scaled) { return encodeLogo(scaled); }, ^(UIImage *scaled) { changed(); });
        }]];
    if (SGRHasLogo(itemID)) {
        BOOL white = isWhite(itemID);
        UIAction *whiten = [UIAction actionWithTitle:@"White logo" image:[UIImage systemImageNamed:@"circle.lefthalf.filled"] identifier:nil handler:^(UIAction *action) {
            setWhite(itemID, !white);
            changed();
        }];
        whiten.state = white ? UIMenuElementStateOn : UIMenuElementStateOff;
        if (seeThrough([UIImage imageWithContentsOfFile:logoURL(itemID).path])) [actions addObject:whiten];
        UIAction *remove = [UIAction actionWithTitle:@"Remove logo" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(UIAction *action) {
            SGRRemovePhoto(logoURL(itemID));
            setWhite(itemID, NO);
            changed();
        }];
        remove.attributes = UIMenuElementAttributesDestructive;
        [actions addObject:remove];
    }
    return [UIMenu menuWithChildren:actions];
}
