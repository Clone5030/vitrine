#import <UIKit/UIKit.h>

// A small picture of a lock screen lyrics style (an SGLyricsClipStyle), `size` points: the clip's own first
// frame over a stand-in cover, cut about its middle to fill the size, as the lock screen cuts it.
UIImage *SGLyricsClipPicture(NSInteger style, CGSize size);
// The cover in it, a sunset of our own, 256 points square. Safe off the main thread.
UIImage *SGStandInCover(void);
