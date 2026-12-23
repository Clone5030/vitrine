#import "LookTextures.h"
#import "SkinTextures.h"

#pragma mark - pixels

typedef struct { float r, g, b; } Tone;

static Tone tone(int rgb) { return (Tone){((rgb >> 16) & 255) / 255.f, ((rgb >> 8) & 255) / 255.f, (rgb & 255) / 255.f}; }
static float clamped(float v) { return v < 0 ? 0 : v > 1 ? 1 : v; }
static float ramp(float from, float to, float v) { v = clamped((v - from) / (to - from)); return v * v * (3 - 2 * v); }
static Tone mix(Tone a, Tone b, float t) { return (Tone){a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t}; }
static Tone add(Tone a, float v) { return (Tone){a.r + v, a.g + v, a.b + v}; }

static float hashed(int x, int y) {
    uint32_t n = (uint32_t)x * 374761393u + (uint32_t)y * 668265263u;
    n = (n ^ (n >> 13)) * 1274126177u;
    return ((n ^ (n >> 16)) & 0xFFFFFF) / (float)0xFFFFFF;
}

static float noise(float x, float y) {
    int ix = (int)floorf(x), iy = (int)floorf(y);
    float fx = x - ix, fy = y - iy;
    fx = fx * fx * (3 - 2 * fx);
    fy = fy * fy * (3 - 2 * fy);
    float top = hashed(ix, iy) * (1 - fx) + hashed(ix + 1, iy) * fx;
    float bottom = hashed(ix, iy + 1) * (1 - fx) + hashed(ix + 1, iy + 1) * fx;
    return top * (1 - fy) + bottom * fy;
}

// Four octaves, 0 to 1.
static float clouded(float x, float y) {
    float sum = 0, weight = 0.5f;
    for (int i = 0; i < 4; i++) {
        sum += weight * noise(x, y);
        x = x * 2.03f + 17.1f;
        y = y * 2.03f + 9.7f;
        weight *= 0.5f;
    }
    return sum / 0.9375f;
}

static UIImage *imageOf(uint8_t *pixels, size_t w, size_t h, CGFloat scale) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, w, h, 8, w * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGImageRef image = CGBitmapContextCreateImage(context);
    UIImage *made = [UIImage imageWithCGImage:image scale:scale orientation:UIImageOrientationUp];
    CGImageRelease(image);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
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

#pragma mark - the bay

typedef struct { float x, y, r; } Puff;
enum { kPuffs = 74 };

// Heaps of cloud over the shore: `x` across and `y` up from the horizon, in widths of the page.
static void heap(Puff *puffs) {
    static const float heaps[][5] = {   // middle, foot, width, height, puffs
        {0.70f, 0.13f, 0.62f, 0.40f, 34}, {0.12f, 0.12f, 0.46f, 0.20f, 18}, {0.34f, 0.55f, 0.34f, 0.07f, 12}, {1.0f, 0.60f, 0.26f, 0.06f, 10},
    };
    int at = 0;
    for (int h = 0; h < 4; h++) for (int i = 0; i < (int)heaps[h][4]; i++, at++) {
        float across = 2 * hashed(at, 1) - 1, dome = 1 - across * across;
        float up = hashed(at, 2) * dome;
        puffs[at].x = heaps[h][0] + across * heaps[h][2] / 2;
        puffs[at].y = heaps[h][1] + up * heaps[h][3];
        puffs[at].r = (0.035f + 0.075f * hashed(at, 3)) * (0.55f + 0.6f * dome) * (heaps[h][3] > 0.1f ? 1.12f : 0.6f);
    }
}

// How much cloud is at a point, and how lit it is there.
static float cloudAt(const Puff *puffs, float x, float y, float *lit) {
    float bump = clouded(x * 15, y * 15);
    x += 0.050f * (clouded(x * 9 + 3, y * 9) - 0.5f) + 0.014f * (bump - 0.5f);
    y += 0.050f * (clouded(x * 9, y * 9 + 7) - 0.5f);
    float most = 0, weight = 0, light = 0;
    for (int i = 0; i < kPuffs; i++) {
        float dx = (x - puffs[i].x) / puffs[i].r, dy = (y - puffs[i].y) / puffs[i].r, far = dx * dx + dy * dy;
        if (far >= 1) continue;
        float near = 1 - far, heavy = near * near * near;
        most = MAX(most, near);
        weight += heavy;
        light += heavy * (0.62f - 0.24f * dx + 0.42f * dy);
    }
    if (weight <= 0) return 0;
    *lit = clamped(light / weight + 0.34f * (bump - 0.5f));
    return ramp(0.02f, 0.40f, most);
}

static uint8_t *bytesOf(UIImage *image, size_t side) {
    uint8_t *gray = calloc(side * side, 1);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceGray();
    CGContextRef context = CGBitmapContextCreate(gray, side, side, 8, side, space, (CGBitmapInfo)kCGImageAlphaNone);
    CGContextDrawImage(context, CGRectMake(0, 0, side, side), image.CGImage);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    return gray;
}

// A sample of a square that repeats.
static float sampled(const uint8_t *gray, int side, float x, float y) {
    x = (x - floorf(x)) * side;
    y = (y - floorf(y)) * side;
    int ix = (int)x % side, iy = (int)y % side, jx = (ix + 1) % side, jy = (iy + 1) % side;
    float fx = x - floorf(x), fy = y - floorf(y);
    float top = gray[iy * side + ix] * (1 - fx) + gray[iy * side + jx] * fx;
    float bottom = gray[jy * side + ix] * (1 - fx) + gray[jy * side + jx] * fx;
    return (top * (1 - fy) + bottom * fy) / 255;
}

static float shoreAt(float x) { return 0.030f + 0.020f * sinf(x * 5 + 0.6f) + 0.007f * sinf(x * 13); }
static float ridgeAt(float x) { return 0.072f + 0.030f * sinf(x * 4.1f + 2.4f) + 0.008f * sinf(x * 11 + 1); }

static UIImage *ground(CGSize size, CGFloat horizon, BOOL night, BOOL deep) {
    const CGFloat scale = 1.5;
    size_t w = (size_t)lround(size.width * scale), h = (size_t)lround(size.height * scale);
    uint8_t *out = malloc(w * h * 4);
    enum { kNet = 256 };
    uint8_t *net = bytesOf(SGRTextureCaustics(kNet), kNet);
    Puff puffs[kPuffs];
    heap(puffs);
    Puff *heaped = puffs;
    Tone zenith = tone(night ? 0x050B1C : 0x2E7FDB), sky = tone(night ? 0x122447 : 0x63B4F4), haze = tone(night ? 0x2C4A72 : 0xD6F0FC);
    Tone shade = tone(night ? 0x142340 : 0x9CC3E6), bright = tone(night ? 0x41587F : 0xFFFFFF);
    Tone nearGrass = tone(night ? 0x0F3B1C : 0x7ACE42), farGrass = tone(night ? 0x14402A : 0x8CD152);
    Tone surface = tone(night ? 0x1E4C68 : deep ? 0x1872AA : 0x6FD3EC), shallow = tone(night ? 0x17506B : deep ? 0x1069A2 : 0x45CBE2);
    Tone bed = tone(night ? 0x0C3A58 : deep ? 0x0B5F98 : 0x2CA9D3), foam = tone(night ? 0x466F88 : deep ? 0x6FB4DC : 0xF2FEFF);
    dispatch_apply(h, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t row) {
        uint8_t *to = out + row * w * 4;
        float up = (float)((horizon - row / scale) / size.width), sky01 = clamped(up / (float)(horizon / size.width));
        for (size_t column = 0; column < w; column++, to += 4) {
            float x = column / (float)w;
            Tone c;
            if (up > 0) {
                c = sky01 > 0.45f ? mix(sky, zenith, ramp(0.45f, 1, sky01)) : mix(haze, sky, ramp(0, 0.45f, sky01));
                if (night) {
                    int sx = (int)(column / 2), sy = (int)(row / 2);
                    float star = hashed(sx, sy + 91);
                    if (star > 0.9972f) c = add(c, (0.35f + 0.5f * hashed(sx, sy)) * ramp(0.12f, 0.4f, up));
                }
                float lit = 0, cover = cloudAt(heaped, x, up, &lit);
                if (cover > 0) c = mix(c, mix(shade, bright, lit), cover * (night ? 0.82f : 0.97f));
                float ridge = ridgeAt(x), shore = shoreAt(x), edge = 1.2f / w;
                if (up < ridge + edge) {
                    float grain = clouded(x * 70, up * 160);
                    c = mix(c, add(mix(farGrass, nearGrass, clamped((ridge - up) * 9)), 0.13f * (grain - 0.5f)), clamped((ridge + edge - up) / (2 * edge)));
                }
                if (up < shore + edge) {
                    float grain = clouded(x * 90, up * 240);
                    c = mix(c, add(mix(nearGrass, tone(night ? 0x0A2A14 : 0x6FC43A), clamped((shore - up) * 24)), (night ? 0.18f : 0.10f) * (grain - 0.5f)), clamped((shore + edge - up) / (2 * edge)));
                }
            } else {
                float down = -up, line = 0.092f + 0.006f * sinf(x * 9) + 0.003f * sinf(x * 23 + 1);
                if (down < line) {
                    // The surface, seen along: ripples close up toward the horizon.
                    float away = 0.012f + down, ripple = clouded(x * 1.1f / away, 0.55f / away);
                    c = mix(mix(haze, surface, deep ? 0.97f : 0.72f), surface, clamped(down / line));
                    c = add(c, (night ? 0.08f : deep ? 0.05f : 0.24f) * (ripple - 0.5f));
                    c = mix(c, foam, ramp(0.70f, 0.86f, ripple) * (night ? 0.25f : deep ? 0.05f : 0.55f));
                } else {
                    float depth = down - line;
                    c = mix(shallow, bed, ramp(0, 1.05f, depth));
                    float away = 0.30f + 0.62f * depth, fall = logf(away) * 1.15f;
                    float web = sampled(net, kNet, (x - 0.5f) * 0.62f / away + 0.3f, fall) + 0.35f * sampled(net, kNet, (x - 0.5f) * 1.1f / away, fall * 1.8f + 0.4f);
                    c = add(c, (night ? 0.075f : deep ? 0.035f : 0.26f) * web * (0.45f + 0.55f * ramp(0, 0.25f, depth)));
                    // Slanted light from the surface.
                    c = add(c, (night ? 0.03f : deep ? 0.015f : 0.10f) * noise((x + depth * 0.35f) * 9, 3) * (1 - ramp(0.1f, 0.9f, depth)));
                }
                float lip = fabsf(down - line);
                c = mix(c, foam, 0.75f * clamped(1 - lip * w / 2.2f));
            }
            to[0] = (uint8_t)(255 * clamped(c.r));
            to[1] = (uint8_t)(255 * clamped(c.g));
            to[2] = (uint8_t)(255 * clamped(c.b));
            to[3] = 255;
        }
    });
    free(net);
    UIImage *image = imageOf(out, w, h, scale);
    free(out);
    return image;
}

static void turbine(CGContextRef context, CGPoint foot, CGFloat tall, CGFloat turned, UIColor *color) {
    CGPoint hub = CGPointMake(foot.x, foot.y - tall);
    [color setFill];
    UIBezierPath *mast = [UIBezierPath bezierPath];
    [mast moveToPoint:CGPointMake(foot.x - tall * 0.020, foot.y)];
    [mast addLineToPoint:CGPointMake(hub.x - tall * 0.009, hub.y)];
    [mast addLineToPoint:CGPointMake(hub.x + tall * 0.009, hub.y)];
    [mast addLineToPoint:CGPointMake(foot.x + tall * 0.020, foot.y)];
    [mast fill];
    for (int i = 0; i < 3; i++) {
        CGContextSaveGState(context);
        CGContextTranslateCTM(context, hub.x, hub.y);
        CGContextRotateCTM(context, turned + i * 2 * M_PI / 3);
        UIBezierPath *blade = [UIBezierPath bezierPath];
        [blade moveToPoint:CGPointMake(-tall * 0.008, 0)];
        [blade addQuadCurveToPoint:CGPointMake(0, -tall * 0.62) controlPoint:CGPointMake(-tall * 0.05, -tall * 0.16)];
        [blade addLineToPoint:CGPointMake(tall * 0.012, 0)];
        [blade fill];
        CGContextRestoreGState(context);
    }
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(hub.x - tall * 0.022, hub.y - tall * 0.022, tall * 0.044, tall * 0.044)] fill];
}

// Facing right; `long` from nose to tail.
static void fish(CGContextRef context, CGPoint middle, CGFloat length, BOOL left, UIColor *body, UIColor *band, UIColor *fin, CGFloat alpha) {
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, middle.x, middle.y);
    CGContextScaleCTM(context, left ? -length / 100 : length / 100, length / 100);
    CGContextRotateCTM(context, 0.10);
    CGContextSetAlpha(context, alpha);
    CGContextBeginTransparencyLayer(context, NULL);
    [fin setFill];
    UIBezierPath *fins = [UIBezierPath bezierPath];
    [fins moveToPoint:CGPointMake(-30, -4)];
    [fins addQuadCurveToPoint:CGPointMake(-54, -22) controlPoint:CGPointMake(-44, -8)];
    [fins addQuadCurveToPoint:CGPointMake(-54, 24) controlPoint:CGPointMake(-44, 2)];
    [fins addQuadCurveToPoint:CGPointMake(-30, 6) controlPoint:CGPointMake(-44, 10)];
    [fins closePath];
    [fins moveToPoint:CGPointMake(20, -22)];
    [fins addQuadCurveToPoint:CGPointMake(-26, -40) controlPoint:CGPointMake(0, -42)];
    [fins addQuadCurveToPoint:CGPointMake(-28, -8) controlPoint:CGPointMake(-22, -22)];
    [fins closePath];
    [fins moveToPoint:CGPointMake(6, 24)];
    [fins addQuadCurveToPoint:CGPointMake(-26, 38) controlPoint:CGPointMake(-8, 40)];
    [fins addQuadCurveToPoint:CGPointMake(-28, 8) controlPoint:CGPointMake(-22, 22)];
    [fins closePath];
    [fins fill];
    UIBezierPath *side = [UIBezierPath bezierPath];
    [side moveToPoint:CGPointMake(48, 2)];
    [side addCurveToPoint:CGPointMake(-36, 0) controlPoint1:CGPointMake(26, -38) controlPoint2:CGPointMake(-14, -34)];
    [side addCurveToPoint:CGPointMake(48, 2) controlPoint1:CGPointMake(-14, 34) controlPoint2:CGPointMake(24, 36)];
    CGContextSaveGState(context);
    [side addClip];
    NSArray *colors = @[(id)body.CGColor, (id)UIColor.whiteColor.CGColor, (id)body.CGColor];
    CGGradientRef gradient = CGGradientCreateWithColors(NULL, (__bridge CFArrayRef)colors, (CGFloat[]){0, 0.62, 1});
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, -30), CGPointMake(0, 30), 0);
    CGGradientRelease(gradient);
    [band setStroke];
    for (int i = 0; i < 2; i++) {
        UIBezierPath *stripe = [UIBezierPath bezierPath];
        [stripe moveToPoint:CGPointMake(i ? -14 : 24, -36)];
        [stripe addQuadCurveToPoint:CGPointMake(i ? -14 : 24, 36) controlPoint:CGPointMake(i ? -4 : 34, 0)];
        stripe.lineWidth = i ? 5 : 8;
        [stripe stroke];
    }
    CGContextRestoreGState(context);
    [UIColor.whiteColor setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(27, -10, 9, 9)] fill];
    [UIColor.blackColor setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(29, -8, 5, 5)] fill];
    CGContextEndTransparencyLayer(context);
    CGContextRestoreGState(context);
}

static UIColor *colored(int rgb) { Tone t = tone(rgb); return [UIColor colorWithRed:t.r green:t.g blue:t.b alpha:1]; }

UIImage *SGRTextureBay(CGSize size, CGFloat horizon, BOOL night, BOOL deep) {
    UIImage *under = ground(size, horizon, night, deep);
    return drawn(size, 2, YES, ^(CGContextRef context) {
        CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
        [under drawInRect:(CGRect){CGPointZero, size}];
        CGFloat w = size.width;
        if (night) {
            CGPoint moon = CGPointMake(w * 0.74, horizon - w * 0.56);
            CGFloat r = w * 0.036;
            CGGradientRef glow = CGGradientCreateWithColors(NULL, (__bridge CFArrayRef)@[(id)[colored(0xD9E2F5) colorWithAlphaComponent:0.34].CGColor, (id)[colored(0xD9E2F5) colorWithAlphaComponent:0].CGColor], NULL);
            CGContextDrawRadialGradient(context, glow, moon, r * 0.8, moon, r * 4.2, 0);
            CGGradientRelease(glow);
            [colored(0xE9E3CF) setFill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(moon.x - r, moon.y - r, 2 * r, 2 * r)] fill];
            [[colored(0xB9B49F) colorWithAlphaComponent:0.55] setFill];
            for (int i = 0; i < 4; i++) {
                CGFloat s = r * (0.16 + 0.16 * hashed(i, 40)), mx = moon.x + r * (hashed(i, 41) - 0.5), my = moon.y + r * (hashed(i, 42) - 0.5);
                [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(mx - s, my - s, 2 * s, 2 * s)] fill];
            }
        }
        UIColor *mast = night ? colored(0x24374F) : UIColor.whiteColor;
        turbine(context, CGPointMake(w * 0.835, horizon - w * (ridgeAt(0.835f) - 0.01)), w * 0.235, 0.35, mast);
        turbine(context, CGPointMake(w * 0.655, horizon - w * (ridgeAt(0.655f) - 0.01)), w * 0.125, 0.9, mast);
        CGFloat dim = night ? 0.28 : deep ? 0.45 : 0.9;
        UIColor *yellow = colored(night ? 0x9AA02E : 0xFFC928), *black = colored(0x1B2430);
        fish(context, CGPointMake(w * 0.86, horizon + w * 0.42), w * 0.092, YES, yellow, black, yellow, dim);
        fish(context, CGPointMake(w * 0.60, horizon + w * 0.60), w * 0.066, NO, yellow, black, colored(night ? 0xB08A2A : 0xFF9D1E), dim * 0.85);
        fish(context, CGPointMake(w * 0.74, horizon + w * 0.90), w * 0.074, YES, colored(night ? 0x2B62A8 : 0x2F7BEA), black, yellow, dim * 0.8);
        fish(context, CGPointMake(w * 0.30, horizon + w * 1.12), w * 0.058, NO, yellow, black, yellow, dim * 0.7);
    });
}

#pragma mark - glossy

static UIColor *white(CGFloat alpha) { return [UIColor colorWithWhite:1 alpha:alpha]; }

static UIBezierPath *rounded(CGRect frame, CGFloat radius) {
    return [UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:MIN(radius, MIN(frame.size.width, frame.size.height) / 2)];
}

// `path` filled from its top to its bottom.
static void fade(CGContextRef context, UIBezierPath *path, NSArray<UIColor *> *colors, const CGFloat *stops) {
    NSMutableArray *drawnColors = [NSMutableArray array];
    for (UIColor *color in colors) [drawnColors addObject:(id)color.CGColor];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)drawnColors, stops);
    CGRect box = path.bounds;
    CGContextSaveGState(context);
    [path addClip];
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, CGRectGetMinY(box)), CGPointMake(0, CGRectGetMaxY(box)), 0);
    CGContextRestoreGState(context);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
}

UIImage *SGRTextureGlossPlate(CGSize size, CGFloat radius, BOOL night) {
    return drawn(size, 3, NO, ^(CGContextRef context) {
        CGRect box = (CGRect){CGPointZero, size};
        UIBezierPath *body = rounded(box, radius);
        const CGFloat stops[] = {0, 0.47, 0.50, 1};
        fade(context, body, night ? @[colored(0x35536F), colored(0x173048), colored(0x081B2E), colored(0x14344F)]
                                  : @[colored(0xFFFFFF), colored(0xDDEAF5), colored(0xC6D9EA), colored(0xEEF7FE)], stops);
        // The light it stands in, along the top.
        CGContextSaveGState(context);
        [rounded(CGRectInset(box, 2, 2), radius - 2) addClip];
        fade(context, rounded(CGRectMake(3, 2, size.width - 6, size.height * 0.40), radius - 3), @[white(night ? 0.30 : 0.95), white(night ? 0.04 : 0.15)], NULL);
        CGContextRestoreGState(context);
        UIBezierPath *rim = rounded(CGRectInset(box, 0.75, 0.75), radius - 0.75);
        rim.lineWidth = 1.5;
        [(night ? [colored(0x9CC4E2) colorWithAlphaComponent:0.70] : [colored(0x7FA9CC) colorWithAlphaComponent:0.75]) setStroke];
        [rim stroke];
        UIBezierPath *inner = rounded(CGRectInset(box, 2, 2), radius - 2);
        inner.lineWidth = 1;
        [white(night ? 0.12 : 0.9) setStroke];
        [inner stroke];
    });
}

UIImage *SGRTextureGlossChosen(CGSize size, BOOL night) {
    return drawn(size, 3, NO, ^(CGContextRef context) {
        CGFloat radius = MIN(20, size.height / 2);
        UIBezierPath *body = rounded((CGRect){CGPointZero, size}, radius);
        const CGFloat stops[] = {0, 0.46, 0.50, 1};
        fade(context, body, night ? @[colored(0x86C9F6), colored(0x3D93D8), colored(0x1E6DB4), colored(0x5DB4F0)]
                                  : @[colored(0xF7FCFF), colored(0xD5EBFB), colored(0xB4DAF5), colored(0xDDF2FF)], stops);
        UIBezierPath *rim = rounded(CGRectMake(0.75, 0.75, size.width - 1.5, size.height - 1.5), radius - 0.75);
        rim.lineWidth = 1.5;
        [(night ? colored(0xBFE4FF) : colored(0x8CC0E6)) setStroke];
        [rim stroke];
    });
}

UIImage *SGRTextureGlossCover(CGSize size, CGFloat radius) {
    return drawn(size, 2, NO, ^(CGContextRef context) {
        CGRect box = (CGRect){CGPointZero, size};
        CGContextSaveGState(context);
        [rounded(box, radius) addClip];
        // The highlight ends in a shallow curve across the upper half.
        UIBezierPath *shine = [UIBezierPath bezierPath];
        [shine moveToPoint:CGPointZero];
        [shine addLineToPoint:CGPointMake(size.width, 0)];
        [shine addLineToPoint:CGPointMake(size.width, size.height * 0.34)];
        [shine addQuadCurveToPoint:CGPointMake(0, size.height * 0.50) controlPoint:CGPointMake(size.width * 0.5, size.height * 0.52)];
        [shine closePath];
        fade(context, shine, @[white(0.36), white(0.06)], NULL);
        fade(context, [UIBezierPath bezierPathWithRect:CGRectMake(0, size.height * 0.72, size.width, size.height * 0.28)], @[white(0), white(0.16)], NULL);
        CGContextRestoreGState(context);
        CGFloat line = size.width > 100 ? 2 : 1.5;
        UIBezierPath *rim = rounded(CGRectInset(box, line / 2, line / 2), radius - line / 2);
        rim.lineWidth = line;
        [white(0.72) setStroke];
        [rim stroke];
    });
}

UIImage *SGRTextureGlossDisc(CGFloat side) {
    return drawn(CGSizeMake(side, side), 3, NO, ^(CGContextRef context) {
        CGRect box = CGRectMake(0, 0, side, side);
        const CGFloat stops[] = {0, 0.48, 0.52, 1};
        fade(context, [UIBezierPath bezierPathWithOvalInRect:box], @[colored(0xFFFFFF), colored(0xD7DFD5), colored(0xB4C0B0), colored(0xF2F7F0)], stops);
        CGRect inside = CGRectInset(box, side * 0.06, side * 0.06);
        fade(context, [UIBezierPath bezierPathWithOvalInRect:inside], @[colored(0x7BD957), colored(0x3FA51E), colored(0x23860B), colored(0x79DB3E)], stops);
        fade(context, [UIBezierPath bezierPathWithOvalInRect:CGRectMake(side * 0.18, side * 0.09, side * 0.64, side * 0.38)], @[white(0.75), white(0.08)], NULL);
        UIBezierPath *edge = [UIBezierPath bezierPathWithOvalInRect:inside];
        edge.lineWidth = 1;
        [[colored(0x14520A) colorWithAlphaComponent:0.75] setStroke];
        [edge stroke];
    });
}

#pragma mark - pixels

// The 4x4 ordered pattern that mixes two colors of a small palette.
static float bayer(size_t x, size_t y) {
    static const uint8_t order[16] = {0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5};
    return (order[(y & 3) * 4 + (x & 3)] + 0.5f) / 16;
}

UIImage *SGRTextureCity(CGSize size, CGFloat shore, CGFloat cell) {
    size_t w = (size_t)ceil(size.width / cell), h = (size_t)ceil(size.height / cell), ground = (size_t)(shore / cell);
    uint8_t *out = malloc(w * h * 4);
    const Tone stops[] = {tone(0x0B0D1C), tone(0x1C1226), tone(0x3B1526), tone(0x661C29), tone(0x8A2C2C)}, *sky = stops;
    const Tone far = tone(0x3A1522), near = tone(0x120E1B), night = tone(0x0A0C17), lamp = tone(0xF2B63A), dim = tone(0x9A5A2E);
    // Each building's height above the shore, by column.
    size_t *tall = malloc(w * sizeof(size_t)), *behind = malloc(w * sizeof(size_t));
    for (size_t x = 0, i = 0; x < w; i++) {
        size_t wide = 5 + (size_t)(9 * hashed((int)i, 7)), high = (size_t)(ground * (0.07f + 0.33f * hashed((int)i, 8) * hashed((int)i, 9)));
        for (size_t end = MIN(w, x + wide); x < end; x++) tall[x] = high;
    }
    for (size_t x = 0, i = 0; x < w; i++) {
        size_t wide = 4 + (size_t)(8 * hashed((int)i, 17)), high = (size_t)(ground * (0.16f + 0.34f * hashed((int)i, 18)));
        BOOL mast = hashed((int)i, 19) > 0.7f;
        for (size_t start = x, end = MIN(w, x + wide); x < end; x++) behind[x] = high + (mast && x == start + wide / 2 ? 5 : 0);
    }
    Tone (^city)(size_t, size_t) = ^Tone(size_t x, size_t up) {
        if (up < tall[x]) {
            BOOL window = up > 1 && up + 1 < tall[x] && x % 2 == 1 && up % 3 == 1;
            float lit = hashed((int)x, (int)up + 300);
            return window && lit > 0.62f ? (lit > 0.84f ? lamp : dim) : near;
        }
        if (up < behind[x]) return x % 3 == 1 && up % 4 == 2 && hashed((int)x, (int)up + 600) > 0.8f ? dim : far;
        float down = 1 - clamped(up / (float)ground);
        float step = clamped(down * 1.05f) * 4;
        int low = MIN(3, (int)step);
        Tone c = sky[step - low > bayer(x, up) ? low + 1 : low];
        if (down < 0.62f && hashed((int)x, (int)up + 40) > 0.985f) c = tone(hashed((int)x, (int)up) > 0.5f ? 0xE9D8D0 : 0x8E6F78);
        return c;
    };
    for (size_t y = 0; y < h; y++) for (size_t x = 0; x < w; x++) {
        Tone c;
        if (y < ground) {
            c = city(x, ground - 1 - y);
        } else {
            // The city again in the water, broken by ripples, going out within a third of its height.
            size_t under = y - ground;
            float left = 1 - under / (ground * 0.62f);
            size_t shifted = (x + (hashed((int)(under / 2), 77) > 0.5f ? 1 : 0)) % w;
            c = left > 0 && left * 0.75f > bayer(x, y) ? mix(night, city(shifted, MIN(ground - 1, under * 2)), 0.62f) : night;
            if (left <= 0 && hashed((int)x, (int)y + 900) > 0.9955f) c = tone(0x232742);
        }
        uint8_t *to = out + (y * w + x) * 4;
        to[0] = (uint8_t)(255 * clamped(c.r));
        to[1] = (uint8_t)(255 * clamped(c.g));
        to[2] = (uint8_t)(255 * clamped(c.b));
        to[3] = 255;
    }
    free(tall);
    free(behind);
    UIImage *image = imageOf(out, w, h, 1 / cell);
    free(out);
    return image;
}

UIImage *SGRTexturePixelPlate(CGSize size) {
    return drawn(size, 3, NO, ^(CGContextRef context) {
        const CGFloat p = 2;
        void (^box)(CGFloat, UIColor *) = ^(CGFloat inset, UIColor *color) {
            [color setFill];
            CGRect frame = CGRectInset((CGRect){CGPointZero, size}, inset, inset);
            UIRectFill(CGRectInset(frame, p, 0));
            UIRectFill(CGRectInset(frame, 0, p));
        };
        box(0, colored(0x05060D));
        box(p / 2, colored(0xF3E9C9));
        box(p * 1.5, colored(0x161B2E));
    });
}

UIImage *SGRTexturePixelFill(CGSize size) {
    return drawn(size, 3, YES, ^(CGContextRef context) {
        [colored(0xFFC83D) setFill];
        UIRectFill((CGRect){CGPointZero, size});
        [colored(0xD99A1C) setFill];
        UIRectFill(CGRectMake(0, size.height - 2, size.width, 2));
    });
}

UIImage *SGRTexturePixelGlyph(UIImage *glyph, NSInteger cells, UIColor *ink) {
    // Three samples a pixel each way: one is inked when a good part of it is.
    size_t side = (size_t)cells * 3;
    CGFloat fit = side / MAX(glyph.size.width, glyph.size.height);
    CGSize drawnSize = CGSizeMake(glyph.size.width * fit, glyph.size.height * fit);
    UIImage *big = drawn(CGSizeMake(side, side), 1, NO, ^(CGContextRef context) {
        [[glyph imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal]
            drawInRect:CGRectMake((side - drawnSize.width) / 2, (side - drawnSize.height) / 2, drawnSize.width, drawnSize.height)];
    });
    uint8_t *samples = bytesOf(big, side);
    BOOL *on = calloc((size_t)(cells * cells), sizeof(BOOL));
    for (NSInteger y = 0; y < cells; y++) for (NSInteger x = 0; x < cells; x++) {
        int sum = 0;
        for (int at = 0; at < 9; at++) sum += samples[((size_t)y * 3 + (size_t)at / 3) * side + (size_t)x * 3 + (size_t)at % 3];
        on[y * cells + x] = sum > 255 * 9 * 0.42;
    }
    UIImage *image = drawn(CGSizeMake(cells, cells), 3, NO, ^(CGContextRef context) {
        [ink setFill];
        for (NSInteger at = 0; at < cells * cells; at++) if (on[at]) UIRectFill(CGRectMake(at % cells, at / cells, 1, 1));
    });
    free(samples);
    free(on);
    return image;
}

#pragma mark - bubbles

static float light(Tone c) { return 0.2126f * powf(c.r, 2.2f) + 0.7152f * powf(c.g, 2.2f) + 0.0722f * powf(c.b, 2.2f); }

UIImage *SGRTextureSubmerged(UIImage *cover, CGSize size) {
    enum { kSide = 96 };
    uint8_t *seen = NULL;
    Tone tint = tone(0x6E2B45);
    if (cover) {
        UIImage *small = drawn(CGSizeMake(kSide, kSide), 1, YES, ^(CGContextRef context) { [cover drawInRect:CGRectMake(0, 0, kSide, kSide)]; });
        seen = calloc(kSide * kSide, 4);
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGContextRef context = CGBitmapContextCreate(seen, kSide, kSide, 8, kSide * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGContextDrawImage(context, CGRectMake(0, 0, kSide, kSide), small.CGImage);
        CGContextRelease(context);
        CGColorSpaceRelease(space);
        // Its color: the average, each pixel counted by how far it is from gray.
        float r = 0, g = 0, b = 0, all = 0;
        for (int i = 0; i < kSide * kSide; i++) {
            float pr = seen[i * 4] / 255.f, pg = seen[i * 4 + 1] / 255.f, pb = seen[i * 4 + 2] / 255.f;
            float weight = 0.03f + (fmaxf(pr, fmaxf(pg, pb)) - fminf(pr, fminf(pg, pb)));
            r += pr * weight; g += pg * weight; b += pb * weight; all += weight;
        }
        tint = (Tone){r / all, g / all, b / all};
    }
    // At one lightness whatever the song: white text stands at about 9:1 on it.
    for (int i = 0; i < 12 && light(tint) > 0.055f; i++) tint = mix(tint, tone(0), 0.14f);
    for (int i = 0; i < 12 && light(tint) < 0.03f; i++) tint = mix(tint, tone(0xFFFFFF), 0.06f);

    const Tone deep = tone(0x070A10);
    size_t w = (size_t)(size.width / 2), h = (size_t)(size.height / 2);
    uint8_t *out = malloc(w * h * 4);
    for (size_t y = 0; y < h; y++) {
        float v = y / (float)h;
        for (size_t x = 0; x < w; x++) {
            float u = x / (float)w;
            // Long folds down the page, finer ones across.
            float fold = clouded(u * 5.0f + 3, v * 2.2f), wave = noise(u * 3.0f + 40, v * 16.0f);
            float bend = (fold - 0.5f) * 0.34f + (wave - 0.5f) * 0.07f;
            Tone c = tint;
            float lit = 0;
            if (seen) {
                // The cover twice down the page, pulled long, the lower one turned over as a reflection is.
                float cu = clamped(u * 0.92f + 0.04f + bend), cv = v * 1.55f + (fold - 0.5f) * 0.22f + 0.06f;
                cv = cv - 2 * floorf(cv / 2);
                if (cv > 1) cv = 2 - cv;
                float sx = cu * (kSide - 1), sy = clamped(cv) * (kSide - 1);
                int ix = MIN((int)sx, kSide - 2), iy = MIN((int)sy, kSide - 2);
                float fx = sx - ix, fy = sy - iy, sum[3];
                for (int at = 0; at < 3; at++) {
                    const uint8_t *from = seen + (iy * kSide + ix) * 4 + at;
                    sum[at] = ((from[0] * (1 - fx) + from[4] * fx) * (1 - fy) + (from[kSide * 4] * (1 - fx) + from[kSide * 4 + 4] * fx) * fy) / 255;
                }
                Tone there = {sum[0], sum[1], sum[2]};
                lit = 0.3f * there.r + 0.59f * there.g + 0.11f * there.b - 0.4f;
                c = mix(c, (Tone){there.r * 0.5f, there.g * 0.5f, there.b * 0.5f}, 0.24f);
            }
            // The folds catch some light along one side.
            float edge = noise(u * 7.0f + fold * 5, v * 3.0f) - 0.5f;
            c = add(c, 0.055f * lit + 0.10f * edge * edge * edge * 4 + 0.05f * (fold - 0.5f));
            c = mix(c, deep, 0.94f * ramp(0.52f, 0.97f, v) + 0.10f * ramp(0.10f, 0.0f, v));
            uint8_t *to = out + (y * w + x) * 4;
            to[0] = (uint8_t)(255 * clamped(c.r));
            to[1] = (uint8_t)(255 * clamped(c.g));
            to[2] = (uint8_t)(255 * clamped(c.b));
            to[3] = 255;
        }
    }
    free(seen);
    UIImage *image = imageOf(out, w, h, 0.5);
    free(out);
    return image;
}

static void glow(CGContextRef context, CGPoint middle, CGFloat from, CGFloat to, NSArray<UIColor *> *colors, const CGFloat *at) {
    NSMutableArray *list = [NSMutableArray array];
    for (UIColor *color in colors) [list addObject:(id)color.CGColor];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)list, at);
    CGContextDrawRadialGradient(context, gradient, middle, from, middle, to, 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
}

UIImage *SGRTextureBubble(CGSize size) {
    return drawn(size, size.width > 80 ? 2 : 3, NO, ^(CGContextRef context) {
        CGFloat side = MIN(size.width, size.height), r = side / 2;
        CGRect box = CGRectMake((size.width - side) / 2, (size.height - side) / 2, side, side);
        CGPoint middle = CGPointMake(CGRectGetMidX(box), CGRectGetMidY(box));
        [[UIBezierPath bezierPathWithOvalInRect:box] addClip];
        UIColor *(^dark)(CGFloat) = ^(CGFloat alpha) { return [UIColor colorWithWhite:0 alpha:alpha]; };
        const CGFloat limb[] = {0, 0.62, 0.88, 1};
        glow(context, middle, 0, r, @[dark(0), dark(0), dark(0.30), dark(0.62)], limb);
        // Light from below, along the limb.
        glow(context, CGPointMake(middle.x, middle.y + r * 0.86), 0, r * 0.62, @[white(0.34), white(0)], NULL);
        // The window at the top.
        CGContextSaveGState(context);
        CGContextTranslateCTM(context, middle.x, box.origin.y + r * 0.36);
        CGContextScaleCTM(context, 1, 0.42);
        glow(context, CGPointZero, 0, r * 0.68, @[white(0.62), white(0.30), white(0)], (const CGFloat[]){0, 0.5, 1});
        CGContextRestoreGState(context);
        UIBezierPath *rim = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(box, 0.5, 0.5)];
        rim.lineWidth = 1;
        [white(0.38) setStroke];
        [rim stroke];
    });
}

UIImage *SGRTextureSoftCover(CGSize size, CGFloat radius) {
    return drawn(size, 2, NO, ^(CGContextRef context) {
        CGRect box = (CGRect){CGPointZero, size};
        CGFloat r = size.width / 2;
        CGContextSaveGState(context);
        [rounded(box, radius) addClip];
        CGContextTranslateCTM(context, r, r * 0.24);
        CGContextScaleCTM(context, 1.15, 0.30);
        glow(context, CGPointZero, 0, r * 0.76, @[white(0.42), white(0.20), white(0)], (const CGFloat[]){0, 0.5, 1});
        CGContextRestoreGState(context);
        UIBezierPath *rim = rounded(CGRectInset(box, 0.5, 0.5), radius - 0.5);
        rim.lineWidth = 1;
        [white(0.38) setStroke];
        [rim stroke];
    });
}

UIImage *SGRTextureInkPlate(CGSize size, CGFloat radius) {
    return drawn(size, 3, NO, ^(CGContextRef context) {
        CGRect box = (CGRect){CGPointZero, size};
        fade(context, rounded(box, radius), @[colored(0x1B282E), colored(0x0F181D), colored(0x0A1115)], (const CGFloat[]){0, 0.5, 1});
        UIBezierPath *rim = rounded(CGRectInset(box, 0.5, 0.5), radius - 0.5);
        rim.lineWidth = 1;
        [white(0.20) setStroke];
        [rim stroke];
    });
}

UIImage *SGRTextureInkChosen(CGSize size) {
    return drawn(size, 3, NO, ^(CGContextRef context) {
        fade(context, rounded((CGRect){CGPointZero, size}, MIN(size.width, size.height) / 2), @[colored(0x56646B), colored(0x3B484E)], NULL);
    });
}
