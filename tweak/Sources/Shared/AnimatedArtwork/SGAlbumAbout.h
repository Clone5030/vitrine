// What Apple Music's catalog says about an album: its genre, and the note its editors wrote. Foundation only, for the
// harness (harness/motion). Any thread.
#import <Foundation/Foundation.h>

@interface SGAlbumAbout : NSObject
@property (nonatomic, readonly, copy) NSString *genre;    // nil for none
@property (nonatomic, readonly, copy) NSString *teaser;   // a line or two of the note; nil without a note
@property (nonatomic, readonly, copy) NSString *note;     // the whole of it; nil when the teaser is all there is
// From an album's `attributes` in the catalog; nil when they hold neither.
+ (instancetype)aboutIn:(id)attributes;
// The same without the note; nil without a genre.
- (instancetype)genreAlone;
// The same as a property list, and back; nil for a list that holds neither or anything but text.
- (NSDictionary<NSString *, NSString *> *)plist;
+ (instancetype)aboutInPlist:(id)plist;
@end
