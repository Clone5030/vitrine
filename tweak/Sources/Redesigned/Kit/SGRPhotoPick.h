// One photo or video from the system picker (it runs out of process, so it needs no photo permission), scaled down and
// kept as a JPEG. Used by the player's Photo background and by an album's own cover.
//
// Threading: main thread; the scaling and the write run on the item provider's queue.
#import <UIKit/UIKit.h>

// Presents the picker, reads the pick scaled down with ImageIO so its longest side is at most `longSide` pixels (a 48 MP
// photo decoded whole is about 190 MB), turned upright, and writes it to `destination` as a JPEG, through a file of its
// own beside it that is then renamed, creating the folder. `done` runs on the main thread with the stored image, and not
// at all when the pick could not be read or written, or has more than 100 megapixels (an alert says so). A pick made
// while an earlier one of the same destination is still being scaled wins: the earlier one is dropped, before or after
// its write. A video of the same name beside `destination` (SGRPickVideo) is removed.
void SGRPickPhoto(NSURL *destination, CGFloat longSide, void (^done)(UIImage *image));
// The same, with the file's bytes made by `encode` from the scaled picture, off the main thread (an artist's logo is a
// PNG with its background cut out). `done` still gets the scaled picture, not what was written.
void SGRPickPhotoAs(NSURL *destination, CGFloat longSide, NSData *(^encode)(UIImage *scaled), void (^done)(UIImage *image));
// The same as SGRPickPhoto, scaled to what aspect-fills `fill` pixels (its EXIF orientation counted), at most `longSide`.
void SGRPickPhotoToFill(NSURL *destination, CGSize fill, CGFloat longSide, void (^done)(UIImage *image));

// The same for one video of at most a minute (a longer one, or one that cannot be converted, gets an alert and changes
// nothing). It is exported as an MP4 of at most 1920x1080, audio kept, beside `destination` with the same name; its
// first frame, scaled like a photo, is written to `destination`. `done` gets that frame and the MP4. The same ordering
// as SGRPickPhoto.
void SGRPickVideo(NSURL *destination, CGFloat longSide, void (^done)(UIImage *still, NSURL *clip));

// The video beside `still` (up to three file checks), or nil.
NSURL *SGRClipBeside(NSURL *still);

// Deletes `destination` and the video beside it before it returns, and drops a pick of it still being scaled. The lock
// it takes covers no file work but unlinks, so it is safe on the main thread.
void SGRRemovePhoto(NSURL *destination);

// `identifier` when it can name a file: only Spotify's base-62 letters and digits, so nothing in a URI can leave
// the folder. nil otherwise.
NSString *SGRPlainID(NSString *identifier);
