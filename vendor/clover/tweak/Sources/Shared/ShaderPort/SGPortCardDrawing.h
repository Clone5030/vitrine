#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

// Immutable cue snapshot. Absent line means a rest; title-only cards pass the
// title as the main line with count zero. Index is one-based (zero at intro).
@interface SGPortCardCueText : NSObject
@property(nonatomic, readonly) NSString *line, *translation, *next, *previous;
@property(nonatomic, readonly) NSInteger index, count, timeMs, nextTimeMs;
- (instancetype)initWithLine:(NSString *)line translation:(NSString *)translation
                        next:(NSString *)next previous:(NSString *)previous
                       index:(NSInteger)index count:(NSInteger)count
                      timeMs:(NSInteger)timeMs nextTimeMs:(NSInteger)nextTimeMs;
@end

FOUNDATION_EXPORT CGSize SGPortCardCanvas(void);

// Invoked once on the render worker; returns an owned CGImage or NULL.
typedef CGImageRef (^SGPortCardCoverProvider)(void);

// Core Graphics / Core Text renderer, with no view or web process. The worker
// owns its static artwork, font objects and a bounded pair of completed stills.
@interface SGPortCardDrawing : NSObject
@property(nonatomic, readonly) BOOL hasNativeStyle;
@property(nonatomic, readonly) BOOL coverOnly;
- (instancetype)initWithStyleID:(NSString *)styleID cover:(SGPortCardCoverProvider)cover
                          title:(NSString *)title artist:(NSString *)artist album:(NSString *)album
                       fontFolders:(NSArray<NSURL *> *)fontFolders;
- (void)requestCue:(SGPortCardCueText *)cue identifier:(NSString *)identifier
           current:(BOOL (^)(void))current reply:(void (^)(CGImageRef image))reply;
@end
