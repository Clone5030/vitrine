#import "SGLegacyGlass.h"
#import "SGLegacyGlassRim.h"
#import "SGRuntime.h"
#import "SGLog.h"
#import <objc/runtime.h>
#import <objc/message.h>

#pragma mark - availability

BOOL SGLegacyGlassAvailable(void) {
    static BOOL available;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (@available(iOS 26.0, *)) return;
        Class mesh = NSClassFromString(@"CAMutableMeshTransform");
        SEL meshSel = NSSelectorFromString(@"meshTransformWithVertexCount:vertices:faceCount:faces:depthNormalization:");
        available = NSClassFromString(@"CABackdropLayer") && [mesh respondsToSelector:meshSel];
    });
    return available;
}

#pragma mark - backdrop layer and its filters

// Saturation and contrast boost under the blur, as Telegram does, so the backdrop is not just a flat blur.
static id SGSaturationFilter(void) {
    static const float matrix[20] = {
        2.6705f, -1.1087999f, -0.1117f, 0.0f, 0.049999997f,
        -0.3295f, 1.8914f, -0.111899994f, 0.0f, 0.049999997f,
        -0.3297f, -1.1084f, 2.8881f, 0.0f, 0.049999997f,
        0.0f, 0.0f, 0.0f, 1.0f, 0.0f,
    };
    id filter = SGFilterOfType(@"colorMatrix");
    [filter setValue:[NSValue valueWithBytes:matrix objCType:"{CAColorMatrix=ffffffffffffffffffff}"] forKey:@"inputColorMatrix"];
    // A key CAFilter may not have on every iOS (checked on 26 only): a missing one is left out, not a crash.
    @try {
        [filter setValue:@YES forKey:@"inputBackdropAware"];
    } @catch (NSException *e) {
        SGLog(@"legacy glass: the colour matrix filter has no inputBackdropAware (%@)", e.reason);
    }
    return filter;
}

static id SGBlurFilter(CGFloat radius) {
    id filter = SGFilterOfType(@"gaussianBlur");
    [filter setValue:@(radius) forKey:@"inputRadius"];
    return filter;
}

// Layer actions off, so the backdrop follows its view's resizes without implicit animation.
@interface SGNoActionsDelegate : NSObject <CALayerDelegate>
@end
@implementation SGNoActionsDelegate
- (id<CAAction>)actionForLayer:(CALayer *)layer forKey:(NSString *)event { return (id<CAAction>)[NSNull null]; }
@end

static NSArray *SGBackdropFiltersOf(CGFloat blur, BOOL saturate) {
    NSMutableArray *filters = [NSMutableArray array];
    for (id filter in @[(saturate ? SGSaturationFilter() : nil) ?: NSNull.null, SGBlurFilter(blur) ?: NSNull.null]) {
        if (filter != NSNull.null) [filters addObject:filter];
    }
    return filters;
}

static CALayer *SGMakeBackdropLayer(id<CALayerDelegate> delegate) {
    CALayer *layer = [[NSClassFromString(@"CABackdropLayer") alloc] init];
    if (!layer) return nil;
    SEL setScale = NSSelectorFromString(@"setScale:");
    if ([layer respondsToSelector:setScale]) ((void (*)(id, SEL, double))objc_msgSend)(layer, setScale, 1.0);
    layer.rasterizationScale = 1.0;
    layer.delegate = delegate;
    NSArray *filters = SGBackdropFiltersOf(2.0, YES);
    if (filters.count) layer.filters = filters;
    return layer;
}

#pragma mark - mesh transform (CAMutableMeshTransform)

typedef struct { CGFloat x, y, z; } SGMeshPoint3D;
typedef struct { CGPoint from; SGMeshPoint3D to; } SGMeshVertex;
typedef struct { uint32_t indices[4]; float w[4]; } SGMeshFace;

// The class method takes C arrays, which only NSInvocation can pass without a header for it.
static id SGMakeMeshTransform(SGMeshVertex *vertices, NSUInteger vertexCount, SGMeshFace *faces, NSUInteger faceCount) {
    Class cls = NSClassFromString(@"CAMutableMeshTransform");
    SEL sel = NSSelectorFromString(@"meshTransformWithVertexCount:vertices:faceCount:faces:depthNormalization:");
    NSMethodSignature *sig = [cls methodSignatureForSelector:sel];
    if (!sig) return nil;
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
    inv.selector = sel;
    NSString *depthNormalization = @"none";
    [inv setArgument:&vertexCount atIndex:2];
    [inv setArgument:&vertices atIndex:3];
    [inv setArgument:&faceCount atIndex:4];
    [inv setArgument:&faces atIndex:5];
    [inv setArgument:&depthNormalization atIndex:6];
    [inv invokeWithTarget:cls];
    __unsafe_unretained id raw = nil;
    [inv getReturnValue:&raw];
    id transform = raw;
    if ([transform respondsToSelector:NSSelectorFromString(@"setSubdivisionSteps:")]) [transform setValue:@0 forKey:@"subdivisionSteps"];
    return transform;
}

// The menu content needs a different mesh from the backdrop. A regular
// destination grid with an inward sampling field magnifies and bends glyphs
// as they approach the oval rim. The field is continuous and does not fold.
id SGLegacyPlayerContentMesh(CGFloat amount) {
    if (!SGLegacyGlassAvailable()) return nil;
    amount = MAX(0, MIN(1, amount));
    enum { cols = 16, rows = 20 };
    SGMeshVertex vertices[(cols+1)*(rows+1)];
    SGMeshFace faces[cols*rows];
    for (NSUInteger j = 0; j <= rows; j++) {
        for (NSUInteger i = 0; i <= cols; i++) {
            CGFloat u = (CGFloat)i/cols, v = (CGFloat)j/rows;
            CGFloat x = 2*u-1, y = 2*v-1;
            CGFloat r2 = x*x+y*y;
            CGFloat sx = x/(1+amount*0.20*r2);
            CGFloat sy = y/(1+amount*0.36*r2);
            vertices[j*(cols+1)+i] = (SGMeshVertex){
                CGPointMake(0.5+0.5*sx, 0.5+0.5*sy), {u,v,0}};
        }
    }
    for (NSUInteger j = 0; j < rows; j++) {
        for (NSUInteger i = 0; i < cols; i++) {
            uint32_t a = (uint32_t)(j*(cols+1)+i), b = a+1;
            uint32_t c = b+cols+1, d = a+cols+1;
            faces[j*cols+i] = (SGMeshFace){{a,b,c,d},{0,0,0,0}};
        }
    }
    return SGMakeMeshTransform(vertices, (cols+1)*(rows+1), faces, cols*rows);
}

#pragma mark - displacement field (classic mesh reference, with the lens of adaptive_liquid_glass)

// How the system's glass bends what is behind it, as adaptive_liquid_glass measured it against SwiftUI's own
// `.glassEffect` (github.com/AymanOmara/adaptive_liquid_glass, MIT; shaders/liquid_glass.frag, "Lens v3", and
// tool/fidelity/standard_constants.json, regularDark): the shift towards the inside falls off exponentially with the
// depth from the rim, over a length of kLensDecay, and is cut to 0 at kLensBand. At the rim it is kLensStrength times
// the band, so the outer points sample deep inside and the band shows a compressed, mirrored copy of the interior. A
// pane whose shorter half is below kLensSizeRef gets the whole lens scaled down by that ratio (SGMakeGlassMesh).
static const CGFloat kLensBand = 18.83, kLensDecay = 5.90, kLensStrength = 2.63, kLensSizeRef = 38.79;

// The share of the rim's shift at `depth` points in from the rim, 1 at the rim and 0 from `band` in.
static CGFloat SGLensProfile(CGFloat depth, CGFloat band) {
    CGFloat decay = kLensDecay * band / kLensBand, cut = exp(-band / decay);
    return MAX(0, exp(-MAX(0, depth) / decay) - cut) / (1 - cut);
}

// The classic lens, for the big panes (kClassicMinSide, SGLegacyGlassView.classic): the glass as it first was, ported from Telegram's
// GenerateMesh.swift, whose bend eases in over a thin band at the edge and is pushed harder still in the strip at the rim.
// On a sheet the measured lens spread over a wide band and its rim light was faint, so a sheet read as a plain blur.
static const CGFloat kBezierX1 = 0.816137566137566, kBezierY1 = 0.20502645502645533;
static const CGFloat kBezierX2 = 0.5806878306878306, kBezierY2 = 0.873015873015873;
static const CGFloat kClassicBand = 12, kClassicOuterStrip = 2, kClassicShift = 20;
// A pane counts as big, and takes the classic lens, from this shorter side on: the queue, the sheets, the menus and the
// dialogs. The controls (the tab bar, the now playing bar, buttons, a switch's thumb, the tab bar's bubble) are smaller.
static const CGFloat kClassicMinSide = 100;

static CGFloat SGBezier(CGFloat t, CGFloat a1, CGFloat a2) {
    return (((1.0 - 3.0 * a2 + 3.0 * a1) * t + (3.0 * a2 - 6.0 * a1)) * t + 3.0 * a1) * t;
}

static CGFloat SGBezierSlope(CGFloat t, CGFloat a1, CGFloat a2) {
    return 3.0 * (1.0 - 3.0 * a2 + 3.0 * a1) * t * t + 2.0 * (3.0 * a2 - 6.0 * a1) * t + 3.0 * a1;
}

// The curve's y at x: Newton's method for the t that gives x, then y at that t.
static CGFloat SGEase(CGFloat x) {
    CGFloat t = x;
    for (int i = 0; i < 4; i++) {
        CGFloat slope = SGBezierSlope(t, kBezierX1, kBezierX2);
        if (slope == 0.0) break;
        t -= (SGBezier(t, kBezierX1, kBezierX2) - x) / slope;
    }
    CGFloat y = SGBezier(t, kBezierY1, kBezierY2);
    return y >= 0.997 ? 1.0 : y;
}

// Signed distance from (x, y) to a width x height rounded rect at the origin (negative inside), and the
// outward unit normal there.
static CGFloat SGRoundedRectSDF(CGFloat x, CGFloat y, CGFloat width, CGFloat height, CGFloat radius, CGFloat *nx, CGFloat *ny) {
    CGFloat px = x - width / 2, py = y - height / 2;
    CGFloat qx = fabs(px) - width / 2 + radius, qy = fabs(py) - height / 2 + radius;
    CGFloat gx = 0, gy = 0;
    if (qx > 0 && qy > 0) {
        CGFloat d = hypot(qx, qy);
        if (d > 0) { gx = qx / d; gy = qy / d; }
    } else if (qx > qy) {
        gx = 1;
    } else {
        gy = 1;
    }
    *nx = px < 0 ? -gx : gx;
    *ny = py < 0 ? -gy : gy;
    return hypot(MAX(qx, 0), MAX(qy, 0)) + MIN(MAX(qx, qy), 0) - radius;
}

// What a vertex samples from, relative to where it sits: inwards along the rim's normal, by the lens profile of its
// depth, as a share of the rim's shift; the classic lens by Telegram's eased curve of its share of the band.
static void SGDisplacement(CGFloat x, CGFloat y, CGFloat width, CGFloat height, CGFloat radius, CGFloat edgeDistance,
                           BOOL classic, CGFloat *outDx, CGFloat *outDy, CGFloat *outSdf) {
    CGFloat nx, ny;
    CGFloat sdf = SGRoundedRectSDF(x, y, width, height, radius, &nx, &ny);
    CGFloat v = classic ? SGEase(MAX(0, MIN(1, 1.0 + sdf / edgeDistance))) : SGLensProfile(-sdf, edgeDistance);
    *outDx = -nx * v; *outDy = -ny * v; *outSdf = sdf;
}

#pragma mark - mesh template

// The mesh is built once per corner radius at a reference size, as vertices of a size-independent
// (base + scale * size) position plus their unitless displacement. Fitting it to a real size is then one
// affine remap per vertex, with no distance-field work per layout pass.
typedef struct { CGFloat radius, refW, refH, edgeDistance, outerEdgeDistance; BOOL classic; } SGMeshSpec;
typedef struct { CGFloat baseX, scaleX, baseY, scaleY, dispX, dispY, depth; } SGTemplateVertex;

static const NSInteger kCornerResolution = 12;
static const CGFloat kOuterEdgeDistance = 3.5;   // the strip at the rim where the mesh's rings are closest
// How deep from the rim the glass bends what is behind it: the measured band, or most of the corner's radius where the
// corner is smaller (the mesh's rings lie within it).
static const CGFloat kEdgeBandShare = 0.8;

static CGFloat SGEdgeBand(CGFloat radius) {
    return MIN(kLensBand, radius * kEdgeBandShare);
}
static const CGFloat kInsetPoints = -1.0;        // the mesh reaches this far past the view, so its rim is never bare

@interface SGMeshTemplate : NSObject
@property (nonatomic, readonly) NSMutableData *vertices;   // SGTemplateVertex[]
@property (nonatomic, readonly) NSMutableData *faces;      // SGMeshFace[]
@end
@implementation SGMeshTemplate
- (instancetype)init {
    if ((self = [super init])) { _vertices = [NSMutableData data]; _faces = [NSMutableData data]; }
    return self;
}
@end

static uint32_t SGAddVertex(SGMeshTemplate *t, SGMeshSpec spec, CGFloat baseX, CGFloat scaleX, CGFloat baseY, CGFloat scaleY, CGFloat depth) {
    CGFloat dx, dy, sdf;
    SGDisplacement(baseX + scaleX * spec.refW, baseY + scaleY * spec.refH, spec.refW, spec.refH, spec.radius, spec.edgeDistance,
                   spec.classic, &dx, &dy, &sdf);
    // The measured lens is steep enough at the rim on its own: no boost within the outer strip, which is kept for the
    // vertices it puts where the lens changes fastest. The classic one has Telegram's smoothstep boost there.
    CGFloat boost = 1.0;
    if (spec.classic && spec.outerEdgeDistance > 0) {
        CGFloat s = MAX(0.0, MIN(1.0, (spec.outerEdgeDistance + sdf) / spec.outerEdgeDistance));
        boost += s * s * (3 - 2 * s) * 0.5;
    }
    SGTemplateVertex v = {baseX, scaleX, baseY, scaleY, dx * boost, dy * boost, depth};
    [t.vertices appendBytes:&v length:sizeof(v)];
    return (uint32_t)(t.vertices.length / sizeof(v)) - 1;
}

static void SGAddQuad(SGMeshTemplate *t, uint32_t i0, uint32_t i1, uint32_t i2, uint32_t i3) {
    SGMeshFace face = {{i0, i1, i2, i3}, {0, 0, 0, 0}};
    [t.faces appendBytes:&face length:sizeof(face)];
}

// A grid over the given (base, scale) axes, quadded up. `axis` entries are CGPoint(base, scale).
static void SGAddGrid(SGMeshTemplate *t, SGMeshSpec spec, NSArray<NSValue *> *xAxis, NSArray<NSValue *> *yAxis) {
    NSUInteger cols = xAxis.count, rows = yAxis.count;
    uint32_t *grid = malloc(sizeof(uint32_t) * rows * cols);
    for (NSUInteger r = 0; r < rows; r++) {
        for (NSUInteger c = 0; c < cols; c++) {
            CGPoint x = xAxis[c].CGPointValue, y = yAxis[r].CGPointValue;
            grid[r * cols + c] = SGAddVertex(t, spec, x.x, x.y, y.x, y.y, 0);
        }
    }
    for (NSUInteger r = 0; r + 1 < rows; r++) {
        for (NSUInteger c = 0; c + 1 < cols; c++) {
            SGAddQuad(t, grid[r * cols + c], grid[r * cols + c + 1], grid[(r + 1) * cols + c + 1], grid[(r + 1) * cols + c]);
        }
    }
    free(grid);
}

// A quarter circle around (centerBase + centerScale * size): rings from the rim inwards, fanned into the
// centre. `rings` are radii as fractions of the corner radius, outermost first, `angles` fractions of the
// arc from startAngle to endAngle.
static void SGAddCorner(SGMeshTemplate *t, SGMeshSpec spec, CGPoint centerX, CGPoint centerY, CGFloat startAngle, CGFloat endAngle,
                        NSArray<NSNumber *> *rings, NSArray<NSNumber *> *angles) {
    NSUInteger ringCount = rings.count, angleCount = angles.count;
    uint32_t *grid = malloc(sizeof(uint32_t) * ringCount * angleCount);
    for (NSUInteger r = 0; r < ringCount; r++) {
        CGFloat radius = spec.radius * rings[r].doubleValue;
        for (NSUInteger a = 0; a < angleCount; a++) {
            CGFloat angle = startAngle + (endAngle - startAngle) * angles[a].doubleValue;
            grid[r * angleCount + a] = SGAddVertex(t, spec, centerX.x + radius * cos(angle), centerX.y, centerY.x + radius * sin(angle), centerY.y, 0);
        }
    }
    for (NSUInteger r = 0; r + 1 < ringCount; r++) {
        for (NSUInteger a = 0; a + 1 < angleCount; a++) {
            SGAddQuad(t, grid[r * angleCount + a], grid[r * angleCount + a + 1], grid[(r + 1) * angleCount + a + 1], grid[(r + 1) * angleCount + a]);
        }
    }

    // The innermost ring is fanned into the centre, two segments to a quad.
    const uint32_t *inner = grid + (ringCount - 1) * angleCount;
    NSInteger segments = (NSInteger)angleCount - 1;
    if (segments >= 2) {
        uint32_t center = SGAddVertex(t, spec, centerX.x, centerX.y, centerY.x, centerY.y, -0.02);
        NSInteger i = 0;
        for (; i + 2 <= segments; i += 2) SGAddQuad(t, center, inner[i], inner[i + 1], inner[i + 2]);
        if (i < segments) SGAddQuad(t, center, inner[segments - 1], inner[segments], inner[segments]);
    }
    free(grid);
}

static NSValue *SGAxisPoint(CGFloat base, CGFloat scale) {
    return [NSValue valueWithCGPoint:CGPointMake(base, scale)];
}

static SGMeshTemplate *SGBuildTemplate(CGFloat radius, BOOL classic) {
    SGMeshSpec spec = {radius, MAX(4 * radius, 100), MAX(4 * radius, 100), classic ? MIN(kClassicBand, radius) : SGEdgeBand(radius),
                       classic ? kClassicOuterStrip : kOuterEdgeDistance, classic};
    SGMeshTemplate *t = [SGMeshTemplate new];
    CGFloat R = radius;

    NSInteger angularSteps = MAX(3, kCornerResolution);
    if (angularSteps % 2) angularSteps++;
    NSInteger radialSteps = MAX(2, kCornerResolution);
    NSInteger edgeSegments = MAX(2, kCornerResolution / 2 + 1);

    // Ring radii: evenly spaced up to (1 - rim strip), then the strip's edge, then the rim itself.
    NSMutableArray<NSNumber *> *depths = [NSMutableArray array];
    CGFloat innerMax = MAX(0, 1 - MAX(0, MIN(1, spec.outerEdgeDistance / R)));
    NSInteger innerSegments = MAX(1, radialSteps - 1);
    for (NSInteger i = 0; i <= innerSegments; i++) [depths addObject:@(innerMax * i / (CGFloat)innerSegments)];
    if (fabs(depths.lastObject.doubleValue - innerMax) >= 1e-4) [depths addObject:@(innerMax)];
    if (fabs(depths.lastObject.doubleValue - 1.0) >= 1e-4) [depths addObject:@1.0];
    NSArray<NSNumber *> *outerToInner = depths.reverseObjectEnumerator.allObjects;
    NSMutableArray<NSNumber *> *rings = [NSMutableArray array];   // the same without the centre, which the fan covers
    for (NSNumber *d in outerToInner) if (d.doubleValue > 0) [rings addObject:d];

    NSMutableArray<NSNumber *> *angles = [NSMutableArray array];
    for (NSInteger i = 0; i <= angularSteps; i++) [angles addObject:@(i / (CGFloat)angularSteps)];

    // Axes of the straight parts: `span` runs from one corner's centre to the other's, `leading` and
    // `trailing` are the corner bands at each end, thickened towards the rim.
    NSMutableArray<NSValue *> *span = [NSMutableArray array], *leading = [NSMutableArray array], *trailing = [NSMutableArray array];
    for (NSInteger i = 0; i <= edgeSegments; i++) {
        CGFloat u = i / (CGFloat)edgeSegments;
        [span addObject:SGAxisPoint(R * (1 - 2 * u), u)];
    }
    for (NSNumber *d in outerToInner) [leading addObject:SGAxisPoint(R * (1 - d.doubleValue), 0)];
    for (NSNumber *d in depths) [trailing addObject:SGAxisPoint(-R * (1 - d.doubleValue), 1)];

    SGAddGrid(t, spec, span, leading);     // top band
    SGAddGrid(t, spec, span, trailing);    // bottom band
    SGAddGrid(t, spec, leading, span);     // left band
    SGAddGrid(t, spec, trailing, span);    // right band
    SGAddGrid(t, spec, span, span);        // middle

    CGPoint near = CGPointMake(R, 0), far = CGPointMake(-R, 1);   // (base, scale) of a corner centre on each axis
    SGAddCorner(t, spec, near, near, M_PI, 1.5 * M_PI, rings, angles);
    SGAddCorner(t, spec, far, near, 1.5 * M_PI, 2 * M_PI, rings, angles);
    SGAddCorner(t, spec, far, far, M_PI_2, 0, rings, angles);
    SGAddCorner(t, spec, near, far, M_PI, M_PI_2, rings, angles);
    return t;
}

// The mesh for `size`, from the cached template of its corner radius.
static id SGMakeGlassMesh(CGSize size, CGFloat radius, CGFloat magnification, CGFloat lensScale, BOOL classic, BOOL lateral, CGFloat verticalReach, CGFloat compactAmount) {
    radius = MIN(radius, MIN(size.width, size.height) / 2);
    if (radius <= 0 || size.width < 1 || size.height < 1) return nil;

    static NSCache<NSNumber *, SGMeshTemplate *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 24; });
    NSNumber *key = @(round(radius * 10) * 2 + (classic ? 1 : 0));
    SGMeshTemplate *tmpl = [cache objectForKey:key];
    if (!tmpl) {
        tmpl = SGBuildTemplate(radius, classic);
        [cache setObject:tmpl forKey:key];
    }

    CGFloat W = size.width, H = size.height;
    CGFloat insetU = kInsetPoints / W, insetV = kInsetPoints / H;
    CGFloat usableU = 1 - 2 * insetU, usableV = 1 - 2 * insetV;
    // The rim's shift in points: the measured strength over the band, the whole lens scaled down on a small pane.
    CGFloat shift = (classic ? kClassicShift : kLensStrength * SGEdgeBand(radius) * MIN(1, MIN(W, H) / 2 / kLensSizeRef)) * lensScale;
    CGFloat dU = shift / W, dV = shift / H;
    // A morph uses one classic topology throughout but blends the adaptive
    // compact displacement into the sheet displacement. The settled path
    // passes zero and retains its original calculation.
    CGFloat compactShift = kLensStrength * SGEdgeBand(radius) * MIN(1, MIN(W,H)/2/kLensSizeRef) * lensScale;
    CGFloat ref = MAX(4 * radius, 100);

    NSUInteger vertexCount = tmpl.vertices.length / sizeof(SGTemplateVertex);
    const SGTemplateVertex *templates = tmpl.vertices.bytes;
    SGMeshVertex *vertices = malloc(sizeof(SGMeshVertex) * vertexCount);
    for (NSUInteger i = 0; i < vertexCount; i++) {
        SGTemplateVertex v = templates[i];
        CGFloat u = insetU + (v.baseX + v.scaleX * W) / W * usableU;
        CGFloat w = insetV + (v.baseY + v.scaleY * H) / H * usableV;
        // Magnified about the middle: the point samples nearer the middle, by the magnification, then bends as usual.
        CGFloat su = 0.5 + (u - 0.5) / magnification, sw = 0.5 + (w - 0.5) / magnification;
        // The tab and switch lenses have no upper/lower rim refraction. Keep
        // the middle strongest, but let the side crescents taper out with a
        // small tail instead of ending as flat vertical cuts.
        CGFloat envelope = 1;
        if (lateral) {
            CGFloat y = fabs(2 * w - 1);
            CGFloat body = pow(MAX(0, 1 - y * y), 1.32);
            CGFloat tails = pow(MAX(0, 1 - y / 0.985), 5.0) * 0.18;
            // A tab-bar border can run along the very top/bottom of this
            // enlarged lens. Without a nonzero rim tail, no amount of
            // widening the horizontal mask can bend that border there.
            envelope = MIN(1, body + tails + verticalReach * 0.42);
        }
        CGFloat vertical = lateral ? verticalReach * pow(fabs(2 * u - 1), 2.0) : 1;
        CGFloat du = v.dispX * dU, dv = v.dispY * dV;
        if (compactAmount > 0) {
            CGFloat ax, ay, sdf;
            SGDisplacement(v.baseX + v.scaleX * ref, v.baseY + v.scaleY * ref,
                           ref, ref, radius, SGEdgeBand(radius), NO, &ax, &ay, &sdf);
            du = du * (1-compactAmount) + ax * compactShift/W * compactAmount;
            dv = dv * (1-compactAmount) + ay * compactShift/H * compactAmount;
        }
        CGPoint from = CGPointMake(MAX(0.0, MIN(1.0, su + du * envelope)),
                                   MAX(0.0, MIN(1.0, sw + dv * vertical)));
        vertices[i] = (SGMeshVertex){from, {u, w, v.depth}};
    }
    id transform = SGMakeMeshTransform(vertices, vertexCount, (SGMeshFace *)tmpl.faces.bytes, tmpl.faces.length / sizeof(SGMeshFace));
    free(vertices);
    return transform;
}

static CGFloat SGTabOldCrescentWeight(CGFloat u, CGFloat left, CGFloat right) {
    CGFloat d = u <= 0.5 ? u : 1-u;
    CGFloat guard = u <= 0.5 ? left : right;
    if (d <= 0.09) return guard;
    if (d <= 0.19) return guard*(1-0.45*(d-0.09)/0.10);
    if (d < 0.25) return guard*0.55*(0.25-d)/0.06;
    return 0;
}

static CGPoint SGTabArtworkSample(CGPoint point, CGRect lens, CGSize opticalSize,
                                  CGFloat leftGuard, CGFloat rightGuard, CGFloat amount,
                                  CGFloat gridStep) {
    // The old pane was meshed in its unscaled bounds and then transformed
    // by the lens spring. Undo that transform before evaluating the optics.
    CGFloat W=opticalSize.width, H=opticalSize.height;
    CGFloat sx=lens.size.width/W, sy=lens.size.height/H;
    CGFloat x=(point.x-CGRectGetMinX(lens))/sx;
    CGFloat y=(point.y-CGRectGetMinY(lens))/sy;
    CGFloat sideWeight=SGTabOldCrescentWeight(x/W,leftGuard,rightGuard);
    CGFloat radius=MIN(W,H)/2;
    CGFloat band=SGEdgeBand(radius);
    if (band <= 0 || amount <= 0) return point;
    // Evaluate the original optical profile against the actual capsule,
    // not against independent horizontal/vertical artwork bands. The
    // same contour normal now bends both components around the end caps.
    CGFloat localX=(x-kInsetPoints)/(1-2*kInsetPoints/W);
    CGFloat localY=(y-kInsetPoints)/(1-2*kInsetPoints/H);
    CGFloat nx,ny;
    CGFloat sdf=SGRoundedRectSDF(localX,localY,W,H,radius,&nx,&ny);
    if (sdf <= -band) return point;
    CGFloat exterior=MAX(0,sdf)*MAX(sx,sy);
    if (exterior >= gridStep) return point;
    CGFloat edgeFade=1-MAX(0,MIN(1,exterior/MAX(0.001,gridStep)));
    CGFloat v=fabs(2*y/H-1);
    CGFloat envelope=MIN(1,pow(MAX(0,1-v*v),1.32)+
        0.18*pow(MAX(0,1-v/0.985),5.0));
    CGFloat shift=kLensStrength*band*MIN(1,radius/kLensSizeRef)*0.86;
    CGFloat side=sideWeight*envelope;
    CGFloat railLimit=0.78*(kLensDecay*band/kLensBand)*(1-exp(-kLensBand/kLensDecay));
    CGFloat railWeight=MIN(0.18,railLimit/MAX(0.001,shift));
    CGFloat weight=MAX(side,railWeight*ny*ny)*edgeFade*amount;
    CGFloat distance=shift*SGLensProfile(-sdf,band)*weight;
    // A nonuniform spring scale turns a circular end into an ellipse.
    // Transform its normal by inverse transpose, not by scaling an
    // independent X/Y displacement. Preserve the old horizontal shift
    // at a pure side normal and keep the result in artwork coordinates.
    CGFloat gx=nx/sx, gy=ny/sy;
    CGFloat normal2=gx*gx+gy*gy;
    if (normal2 <= 0) return point;
    // The full artwork texture (not the optical rect) is the sampling
    // domain. The mesh builder clamps that domain; the capsule mask owns
    // visibility. No extra clamping at the rim that would flatten a glyph.
    // Keep the upper/lower excursions of artwork at the rounded ends
    // closer to the centreline. Pure horizontal normals are unaffected,
    // and the straight top/bottom rails retain their existing profile.
    CGFloat corner = MIN(1.0, fabs(nx)*1.5);
    CGFloat verticalGain = 1.0-0.40*corner*corner*(3.0-2.0*corner);
    return CGPointMake(point.x-gx*distance/normal2,
                       point.y-gy*distance/normal2*verticalGain);
}

id SGLegacyTabArtworkMesh(CGSize size, CGRect lens, CGSize opticalSize, CGFloat leftGuard,
                          CGFloat rightGuard, CGFloat amount) {
    if (!SGLegacyGlassAvailable() || size.width < 1 || size.height < 1 ||
        lens.size.width < 1 || lens.size.height < 1 ||
        opticalSize.width < 1 || opticalSize.height < 1) return nil;
    amount = MAX(0, MIN(1, amount));
    leftGuard = MAX(0, MIN(1, leftGuard));
    rightGuard = MAX(0, MIN(1, rightGuard));
    // Concentrate the grid on the moving lens, not the whole tab row.
    // Two cells on either side cover the unchanged artwork. The optical
    // cells are finer than the old 96-wide uniform grid at normal lens
    // widths, with substantially fewer vertices to send to QuartzCore.
    // Discrete mesh keyframes can share topology with different positions.
    enum { cols = 52, rows = 24, guardCols = 2 };
    static SGMeshFace faces[cols*rows];
    static dispatch_once_t topologyOnce;
    dispatch_once(&topologyOnce, ^{
        for (NSUInteger j=0; j<rows; j++) for (NSUInteger i=0; i<cols; i++) {
            uint32_t a=(uint32_t)(j*(cols+1)+i), b=a+1, c=b+cols+1, d=a+cols+1;
            faces[j*cols+i]=(SGMeshFace){{a,b,c,d},{0,0,0,0}};
        }
    });
    SGMeshVertex vertices[(cols+1)*(rows+1)];
    CGFloat gridStep=MAX(size.width/96.0,size.height/28.0);
    CGFloat margin=2*gridStep+2*MAX(lens.size.width/opticalSize.width,
                                     lens.size.height/opticalSize.height);
    CGFloat edge=MIN(0.5,size.width/8);
    CGFloat lo=MAX(edge,MIN(size.width-2*edge,CGRectGetMinX(lens)-margin));
    CGFloat hi=MAX(lo+edge,MIN(size.width-edge,CGRectGetMaxX(lens)+margin));
    CGFloat xs[cols+1];
    for (NSUInteger i=0; i<=cols; i++) {
        if (i<=guardCols) xs[i]=lo*i/guardCols;
        else if (i>=cols-guardCols)
            xs[i]=hi+(size.width-hi)*(i-(cols-guardCols))/guardCols;
        else xs[i]=lo+(hi-lo)*(i-guardCols)/(cols-2*guardCols);
    }
    for (NSUInteger j=0; j<=rows; j++) for (NSUInteger i=0; i<=cols; i++) {
        CGFloat u=xs[i]/size.width, v=(CGFloat)j/rows;
        CGPoint point=CGPointMake(xs[i],v*size.height);
        CGPoint sample=point;
        if (amount>0 && point.x>=CGRectGetMinX(lens)-margin &&
            point.x<=CGRectGetMaxX(lens)+margin &&
            point.y>=CGRectGetMinY(lens)-margin && point.y<=CGRectGetMaxY(lens)+margin)
            sample=SGTabArtworkSample(point,lens,opticalSize,leftGuard,rightGuard,amount,gridStep);
        // Keep the rectangular texture boundary fixed. The parent supplies
        // the independently animated capsule clipping path.
        if (i==0 || i==cols) sample.x=point.x;
        if (j==0 || j==rows) sample.y=point.y;
        vertices[j*(cols+1)+i] = (SGMeshVertex){
            CGPointMake(MAX(0,MIN(1,sample.x/size.width)),MAX(0,MIN(1,sample.y/size.height))),
            {u,v,0}};
    }
    return SGMakeMeshTransform(vertices,(cols+1)*(rows+1),faces,cols*rows);
}


#pragma mark - common directional specular

static NSString *const kSpecularName = @"sg.specular";
static NSString *const kGlareName = @"sg.specular.glare";
static NSString *const kPerimeterName = @"sg.specular.perimeter";
static NSString *const kLongSpecularName = @"sg.specular.long";

static const float kPaneSpecularExposure = 0.56f;

static CALayer *subWithName(CALayer *host, NSString *name) {
    for (CALayer *sub in host.sublayers) if ([sub.name isEqualToString:name]) return sub;
    return nil;
}

// Used by host-backed controls (whose normal pane can be hidden during a
// capsule-to-circle transition) and by other callers that need a rim only.
void SGLegacyGlassSetSpecularHidden(CALayer *host, BOOL hidden) {
    CALayer *rim = subWithName(host, kSpecularName);
    if (rim && rim.hidden != hidden) rim.hidden = hidden;
}

void SGLegacyGlassSpecular(CALayer *host, CGRect bounds, CGFloat radius) {
    if (@available(iOS 26.0, *)) return;
    if (!host || bounds.size.width < 2 || bounds.size.height < 2) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CALayer *rim = subWithName(host, kSpecularName);
    if (!rim) {
        rim = [CALayer layer];
        rim.name = kSpecularName;
        rim.zPosition = 100;
        rim.masksToBounds = YES;
        rim.cornerCurve = kCACornerCurveCircular;
        CAGradientLayer *glare = [CAGradientLayer layer];
        glare.name = kGlareName;
        CAShapeLayer *perimeter = [CAShapeLayer layer];
        perimeter.name = kPerimeterName;
        CAGradientLayer *longSpecular = [CAGradientLayer layer];
        longSpecular.name = kLongSpecularName;
        CAShapeLayer *glareMask = [CAShapeLayer layer];
        CAShapeLayer *specularMask = [CAShapeLayer layer];
        SGLegacyConfigureDirectionalRim(glare, glareMask, perimeter,
                                        longSpecular, specularMask);
        [rim addSublayer:perimeter];
        [rim addSublayer:glare];
        [rim addSublayer:longSpecular];
        [host addSublayer:rim];
    }
    rim.hidden = NO;
    rim.frame = bounds;
    rim.cornerRadius = MAX(0, MIN(radius, MIN(bounds.size.width, bounds.size.height) / 2));
    CAGradientLayer *glare = (CAGradientLayer *)subWithName(rim, kGlareName);
    CAShapeLayer *perimeter = (CAShapeLayer *)subWithName(rim, kPerimeterName);
    CAGradientLayer *longSpecular = (CAGradientLayer *)subWithName(rim, kLongSpecularName);
    if (glare && perimeter && longSpecular) {
        SGLegacyLayoutDirectionalRim((CGRect){CGPointZero, bounds.size}, radius,
                                     glare, (CAShapeLayer *)glare.mask, perimeter,
                                     longSpecular, (CAShapeLayer *)longSpecular.mask);
    }
    [CATransaction commit];
}

// Classic large sheets and small controls share the same light, not a separate
// "classic" gradient: one consistent Legacy glass optical signature.
#pragma mark - SGLegacyGlassView

// A pane resized again this soon after the last time is being resized frame by frame (a bar's stand-in following the
// During this burst the common directional rim tracks the bounds, while the expensive mesh rebuild waits for
// kSettle. Rebuilding the mesh on every frame dropped frames on an iPhone 11.
static const CFTimeInterval kResizeBurst = 0.05, kSettle = 0.1;

@implementation SGLegacyGlassView {
    CALayer *_backdropLayer, *_solidLayer;
    CAGradientLayer *_backdropOuterGuard;
    BOOL _backdropGuardLeft, _backdropGuardRight;
    SGNoActionsDelegate *_backdropDelegate;
    CGSize _meshSize;
    CGFloat _meshRadius;
    CFTimeInterval _lastResize;
    NSArray *_geometryTransitionMeshes;
    NSUInteger _geometryTransitionMeshIndex;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.layer.cornerCurve = kCACornerCurveCircular;
    self.clipsToBounds = YES;

    _blurRadius = 2.0;
    _magnification = 1;
    _lensScale = 1;
    _backdropDelegate = [SGNoActionsDelegate new];
    _backdropLayer = SGMakeBackdropLayer(_backdropDelegate);
    if (_backdropLayer) [self.layer addSublayer:_backdropLayer];
    _solidLayer = [CALayer layer];
    _solidLayer.delegate = _backdropDelegate;
    _solidLayer.backgroundColor = [UIColor colorWithRed:44 / 255.0 green:44 / 255.0 blue:46 / 255.0 alpha:1].CGColor;   // systemGray5, dark
    [self.layer addSublayer:_solidLayer];
    [self readTransparency];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(readTransparency)
                                               name:UIAccessibilityReduceTransparencyStatusDidChangeNotification object:nil];

    _contentView = [[UIView alloc] initWithFrame:self.bounds];
    _contentView.backgroundColor = UIColor.clearColor;
    _contentView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:_contentView];
    return self;
}

// Under Reduce Transparency the pane is a solid plate, as the system makes its own glass. A lens is not: it lies over
// what it shows (the tab bar's bubble, a held thumb, a menu's row), and every lens is clear or draws its own rim.
- (void)readTransparency {
    BOOL solid = UIAccessibilityIsReduceTransparencyEnabled() && !_clear && !_rimless;
    _solidLayer.hidden = !solid;
    _backdropLayer.hidden = solid;
}

- (void)setRimless:(BOOL)rimless {
    if (_rimless == rimless) return;
    _rimless = rimless;
    [self readTransparency];
}

- (void)setCornerRadius:(CGFloat)cornerRadius {
    if (_cornerRadius == cornerRadius) return;
    _cornerRadius = cornerRadius;
    [self setNeedsLayout];
}

- (void)setBlurRadius:(CGFloat)blurRadius {
    if (_blurRadius == blurRadius) return;
    _blurRadius = blurRadius;
    NSArray *filters = SGBackdropFiltersOf(blurRadius, !_clear);
    if (filters.count) _backdropLayer.filters = filters;
}

- (void)setClear:(BOOL)clear {
    if (_clear == clear) return;
    _clear = clear;
    if (clear) _blurRadius = 1.2;
    NSArray *filters = SGBackdropFiltersOf(_blurRadius, !clear);
    _backdropLayer.filters = filters.count ? filters : nil;
    [self readTransparency];
}

- (void)setLateralRefraction:(BOOL)lateralRefraction {
    if (_lateralRefraction == lateralRefraction) return;
    _lateralRefraction = lateralRefraction;
    _meshSize = CGSizeZero;
    [self setNeedsLayout];
}

// Only the outer crescent of a detached compact tab is guarded. The
// refraction fade shares the full tab lens's 22%-wide edge profile but lives
// on the backdrop itself: a mask on self.layer would erase the glass rim and
// its diagonal highlights along with the unwanted background reflection.
- (void)setBackdropOuterEdgeGuardLeft:(BOOL)left right:(BOOL)right {
    if (_backdropGuardLeft == left && _backdropGuardRight == right &&
        (!left && !right ? _backdropLayer.mask != _backdropOuterGuard :
         _backdropLayer.mask == _backdropOuterGuard)) return;
    _backdropGuardLeft = left;
    _backdropGuardRight = right;
    if (!left && !right) {
        if (_backdropLayer.mask == _backdropOuterGuard) _backdropLayer.mask = nil;
        return;
    }
    if (!_backdropOuterGuard) {
        _backdropOuterGuard = [CAGradientLayer layer];
        _backdropOuterGuard.startPoint = CGPointMake(0, 0.5);
        _backdropOuterGuard.endPoint = CGPointMake(1, 0.5);
        _backdropOuterGuard.locations = @[@0, @0.22, @0.78, @1];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _backdropOuterGuard.frame = self.bounds;
    _backdropOuterGuard.colors = @[(id)[UIColor colorWithWhite:1 alpha:left ? 0 : 1].CGColor,
                                  (id)UIColor.whiteColor.CGColor,
                                  (id)UIColor.whiteColor.CGColor,
                                  (id)[UIColor colorWithWhite:1 alpha:right ? 0 : 1].CGColor];
    if (_backdropLayer.mask != _backdropOuterGuard) _backdropLayer.mask = _backdropOuterGuard;
    [CATransaction commit];
}

- (void)setLateralVerticalReach:(CGFloat)lateralVerticalReach {
    lateralVerticalReach = MAX(0, MIN(0.5, lateralVerticalReach));
    if (_lateralVerticalReach == lateralVerticalReach) return;
    _lateralVerticalReach = lateralVerticalReach;
    _meshSize = CGSizeZero;
    [self setNeedsLayout];
}

- (void)setMagnification:(CGFloat)magnification {
    // The tab lens requests 0.92. Other panes request 1 or greater;
    // keep their existing displacement unchanged.
    magnification = MAX(0.92, magnification);
    if (_magnification == magnification) return;
    _magnification = magnification;
    _meshSize = CGSizeZero;   // the mesh is made again on the next pass
    [self setNeedsLayout];
}

- (void)setLensScale:(CGFloat)lensScale {
    lensScale = MAX(0, lensScale);
    if (_lensScale == lensScale) return;
    _lensScale = lensScale;
    _meshSize = CGSizeZero;
    [self setNeedsLayout];
}

- (void)setSharp:(BOOL)sharp {
    if (_sharp == sharp) return;
    _sharp = sharp;
    // A layer made by hand draws at 1x unless told otherwise; the backdrop at the screen's scale keeps what it shows
    // as sharp as the screen, at nine times the pixels on a 3x screen, so only a pane that asks gets it.
    CGFloat scale = sharp ? UIScreen.mainScreen.scale : 1.0;
    _backdropLayer.contentsScale = scale;
    _backdropLayer.rasterizationScale = scale;
}

- (BOOL)classic {
    return MIN(self.bounds.size.width, self.bounds.size.height) >= kClassicMinSide;
}

- (void)setCapsule:(BOOL)capsule {
    if (_capsule == capsule) return;
    _capsule = capsule;
    [self setNeedsLayout];
}

- (void)setGeometryTransitionActive:(BOOL)active {
    if (_geometryTransitionActive == active) return;
    _geometryTransitionActive = active;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(settle) object:nil];
    if (!active) {
        _geometryTransitionMeshes = nil;
        _geometryTransitionMeshIndex = NSNotFound;
        _lastResize = 0;
        _meshSize = CGSizeZero;
        [self setNeedsLayout];
    }
}

- (void)prepareGeometryTransitionSizes:(NSArray<NSValue *> *)sizes
                                 radii:(NSArray<NSNumber *> *)radii
                        compactAmounts:(NSArray<NSNumber *> *)compactAmounts {
    _geometryTransitionMeshes = nil;
    _geometryTransitionMeshIndex = NSNotFound;
    if (!sizes.count || sizes.count != radii.count || sizes.count != compactAmounts.count) return;
    NSMutableArray *meshes = [NSMutableArray arrayWithCapacity:sizes.count];
    for (NSUInteger i = 0; i < sizes.count; i++) {
        CGFloat compact = MAX(0, MIN(1, compactAmounts[i].doubleValue));

        CGFloat gain = self.geometryTransitionLensMultiplier > 0
            ? self.geometryTransitionLensMultiplier : 1;
        CGFloat compactGain = 1 + (0.38 - MAX(0, MIN(1, self.geometryTransitionCompactGainReduction))) * compact;
        id mesh = SGMakeGlassMesh(sizes[i].CGSizeValue, radii[i].doubleValue,
                                  _magnification * (1 + 0.06 * compact), _lensScale * gain * compactGain,
                                  YES, _lateralRefraction, _lateralVerticalReach, compact);
        [meshes addObject:mesh ?: NSNull.null];
    }
    _geometryTransitionMeshes = [meshes copy];
}

- (void)applyGeometryTransitionMeshAtIndex:(NSUInteger)index {
    if (!_geometryTransitionActive || index >= _geometryTransitionMeshes.count ||
        index == _geometryTransitionMeshIndex) return;
    id mesh = _geometryTransitionMeshes[index];
    if (mesh == NSNull.null) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_backdropLayer setValue:mesh forKey:@"meshTransform"];
    [CATransaction commit];
    _geometryTransitionMeshIndex = index;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    _solidLayer.frame = self.bounds;
    if (_backdropLayer.mask == _backdropOuterGuard) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _backdropOuterGuard.frame = self.bounds;
        [CATransaction commit];
    }
    CGFloat radius = _capsule ? MIN(size.width, size.height) / 2 : _cornerRadius;
    // The owner has already laid out the destination mesh. Even on crossing
    // the 100pt classic threshold, keep the live backdrop and moving rim;
    // do not switch lens families or allocate a mesh mid-transition.
    if (_geometryTransitionActive && _meshSize.width >= 1 && _meshSize.height >= 1) {
        [self followSize:size radius:radius];
        return;
    }
    if (CGSizeEqualToSize(size, _meshSize) && radius == _meshRadius) return;
    BOOL classic = self.classic;
    CFTimeInterval now = CACurrentMediaTime();
    BOOL burst = _meshSize.width >= 1 && now - _lastResize < kResizeBurst
                 && classic == (MIN(_meshSize.width, _meshSize.height) >= kClassicMinSide);
    _lastResize = now;
    if (burst) {
        [self followSize:size radius:radius];
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(settle) object:nil];
        [self performSelector:@selector(settle) withObject:nil afterDelay:kSettle inModes:@[NSRunLoopCommonModes]];
        return;
    }
    if (_rimless) {
        for (CALayer *sub in self.layer.sublayers) {
            if ([sub.name isEqualToString:kSpecularName]) sub.hidden = YES;
        }
    } else {
        SGLegacyGlassSpecular(self.layer, self.bounds, radius);
    }
    // Both classic sheets and smaller controls use one exposure. The
    // separately hosted leading compact rim remains at full strength.
    CALayer *paneRim = subWithName(self.layer, kSpecularName);
    if (paneRim && !paneRim.hidden && paneRim.opacity != kPaneSpecularExposure)
        paneRim.opacity = kPaneSpecularExposure;
    _meshSize = size;
    _meshRadius = radius;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.layer.cornerRadius = radius;
    _backdropLayer.frame = self.bounds;
    id mesh = SGMakeGlassMesh(size, radius, _magnification, _lensScale, classic,
                              _lateralRefraction, _lateralVerticalReach, 0);
    // No mesh (a radius of 0): the last one goes rather than staying for a shape it was not made for.
    [_backdropLayer setValue:mesh forKey:@"meshTransform"];
    [CATransaction commit];
}

// During resize bursts, keep the rim path aligned without rebuilding the mesh.
- (void)followSize:(CGSize)size radius:(CGFloat)radius {
    CGRect bounds = self.bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.layer.cornerRadius = radius;
    _backdropLayer.frame = bounds;
    if (_backdropLayer.mask == _backdropOuterGuard) _backdropOuterGuard.frame = bounds;
    for (CALayer *sub in self.layer.sublayers) {
        if (![sub.name isEqualToString:kSpecularName] || sub.hidden) continue;
        sub.frame = bounds;
        sub.cornerRadius = radius;
        CAGradientLayer *glare = (CAGradientLayer *)subWithName(sub, kGlareName);
        CAShapeLayer *perimeter = (CAShapeLayer *)subWithName(sub, kPerimeterName);
        CAGradientLayer *longSpecular = (CAGradientLayer *)subWithName(sub, kLongSpecularName);
        if (glare && perimeter && longSpecular)
            SGLegacyLayoutDirectionalRim((CGRect){CGPointZero, bounds.size}, radius,
                                         glare, (CAShapeLayer *)glare.mask, perimeter,
                                         longSpecular, (CAShapeLayer *)longSpecular.mask);
    }
    [CATransaction commit];
}

// The size has stood still: the mesh and the light made for it.
- (void)settle {
    _lastResize = 0;
    _meshSize = CGSizeZero;
    [self setNeedsLayout];
}

@end
