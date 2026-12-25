// Moves the circle of Spotify's DJ screen with Vitrine DJ's voice.
//
// Spotify's core measures what plays and sends the loudness to the screen: spotify.analyzer_esperanto.proto.AnalyzerService,
// SubLoudness, a value of 0 to 255 for each 0.04 s. DJVisualizationMediator keeps the values under their playback id. While a
// narration plays, a timer of Spotify's takes the value at the place that the state tells: "visualization.position_as_of_timestamp"
// (ms) and "visualization.playback_speed" of the track's metadata, from the state's timestamp on. DJMNarrationEventSource starts
// and stops that timer. DJMPlayerEventSource tells the screen of every state, which stops it too.
//
// They listen to the player itself, not to the platform that is told of the DJ (PlayerState.x), so they knew only of the song, which
// is silent under our voice. Here the first two are told of the DJ too, and the third waits while it speaks. The mediator is given the clip's own loudness, all of it at the first
// word, under a playback id of the clip's own, and how much of the clip is said. Spotify's timer and drawing do the rest.
//
// Read in 9.2.10 (822DE92A-98B6-334D-9B6B-32553FAA105B): 0x103afc1d8 tells of a narration's start and end, 0x10080d538 starts the timer,
// 0x10080db88 is its work, 0x10080e6dc finds the value for a place, 0x103b151fc makes the mediator's state, 0x103b15aac divides by 255 and
// 0x103b14714 by the remote limit (0.33). 0x103aeb540 takes the screen's states (0x102a8357c in 9.1.90), 0x10080d604 stops the timer.
#import "Core/SGCore.h"
#import "PlayerVoice.h"
#import "SpeedPitch.h"
#import "VoiceLevels.h"

NSNotificationName const SGPlayerVoiceDidBeginNotification = @"SGPlayerVoiceDidBegin";

@protocol SGStateListener <NSObject>
- (void)player:(id)player stateDidChange:(SPTPlayerState *)state fromState:(SPTPlayerState *)from;
@end

// A listener of Spotify's, what it was told last, and what it was given for that. Main queue, as all here.
typedef struct {
    __weak id<SGStateListener> listener;
    __weak id player;
    SPTPlayerState *told, *given;
} Told;
static Told sMediator, sSource, sScreen;       // sScreen: DJMPlayerEventSource
static BOOL (^sLoudness)(NSData *response);   // what the mediator hears the loudness with
static uint32_t sNumber;                      // the voice that the circle has
static NSData *sLevels;
static NSString *sPlayback;

NSData *SGPlayerVoiceLevels(void) { return SGPlayerVoice() && SGPlayerSaid() >= 0 ? sLevels : nil; }

// Notes that `listener` is given `given` for `state`, and returns what it was given before that.
static SPTPlayerState *give(Told *to, id listener, id player, SPTPlayerState *state, SPTPlayerState *from, SPTPlayerState *given) {
    SPTPlayerState *before = to->listener == listener && to->given != to->told ? to->given : from;
    to->listener = listener;
    to->player = player;
    to->told = state;
    to->given = given;
    return before;
}

static void retell(Told *to) {
    SPTPlayerState *told = to->told;
    if (told) [to->listener player:to->player stateDidChange:told fromState:told];
}

// The DJ's state with the clock of the clip in it.
static SPTPlayerState *moving(SPTPlayerState *state) {
    double said = SGPlayerSaid();
    SPTPlayerState *shown = SGPlayerVoiceShown(state);
    if (shown == state || !sLevels || said < 0) return state;
    id track = [(id<NSCopying>)shown.track copyWithZone:nil], moves = [(id<NSCopying>)shown copyWithZone:nil];
    NSMutableDictionary *metadata = [shown.track.metadata mutableCopy];
    metadata[@"visualization.position_as_of_timestamp"] = [NSString stringWithFormat:@"%.0f", said * 1000];
    metadata[@"visualization.playback_speed"] = @"1";
    [track setValue:metadata forKey:@"metadata"];
    [moves setValue:track forKey:@"track"];
    [moves setValue:sPlayback forKey:@"playbackId"];
    [moves setValue:NSDate.date forKey:@"timestamp"];
    return moves;
}

// For the log: who listens, and who was told of the DJ.
static NSString *listeners(void) {
    return [NSString stringWithFormat:@"loudness %d, mediator %d told %d, narration %d told %d, screen %d", sLoudness != nil, sMediator.listener != nil,
            sMediator.given != sMediator.told, sSource.listener != nil, sSource.given != sSource.told, sScreen.listener != nil];
}

void SGPlayerVoiceFollow(void) {
    NSData *samples;
    double rate;
    uint32_t number = SGPlayerSpoken(&samples, &rate);
    if (!SGPlayerVoice() || !number || number == sNumber || SGPlayerSaid() < 0) return;
    sNumber = number;
    sLevels = SGVoiceLevels(samples, rate);
    sPlayback = [NSUUID.UUID.UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""].lowercaseString;
    if (sLoudness) sLoudness(SGVoiceLoudnessResponse(sLevels, sPlayback));
    retell(&sMediator);
    int loudest = 0;
    for (NSUInteger i = 0; i < sLevels.length; i++) loudest = MAX(loudest, ((const uint8_t *)sLevels.bytes)[i]);
    SGLog(@"voice %u: the circle gets %lu levels, at most %d, from %.2f s on; %@", number, (unsigned long)sLevels.length, loudest, SGPlayerSaid(), listeners());
    [NSNotificationCenter.defaultCenter postNotificationName:SGPlayerVoiceDidBeginNotification object:nil];
}

%hook SPTEsperantoCosmosTransport
- (id)callStream:(NSString *)service method:(NSString *)method payload:(NSData *)payload onResponse:(BOOL (^)(NSData *))next {
    if ([method isEqualToString:@"SubLoudness"] && [service isEqualToString:@"spotify.analyzer_esperanto.proto.AnalyzerService"]) {
        BOOL (^kept)(NSData *) = [next copy];
        dispatch_async(dispatch_get_main_queue(), ^{ sLoudness = kept; });
    }
    return %orig;
}
%end

%hook _TtC34Endless_DJVisualizationMediatorKit23DJVisualizationMediator
- (void)player:(id)player stateDidChange:(SPTPlayerState *)state fromState:(SPTPlayerState *)from {
    SPTPlayerState *given = moving(state);
    %orig(player, given, give(&sMediator, self, player, state, from, given));
}
%end

%hook _TtC19Endless_DJMusicImpl23DJMNarrationEventSource
- (void)player:(id)player stateDidChange:(SPTPlayerState *)state fromState:(SPTPlayerState *)from {
    SPTPlayerState *given = SGPlayerVoiceShown(state);
    %orig(player, given, give(&sSource, self, player, state, from, given));
}
%end

// Tells the DJ's screen of every state, and the screen ends the narration at any state of a player that plays. A new song brings a few
// of them in its first moments, which is when the DJ mostly comes on. So while the DJ speaks they wait, and the last one is told when it
// is done. A screen that opens in between still gets its first.
%hook _TtC19Endless_DJMusicImpl20DJMPlayerEventSource
- (void)player:(id)player stateDidChange:(SPTPlayerState *)state fromState:(SPTPlayerState *)from {
    BOOL waits = SGPlayerVoice() && sScreen.listener == (id)self;
    give(&sScreen, self, player, state, from, state);
    if (!waits) %orig;
}
%end

%ctor {
    SGRequireClasses(@[@"SPTEsperantoCosmosTransport", @"_TtC34Endless_DJVisualizationMediatorKit23DJVisualizationMediator",
                       @"_TtC19Endless_DJMusicImpl23DJMNarrationEventSource", @"_TtC19Endless_DJMusicImpl20DJMPlayerEventSource"]);
    %init;
    [NSNotificationCenter.defaultCenter addObserverForName:SGPlayerVoiceDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (!SGPlayerVoice()) SGLog(@"voice %u: the DJ leaves the screen at %.2f s; %@", sNumber, SGPlayerSaid(), listeners());
        sLevels = nil;
        sNumber = 0;
        retell(&sSource);
        if (SGPlayerVoice()) return;
        retell(&sScreen);
        retell(&sMediator);
    }];
}
