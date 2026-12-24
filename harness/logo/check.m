// What a user's own logo goes through, on pictures made here: read, trimmed, colored, drawn, moved into place. Each check
// names the fault it would catch.
#import <UIKit/UIKit.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Redesigned/Kit/SGRLogoPicture.h"

UIColor *SGColorRGB(NSInteger rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0 green:((rgb >> 8) & 0xFF) / 255.0 blue:(rgb & 0xFF) / 255.0 alpha:1];
}

static int failures;
static void expect(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

static NSURL *folder;
static BOOL (^const never)(void) = ^BOOL { return NO; };

// `width` x `height` with `box` in `ink` on `paper` (NULL: see-through); a pixel box counts from the top left.
static CGImageRef newPicture(size_t width, size_t height, UIColor *paper, UIColor *ink, CGRect box) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, width, height, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (paper) {
        CGContextSetFillColorWithColor(c, paper.CGColor);
        CGContextFillRect(c, CGRectMake(0, 0, width, height));
    }
    CGContextSetFillColorWithColor(c, ink.CGColor);
    CGContextFillRect(c, CGRectMake(box.origin.x, height - CGRectGetMaxY(box), box.size.width, box.size.height));
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return image;
}

static NSURL *made(NSString *name, UTType *type, NSArray *images, NSDictionary *each) {
    NSURL *url = [folder URLByAppendingPathComponent:name];
    CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, (__bridge CFStringRef)type.identifier, images.count, NULL);
    for (id image in images) CGImageDestinationAddImage(d, (__bridge CGImageRef)image, (__bridge CFDictionaryRef)each);
    if (!d || !CGImageDestinationFinalize(d)) printf("could not write %s\n", name.UTF8String);
    if (d) CFRelease(d);
    return url;
}

static SGRLogoFiles *files(NSString *name) {
    return [[SGRLogoFiles alloc] initWithFolder:[folder URLByAppendingPathComponent:@"logos"] name:name];
}

static BOOL near(CGRect a, CGRect b) {
    return fabs(a.origin.x - b.origin.x) < 0.01 && fabs(a.origin.y - b.origin.y) < 0.01
        && fabs(a.size.width - b.size.width) < 0.01 && fabs(a.size.height - b.size.height) < 0.01;
}

// The pixel in the middle, 0xRRGGBBAA.
static uint32_t middle(CGImageRef image) {
    uint8_t p[4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(p, 1, 1, 8, 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGContextDrawImage(c, CGRectMake(-(CGFloat)(CGImageGetWidth(image) / 2), -(CGFloat)(CGImageGetHeight(image) / 2), CGImageGetWidth(image), CGImageGetHeight(image)), image);
    CGContextRelease(c);
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

static void checkLooks(void) {
    SGRLogoLook look = {CGRectMake(0.1, 0.2, 0.5, 0.6), 0x123456, 1.25, -0.5, YES};
    SGRLogoLook back = SGRLogoLookFrom(SGRLogoLookStored(look));
    expect(near(back.trim, look.trim) && back.color == look.color && back.size == look.size && back.place == look.place && back.background, @"a look is read back as it was stored");
    expect(SGRLogoLookStored(SGRLogoPlainLook).count == 0 && CGRectIsNull(SGRLogoLookFrom(@{}).trim), @"the plain look stores nothing");
    look = SGRLogoLookFrom(@{@"x": @0.5, @"y": @(NAN), @"w": @9, @"h": @1, @"color": @99999999, @"size": @40, @"place": @-7});
    expect(CGRectIsNull(look.trim) && look.color == 0xFFFFFF && look.size == SGRLogoLargest && look.place == -1, @"numbers of an import out of range are held to it");
    look = SGRLogoLookFrom(@{@"x": @0.9, @"y": @0, @"w": @1, @"h": @1});
    expect(CGRectGetMaxX(look.trim) <= 1.0001, @"a stored trim never reaches past the picture");
    expect(SGRLogoLookFrom((NSDictionary *)@[@1]).size == 1, @"a look that is no dictionary is the plain one");
}

static void checkStill(void) {
    CGImageRef drawn = newPicture(400, 200, nil, UIColor.blackColor, CGRectMake(100, 50, 200, 40));
    NSURL *png = made(@"clear.png", UTTypePNG, @[(__bridge id)drawn], nil);
    SGRLogoFiles *clear = files(@"clear");
    expect(SGRLogoImport(png, clear, never) == SGRLogoFaultNone && !clear.isMoving && !clear.hasWhole, @"a see-through PNG is kept, and Vision takes nothing off it");
    SGRLogo *logo = SGRLogoMake(clear, SGRLogoPlainLook, nil);
    expect(near(logo.trim, CGRectMake(0.25, 0.25, 0.5, 0.2)) && logo.still.size.width == 200 && logo.still.size.height == 40, @"on its own the trim is the visible part");
    expect(logo.clear && middle(logo.still.CGImage) == 0x000000FF, @"its colors are its own");
    SGRLogoLook look = SGRLogoPlainLook;
    look.color = 0xFF8000;
    expect(middle(SGRLogoMake(clear, look, nil).still.CGImage) == 0xFF8000FF, @"a color fills the shape");
    look.trim = CGRectMake(0, 0, 1, 1);
    logo = SGRLogoMake(clear, look, nil);
    expect(logo.still.size.width == 400 && middle(logo.still.CGImage) == 0x00000000, @"the whole picture is there again, and the color stays out of its see-through parts");
    look.color = SGRLogoAccent;
    look.trim = CGRectNull;
    expect(middle(SGRLogoMake(clear, look, UIColor.greenColor).still.CGImage) == 0x00FF00FF, @"the accent is the one handed over");

    // No subject for Vision in a flat bar is not certain, so the files are put there by hand.
    CGImageRef flat = newPicture(400, 200, UIColor.whiteColor, UIColor.redColor, CGRectMake(40, 20, 100, 100));
    SGRLogoFiles *opaque = files(@"opaque");
    made(@"logos/opaque.png", UTTypePNG, @[(__bridge id)flat], nil);
    look.color = 0;
    logo = SGRLogoMake(opaque, look, nil);
    expect(near(logo.trim, CGRectMake(0.1, 0.1, 0.25, 0.5)) && !logo.clear, @"a border of one color is trimmed off");
    expect(middle(logo.still.CGImage) == 0xFF0000FF, @"a picture with no see-through parts is not made a block of the color");

    // As a version before the editor left it: cropped, and nothing beside it.
    CGImageRef old = newPicture(300, 100, nil, UIColor.whiteColor, CGRectMake(0, 0, 300, 100));
    made(@"logos/old.png", UTTypePNG, @[(__bridge id)old], nil);
    logo = SGRLogoMake(files(@"old"), SGRLogoPlainLook, nil);
    expect(logo.still.size.width == 300 && logo.still.size.height == 100 && !logo.frames && logo.size == 1, @"a logo of an earlier version looks as it did");

    made(@"logos/cut.whole", UTTypeJPEG, @[(__bridge id)flat], nil);
    made(@"logos/cut.png", UTTypePNG, @[(__bridge id)drawn], nil);
    look = SGRLogoPlainLook;
    look.background = YES;
    expect(!SGRLogoMake(files(@"cut"), look, nil).clear && SGRLogoMake(files(@"cut"), SGRLogoPlainLook, nil).clear, @"the background can be had back");
    CGImageRelease(drawn);
    CGImageRelease(flat);
    CGImageRelease(old);
}

static NSArray *frames(NSUInteger count, BOOL blank, UIColor *paper) {
    NSMutableArray *images = [NSMutableArray array];
    for (NSUInteger i = 0; i < count; i++) {
        CGRect box = blank && i == 0 ? CGRectZero : CGRectMake(20 + 10 * (i % 5), 30, 40, 20);
        [images addObject:CFBridgingRelease(newPicture(200, 100, paper, UIColor.blackColor, box))];
    }
    return images;
}

static double total(SGRLogo *logo) {
    return [[logo.frames.delays valueForKeyPath:@"@sum.self"] doubleValue];
}

static void checkMoving(void) {
    NSDictionary *tenth = @{(id)kCGImagePropertyGIFDictionary: @{(id)kCGImagePropertyGIFUnclampedDelayTime: @0.1}};
    NSURL *gif = made(@"moving.gif", UTTypeGIF, frames(5, YES, nil), tenth);
    SGRLogoFiles *moving = files(@"gif");
    expect(SGRLogoImport(gif, moving, never) == SGRLogoFaultNone && moving.isMoving, @"a GIF is kept as a moving one");
    SGRLogo *logo = SGRLogoMake(moving, SGRLogoPlainLook, nil);
    expect(logo.frames.delays.count == 5 && fabs(total(logo) - 0.5) < 0.001, @"with all its frames and their time");
    // The box moves from x 30 to 100 over the drawn frames.
    expect(near(logo.trim, CGRectMake(0.15, 0.3, 0.35, 0.2)), [NSString stringWithFormat:@"the trim holds what is visible in any frame (%@)", NSStringFromCGRect(logo.trim)]);
    expect(middle(SGRLogoUntrimmed(moving, NO).CGImage) != 0 || SGRLogoMake(moving, SGRLogoPlainLook, nil).still.size.width == 70, @"a blank first frame does not stand for the logo");
    SGRLogoLook look = SGRLogoPlainLook;
    look.color = 0xFFFFFF;
    look.trim = CGRectMake(0.2, 0.3, 0.2, 0.2);   // the box of the third frame
    logo = SGRLogoMake(moving, look, nil);
    CGImageRef frame = [logo.frames newFrame:2], empty = [logo.frames newFrame:0];
    expect(frame && CGImageGetWidth(frame) == 40 && middle(frame) == 0xFFFFFFFF, @"the trim and the color are on the frames too");
    expect(empty && middle(empty) == 0, @"and not on what is see-through in one");
    CGImageRelease(frame);
    CGImageRelease(empty);
    expect([logo.frames newFrame:9] == NULL, @"a frame that is not there is none");

    NSDictionary *fast = @{(id)kCGImagePropertyGIFDictionary: @{(id)kCGImagePropertyGIFUnclampedDelayTime: @0.02}};
    SGRLogoFiles *quick = files(@"fast");
    SGRLogoImport(made(@"fast.gif", UTTypeGIF, frames(20, NO, nil), fast), quick, never);
    logo = SGRLogoMake(quick, SGRLogoPlainLook, nil);
    expect(logo.frames.delays.count == 10 && fabs(total(logo) - 0.4) < 0.001, [NSString stringWithFormat:@"50 frames a second become 25, in the same time (%lu, %.2f s)", (unsigned long)logo.frames.delays.count, total(logo)]);
    NSDictionary *none = @{(id)kCGImagePropertyGIFDictionary: @{(id)kCGImagePropertyGIFUnclampedDelayTime: @0}};
    SGRLogoFiles *zero = files(@"zero");
    SGRLogoImport(made(@"zero.gif", UTTypeGIF, frames(3, NO, nil), none), zero, never);
    expect(fabs(total(SGRLogoMake(zero, SGRLogoPlainLook, nil)) - 0.3) < 0.001, @"frames with no time take a tenth of a second");

    SGRLogoFiles *solid = files(@"solid");
    SGRLogoImport(made(@"solid.gif", UTTypeGIF, frames(3, NO, UIColor.yellowColor), tenth), solid, never);
    look.trim = CGRectNull;
    logo = SGRLogoMake(solid, look, nil);
    expect(!logo.clear && near(logo.trim, CGRectMake(0.1, 0.3, 0.3, 0.2)), @"a moving one on one color is trimmed to what moves, and not colored");

    NSDictionary *apng = @{(id)kCGImagePropertyPNGDictionary: @{(id)kCGImagePropertyAPNGUnclampedDelayTime: @0.1}};
    NSDictionary *heics = @{(id)kCGImagePropertyHEICSDictionary: @{(id)kCGImagePropertyHEICSUnclampedDelayTime: @0.1}};
    for (NSArray *kind in @[@[@"moving.png", UTTypePNG, apng], @[@"moving.heics", [UTType typeWithIdentifier:@"public.heics"], heics]]) {
        SGRLogoFiles *other = files([kind[0] stringByDeletingPathExtension]);
        [other remove];
        SGRLogoFault fault = SGRLogoImport(made(kind[0], kind[1], frames(4, NO, nil), kind[2]), other, never);
        logo = SGRLogoMake(other, SGRLogoPlainLook, nil);
        expect(!fault && logo.frames.delays.count == 4 && fabs(total(logo) - 0.4) < 0.01 && logo.clear, [NSString stringWithFormat:@"%@ moves and keeps its see-through parts", kind[0]]);
    }
}

static void checkRefused(void) {
    NSURL *text = [folder URLByAppendingPathComponent:@"text.gif"];
    [@"not a picture" writeToURL:text atomically:YES encoding:NSUTF8StringEncoding error:nil];
    expect(SGRLogoImport(text, files(@"text"), never) == SGRLogoFaultUnreadable, @"a file that is no picture is refused");
    NSData *gif = [NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"moving.gif"]];
    NSURL *cut = [folder URLByAppendingPathComponent:@"cut.gif"];
    [[gif subdataWithRange:NSMakeRange(0, 60)] writeToURL:cut atomically:YES];
    SGRLogoFiles *half = files(@"half");
    expect(SGRLogoImport(cut, half, never) != SGRLogoFaultNone || SGRLogoMake(half, SGRLogoPlainLook, nil), @"a file cut short is refused or shows what it has");
    NSDictionary *tenth = @{(id)kCGImagePropertyGIFDictionary: @{(id)kCGImagePropertyGIFUnclampedDelayTime: @0.1}};
    expect(SGRLogoImport(made(@"long.gif", UTTypeGIF, frames(301, NO, nil), tenth), files(@"long"), never) == SGRLogoFaultTooLarge, @"more than 300 frames are refused");
    CGImageRef big = newPicture(6000, 4000, nil, UIColor.blackColor, CGRectMake(0, 0, 10, 10));
    NSDictionary *apng = @{(id)kCGImagePropertyPNGDictionary: @{(id)kCGImagePropertyAPNGUnclampedDelayTime: @0.1}};
    CGImageRef other = newPicture(6000, 4000, nil, UIColor.blackColor, CGRectMake(50, 50, 10, 10));
    expect(SGRLogoImport(made(@"big.png", UTTypePNG, @[(__bridge id)big, (__bridge id)other], apng), files(@"big"), never) == SGRLogoFaultTooLarge, @"frames of 24 megapixels are refused");
    NSURL *gif24 = made(@"big.gif", UTTypeGIF, @[(__bridge id)big, (__bridge id)other], @{(id)kCGImagePropertyGIFDictionary: @{(id)kCGImagePropertyGIFUnclampedDelayTime: @0.1}});
    expect(SGRLogoImport(gif24, files(@"big"), never) == SGRLogoFaultTooLarge, @"and those of a GIF too, which ImageIO does not even give");
    CGImageRelease(big);
    CGImageRelease(other);
    __block int asked = 0;
    SGRLogoImport([folder URLByAppendingPathComponent:@"long.gif"], files(@"stopped"), ^BOOL { return ++asked > 3; });
    expect(asked == 4, @"a read no longer wanted stops at the next frame");
    SGRLogoFiles *pages = files(@"pages");
    SGRLogoFault fault = SGRLogoImport(made(@"pages.tiff", UTTypeTIFF, frames(3, NO, nil), nil), pages, never);
    expect(!fault && !pages.isMoving, @"the pages of a TIFF are not frames");
}

static void checkReplaced(void) {
    SGRLogoFiles *place = files(@"place"), *moving = files(@"gif"), *still = files(@"clear");
    expect([moving moveTo:place] && place.isMoving && !moving.isMoving, @"a moving logo goes into place");
    expect([still moveTo:place] && !place.isMoving && SGRLogoMake(place, SGRLogoPlainLook, nil), @"a still one after it leaves no frames behind");
    expect(![files(@"nothing") moveTo:place] && SGRLogoMake(place, SGRLogoPlainLook, nil), @"a move that fails is told, with the logo there was still there");
    SGRLogoFiles *fast = files(@"fast");
    SGRLogo *shown = SGRLogoMake(fast, SGRLogoPlainLook, nil);
    CGImageRef frame = [shown.frames newFrame:1];
    [files(@"zero") moveTo:fast];
    expect(frame && ![shown.frames newFrame:1], @"a logo on another page does not draw the frames of the one that took its place");
    CGImageRelease(frame);
    [fast discard];
    expect(!SGRLogoMake(fast, SGRLogoPlainLook, nil) && !fast.isMoving, @"a removed logo is gone at once");
}

int main(void) {
    @autoreleasepool {
        folder = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:[folder URLByAppendingPathComponent:@"logos"] withIntermediateDirectories:YES attributes:nil error:nil];
        checkLooks();
        checkStill();
        checkMoving();
        checkRefused();
        checkReplaced();
        [NSFileManager.defaultManager removeItemAtURL:folder error:nil];
        printf("%d failed\n", failures);
    }
    return failures ? 1 : 0;
}
