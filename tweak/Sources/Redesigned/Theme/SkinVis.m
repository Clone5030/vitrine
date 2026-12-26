#import "SkinVis.h"
#import "Core/SGCore.h"
#import "Redesigned/Player/Player.h"
#import "Redesigned/Player/SGRSpectrum.h"
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <QuartzCore/QuartzCore.h>
#import <simd/simd.h>

// A band's level is shown from kRange dB under the loudest of late, which falls kPeakFall dB a second and never under
// kPeakFloor, with the highs raised kTilt dB a band so they move too.
static const float kTilt = 1.1f, kRange = 32, kPeakFall = 6, kPeakFloor = -42;

// What one frame is drawn from. Made on the main thread, read on the drawing queue.
typedef struct {
    float bands[SGRSpectrumBands], caps[SGRSpectrumBands], wave[SGRSpectrumWave];
    float kick, time;
} SGRSound;

static float sample(const float *values, int count, float share) {
    float at = share * (count - 1);
    int low = (int)at;
    low = MAX(0, MIN(count - 1, low));
    int high = MIN(count - 1, low + 1);
    return values[low] + (values[high] - values[low]) * (at - low);
}

#pragma mark - shapes

// A frame is a list of triangles the GPU fills: flat, a line with softened edges, a round glow, or the last frame again.
enum { kFlat, kLine, kGlow, kEcho };

typedef struct {
    simd_float2 at, uv;          // uv: a line's distance from its middle, a glow's place in its circle, the echo's texel
    simd_float4 color, outer;    // not premultiplied; outer: a glow's rim
    simd_float2 more;            // x: the kind; y: a line's half width, a glow's edge
} SGRCorner;

static const char *const kShaders =
    "#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "struct Corner { float2 at, uv; float4 color, outer; float2 more; };\n"
    "struct Out { float4 at [[position]]; float2 uv, more; float4 color, outer; };\n"
    "vertex Out corner(uint i [[vertex_id]], const device Corner *corners [[buffer(0)]], constant float2 &size [[buffer(1)]]) {\n"
    "    Corner c = corners[i];\n"
    "    Out o;\n"
    "    o.at = float4(c.at.x / size.x * 2 - 1, 1 - c.at.y / size.y * 2, 0, 1);\n"
    "    o.uv = c.uv; o.more = c.more; o.color = c.color; o.outer = c.outer;\n"
    "    return o;\n"
    "}\n"
    "fragment float4 fill(Out in [[stage_in]], texture2d<float> last [[texture(0)]]) {\n"
    "    int kind = int(in.more.x + 0.5);\n"
    "    if (kind == 3) {\n"
    "        constexpr sampler smooth(filter::linear, address::clamp_to_edge);\n"
    "        return last.sample(smooth, in.uv) * in.color.a;\n"
    "    }\n"
    "    float4 c = in.color;\n"
    "    if (kind == 1) c.a *= saturate(in.more.y + 0.5 - abs(in.uv.x));\n"
    "    if (kind == 2) {\n"
    "        float t = length(in.uv);\n"
    "        if (t > in.more.y) discard_fragment();\n"
    "        c = mix(in.color, in.outer, min(t, 1.0));\n"
    "    }\n"
    "    return float4(c.rgb * c.a, c.a);\n"
    "}\n";

static simd_float4 rgba(uint32_t rgb, float alpha) {
    return simd_make_float4(((rgb >> 16) & 0xff) / 255.0f, ((rgb >> 8) & 0xff) / 255.0f, (rgb & 0xff) / 255.0f, alpha);
}

static simd_float4 hue(float degrees, float saturation, float brightness, float alpha) {
    CGFloat r = 0, g = 0, b = 0;
    [[UIColor colorWithHue:fmod(degrees + 360, 360) / 360 saturation:saturation brightness:brightness alpha:1] getRed:&r green:&g blue:&b alpha:NULL];
    return simd_make_float4(r, g, b, alpha);
}

static void corner(NSMutableData *shapes, float x, float y, float u, float v, simd_float4 color, simd_float4 outer, int kind, float more) {
    SGRCorner c = {simd_make_float2(x, y), simd_make_float2(u, v), color, outer, simd_make_float2(kind, more)};
    [shapes appendBytes:&c length:sizeof c];
}

// Corners in the order top left, top right, bottom left, bottom right, as two triangles.
static void quad(NSMutableData *shapes, const simd_float2 at[4], const simd_float2 uv[4], const simd_float4 color[4], simd_float4 outer, int kind, float more) {
    static const int order[6] = {0, 1, 2, 1, 3, 2};
    for (int i = 0; i < 6; i++) {
        int k = order[i];
        corner(shapes, at[k].x, at[k].y, uv[k].x, uv[k].y, color[k], outer, kind, more);
    }
}

// A box shaded from its top color to its bottom one.
static void box(NSMutableData *shapes, float x, float y, float w, float h, simd_float4 top, simd_float4 bottom) {
    simd_float2 at[4] = {{x, y}, {x + w, y}, {x, y + h}, {x + w, y + h}}, uv[4] = {0};
    simd_float4 color[4] = {top, top, bottom, bottom};
    quad(shapes, at, uv, color, top, kFlat, 0);
}

static void flat(NSMutableData *shapes, float x, float y, float w, float h, simd_float4 color) {
    box(shapes, x, y, w, h, color, color);
}

// A glow about `middle`, `inner` there and `outer` from `reach` on, cut off at `radius`, `squash` of its height.
static void glow(NSMutableData *shapes, simd_float2 middle, float radius, float reach, float squash, simd_float4 inner, simd_float4 outer) {
    float edge = radius / reach;
    simd_float2 at[4], uv[4];
    for (int i = 0; i < 4; i++) {
        simd_float2 side = {i & 1 ? 1 : -1, i & 2 ? 1 : -1};
        at[i] = middle + side * simd_make_float2(radius, radius * squash);
        uv[i] = side * edge;
    }
    simd_float4 color[4] = {inner, inner, inner, inner};
    quad(shapes, at, uv, color, outer, kGlow, edge);
}

// A stroked path as one strip, its joins mitred, so that no part of it is painted twice.
static void line(NSMutableData *shapes, const simd_float2 *points, int count, BOOL closed, float width, simd_float4 color) {
    if (count < 2) return;
    float half = width / 2, out = half + 1;
    simd_float2 before[2] = {0}, first[2] = {0};
    for (int i = 0; i < count; i++) {
        simd_float2 here = points[i];
        simd_float2 from = i > 0 ? points[i - 1] : closed ? points[count - 1] : here * 2 - points[1];
        simd_float2 to = i < count - 1 ? points[i + 1] : closed ? points[0] : here * 2 - points[i - 1];
        simd_float2 in = here - from, onward = to - here;
        in = simd_length(in) > 0.001f ? simd_normalize(in) : simd_make_float2(1, 0);
        onward = simd_length(onward) > 0.001f ? simd_normalize(onward) : in;
        simd_float2 along = in + onward;
        along = simd_length(along) > 0.001f ? simd_normalize(along) : in;
        simd_float2 across = {-along.y, along.x}, square = {-in.y, in.x};
        simd_float2 reach = across * (out / fmaxf(fabsf(simd_dot(across, square)), 0.12f));
        simd_float2 pair[2] = {here + reach, here - reach};
        if (i) {
            simd_float2 at[4] = {before[0], pair[0], before[1], pair[1]}, uv[4] = {{out, 0}, {out, 0}, {-out, 0}, {-out, 0}};
            simd_float4 colors[4] = {color, color, color, color};
            quad(shapes, at, uv, colors, color, kLine, half);
        } else {
            first[0] = pair[0];
            first[1] = pair[1];
        }
        before[0] = pair[0];
        before[1] = pair[1];
    }
    if (closed) {
        simd_float2 at[4] = {before[0], first[0], before[1], first[1]}, uv[4] = {{out, 0}, {out, 0}, {-out, 0}, {-out, 0}};
        simd_float4 colors[4] = {color, color, color, color};
        quad(shapes, at, uv, colors, color, kLine, half);
    }
}

// The last frame again, grown by `grow` and turned by `turn` about `about`, then moved down by `fall`.
static void echo(NSMutableData *shapes, CGSize size, simd_float2 about, float grow, float turn, float fall, float alpha) {
    float c = cosf(turn) * grow, s = sinf(turn) * grow;
    simd_float2 at[4], uv[4];
    for (int i = 0; i < 4; i++) {
        uv[i] = simd_make_float2(i & 1 ? 1 : 0, i & 2 ? 1 : 0);
        simd_float2 p = uv[i] * simd_make_float2(size.width, size.height) - about;
        at[i] = about + simd_make_float2(c * p.x - s * p.y, s * p.x + c * p.y + fall);
    }
    simd_float4 color = {1, 1, 1, alpha}, colors[4] = {color, color, color, color};
    quad(shapes, at, uv, colors, color, kEcho, 0);
}

#pragma mark - the visualizations

// What a frame is made of: the color it starts from, the echo of the last one, and the shapes over that, which either
// add their light to what is under them or cover it.
typedef struct {
    simd_float4 ground;
    BOOL light;
} SGRFrame;

static void drawAnalyzer(NSMutableData *shapes, const SGRSound *sound, CGSize size) {
    const int bars = 19, segments = 16;
    float wide = size.width / bars, high = size.height / segments;
    for (int i = 0; i < bars; i++) {
        float level = sample(sound->bands, SGRSpectrumBands, (float)i / (bars - 1)), cap = sample(sound->caps, SGRSpectrumBands, (float)i / (bars - 1));
        int lit = (int)lroundf(level * segments);
        for (int k = 0; k < lit; k++) {
            float up = (float)k / (segments - 1);
            uint32_t color = up > 0.82f ? 0xef3b17 : up > 0.66f ? 0xe88a10 : up > 0.45f ? 0xd6d21a : up > 0.2f ? 0x4cc417 : 0x2a9410;
            flat(shapes, i * wide, size.height - (k + 1) * high, wide * 0.8f, high * 0.8f, rgba(color, 1));
        }
        flat(shapes, i * wide, size.height - MAX(1, lroundf(cap * segments)) * high - 1, wide * 0.8f, high * 0.4f, rgba(0xb8b8c0, 1));
    }
}

static void drawScope(NSMutableData *shapes, const SGRSound *sound, CGSize size) {
    float dot = size.width / 60;
    for (float x = 0; x < size.width; x += dot * 2.6f) flat(shapes, x, size.height / 2, dot * 0.7f, dot * 0.7f, rgba(0x123018, 1));
    for (float x = 0; x < size.width; x += dot) {
        float v = sample(sound->wave, SGRSpectrumWave, x / size.width);
        float y = MIN(size.height - dot, MAX(0, size.height / 2 - v * size.height * 0.45));
        flat(shapes, x, y, dot, dot, rgba(fabsf(v) > 0.7f ? 0xf4f4f4 : fabsf(v) > 0.4f ? 0xb9f2b9 : 0x3fe03f, 1));
    }
}

static void drawBars(NSMutableData *shapes, const SGRSound *sound, CGSize size) {
    const int bars = 30;
    float unit = size.width / 330, wide = (size.width - 20 * unit) / bars, room = size.height - 40 * unit, base = size.height - 12 * unit;
    for (int i = 0; i < bars; i++) {
        float level = sample(sound->bands, SGRSpectrumBands, (float)i / (bars - 1)), cap = sample(sound->caps, SGRSpectrumBands, (float)i / (bars - 1));
        float x = 10 * unit + i * wide, tall = level * room;
        if (tall > 1) {
            simd_float4 top = rgba(0xd8fff0, 1), middle = rgba(0x33e0a8, 1), foot = rgba(0x0b3f8a, 1);
            box(shapes, x, base - tall, wide * 0.78f, tall * 0.25f, top, middle);
            box(shapes, x, base - tall * 0.75f, wide * 0.78f, tall * 0.75f, middle, foot);
        }
        flat(shapes, x, base - 4 * unit - cap * room, wide * 0.78f, 3 * unit, rgba(0xbfe4ff, 1));
    }
}

static void drawWaves(NSMutableData *shapes, const SGRSound *sound, CGSize size) {
    float unit = size.width / 330, w = size.width, h = size.height;
    simd_float2 middle = {w / 2, h / 2};
    glow(shapes, middle, MAX(w, h), w * 0.7f, 1, rgba(0x1450aa, 0.25f + sound->kick * 0.25f), rgba(0, 0));
    static const uint32_t colors[] = {0x1b3fd0, 0x1673e6, 0x19b4e8, 0x5ff2e0, 0xffffff};
    simd_float2 points[512];
    for (int k = 0; k < 5; k++) {
        for (int side = -1; side <= 1; side += 2) {
            int count = 0;
            for (float x = 0; x <= w && count < 512; x += 4) {
                float u = x / w, v = sample(sound->wave, SGRSpectrumWave, fmodf(u + k * 0.035f, 1));
                points[count++] = simd_make_float2(x, h / 2 + side * ((4 - k) * 9 * unit + v * h * (0.14f + k * 0.03f) * sinf(u * (float)M_PI)));
            }
            line(shapes, points, count, NO, (k == 4 ? 1.4f : 2.4f) * unit, rgba(colors[k], 0.35f + k * 0.13f));
        }
    }
}

// A closed ring about the middle of the waveform's shape, of `count` points (at most 180).
static void ring(NSMutableData *shapes, const SGRSound *sound, simd_float2 middle, float radius, float swing, float wide, float ripple, float turn, int count, float width, simd_float4 color) {
    simd_float2 points[180];
    count = MIN(count, 180);
    for (int i = 0; i < count; i++) {
        float u = (float)i / count, angle = u * 2 * (float)M_PI + turn;
        float r = radius + sample(sound->wave, SGRSpectrumWave, u) * swing + ripple * sinf(angle * 5 + sound->time * 2);
        points[i] = middle + simd_make_float2(cosf(angle) * r * wide, sinf(angle) * r);
    }
    line(shapes, points, count, YES, width, color);
}

static SGRFrame drawVortex(NSMutableData *past, NSMutableData *shapes, const SGRSound *sound, CGSize size) {
    simd_float2 middle = {size.width / 2, size.height / 2};
    float unit = size.width / 340;
    echo(past, size, middle, 1.05f, 0.045f, 0, 0.93f);
    ring(shapes, sound, middle, (52 + sound->kick * 30) * unit, 40 * unit, 1, 12 * unit, sound->time * 0.7f, 180, 3 * unit,
         hue(sound->time * 55, 0.95f, 0.9f, 1));
    return (SGRFrame){rgba(0, 1), YES};
}

static SGRFrame drawWater(NSMutableData *past, NSMutableData *shapes, const SGRSound *sound, CGSize size) {
    simd_float2 middle = {size.width / 2, size.height / 2};
    float unit = size.width / 340, tint = 222 + 34 * sinf(sound->time * 0.25f);
    echo(past, size, middle, 1.075f, 0, 0, 0.9f);
    ring(shapes, sound, middle, (24 + sound->kick * 34) * unit, 18 * unit, 1.5f, 0, 0, 90, 6 * unit, hue(tint, 0.9f, 1, 0.45f));
    ring(shapes, sound, middle, (74 + sound->kick * 20) * unit, 22 * unit, 1.4f, 6 * unit, -sound->time, 90, 4 * unit, hue(tint + 18, 1, 0.96f, 0.28f));
    float bloom = (34 + sound->kick * 36) * unit;
    glow(shapes, middle, bloom, bloom, 1, hue(tint, 0.15f, 1, 0.5f), hue(tint, 1, 1, 0));
    // The streak of light across it.
    glow(shapes, middle, size.width * 0.55f, size.width * 0.55f, 0.06f + sound->kick * 0.04f, hue(tint, 0.3f, 1, 0.55f), hue(tint, 0.8f, 1, 0));
    return (SGRFrame){hue(tint, 1, 0.34f, 1), YES};
}

static SGRFrame drawBurst(NSMutableData *past, NSMutableData *shapes, const SGRSound *sound, CGSize size) {
    float unit = size.width / 340;
    echo(past, size, simd_make_float2(size.width / 2, size.height * 0.36f), 1.035f, 0, 4 * unit, 0.9f);
    simd_float2 middle = {size.width / 2, size.height * 0.4f};
    float scales[2] = {1, 0.62f}, widths[2] = {2, 2.5f}, turns[2] = {2, -3};
    simd_float4 colors[2] = {hue(272 + 22 * sinf(sound->time * 0.7f), 0.9f, 0.98f, 0.4f), hue(38 + 20 * sinf(sound->time * 0.9f), 0.9f, 0.98f, 0.45f)};
    for (int crown = 0; crown < 2; crown++) {
        simd_float2 points[36];
        for (int i = 0; i < 36; i++) {
            float u = i / 36.0f, angle = u * 2 * (float)M_PI - (float)M_PI_2, side = 1 - fabsf(u * 2 - 1);
            float level = sample(sound->bands, SGRSpectrumBands, side * 0.8f) * (0.7f + 0.3f * sinf(side * 17 + sound->time * turns[crown]));
            float r = scales[crown] * 1.3f * (i % 2 ? 24 : 34 + 74 * level) * unit;
            points[i] = middle + simd_make_float2(cosf(angle) * r, sinf(angle) * r * 0.82f);
        }
        line(shapes, points, 36, YES, widths[crown] * unit, colors[crown]);
    }
    return (SGRFrame){rgba(0, 1), YES};
}

static SGRFrame shape(SGRVisKind kind, NSMutableData *past, NSMutableData *shapes, const SGRSound *sound, CGSize size) {
    switch (kind) {
        case SGRVisAnalyzer: drawAnalyzer(shapes, sound, size); break;
        case SGRVisScope: drawScope(shapes, sound, size); break;
        case SGRVisBars: drawBars(shapes, sound, size); break;
        case SGRVisWaves: drawWaves(shapes, sound, size); return (SGRFrame){rgba(0, 0), YES};
        case SGRVisVortex: return drawVortex(past, shapes, sound, size);
        case SGRVisWater: return drawWater(past, shapes, sound, size);
        case SGRVisBurst: return drawBurst(past, shapes, sound, size);
    }
    return (SGRFrame){rgba(0, 0), NO};
}

#pragma mark - the GPU

static id<MTLDevice> device(void) {
    static id<MTLDevice> made;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ made = MTLCreateSystemDefaultDevice(); });
    return made;
}

static id<MTLCommandQueue> sg_commands;
static id<MTLRenderPipelineState> sg_cover, sg_light;

static id<MTLRenderPipelineState> pipeline(id<MTLLibrary> library, BOOL light) {
    MTLRenderPipelineDescriptor *made = [MTLRenderPipelineDescriptor new];
    made.vertexFunction = [library newFunctionWithName:@"corner"];
    made.fragmentFunction = [library newFunctionWithName:@"fill"];
    MTLRenderPipelineColorAttachmentDescriptor *color = made.colorAttachments[0];
    color.pixelFormat = MTLPixelFormatBGRA8Unorm;
    color.blendingEnabled = YES;   // premultiplied: added to what is there, or over it
    color.sourceRGBBlendFactor = color.sourceAlphaBlendFactor = MTLBlendFactorOne;
    color.destinationRGBBlendFactor = color.destinationAlphaBlendFactor = light ? MTLBlendFactorOne : MTLBlendFactorOneMinusSourceAlpha;
    NSError *error = nil;
    id<MTLRenderPipelineState> state = [device() newRenderPipelineStateWithDescriptor:made error:&error];
    if (!state) SGLog(@"redesign player style: no visualization pipeline (%@)", SGErrorCode(error));
    return state;
}

// Compiles the shaders, once, on the drawing queue.
static BOOL ready(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSError *error = nil;
        id<MTLLibrary> library = [device() newLibraryWithSource:@(kShaders) options:nil error:&error];
        if (!library) {
            SGLog(@"redesign player style: the visualization shaders did not compile (%@)", SGErrorCode(error));
            return;
        }
        sg_commands = [device() newCommandQueue];
        sg_cover = pipeline(library, NO);
        sg_light = pipeline(library, YES);
    });
    return sg_commands && sg_cover && sg_light;
}

static void draw(id<MTLRenderCommandEncoder> encoder, NSData *shapes, id<MTLRenderPipelineState> state) {
    if (!shapes.length) return;
    id<MTLBuffer> buffer = [device() newBufferWithBytes:shapes.bytes length:shapes.length options:MTLResourceStorageModeShared];
    [encoder setRenderPipelineState:state];
    [encoder setVertexBuffer:buffer offset:0 atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:shapes.length / sizeof(SGRCorner)];
}

// The two pictures frames are drawn into in turn, so each can echo the one before. Used on the drawing queue only.
@interface SGRVisCanvas : NSObject
- (instancetype)initWithSize:(CGSize)size;
- (void)draw:(SGRVisKind)kind sound:(SGRSound)sound frames:(int)frames into:(CAMetalLayer *)layer done:(void (^)(void))done;
@end

@implementation SGRVisCanvas {
    CGSize _size;
    id<MTLTexture> _picture, _last;
    BOOL _drawn;
}

- (instancetype)initWithSize:(CGSize)size {
    if ((self = [super init])) _size = size;
    return self;
}

- (id<MTLTexture>)texture {
    MTLTextureDescriptor *made = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                    width:_size.width height:_size.height mipmapped:NO];
    made.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    made.storageMode = MTLStorageModePrivate;
    return [device() newTextureWithDescriptor:made];
}

- (void)draw:(SGRVisKind)kind sound:(SGRSound)sound frames:(int)frames into:(CAMetalLayer *)layer done:(void (^)(void))done {
    if (!ready()) { done(); return; }
    if (!_picture) {
        _picture = [self texture];
        _last = [self texture];
    }
    id<MTLCommandBuffer> commands = [sg_commands commandBuffer];
    for (int i = 0; i < frames; i++) {
        sound.time += i ? 1.0f / 30 : 0;
        NSMutableData *past = [NSMutableData data], *shapes = [NSMutableData data];
        SGRFrame made = shape(kind, past, shapes, &sound, _size);
        id<MTLTexture> into = _last;
        _last = _picture;
        _picture = into;
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = _picture;
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        simd_float4 ground = made.ground;
        pass.colorAttachments[0].clearColor = MTLClearColorMake(ground.x * ground.w, ground.y * ground.w, ground.z * ground.w, ground.w);
        id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
        simd_float2 size = {_size.width, _size.height};
        [encoder setVertexBytes:&size length:sizeof size atIndex:1];
        [encoder setFragmentTexture:_last atIndex:0];
        if (_drawn) draw(encoder, past, sg_cover);
        draw(encoder, shapes, made.light ? sg_light : sg_cover);
        [encoder endEncoding];
        _drawn = YES;
    }
    id<CAMetalDrawable> drawable = [layer nextDrawable];
    // The layer may have been given another size since this was asked for; the frame for that one is on its way.
    if (drawable && drawable.texture.width == _picture.width && drawable.texture.height == _picture.height) {
        id<MTLBlitCommandEncoder> copy = [commands blitCommandEncoder];
        [copy copyFromTexture:_picture toTexture:drawable.texture];
        [copy endEncoding];
        [commands presentDrawable:drawable];
    }
    [commands addCompletedHandler:^(id<MTLCommandBuffer> buffer) { done(); }];
    [commands commit];
}

@end

// The display link's target, which it keeps, so that the view is not kept by it.
@interface SGRVisTick : NSObject
@property (nonatomic, weak) SGRSkinVis *view;
@end

// With no sound to draw the link only looks for some.
#define kFrames CAFrameRateRangeMake(20, 30, 30)
#define kIdleFrames CAFrameRateRangeMake(2, 4, 4)
static const CFTimeInterval kIdleAfter = 2;

@interface SGRSkinVis ()
- (void)tick:(CADisplayLink *)link;
@end

@implementation SGRVisTick
- (void)tick:(CADisplayLink *)link { [self.view tick:link]; }
@end

@implementation SGRSkinVis {
    CADisplayLink *_link;
    SGRSound _sound;
    float _peak, _wavePeak, _low, _fall[SGRSpectrumBands];
    CFTimeInterval _last;
    uint64_t _generation;
    CFTimeInterval _fresh;
    SGRVisCanvas *_canvas;
    BOOL _drawing, _idle;
    CGSize _sized;
}

static dispatch_queue_t drawingQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.vitrine.player.visualization", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    });
    return queue;
}

+ (Class)layerClass { return CAMetalLayer.class; }

- (instancetype)initWithFrame:(CGRect)rect {
    if (!(self = [super initWithFrame:rect])) return nil;
    self.userInteractionEnabled = NO;
    self.clipsToBounds = YES;
    _peak = kPeakFloor;
    _wavePeak = 0.05f;
    CAMetalLayer *layer = (CAMetalLayer *)self.layer;
    layer.device = device();
    layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    layer.framebufferOnly = NO;   // a frame is copied into it
    layer.opaque = NO;
    layer.maximumDrawableCount = 2;
    return self;
}

- (void)dealloc {
    if (_link) SGRPlayerSoundWanted(NO);
    [_link invalidate];
}

- (void)setMoving:(BOOL)moving {
    if (_moving == moving) return;
    _moving = moving;
    if (moving) {
        SGRPlayerSoundWanted(YES);
        SGRVisTick *tick = [SGRVisTick new];
        tick.view = self;
        // repeats: the visualization moves with the sound; ends when the style stops moving (-setMoving:NO)
        _link = [CADisplayLink displayLinkWithTarget:tick selector:@selector(tick:)];
        _link.preferredFrameRateRange = kFrames;
        _last = 0;
        _idle = NO;
        [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    } else if (_link) {
        [_link invalidate];
        _link = nil;
        SGRPlayerSoundWanted(NO);
    }
}

- (void)setKind:(SGRVisKind)kind {
    if (_kind == kind) return;
    _kind = kind;
    [self restart];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (CGSizeEqualToSize(_sized, self.bounds.size)) return;
    _sized = self.bounds.size;
    [self restart];
}

// Another kind or size starts from nothing, with a still frame for a song that is paused.
- (void)restart {
    _canvas = nil;
    _drawing = NO;
    [self render:24];
}

// The size a frame is drawn at. The soft ones are drawn small and scaled up; lines and bars at the screen's sharpness.
- (CGSize)pictureSize {
    CGSize size = self.bounds.size;
    if (size.width <= 0 || size.height <= 0) return CGSizeZero;
    BOOL soft = _kind == SGRVisVortex || _kind == SGRVisWater || _kind == SGRVisBurst;
    CGFloat width = _kind == SGRVisWater ? 220 : soft ? 340 : size.width * MIN(2, self.traitCollection.displayScale);
    return CGSizeMake(round(width), round(width * size.height / size.width));
}

// `warm` frames in one go, each on the one before, for a picture that already has its trails.
- (void)render:(int)warm {
    CGSize size = [self pictureSize];
    // iOS turns away GPU work from the background.
    if (size.width < 1 || size.height < 1 || _drawing || UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
    _drawing = YES;
    CAMetalLayer *layer = (CAMetalLayer *)self.layer;
    layer.drawableSize = size;
    if (!_canvas) _canvas = [[SGRVisCanvas alloc] initWithSize:size];
    SGRVisCanvas *canvas = _canvas;
    SGRSound sound = _sound;
    SGRVisKind kind = _kind;
    __weak SGRSkinVis *weakSelf = self;
    dispatch_async(drawingQueue(), ^{
        [canvas draw:kind sound:sound frames:MAX(1, warm) into:layer done:^{
            dispatch_async(dispatch_get_main_queue(), ^{
                SGRSkinVis *view = weakSelf;
                if (view && view->_canvas == canvas) view->_drawing = NO;
            });
        }];
    });
}

- (void)tick:(CADisplayLink *)link {
    CFTimeInterval now = link.timestamp;
    float dt = _last ? (float)MIN(now - _last, 0.1) : 1.0f / 30;
    _last = now;
    float levels[SGRSpectrumBands], wave[SGRSpectrumWave];
    uint64_t generation = SGRSpectrumRead(levels);
    if (generation != _generation) {
        _generation = generation;
        _fresh = now;
    }
    // No sound of this phone's: paused, or playing on another device.
    BOOL silent = now - _fresh > 0.3;
    SGRSpectrumReadWave(wave);
    float loudest = kPeakFloor, high = 0.05f;
    for (int i = 0; i < SGRSpectrumBands; i++) {
        levels[i] += kTilt * i;
        loudest = fmaxf(loudest, levels[i]);
    }
    for (int i = 0; i < SGRSpectrumWave; i++) high = fmaxf(high, fabsf(wave[i]));
    if (!silent) _peak = fmaxf(fmaxf(loudest, _peak - kPeakFall * dt), kPeakFloor);
    _wavePeak = fmaxf(high, _wavePeak * (1 - 0.6f * dt));
    float low = 0;
    for (int i = 0; i < SGRSpectrumBands; i++) {
        float to = silent ? 0 : fminf(1, fmaxf(0, (levels[i] - (_peak - kRange)) / kRange));
        float *level = &_sound.bands[i];
        *level += (to - *level) * fminf(1, dt * (to > *level ? 30 : 9));
        if (*level >= _sound.caps[i]) {
            _sound.caps[i] = *level;
            _fall[i] = 0;
        } else {
            _fall[i] += dt * 1.1f;
            _sound.caps[i] = fmaxf(*level, _sound.caps[i] - _fall[i] * dt);
        }
        if (i < 4) low += to / 4;
    }
    for (int i = 0; i < SGRSpectrumWave; i++) _sound.wave[i] = silent ? _sound.wave[i] * 0.85f : wave[i] / _wavePeak * 0.9f;
    // The kick is what the lows rise by over their own average.
    _sound.kick = fmaxf(fminf(1, fmaxf(0, (low - _low) * 3.5f)), _sound.kick * (1 - 6 * dt));
    _low += (low - _low) * fminf(1, dt * 4);
    _sound.time += dt;
    // Every bar and cap is down by then, and the frame on screen is the last until sound comes back.
    BOOL idle = now - _fresh > kIdleAfter;
    if (idle != _idle) {
        _idle = idle;
        link.preferredFrameRateRange = idle ? kIdleFrames : kFrames;
    }
    if (!idle) [self render:1];
}
@end
