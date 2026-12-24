// One question a page or a view has out, and what came of it. A page asked by hand forgets one of two things: that the answer
// can come when it shows another album or song, and that a failed request is not the answer "there is none".
// Here the first is dropped before `arrived` runs, and `answer` cannot be called without saying which of the two it is.
//
//     SGAsk(page, &kAboutKey, @[artist, album], ^(void (^answer)(id, BOOL)) {
//         SGMotionAlbumAbout(artist, album, answer);
//     }, ^(SGAsked *asked) { … asked.value …});
//     …
//     SGAskedOn(page, &kAboutKey).value
//
// Example: Redesigned/Album/AlbumNote.m. Foundation only (scripts/tests/sgasked.m). Main thread.
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, SGAskedState) {
    SGAskedWaiting,
    SGAskedAnswered,
    SGAskedFailed,   // nobody knows whether there is one: neither store it nor say that there is none
};

@interface SGAsked<Value> : NSObject
@property (nonatomic, readonly) id question;
@property (nonatomic, readonly) SGAskedState state;
@property (nonatomic, readonly) Value value;   // nil unless answered, and then nil when there is none
@end

// What `owner` asked last under `key`, the address of a static; nil when it asked nothing.
SGAsked *SGAskedOn(id owner, const void *key);

// Asks, unless the same question is out or answered. Another question takes the place of the one before, whose answer is
// then dropped, as it is when `owner` is gone. So the question names all that the answer depends on: where that is the
// account too, SGAccount() (Shared/Player/SGAccount.h) is part of it. A failed one is asked again by the first call SG_ASK_AGAIN seconds after it, so call this
// from the owner's layout or update. `answer` counts once, on any thread; `answered` is NO for a failure.
// `arrived` runs on the main thread, for a failure too, and at once when `ask` answers at once.
void SGAsk(id owner, const void *key, id<NSCopying, NSObject> question, void (^ask)(void (^answer)(id value, BOOL answered)), void (^arrived)(SGAsked *asked));
