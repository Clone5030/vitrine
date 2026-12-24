// The listener's own order for the pins of Your Library, laid over the lists Spotify answers with. Field numbers from
// the .proto descriptors in the 9.1.90 and 9.2.10 binaries, which agree on them. Foundation only (harness/pin-order).
//
// Spotify's core keeps an order of its own for the pins (PinRequest and MovePinRequest: after_uri, before_uri, first),
// on the account. Vitrine never asks it to move one.
#import <Foundation/Foundation.h>

@interface SGPin : NSObject
@property (nonatomic, copy) NSString *uri, *name;
@end

typedef NS_ENUM(NSInteger, SGPinList) {
    SGPinListOther,      // no pins at its top: a later stretch, a search, a folder, a list asked for without pins
    SGPinListFiltered,   // some of the pins at its top
    SGPinListWhole,      // all of them
};
SGPinList SGPinListOf(NSData *request);

// Spotify's pins in the listener's order. One the order does not know goes where Spotify put it: first when Spotify has
// it above every pin the order knows, last otherwise. One that Spotify no longer has is left out.
NSArray<NSString *> *SGPinOrderOf(NSArray<NSString *> *stored, NSArray<NSString *> *spotifys);

// The order once `uri` stands in `shown` where it was put. `shown` can be a filtered list: the pins it leaves out stay,
// and one the order does not know gets its place from it.
NSArray<NSString *> *SGPinOrderMoved(NSArray<NSString *> *order, NSArray<NSString *> *shown, NSString *uri);

// The answer with the pins at its top in the stored order, and `pins` as they then stand. `whole` says whether Spotify
// has loaded the library and all its pins are in the answer. Nil when nothing changes.
NSData *SGPinOrderAnswer(NSData *answer, NSArray<NSString *> *stored, NSArray<SGPin *> **pins, BOOL *whole);
