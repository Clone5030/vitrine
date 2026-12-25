// Covers drawn here for the pages Spotify has none for (SGRDrawnCover.h).
#import "Core/SGCore.h"
#import "Shared/Navigation/TabIcons.h"
#import "Shared/Navigation/TabItems.h"
#import "SGRDrawnCover.h"

const CGFloat SGRGlyphCoverSide = 640;

UIImage *SGRCoverGlyph(NSString *name, NSString *symbol, UIColor *color, CGFloat share) {
    // Encore's glyphs fill 22 of their 24pt canvas.
    CGFloat canvas = round(SGRGlyphCoverSide * share * 24 / 22);
    UIView *view = SGTabIconView(name, NO, color);
    if (SGTabIconSymbolName(view)) {
        view = SGTabIconView(symbol, YES, color);
        view.contentMode = UIViewContentModeScaleAspectFit;
    }
    view.frame = CGRectMake(0, 0, canvas, canvas);
    [view layoutIfNeeded];
    [view.layer displayIfNeeded];
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = 1;
    UIImage *glyph = [[[UIGraphicsImageRenderer alloc] initWithSize:view.bounds.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [view.layer renderInContext:context.CGContext];
    }];
    return hasInk(glyph) ? glyph : nil;
}

UIImage *SGRGlyphCover(UIImage *glyph, void (^ground)(CGContextRef)) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = 1;
    format.opaque = YES;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(SGRGlyphCoverSide, SGRGlyphCoverSide) format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        ground(context.CGContext);
        [glyph drawAtPoint:CGPointMake((SGRGlyphCoverSide - glyph.size.width) / 2, (SGRGlyphCoverSide - glyph.size.height) / 2)];
    }];
}

// Local Files has no picture to download. Its Library tile is Spotify's filled folder glyph on navy, drawn here the
// same way at the cover's size: the colors and the glyph's share of the square are the tile's own (its image read
// in the Simulator, 2026-12-14: #202F72, #1ED760, the folder 66 of 192px wide and centered).
UIImage *SGRLocalFilesCover(void) {
    static UIImage *art;
    static NSUInteger tries;
    if (art || tries >= 5) return art;   // one that drew nothing is tried again on the next passes, a few times
    tries++;
    UIColor *green = [UIColor colorWithRed:0x1E / 255.0 green:0xD7 / 255.0 blue:0x60 / 255.0 alpha:1];
    UIImage *folder = SGRCoverGlyph(@"folderActive", @"folder.fill", green, 66.0 / 192);
    if (folder) art = SGRGlyphCover(folder, ^(CGContextRef context) {
        CGContextSetFillColorWithColor(context, [UIColor colorWithRed:0x20 / 255.0 green:0x2F / 255.0 blue:0x72 / 255.0 alpha:1].CGColor);
        CGContextFillRect(context, CGRectMake(0, 0, SGRGlyphCoverSide, SGRGlyphCoverSide));
    });
    if (!art && tries == 1) SGLog(@"redesign playlist: the Local Files folder drew nothing");
    return art;
}

// A green bookmark, Spotify's mark for a saved episode, on a dark green.
UIImage *SGRYourEpisodesCover(void) {
    static UIImage *art;
    static NSUInteger tries;
    if (art || tries >= 5) return art;
    tries++;
    UIColor *green = [UIColor colorWithRed:0x1E / 255.0 green:0xD7 / 255.0 blue:0x60 / 255.0 alpha:1];
    UIImage *bookmark = SGRCoverGlyph(@"bookmarkActive", @"bookmark.fill", green, 66.0 / 192);
    if (bookmark) art = SGRGlyphCover(bookmark, ^(CGContextRef context) {
        CGContextSetFillColorWithColor(context, [UIColor colorWithRed:0x05 / 255.0 green:0x3B / 255.0 blue:0x2C / 255.0 alpha:1].CGColor);
        CGContextFillRect(context, CGRectMake(0, 0, SGRGlyphCoverSide, SGRGlyphCoverSide));
    });
    if (!art && tries == 1) SGLog(@"redesign playlist: the Your Episodes bookmark drew nothing");
    return art;
}
