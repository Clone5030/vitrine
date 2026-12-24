// What EpisodeOffer.x calls of the notice, which the real header keeps to iOS.
#import <Foundation/Foundation.h>
@interface SGAlbumQueueNotice : NSObject
+ (void)showTitle:(NSString *)title detail:(NSString *)detail label:(NSString *)label symbol:(NSString *)symbol action:(void (^)(void))action;
+ (BOOL)whenOfferLeaves:(void (^)(NSString *title))block;
@end
