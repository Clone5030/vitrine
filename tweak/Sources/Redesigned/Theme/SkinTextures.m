#import "SkinTextures.h"

typedef struct { uint8_t r, g, b, a; } Pixel;

static Pixel pixelOf(UIColor *color) {
    CGFloat r, g, b, a;
    [color getRed:&r green:&g blue:&b alpha:&a];
    return (Pixel){(uint8_t)lround(r * 255), (uint8_t)lround(g * 255), (uint8_t)lround(b * 255), (uint8_t)lround(a * 255)};
}

static CGRect filling(CGSize picture, CGSize area) {
    CGFloat scale = MAX(area.width / picture.width, area.height / picture.height);
    CGSize size = CGSizeMake(picture.width * scale, picture.height * scale);
    return CGRectMake((area.width - size.width) / 2, (area.height - size.height) / 2, size.width, size.height);
}

// The cover's lightness filling `w` by `h`, spread so its darkest fiftieth is 0 and its lightest 1. The caller frees it.
static float *lightness(UIImage *cover, size_t w, size_t h) {
    CGImageRef image = cover.CGImage;
    if (!image || !w || !h) return NULL;
    uint8_t *gray = calloc(w * h, 1);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceGray();
    CGContextRef context = CGBitmapContextCreate(gray, w, h, 8, w, space, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(space);
    if (!context) { free(gray); return NULL; }
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    CGContextDrawImage(context, filling(CGSizeMake(CGImageGetWidth(image), CGImageGetHeight(image)), CGSizeMake(w, h)), image);
    CGContextRelease(context);
    size_t count[256] = {0}, seen = 0, all = w * h;
    for (size_t i = 0; i < all; i++) count[gray[i]]++;
    int low = 0, high = 255;
    while (low < 254 && (seen += count[low]) < all / 50) low++;
    seen = 0;
    while (high > low + 1 && (seen += count[high]) < all / 50) high--;
    // A cover of one flat tone is not stretched into noise.
    if (high - low < 40) { low = MAX(0, low - 20); high = MIN(255, high + 20); }
    float *light = malloc(all * sizeof(float));
    for (size_t i = 0; i < all; i++) light[i] = MIN(1.f, MAX(0.f, (gray[i] - low) / (float)(high - low)));
    free(gray);
    return light;
}

static float smooth(float from, float to, float x) {
    float t = MIN(1.f, MAX(0.f, (x - from) / (to - from)));
    return t * t * (3 - 2 * t);
}

static float hashed(int x, int y) {
    uint32_t n = (uint32_t)x * 374761393u + (uint32_t)y * 668265263u;
    n = (n ^ (n >> 13)) * 1274126177u;
    return (n ^ (n >> 16)) / (float)UINT32_MAX;
}

static UIImage *imageOf(Pixel *pixels, size_t w, size_t h, CGFloat scale) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, w, h, 8, w * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGImageRef image = context ? CGBitmapContextCreateImage(context) : NULL;
    CGContextRelease(context);
    free(pixels);
    UIImage *made = image ? [UIImage imageWithCGImage:image scale:scale orientation:UIImageOrientationUp] : nil;
    CGImageRelease(image);
    return made;
}

static UIImage *drawn(CGSize size, CGFloat scale, BOOL opaque, void (^draw)(CGContextRef context)) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
    format.scale = scale;
    format.opaque = opaque;
    format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        draw(context.CGContext);
    }];
}

#pragma mark - print

UIImage *SGRTexturePrint(UIImage *cover, CGSize size, CGFloat scale, UIColor *paper, UIColor *light, UIColor *dark) {
    size_t w = (size_t)(size.width * scale), h = (size_t)(size.height * scale);
    float *tone = lightness(cover, w, h);
    if (!tone) return nil;
    Pixel base = pixelOf(paper), first = pixelOf(light), second = pixelOf(dark);
    Pixel *out = malloc(w * h * sizeof(Pixel));
    // The threshold of a round dot screen: 1 between the dots, 0 in the middle of one. One period is looked up.
    enum { kWave = 1024 };
    float wave[kWave];
    for (int i = 0; i < kWave; i++) wave[i] = 0.25f * cosf(2 * (float)M_PI * i / kWave);
    float pitch = 5.4f * (float)scale, c1 = cosf(0.785f) / pitch, s1 = sinf(0.785f) / pitch, c2 = cosf(0.262f) / pitch, s2 = sinf(0.262f) / pitch;
    float blur = 0.5f / pitch * 2;
    for (size_t y = 0; y < h; y++) {
        for (size_t x = 0; x < w; x++) {
            float t = tone[y * w + x], fx = (float)x, fy = (float)y;
            float u = fx * c1 + fy * s1, v = fy * c1 - fx * s1;
            float dot1 = 0.5f - wave[(int)((u - floorf(u)) * kWave) & (kWave - 1)] - wave[(int)((v - floorf(v)) * kWave) & (kWave - 1)];
            u = fx * c2 + fy * s2, v = fy * c2 - fx * s2;
            float dot2 = 0.5f - wave[(int)((u - floorf(u)) * kWave) & (kWave - 1)] - wave[(int)((v - floorf(v)) * kWave) & (kWave - 1)];
            // The edge breaks into dots over a few points, unevenly.
            float edge = (float)MIN(MIN(x, w - 1 - x) + 3 * scale, MIN(y, h - 1 - y)) / (float)scale;
            float worn = smooth(0.4f, 3.2f, edge + 1.6f * (hashed((int)(x / (3 * scale)), (int)(y / (3 * scale))) - 0.5f));
            float red = (1.12f - 1.02f * smooth(0.42f, 1.0f, t)) * worn, blue = 1.1f * (1 - smooth(0.12f, 0.56f, t)) * worn;
            float a1 = smooth(dot1 - blur, dot1 + blur, red), a2 = smooth(dot2 - blur, dot2 + blur, blue);
            float deep = 0.62f * (1 - smooth(0.0f, 0.2f, t)) * a2;
            float r = base.r + (first.r - base.r) * a1, g = base.g + (first.g - base.g) * a1, b = base.b + (first.b - base.b) * a1;
            r += (second.r - r) * a2; g += (second.g - g) * a2; b += (second.b - b) * a2;
            out[y * w + x] = (Pixel){(uint8_t)(r * (1 - deep)), (uint8_t)(g * (1 - deep)), (uint8_t)(b * (1 - deep * 0.7f)), 255};
        }
    }
    free(tone);
    return imageOf(out, w, h, scale);
}

UIImage *SGRTextureDots(CGSize size, CGFloat scale, UIColor *color) {
    return drawn(size, scale, NO, ^(CGContextRef context) {
        CGContextSetFillColorWithColor(context, color.CGColor);
        CGFloat pitch = 7.2, row = pitch / 2;
        for (int j = 0; j * row < size.height + pitch; j++) {
            CGFloat y = j * row, grown = MIN(1, y / size.height);
            CGFloat radius = 0.4 + 1.75 * grown;
            for (CGFloat x = (j % 2) * row; x < size.width + pitch; x += pitch) {
                CGContextFillEllipseInRect(context, CGRectMake(x - radius, y - radius, 2 * radius, 2 * radius));
            }
        }
    });
}

#pragma mark - lamps

UIImage *SGRTextureLamps(UIImage *cover, CGFloat side, CGFloat scale, NSInteger dots) {
    float *tone = lightness(cover, (size_t)dots, (size_t)dots);
    if (!tone) return nil;
    UIImage *image = drawn(CGSizeMake(side, side), scale, NO, ^(CGContextRef context) {
        CGContextSetGrayFillColor(context, 0.045, 1);
        CGContextFillEllipseInRect(context, CGRectMake(0, 0, side, side));
        CGFloat pitch = side / dots, whole = pitch * 0.74, middle = (dots - 1) / 2.0;
        for (NSInteger y = 0; y < dots; y++) for (NSInteger x = 0; x < dots; x++) {
            if (hypot(x - middle, y - middle) > dots / 2.0 - 1.2) continue;
            float t = tone[y * dots + x];
            // A dark lamp is still there, faintly.
            CGContextSetGrayFillColor(context, 0.13 + 0.84 * powf(t, 1.35f), 1);
            CGFloat lamp = whole * (0.72 + 0.28 * t);
            CGRect at = CGRectMake((x + 0.5) * pitch - lamp / 2, (y + 0.5) * pitch - lamp / 2, lamp, lamp);
            CGPathRef shape = CGPathCreateWithRoundedRect(at, lamp * 0.32, lamp * 0.32, NULL);
            CGContextAddPath(context, shape);
            CGContextFillPath(context);
            CGPathRelease(shape);
        }
    });
    free(tone);
    return image;
}

#pragma mark - the record

UIImage *SGRTextureRecord(CGFloat side, CGFloat scale) {
    size_t n = (size_t)(side * scale);
    if (!n) return nil;
    Pixel *out = calloc(n * n, sizeof(Pixel));
    float middle = (n - 1) / 2.f, rim = middle - 0.5f;
    // How bright each groove is: one draw of noise per ring, so the rings differ as cut ones do.
    int rings = (int)(side * 0.5);   // three pixels each: finer ones beat against the pixels
    float *cut = malloc((size_t)(rings + 2) * sizeof(float));
    for (int i = 0; i < rings + 2; i++) cut[i] = hashed(i, 7);
    for (size_t y = 0; y < n; y++) for (size_t x = 0; x < n; x++) {
        float dx = x - middle, dy = y - middle, r = hypotf(dx, dy);
        if (r > rim + 1) continue;
        float share = r / rim, ring = share * rings;
        int i = (int)ring;
        float groove = 0.6f + 0.4f * sinf(2 * (float)M_PI * (ring - i)) + 0.9f * (cut[i] - 0.5f);
        // Two pairs of beams across it, the brighter from the upper left to the lower right.
        float angle = atan2f(dy, dx);
        float beam = powf(fabsf(cosf(angle - 0.95f)), 26) + 0.55f * powf(fabsf(cosf(angle + 0.62f)), 34);
        float gray = 0.052f + 0.016f * groove + beam * (0.19f + 0.06f * groove);
        // The gaps between songs, the smooth run around the label, and the raised rim.
        for (int gap = 0; gap < 3; gap++) {
            static const float at[] = {0.735f, 0.86f, 0.945f};
            gray = MAX(gray, 0.05f + (0.17f + beam * 0.2f) * (1 - smooth(0, 0.0035f, fabsf(share - at[gap]))));
        }
        if (share < 0.45f) gray = 0.07f + beam * 0.10f;
        if (share > 0.985f) gray = 0.10f + beam * 0.22f;
        float alpha = MIN(1.f, rim + 1 - r);
        uint8_t level = (uint8_t)(MIN(1.f, MAX(0.f, gray)) * alpha * 255);
        out[y * n + x] = (Pixel){level, level, level, (uint8_t)(alpha * 255)};
    }
    free(cut);
    return imageOf(out, n, n, scale);
}

UIImage *SGRTextureDisc(UIImage *cover, CGFloat side, CGFloat scale) {
    return drawn(CGSizeMake(side, side), scale, NO, ^(CGContextRef context) {
        CGContextAddEllipseInRect(context, CGRectMake(0, 0, side, side));
        CGContextClip(context);
        [cover drawInRect:filling(cover.size, CGSizeMake(side, side))];
    });
}

UIImage *SGRTextureArm(CGSize size, CGFloat scale) {
    return drawn(size, scale, NO, ^(CGContextRef context) {
        CGPoint from = CGPointMake(size.width + 8, -4), to = CGPointMake(size.width * 0.36, size.height * 0.74);
        CGFloat angle = atan2(to.y - from.y, to.x - from.x);
        CGContextSetShadowWithColor(context, CGSizeMake(3, 7), 7, [UIColor colorWithWhite:0 alpha:0.45].CGColor);
        CGContextBeginTransparencyLayer(context, NULL);
        CGContextSetLineCap(context, kCGLineCapRound);
        CGContextSetGrayStrokeColor(context, 0.80, 1);
        CGContextSetLineWidth(context, 7);
        CGContextMoveToPoint(context, from.x, from.y);
        CGContextAddLineToPoint(context, to.x, to.y);
        CGContextStrokePath(context);
        CGContextSetGrayStrokeColor(context, 0.98, 1);
        CGContextSetLineWidth(context, 4.5);
        CGContextMoveToPoint(context, from.x - 1, from.y);
        CGContextAddLineToPoint(context, to.x - 1, to.y);
        CGContextStrokePath(context);
        // The head: a small block turned a little further than the arm, with a dark band across it.
        CGContextTranslateCTM(context, to.x, to.y);
        CGContextRotateCTM(context, angle + 0.42);
        CGFloat length = 38, width = 19;
        CGContextSetGrayFillColor(context, 0.97, 1);
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(-4, -width / 2, length, width) cornerRadius:3] fill];
        CGContextSetGrayFillColor(context, 0.12, 1);
        CGContextFillRect(context, CGRectMake(length * 0.58, -width / 2, 3.5, width));
        CGContextSetGrayFillColor(context, 0.78, 1);
        CGContextFillRect(context, CGRectMake(-4 + 3, width / 2 - 3, length - 6, 3));
        CGContextEndTransparencyLayer(context);
    });
}

#pragma mark - a screw

UIImage *SGRTextureScrew(CGFloat side, CGFloat scale) {
    return drawn(CGSizeMake(side, side), scale, NO, ^(CGContextRef context) {
        CGRect all = CGRectMake(0, 0, side, side);
        CGContextSetGrayFillColor(context, 0.52, 1);
        CGContextFillEllipseInRect(context, all);
        CGContextSetGrayFillColor(context, 0.80, 1);
        CGContextFillEllipseInRect(context, CGRectInset(all, 1, 1));
        CGContextTranslateCTM(context, side / 2, side / 2);
        CGContextRotateCTM(context, 0.6);
        CGContextSetGrayFillColor(context, 0.42, 1);
        for (int i = 0; i < 2; i++) {
            CGContextFillRect(context, CGRectMake(-side * 0.27, -side * 0.06, side * 0.54, side * 0.12));
            CGContextRotateCTM(context, M_PI_2);
        }
    });
}

#pragma mark - water

UIImage *SGRTextureSunk(UIImage *cover, CGSize size, CGFloat scale) {
    return drawn(size, scale, NO, ^(CGContextRef context) {
        [cover drawInRect:filling(cover.size, size)];
        CGRect all = (CGRect){CGPointZero, size};
        // Water takes the reds first: the hue goes most of the way to teal, then everything gets a little darker with depth.
        [[UIColor colorWithRed:0.05 green:0.55 blue:0.68 alpha:0.6] setFill];
        UIRectFillUsingBlendMode(all, kCGBlendModeColor);
        [[UIColor colorWithRed:0.42 green:0.88 blue:0.94 alpha:0.5] setFill];
        UIRectFillUsingBlendMode(all, kCGBlendModeMultiply);
    });
}

// How near (x, y) is to a border between the cells of a net `cells` across, 1 on it and 0 well inside a cell: the
// distance to the nearest of scattered points against the second nearest, wrapped round the tile so it repeats.
static float border(float x, float y, int cells, int seed, float reach) {
    int cx = (int)floorf(x), cy = (int)floorf(y);
    float near = 1e9f, next = 1e9f;
    for (int j = -2; j <= 2; j++) for (int i = -2; i <= 2; i++) {
        int wx = ((cx + i) % cells + cells) % cells + seed, wy = ((cy + j) % cells + cells) % cells + seed;
        float away = hypotf(cx + i + hashed(wx, wy) - x, cy + j + hashed(wx + 31, wy + 17) - y);
        if (away < near) { next = near; near = away; }
        else if (away < next) next = away;
    }
    return 1 - smooth(0, reach, next - near);
}

// Light bent by waves gathers in a net of bright lines, thick and thin, over a fainter and finer one.
UIImage *SGRTextureCaustics(CGFloat side) {
    enum { kWide = 5, kFine = 9 };
    size_t n = (size_t)side;
    Pixel *out = calloc(n * n, sizeof(Pixel));
    float turn = 2 * (float)M_PI / n;
    for (size_t y = 0; y < n; y++) for (size_t x = 0; x < n; x++) {
        // Bent first, by waves that repeat too, so the lines curl.
        float fx = (float)x, fy = (float)y;
        float bx = 0.30f * sinf(2 * turn * fy + 1) + 0.17f * sinf(turn * (5 * fy + 3 * fx)) + 0.07f * sinf(turn * (11 * fy - 4 * fx) + 2);
        float by = 0.30f * sinf(3 * turn * fx) + 0.17f * sinf(turn * (4 * fx - 5 * fy) + 2) + 0.07f * sinf(turn * (12 * fx + 5 * fy));
        float swell = 0.5f + 0.5f * sinf(turn * (2 * fx + fy) + 1.6f * sinf(turn * (fx - 2 * fy)));
        float broad = border(fx * kWide / n + bx, fy * kWide / n + by, kWide, 0, 0.16f + 0.42f * swell);
        float fine = border(fx * kFine / n - 1.3f * by, fy * kFine / n + 1.3f * bx, kFine, 50, 0.42f);
        float light = powf(broad, 2.4f) * (0.5f + 0.5f * swell) + 0.42f * powf(fine, 2.2f) * (1.15f - swell) + 0.1f * swell;
        uint8_t level = (uint8_t)(255 * MIN(1.f, light));
        out[y * n + x] = (Pixel){level, level, level, level};
    }
    return imageOf(out, n, n, 1);
}

UIImage *SGRTextureSpecks(CGSize size, CGFloat scale) {
    return drawn(size, scale, NO, ^(CGContextRef context) {
        for (int i = 0; i < 46; i++) {
            CGFloat radius = 0.7 + 1.5 * hashed(i, 5) * hashed(i, 9);
            // Kept off the edges, so the picture repeats without a cut speck.
            CGFloat x = 4 + hashed(i, 1) * (size.width - 8), y = 4 + hashed(i, 2) * (size.height - 8);
            CGContextSetRGBFillColor(context, 0.78, 0.97, 1, 0.16 + 0.42 * hashed(i, 3));
            CGContextFillEllipseInRect(context, CGRectMake(x - radius, y - radius, 2 * radius, 2 * radius));
        }
    });
}

UIImage *SGRTextureRays(CGSize size) {
    return drawn(size, 1, NO, ^(CGContextRef context) {
        static const CGFloat beams[][3] = {{0.16, 0.05, 0.10}, {0.36, 0.09, 0.07}, {0.58, 0.05, 0.12}, {0.76, 0.12, 0.09}, {1.0, 0.07, 0.10}, {1.2, 0.10, 0.06}};
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        for (size_t i = 0; i < sizeof(beams) / sizeof(*beams); i++) {
            CGFloat top = beams[i][0] * size.width, half = beams[i][1] * size.width, slant = -size.width * 0.34;
            // Soft sides: the same beam drawn narrower over itself.
            for (int pass = 0; pass < 9; pass++) {
                CGFloat narrow = half * (1 - pass / 9.0);
                CGContextSaveGState(context);
                CGContextMoveToPoint(context, top - narrow * 0.35, 0);
                CGContextAddLineToPoint(context, top + narrow * 0.35, 0);
                CGContextAddLineToPoint(context, top + slant + narrow * 1.3, size.height);
                CGContextAddLineToPoint(context, top + slant - narrow * 1.3, size.height);
                CGContextClip(context);
                CGFloat strong = beams[i][2] / 3.2, stops[] = {0, 0.35, 1};
                NSArray *colors = @[(id)[UIColor colorWithRed:0.7 green:1 blue:1 alpha:strong * 0.5].CGColor,
                                    (id)[UIColor colorWithRed:0.7 green:1 blue:1 alpha:strong].CGColor, (id)[UIColor colorWithRed:0.7 green:1 blue:1 alpha:0].CGColor];
                CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, stops);
                CGContextDrawLinearGradient(context, gradient, CGPointZero, CGPointMake(0, size.height), 0);
                CGGradientRelease(gradient);
                CGContextRestoreGState(context);
            }
        }
        CGColorSpaceRelease(space);
    });
}

#pragma mark - the cover's color

UIColor *SGRTextureGround(UIImage *cover) {
    enum { kSide = 24, kHues = 18 };
    Pixel pixels[kSide * kSide] = {{0}};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, kSide, kSide, 8, kSide * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (context && cover.CGImage) CGContextDrawImage(context, CGRectMake(0, 0, kSide, kSide), cover.CGImage);
    CGContextRelease(context);
    // The hue most of the cover's color is in: every pixel counts for as much as it has color.
    double weight[kHues] = {0}, hue[kHues] = {0}, depth[kHues] = {0}, all = 0;
    for (int i = 0; i < kSide * kSide; i++) {
        CGFloat h, s, b;
        [[UIColor colorWithRed:pixels[i].r / 255.0 green:pixels[i].g / 255.0 blue:pixels[i].b / 255.0 alpha:1] getHue:&h saturation:&s brightness:&b alpha:NULL];
        double counts = s * b;
        int bin = MIN(kHues - 1, (int)(h * kHues));
        weight[bin] += counts; hue[bin] += h * counts; depth[bin] += s * counts;
        all += counts;
    }
    int best = 0;
    for (int i = 1; i < kHues; i++) if (weight[i] > weight[best]) best = i;
    // A cover without color gets a warm gray.
    if (all < kSide * kSide * 0.03) return [UIColor colorWithRed:0.87 green:0.86 blue:0.84 alpha:1];
    double saturation = MIN(0.58, depth[best] / weight[best] * 0.8);
    UIColor *ground = nil;
    // Black text and glyphs lie on it, so a blue or a violet is let paler until they stand out 9 to 1.
    for (; saturation >= 0; saturation -= 0.04) {
        ground = [UIColor colorWithHue:hue[best] / weight[best] saturation:saturation brightness:0.98 alpha:1];
        CGFloat part[3];
        [ground getRed:&part[0] green:&part[1] blue:&part[2] alpha:NULL];
        for (int i = 0; i < 3; i++) part[i] = part[i] <= 0.04045 ? part[i] / 12.92 : pow((part[i] + 0.055) / 1.055, 2.4);
        if (0.2126 * part[0] + 0.7152 * part[1] + 0.0722 * part[2] >= 0.40) break;
    }
    return ground;
}
