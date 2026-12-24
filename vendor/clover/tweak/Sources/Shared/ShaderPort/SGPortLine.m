#import "SGPortLine.h"
#import "SGShaderPort.h"
#import <Accelerate/Accelerate.h>
#import <CoreText/CoreText.h>

@implementation SGPortWord
@end

static float number(NSDictionary *d, NSString *key, float fallback) {
    return [d[key] isKindOfClass:NSNumber.class] ? [d[key] floatValue] : fallback;
}

static CTFontRef lineFont(NSDictionary *font, CGFloat em) CF_RETURNS_RETAINED {
    NSString *family = [font[@"family"] isKindOfClass:NSString.class] ? font[@"family"] : nil;
    // Match by family rather than assuming a PostScript name. Register only the
    // requested family, once until the next import, from the imported and bundled font trees.
    static NSMutableSet *registered;
    static NSUInteger imports;
    if (family.length) @synchronized (SGPortLine.class) {
        if (!registered || imports != SGShaderPortImports()) registered = [NSMutableSet set];
        imports = SGShaderPortImports();
        if (![registered containsObject:family]) {
            [registered addObject:family];
            NSString *stem = [family.lowercaseString stringByReplacingOccurrencesOfString:@" " withString:@""];
            for (NSURL *dir in SGShaderPortFontFolders())
            for (NSURL *url in [NSFileManager.defaultManager enumeratorAtURL:dir includingPropertiesForKeys:nil options:0 errorHandler:nil]) {
                if (![@[@"ttf", @"otf"] containsObject:url.pathExtension.lowercaseString]) continue;
                if ([url.lastPathComponent.lowercaseString hasPrefix:stem])
                    CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, NULL);
            }
        }
    }
    CGFloat weight = fmax(100, fmin(900, number(font, @"weight", 700)));
    NSDictionary *traits = @{(id)kCTFontWeightTrait: @((weight - 400) / 750),
                             (id)kCTFontSlantTrait: @(number(font, @"italic", 0) ? .2 : 0)};
    NSDictionary *attrs = @{(id)kCTFontFamilyNameAttribute: family ?: @"Helvetica Neue",
                            (id)kCTFontTraitsAttribute: traits,
                            (id)kCTFontVariationAttribute: @{@(0x77676874): @(weight)}};
    CTFontDescriptorRef descriptor = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)attrs);
    CTFontRef result = CTFontCreateWithFontDescriptor(descriptor, em, NULL);
    CFRelease(descriptor);
    return result;
}

static void blurMask(uint8_t *mask, uint8_t *dest, int w, int h, int radius) {
    NSMutableData *scratch = [NSMutableData dataWithLength:w*h];
    vImage_Buffer in = {mask, h, w, w}, out = {dest, h, w, w}, tmp = {scratch.mutableBytes, h, w, w};
    uint32_t k = 2 * MIN(radius, (MIN(w, h)-1)/2) + 1;
    vImageBoxConvolve_Planar8(&in, &out, NULL, 0, 0, k, k, 0, kvImageEdgeExtend);
    vImageBoxConvolve_Planar8(&out, &tmp, NULL, 0, 0, k, k, 0, kvImageEdgeExtend);
    vImageBoxConvolve_Planar8(&tmp, &out, NULL, 0, 0, k, k, 0, kvImageEdgeExtend);
}

// Two chamfer sweeps from the half-pixel edges, preserving the sign inside the ink.
static void distanceMask(uint8_t *ink, uint8_t *rgba, int w, int h, float em) {
    NSMutableData *storage = [NSMutableData dataWithLength:w*h*sizeof(float)];
    float *d = storage.mutableBytes;
    for (int pass = 0; pass < 2; pass++) {
        int step = pass ? -1 : 1;
        for (int i = pass ? w*h-1 : 0; i >= 0 && i < w*h; i += step) {
            BOOL x = pass ? i%w < w-1 : i%w > 0;
            BOOL y = pass ? i < w*(h-1) : i >= w;
            float dist = pass ? d[i] : em;
            if (x) dist = fminf(dist, (ink[i]^ink[i-step]) & 128 ? .5f : d[i-step]+1);
            if (y) {
                int j = i-step*w;
                dist = fminf(dist, (ink[i]^ink[j]) & 128 ? .5f : d[j]+1);
                if (i%w) dist = fminf(dist, d[j-1]+1.414214f);
                if (i%w < w-1) dist = fminf(dist, d[j+1]+1.414214f);
            }
            d[i] = dist;
            if (pass) rgba[4*i+3] = roundf(255*fminf(1, fmaxf(0, .5f+(ink[i]>=128 ? 2 : -2)*dist/em)));
        }
    }
}

static id<MTLTexture> upload(id<MTLDevice> device, MTLPixelFormat format, int w, int h, void *bytes, int stride) {
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:w height:h mipmapped:NO];
    desc.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> texture = [device newTextureWithDescriptor:desc];
    [texture replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:bytes bytesPerRow:stride];
    return texture;
}

@implementation SGPortLine {
    NSArray<SGPortWord *> *_timings;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device words:(NSArray<SGPortWord *> *)words
                          size:(CGSize)size em:(CGFloat)em scale:(CGFloat)scale manifest:(NSDictionary *)manifest {
    if (!(self = [super init]) || !words.count || words.count > 255 || em <= 0 || size.width <= 0 || size.height <= 0) return nil;
    _timings = words.copy;
    NSDictionary *layout = [manifest[@"layout"] isKindOfClass:NSDictionary.class] ? manifest[@"layout"] : nil;
    NSDictionary *font = [manifest[@"font"] isKindOfClass:NSDictionary.class] ? manifest[@"font"] : nil;
    CGFloat pad = em * fmin(3, fmax(0, number(layout, @"pad", .5)));
    CGFloat width = size.width+2*pad, height = size.height+2*pad;
    scale = fmin(fmin(3, scale), 4096 / MAX(width, height));
    int w = ceil(width*scale), h = ceil(height*scale);
    if (w <= 0 || h <= 0 || w > 4096 || h > 4096) return nil;
    _record = (SGPortLineRecord){.size = {size.width,size.height}, .scale=1, .opacity=1, .fade=1,
        .texRect={-pad,-pad,w/scale,h/scale}, .texelsPerPoint=scale, .em=em, .pad=pad/em,
        .wordCount=words.count, .parts=1, .activeWord=-1};
    NSMutableData *coverage = [NSMutableData dataWithLength:w*h];
    CGColorSpaceRef grey = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(coverage.mutableBytes,w,h,8,w,grey,(CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(grey);
    if (!ctx) return nil;
    CGContextTranslateCTM(ctx, pad*scale, h-pad*scale);
    CGContextScaleCTM(ctx, scale, scale);
    CGContextSetGrayFillColor(ctx, 1, 1);
    CTFontRef face = lineFont(font, em);
    NSDictionary *attrs = @{(id)kCTFontAttributeName: (__bridge id)face,
                            (id)kCTForegroundColorFromContextAttributeName: @YES,
                            (id)kCTKernAttributeName: @(em*number(font, @"tracking", 0))};
    simd_float4 table[4][256] = {};
    int row = -1;
    BOOL centered = [layout[@"align"] isEqual:@"center"];
    if (centered) _record.align = .5;
    CGFloat rowScale = 1, rowOffset = 0;
    for (int i=0; i<words.count; i++) {
        SGPortWord *word = words[i];
        CGRect box = word.bounds;
        float baseline = CGRectGetMidY(box)+(CTFontGetAscent(face)-CTFontGetDescent(face))*.5;
        if (row < 0 || fabs(CGRectGetMinY(box)-table[2][row].x) > em*.5) {
            row++;
            CGRect span = box;
            for (NSUInteger j = i + 1; j < words.count; j++) {
                CGRect next = words[j].bounds;
                if (fabs(CGRectGetMinY(next) - CGRectGetMinY(box)) > em*.5) break;
                span = CGRectUnion(span, next);
            }
            rowScale = MIN(1, size.width / MAX(1, span.size.width));
            rowOffset = centered ? size.width * .5 - CGRectGetMidX(span) * rowScale :
                MAX(-CGRectGetMinX(span) * rowScale, MIN(0, size.width - CGRectGetMaxX(span) * rowScale));
            // The baseline is relative to row.top. CoreText draws in
            // absolute line coordinates; using that value twice clips wraps.
            table[2][row] = (simd_float4){CGRectGetMinY(box),box.size.height,baseline-CGRectGetMinY(box),0};
            table[3][row] = (simd_float4){size.width,0,i,0};
        }
        float left = CGRectGetMinX(box)*rowScale + rowOffset, right = CGRectGetMaxX(box)*rowScale + rowOffset;
        table[3][row].x = fminf(table[3][row].x,left);
        table[3][row].y = fmaxf(table[3][row].y,right);
        table[3][row].w++;
        table[0][i] = (simd_float4){left,right,word.start,word.end};
        table[1][i] = (simd_float4){row,0,word.flags,i};
        NSString *text = word.text ?: @"";
        if ([font[@"case"] isEqual:@"upper"]) text = text.uppercaseString;
        if ([font[@"case"] isEqual:@"lower"]) text = text.lowercaseString;
        NSAttributedString *attributed = [[NSAttributedString alloc] initWithString:text attributes:attrs];
        CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)attributed);
        CGFloat length = CTLineGetTypographicBounds(line,NULL,NULL,NULL);
        CGContextSetTextMatrix(ctx, CGAffineTransformMakeScale((right-left)/MAX(1,length),1));
        CGContextSetTextPosition(ctx, left,-baseline);
        CTLineDraw(line,ctx);
        CFRelease(line);
    }
    CFRelease(face);
    CGContextRelease(ctx);
    _record.rowCount = row+1;
    NSMutableData *ids = [NSMutableData dataWithLength:w*h];
    uint8_t *indices = ids.mutableBytes;
    int top = 0;
    for (int j=0; j<=row; j++) {
        int bottom = j == row ? h : MIN(h,MAX(top,round((pad+(table[2][j].x+table[2][j].y+table[2][j+1].x)*.5)*scale)));
        int first = table[3][j].z, count = table[3][j].w;
        int order[255];
        for (int i=0; i<count; i++) {
            int k=i;
            while (k && table[0][order[k-1]].x > table[0][first+i].x) { order[k]=order[k-1]; k--; }
            order[k]=first+i;
        }
        int left = 0;
        for (int i=0; i<count; i++) {
            int right = i+1 == count ? w : MIN(w,MAX(left,round((pad+(table[0][order[i]].y+table[0][order[i+1]].x)*.5)*scale)));
            for (int y=top; y<bottom; y++) memset(indices+y*w+left,order[i],right-left);
            left = right;
        }
        top = bottom;
    }
    NSMutableData *pixels = [NSMutableData dataWithLength:4*w*h], *blur = [NSMutableData dataWithLength:w*h];
    uint8_t *ink = coverage.mutableBytes, *rgba = pixels.mutableBytes, *tmp = blur.mutableBytes;
    for (int i=0; i<w*h; i++) rgba[i*4] = ink[i];
    for (int channel=1; channel<=2; channel++) {
        blurMask(ink,tmp,w,h,MAX(1,round(em*scale*(channel==1 ? .045 : .13))));
        for (int i=0; i<w*h; i++) rgba[i*4+channel] = tmp[i];
    }
    distanceMask(ink,rgba,w,h,em*scale);
    _glyphs = upload(device,MTLPixelFormatRGBA8Unorm,w,h,rgba,4*w);
    _words = upload(device,MTLPixelFormatR8Uint,w,h,indices,w);
    _data = upload(device,MTLPixelFormatRGBA32Float,256,4,table,sizeof(table[0]));
    return _glyphs && _words && _data ? self : nil;
}

- (void)updateAt:(float)time {
    _record.now = time-_record.start;
    _record.duration = fmaxf(0,_record.end-_record.start);
    _record.state = time < _record.start ? 0 : time < _record.sungEnd ? 1 : 2;
    _record.progress = fminf(1,fmaxf(0,_record.now/fmaxf(.001,_record.duration)));
    _record.activeWord = -1;
    for (NSUInteger i=0; i<_timings.count; i++) if (_timings[i].start <= _record.now) _record.activeWord = i;
}
@end
