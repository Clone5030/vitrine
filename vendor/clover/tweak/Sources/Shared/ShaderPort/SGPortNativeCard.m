#import "SGPortNativeCard.h"

@implementation SGPortNativeCard {
    SGPortCardDrawing *_drawing;
}

- (instancetype)initWithStyle:(NSDictionary *)style cover:(UIImage *)cover
                        title:(NSString *)title artist:(NSString *)artist album:(NSString *)album {
    if ((self = [super init])) {
        _cover = cover;
        NSURL *fonts = [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"ChromaShaders/Fonts" isDirectory:YES];
        _drawing = [[SGPortCardDrawing alloc] initWithStyleID:style[@"id"] cover:^CGImageRef{
            // Most covers already have upright CGImage backing. Normalize
            // other orientations once on the worker, only when requested.
            UIImage *upright = cover;
            if (cover && (cover.imageOrientation != UIImageOrientationUp || !cover.CGImage) &&
                cover.size.width > 0 && cover.size.height > 0) {
                CGFloat factor = MIN(1,640/MAX(cover.size.width,cover.size.height));
                CGSize size = CGSizeMake(MAX(1,round(cover.size.width*factor)),MAX(1,round(cover.size.height*factor)));
                UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
                format.scale = 1;
                format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
                UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
                upright = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
                    [cover drawInRect:(CGRect){CGPointZero,size}];
                }];
            }
            return upright.CGImage ? CGImageRetain(upright.CGImage) : NULL;
        } title:title artist:artist album:album fontsURL:fonts];
    }
    return self;
}

- (BOOL)coverOnly { return _drawing.coverOnly; }

- (SGPortCardImageRequest)requestForIdentifier:(NSString *)identifier cue:(SGPortCardCueText *)cue {
    __weak SGPortCardDrawing *weak = _drawing;
    return ^(BOOL (^current)(void), void (^reply)(UIImage *)) {
        SGPortCardDrawing *drawing = weak;
        if (!drawing) { reply(nil); return; }
        [drawing requestCue:cue identifier:identifier current:current reply:^(CGImageRef image) {
            reply(image ? [UIImage imageWithCGImage:image] : nil);
        }];
    };
}
@end
