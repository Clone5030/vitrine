#import <Metal/Metal.h>
#import <CoreGraphics/CoreGraphics.h>
#import <simd/simd.h>

// Contract 1, buffer(1) at both stages. All geometry is in points, time in seconds.
typedef struct {
    simd_float4 rect;
    simd_float2 size;
    float scale, fade;
    simd_float4 texRect;
    float texelsPerPoint, em, index, kind, distance, state, singing, opacity;
    float start, end, duration, now, progress, sungEnd, seed, side, align, blur;
    float wordCount, rowCount, activeWord, lineTiming, parts, pad;
    simd_float2 velocity;
    float nextStart, prevEnd;
} SGPortLineRecord;
_Static_assert(sizeof(SGPortLineRecord) == 160, "Unexpected Metal line layout");

@interface SGPortWord : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic) CGRect bounds;
@property (nonatomic) float start, end; // relative to the line
@property (nonatomic) NSUInteger flags;
@end

// Immutable textures shared over the lifetime of a visible line, separate from the
// small record updated as it moves. Build on a worker from a snapshot of the words.
@interface SGPortLine : NSObject
@property (nonatomic) SGPortLineRecord record;
@property (nonatomic, readonly) id<MTLTexture> glyphs, words, data;
- (instancetype)initWithDevice:(id<MTLDevice>)device words:(NSArray<SGPortWord *> *)words
                          size:(CGSize)size em:(CGFloat)em scale:(CGFloat)scale manifest:(NSDictionary *)manifest;
- (void)updateAt:(float)time;
@end
