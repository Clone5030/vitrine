#import "Autoplay.h"
#import "Core/SGLog.h"
#import "Shared/AutoMix/AutoMix.h"

// Read from 9.1.90 and 9.2.10. The core maps the first to player.autoplay again at each change (0x10a4e0944 on 9.2.10), and
// takes both for on when they are absent. Spotify's monitor of personalized recommendations reads the second (0x1037ac050).
static NSString *const kAutoplay = @"autoplay", *const kPersonalized = @"user_access_personalized_recs";

static BOOL isOn(NSString *key) {
    NSString *value = SGAccountAttribute(key);
    return !value.length || value.boolValue;
}

SGAutoplay SGAutoplayNow(void) {
    if (!SGProductState() || !isOn(kPersonalized)) return SGAutoplayUnavailable;
    return isOn(kAutoplay) ? SGAutoplayOn : SGAutoplayOff;
}

void SGSetAutoplay(BOOL on, void (^done)(SGAutoplayChange change)) {
    SGAutoplay wanted = on ? SGAutoplayOn : SGAutoplayOff;
    SGLog(@"autoplay: the listener turns it %@, Spotify's setting was %@", on ? @"on" : @"off", isOn(kAutoplay) ? @"on" : @"off");
    // Spotify's own value changes inside the call, before the request goes out.
    static NSUInteger asked;
    NSUInteger mine = ++asked;
    __block BOOL refused = NO;
    [SGProductState() writeStringToBackend:on ? @"1" : @"0" forKey:kAutoplay completion:^(NSInteger error) {
        SGLog(@"autoplay: the account %@ the change, code %ld", error ? @"did not take" : @"took", (long)error);
        // Of two quick taps only the last one's answer says what the account holds.
        if (!refused && mine == asked) done(error ? SGAutoplayNotSaved : SGAutoplaySaved);
    } on:dispatch_get_main_queue()];
    SGLog(@"autoplay: Spotify's setting is now %@", isOn(kAutoplay) ? @"on" : @"off");
    refused = SGAutoplayNow() != wanted;
    if (refused) done(SGAutoplayRefused);
}

void SGAddAutoplayObserver(id<SGAutoplayObserver> observer) { [SGProductState() addObserver:observer on:dispatch_get_main_queue()]; }
void SGRemoveAutoplayObserver(id<SGAutoplayObserver> observer) { [SGProductState() removeObserver:observer]; }
