#import <Foundation/Foundation.h>
#if TARGET_OS_IPHONE   // the Mac harness takes the URI checks alone
#import <UIKit/UIKit.h>
#endif
@class UIView, UIViewController;
BOOL SGAlbumQueueIsAlbumURI(NSString *uri);
BOOL SGIsValidEntityURI(NSString *uri);
NSString *SGSanitizeEntityURI(NSString *raw);

#if TARGET_OS_IPHONE
// The symbol of a persistent notice that shows work under way, its bars lit one after another. Any other symbol pulses slowly.
extern NSString *const SGNoticeWorking;
// The confirmation notice shown under the Dynamic Island.
@interface SGAlbumQueueNotice : UIView
+ (void)showIn:(UIWindow *)window title:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol;
+ (void)showIn:(UIWindow *)window title:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol persistent:(BOOL)persistent;
// Takes it away while it still has that title: another part of the mod can have put its own there.
+ (void)hideTitled:(NSString *)title;
// One that a tap carries out rather than sends away. It stays 6 s, with VoiceOver or Switch Control 20 s and while focused,
// and keeps clear of the buttons at the top corners of the screen. `spoken` is the detail for VoiceOver.
+ (void)showTitle:(NSString *)title detail:(NSString *)detail spoken:(NSString *)spoken symbol:(NSString *)symbol action:(void (^)(void))action;
// The same, with `label` for all that VoiceOver says of it.
+ (void)showTitle:(NSString *)title detail:(NSString *)detail label:(NSString *)label symbol:(NSString *)symbol action:(void (^)(void))action;
// Runs `block` once the notice with an action that is up has left, with the title it had by then: another notice can have
// taken its place. NO when none is up.
+ (BOOL)whenOfferLeaves:(void (^)(NSString *title))block;
+ (BOOL)shows:(NSString *)title;
// Whether one that stays until its work is done is up.
+ (BOOL)showsWork;
@end
#endif

// Spotify's ⋯ buttons. An album header's identifier ends in the album's id.
#define SGAlbumQueueButtonPrefix @"Components.UI.ContextMenuButton-"

// Records the album of a tapped header ⋯, checked against Spotify's Creative Work page.
void SGAlbumQueueMarkSource(UIView *view);
void SGAlbumQueueInstall(UIViewController *menu);
// Resolves the album, then uses Spotify's bulk queue command. Completion is on main.
void SGAlbumQueueAdd(NSString *uri, void (^done)(NSUInteger count, NSString *error));
