// An album's own cover: a picture the user picks for one album, kept as Application Support/Vitrine/Covers/<album id>.jpg
// (the base-62 id of its spotify:album: URI), its longest side at most kCoverSide pixels. A video the user picks is kept
// beside it as <album id>.mp4, at most 1920x1080, and the .jpg is its first frame. AlbumHeader.x shows them in place of
// Spotify's cover and offers the pick and the removal on a long press of the cover.
//
// The album page has no URI of its own: the page's view controller holds it, in template.creativeWork.uri, which
// SGAlbumQueuePage (Shared/AlbumQueue/AlbumPage.swift) reads by reflection and returns only for a spotify:album: URI.
//
// Threading: main thread; the files are read, written and removed off it.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Album.h"

@interface SGAlbumQueuePage : NSObject
+ (NSString *)albumURI:(id)controller;
@end

static const CGFloat kCoverSide = 1280;

NSString *SGRAlbumIDOf(UIView *page) {
    for (UIResponder *r = page.nextResponder; r; r = r.nextResponder) {
        if (![r isKindOfClass:UIViewController.class]) continue;
        NSString *uri = [SGAlbumQueuePage albumURI:r];
        if (!uri) continue;
        return SGRPlainID([uri substringFromIndex:@"spotify:album:".length]);
    }
    return nil;
}

static NSURL *coverURL(NSString *albumID) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *folder = [support URLByAppendingPathComponent:@"Vitrine/Covers" isDirectory:YES];
    return [folder URLByAppendingPathComponent:[albumID stringByAppendingString:@".jpg"]];
}

void SGRAlbumLoadCover(NSString *albumID, void (^done)(UIImage *image, NSURL *clip)) {
    NSURL *url = coverURL(albumID);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *image = [[UIImage imageWithContentsOfFile:url.path] imageByPreparingForDisplay];
        NSURL *clip = image ? SGRClipBeside(url) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ done(image, clip); });
    });
}

BOOL SGRAlbumHasCover(NSString *albumID) {
    return [NSFileManager.defaultManager fileExistsAtPath:coverURL(albumID).path];
}

void SGRAlbumPickCover(NSString *albumID, UIView *asker, void (^done)(UIImage *image)) {
    SGRPickPhoto(coverURL(albumID), kCoverSide, asker, done);
}

void SGRAlbumPickClip(NSString *albumID, UIView *asker, void (^done)(UIImage *still, NSURL *clip)) {
    SGRPickVideo(coverURL(albumID), kCoverSide, asker, done);
}

void SGRAlbumRemoveCover(NSString *albumID) {
    SGRRemovePhoto(coverURL(albumID));
}
