// Spotify's Autoplay setting: whether similar songs play when the album or playlist ends. It belongs to the account, so
// it is Spotify's own that is read and written, and the mod keeps no copy.
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, SGAutoplay) {
    // Not known yet, or not the listener's to change: Spotify disables its own switch while personalized recommendations are off.
    SGAutoplayUnavailable,
    SGAutoplayOff,
    SGAutoplayOn,
};
typedef NS_ENUM(NSInteger, SGAutoplayChange) {
    SGAutoplayRefused,    // Spotify's setting reads as before
    SGAutoplayNotSaved,   // it holds here, and the server did not take it
    SGAutoplaySaved,
};

SGAutoplay SGAutoplayNow(void);
// Only for a tap of the listener's: it sends the change to the account. Main thread. `done` comes there too, once, or not at
// all when a later tap took its place or Spotify drops the request, as at a sign out.
void SGSetAutoplay(BOOL on, void (^done)(SGAutoplayChange change));

// Spotify's product state tells its observers of any change, its own page's and another device's as well. It holds them weakly.
@protocol SGAutoplayObserver <NSObject>
- (void)productState:(id)state stateDidChange:(id)change;   // main thread
@end
void SGAddAutoplayObserver(id<SGAutoplayObserver> observer);
void SGRemoveAutoplayObserver(id<SGAutoplayObserver> observer);
