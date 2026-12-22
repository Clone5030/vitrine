#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// Documents/Lossless: FLAC and ALAC files, put there by the user or downloaded. A file goes with the Spotify track
// it was proven against (SGLosslessStoreRemember); until then a file is a candidate when its title tag (or its
// name) is the track's title and its length is within 2 s of the track's. Artists are not compared: a tag can
// name the composer where Spotify names the performer.
NSString *SGLosslessStoreDirectory(void);
NSString *_Nullable SGLosslessStoreFile(NSString *uri, NSString *title, double duration);
// Whether a file is there for an upcoming track: by the index, else by title and length, or by title
// alone when `duration` is negative (not known).
BOOL SGLosslessStoreHas(NSString *uri, NSString *title, double duration);
// Main thread. The file matched the track's sound: look it up by the track from now on.
void SGLosslessStoreRemember(NSString *uri, NSString *path);
NS_ASSUME_NONNULL_END
