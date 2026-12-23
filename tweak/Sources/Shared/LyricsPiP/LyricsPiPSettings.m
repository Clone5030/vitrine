// The lyrics' Picture in Picture page. What a line shows with it (pronunciation, translation, their order, Latin
// letters) is the lyrics' own setting, not asked again here.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Shared/AnimatedArtwork/SGLyricsClipPicture.h"
#import "LyricsPiP.h"
#import "SGLyricsPiPFrame.h"

// The window as it would look, whole, in the middle of a card. Our own words, half sung.
static UIImage *picture(SGLyricsPiPShape shape, SGLyricsPiPBackground background, CGSize size) {
    NSMutableArray<SGKaraokeWord *> *words = [NSMutableArray array];
    for (NSString *text in [SGL(@"The city sings at night") componentsSeparatedByString:@" "]) {
        SGKaraokeWord *word = [SGKaraokeWord new];
        word.text = text;
        word.start = (NSInteger)words.count * 100;
        word.end = word.start + 100;
        [words addObject:word];
    }
    SGLyricsPiPScene *scene = [SGLyricsPiPScene new];
    scene.main = SGL(@"The city sings at night");
    scene.next = SGL(@"and we sing along");
    scene.words = words;
    CGSize whole = SGLyricsPiPSize(shape, 480);
    CGImageRef backdrop = SGLyricsPiPBackdrop(SGStandInCover().CGImage, whole, background);
    SGLyricsPiPFrame *frame = [[SGLyricsPiPFrame alloc] initWithScene:scene size:whole textScale:1 contrast:NO backdrop:backdrop];
    CGImageRelease(backdrop);
    size_t row = (size_t)whole.width * 4;
    NSMutableData *pixels = [NSMutableData dataWithLength:row * (size_t)whole.height];
    [frame drawAt:(NSInteger)words.count * 50 smooth:YES into:pixels.mutableBytes bytesPerRow:row];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    CGImageRef drawn = CGImageCreate((size_t)whole.width, (size_t)whole.height, 8, 32, row, space,
                                     kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little, provider, NULL, true, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(space);
    UIImage *image = [UIImage imageWithCGImage:drawn];
    CGImageRelease(drawn);
    CGFloat scale = 0.9 * MIN(size.width / whole.width, size.height / whole.height);
    CGRect place = CGRectMake((size.width - whole.width * scale) / 2, (size.height - whole.height * scale) / 2, whole.width * scale, whole.height * scale);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIBezierPath bezierPathWithRoundedRect:place cornerRadius:MIN(size.width, size.height) * 0.08] addClip];
        [image drawInRect:place];
    }];
}

static void set(NSString *key, NSInteger value) {
    SGSetInt(key, value);
    SGLyricsPiPSettingsChanged();
}

static UIViewController *page(void) {
    SGModRow *shape = SGPictureRow(@"Shape", @[@"Wide", @"Slim", @"Square"], ^NSInteger { return SGInt(SGKeyLyricsPiPShape, SGLyricsPiPWide); },
                                   ^(NSInteger index) { set(SGKeyLyricsPiPShape, index); },
                                   ^UIImage *(NSInteger index, CGSize size) { return picture((SGLyricsPiPShape)index, SGLyricsPiPCover, size); });
    SGModRow *background = SGPictureRow(@"Background", @[@"Cover", @"Color", @"Black"], ^NSInteger { return SGInt(SGKeyLyricsPiPBackground, SGLyricsPiPCover); },
                                        ^(NSInteger index) { set(SGKeyLyricsPiPBackground, index); },
                                        ^UIImage *(NSInteger index, CGSize size) { return picture(SGLyricsPiPWide, (SGLyricsPiPBackground)index, size); });
    shape.slowPicture = background.slowPicture = YES;   // a blur and laid out text each
    SGModRow *textSize = SGSegmentRow(@"Text size", nil, @[@"Small", @"Default", @"Large"], ^NSInteger { return SGInt(SGKeyLyricsPiPTextSize, 1); },
                                      ^(NSInteger index) { set(SGKeyLyricsPiPTextSize, index); });
    SGModRow *byItself = SGOptionRow(@"Start by itself", @"When you leave Spotify with the lyrics open", SGKeyLyricsPiPAuto);
    byItself.changed = ^(BOOL on) { SGLyricsPiPSettingsChanged(); };
    for (SGModRow *row in @[shape, background, textSize, byItself]) SGAppliesAtOnce(row);
    return [[SGModPage alloc] initWithTitle:@"Lyrics in Picture in Picture"
                                      intro:@"The song's lyrics in a small window over other apps. Start it from the player's ⋯ menu."
                                   sections:@[
        SGSection(nil, @[shape]),
        SGSection(nil, @[background, textSize]),
        SGNotedSection(nil, @[byItself], @"A music video has the window first. Skipping in the window goes to the start of the line there. Pronunciation and translation show as on the lyrics page."),
    ] footer:nil];
}

SGModRow *SGLyricsPiPSettingsRow(void) {
    return SGIndexedPageRow(@"Lyrics in Picture in Picture", ^UIViewController *{ return page(); });
}
