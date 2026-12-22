#import "SGLyricsClipPicture.h"
#import "Core/SGLanguage.h"
#import "Shared/LockScreenLyrics/SGLyricsClip.h"

// The stand-in cover: a sunset of our own.
static UIImage *standInCover(void) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
    format.scale = 1;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(256, 256) format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor colorWithRed:0.16 green:0.12 blue:0.4 alpha:1] setFill];
        [context fillRect:CGRectMake(0, 0, 256, 256)];
        [[UIColor colorWithRed:0.95 green:0.42 blue:0.3 alpha:1] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(48, 64, 160, 160)] fill];
        [[UIColor colorWithRed:0.55 green:0.16 blue:0.38 alpha:1] setFill];
        [context fillRect:CGRectMake(0, 176, 256, 80)];
    }];
}

UIImage *SGLyricsClipPicture(NSInteger style, CGSize size) {
    CGSize clip = SGLyricsClipSize(384);
    CGImageRef backdrop = SGLyricsClipBackdrop(standInCover().CGImage, clip, (SGLyricsClipStyle)style);
    CGImageRef frame = SGLyricsClipFrame(backdrop, SGL(@"The city sings at night"), SGL(@"and we sing along"), clip, (SGLyricsClipStyle)style);
    UIImage *whole = [UIImage imageWithCGImage:frame];
    CGImageRelease(frame);
    CGImageRelease(backdrop);
    CGFloat scale = MAX(size.width / clip.width, size.height / clip.height);
    CGSize drawn = CGSizeMake(clip.width * scale, clip.height * scale);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [whole drawInRect:CGRectMake((size.width - drawn.width) / 2, (size.height - drawn.height) / 2, drawn.width, drawn.height)];
    }];
}
