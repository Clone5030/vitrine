// The files and the look of a logo the user picked, and how it is drawn from them. No views, no settings.
//
// A pick is kept as it came, scaled down, with nothing cut off, so everything can be changed later: the trim, the color,
// the size and the place are the look (SGRLogoLook), applied each time the logo is drawn.
//
// Threading: any thread but the main one for everything that reads or writes a file.
#import <UIKit/UIKit.h>

// A color of 0xRRGGBB, or one of these.
enum { SGRLogoOriginal = -1, SGRLogoAccent = -2 };
extern const CGFloat SGRLogoSmallest, SGRLogoLargest;   // of `size`, 0.5 and 1.75

typedef struct {
    CGRect trim;       // what is shown of the picture, in shares of it from its top left corner; CGRectNull: the visible part
    NSInteger color;   // the shape drawn in one color, of a picture with see-through parts only
    CGFloat size;      // of what the header gives a logo, 1 as it comes
    CGFloat place;     // in the room beside it, -1 all the way left to 1 all the way right, 0 the middle
    BOOL background;   // a still picture as it was picked, before its background was taken off
} SGRLogoLook;

extern const SGRLogoLook SGRLogoPlainLook;
// As kept in the settings, and back; every number held to its range, as an import can bring any. An empty dictionary for
// the plain look.
NSDictionary *SGRLogoLookStored(SGRLogoLook look);
SGRLogoLook SGRLogoLookFrom(NSDictionary *stored);

// Where a logo's files are: <name>.png the picture (of a moving one, its best frame), <name>.whole the picture before its
// background was taken off, when it was, and <name>.moving the frames of a moving one, a folder.
@interface SGRLogoFiles : NSObject
- (instancetype)initWithFolder:(NSURL *)folder name:(NSString *)name;
@property (nonatomic, readonly) NSURL *picture, *whole, *moving;
@property (nonatomic, readonly) BOOL hasWhole, isMoving;
+ (instancetype)temporary;   // in tmp/VitrineLogo, of a name of their own
- (void)remove;
- (void)removeLater;   // off this thread: a moving logo is hundreds of files
- (void)discard;       // the logo gone at once, its files soon after
// These files in place of `other`'s, which go. NO, with `other` as it was, when they could not be moved.
- (BOOL)moveTo:(SGRLogoFiles *)other;
@end

typedef NS_ENUM(NSInteger, SGRLogoFault) {
    SGRLogoFaultNone,
    SGRLogoFaultUnreadable,   // not a picture, or it could not be stored
    SGRLogoFaultTooLarge,
};
// Reads the file the user picked into `files`: a still picture with its background taken off, or the frames of a moving
// one (GIF, APNG, WebP, HEICS), scaled down and at most 30 a second. Takes a second or more. `stopped` is asked between
// frames; once it answers YES the result means nothing. What a failed read leaves behind is the caller's to remove.
SGRLogoFault SGRLogoImport(NSURL *picked, SGRLogoFiles *files, BOOL (^stopped)(void));

// The frames of a moving logo, drawn in its look. Nothing of them is held.
@interface SGRLogoFrames : NSObject
@property (nonatomic, readonly) NSArray<NSNumber *> *delays;   // of each frame, in seconds
- (CGImageRef)newFrame:(NSUInteger)index CF_RETURNS_RETAINED;   // NULL when it cannot be read or another logo has taken its place
@end

// A logo as the header draws it.
@interface SGRLogo : NSObject
+ (instancetype)logoWithImage:(UIImage *)image;   // as it is
@property (nonatomic, readonly) UIImage *still;
@property (nonatomic, readonly) SGRLogoFrames *frames;   // nil for a still one
@property (nonatomic) CGFloat size, place;
@property (nonatomic, readonly) BOOL clear;      // has see-through parts, so it has a shape to color
@property (nonatomic, readonly) CGRect trim;     // the trim in effect, never CGRectNull
@end

// nil when the picture cannot be read. `accent` stands for SGRLogoAccent.
SGRLogo *SGRLogoMake(SGRLogoFiles *files, SGRLogoLook look, UIColor *accent);
// The picture with no trim and no color, for the trim page.
UIImage *SGRLogoUntrimmed(SGRLogoFiles *files, BOOL background);
