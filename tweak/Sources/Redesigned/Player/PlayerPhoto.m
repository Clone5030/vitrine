// The picture behind the player for the Photo background: one the user picks from the photo library, scaled
// down to what fills the screen and kept as a JPEG at a fixed place in Application Support/Vitrine (no path is stored in defaults).
// The picking and storing is the Kit's (SGRPhotoPick.h).
//
// Threading: main thread, but for the first read of the file.
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Player.h"

static NSURL *photoURL(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[support URLByAppendingPathComponent:@"Vitrine/Player" isDirectory:YES] URLByAppendingPathComponent:@"Photo.jpg"];
}

static UIImage *sg_photo;
static BOOL sg_loaded;

// The player shows a picture at once when its field is already the plain one of Black and Photo.
static void showPhoto(UIImage *image) {
    sg_photo = image;
    SGRArtworkField *field = SGRPlayerField();
    if (field.solidBlack && SGRPlayerBackground() == SGRPlayerBackgroundPhoto) field.photo = image;
}

BOOL SGRPlayerHasPhoto(void) {
    return sg_photo != nil || [NSFileManager.defaultManager fileExistsAtPath:photoURL().path];
}

UIImage *SGRPlayerPhoto(void) {
    if (!sg_loaded) {
        sg_loaded = YES;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            UIImage *image = [[UIImage imageWithContentsOfFile:photoURL().path] imageByPreparingForDisplay];
            dispatch_async(dispatch_get_main_queue(), ^{
                // A pick made meanwhile is newer.
                if (!image || sg_photo) return;
                showPhoto(image);
                [NSNotificationCenter.defaultCenter postNotificationName:SGRPlayerPhotoDidLoadNotification object:nil];
            });
        });
    }
    return sg_photo;
}

void SGRPlayerPickPhoto(void (^done)(void)) {
    // nativeBounds is portrait whatever way the phone is held. At most twice the screen's long side, so every camera
    // ratio up to 2:1 (16:9 included) stays sharp and a panorama's decoded picture stays near 55 MB on the largest phones.
    CGSize screen = UIScreen.mainScreen.nativeBounds.size;
    SGRPickPhotoToFill(photoURL(), screen, 2 * MAX(screen.width, screen.height), ^(UIImage *image) {
        sg_loaded = YES;
        showPhoto(image);
        if (done) done();
    });
}
