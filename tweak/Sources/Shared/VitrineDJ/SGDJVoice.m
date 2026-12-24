#import "SGDJVoice.h"
#import <AVFoundation/AVFoundation.h>
#import "Core/SGCore.h"
#import "Core/SGLanguage.h"
#import "Headers/SPTPlayer.h"
#import "Shared/AdBlock/Protobuf.h"
#import "Shared/Lossless/SGLossless.h"
#import "Shared/Player/SpeedPitch.h"
#import "Shared/Sing/Sing.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"
#import "SGDJMessages.h"
#import "VitrineDJ.h"

enum { kTrackName = 2, kTrackArtist = 4, kArtistName = 2 };

#pragma mark - The voice

// The best installed voice of `language`: premium before enhanced, and a male one of the same quality first. With only
// basic voices it is the language's default, as the other basic ones are old robot voices.
static AVSpeechSynthesisVoice *voiceFor(NSString *language) {
    language = @{@"zh-Hans": @"zh-CN", @"zh-Hant": @"zh-TW"}[language] ?: language;
    BOOL region = [language containsString:@"-"];
    AVSpeechSynthesisVoice *best;
    for (AVSpeechSynthesisVoice *voice in AVSpeechSynthesisVoice.speechVoices) {
        if (voice.quality == AVSpeechSynthesisVoiceQualityDefault || ![region ? voice.language : SGDJBaseOf(voice.language) isEqualToString:language]) continue;
        BOOL male = voice.gender == AVSpeechSynthesisVoiceGenderMale && best.gender != AVSpeechSynthesisVoiceGenderMale;
        if (voice.quality > best.quality || (voice.quality == best.quality && male)) best = voice;
    }
    NSString *own = AVSpeechSynthesisVoice.currentLanguageCode;
    return best ?: [AVSpeechSynthesisVoice voiceWithLanguage:[SGDJBaseOf(own) isEqualToString:language] ? own : language];
}

// The pieces of SGDJPieces one after the other: together they take as long, within a fifth (four pieces on a Mac, 2026-12-23).
// On the main queue, and `done` runs there too, with nil when nothing could be said. `times` gets what each piece took. The engine itself is
// asked on another queue: its first use in a launch holds the thread.
static void render(NSArray<NSArray<NSString *> *> *pieces, NSUInteger index, NSString *language, NSMutableData *said, double saidRate, NSMutableArray<NSString *> *times, void (^done)(SGDJClip *clip)) {
    if (index == pieces.count) { done(said.length ? [SGDJClip clip:said rate:saidRate] : nil); return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL foreign = pieces[index].count > 1;
        CFAbsoluteTime asked = CFAbsoluteTimeGetCurrent();
        AVSpeechUtterance *utterance = [AVSpeechUtterance speechUtteranceWithString:pieces[index][0]];
        AVSpeechSynthesisVoice *voice = voiceFor(foreign ? pieces[index][1] : language);
        double looked = CFAbsoluteTimeGetCurrent() - asked;
        utterance.voice = voice;
        utterance.prefersAssistiveTechnologySettings = !foreign;   // the listener's own voice for spoken text, where one is set
        NSMutableData *samples = [NSMutableData data];
        __block double rate = 0, first = 0;
        __block AVSpeechSynthesizer *speaking = [AVSpeechSynthesizer new];   // it says nothing more once it is let go
        [speaking writeUtterance:utterance toBufferCallback:^(AVAudioBuffer *buffer) {
            AVAudioPCMBuffer *pcm = (AVAudioPCMBuffer *)buffer;
            if (pcm.frameLength) {
                if (!rate) first = CFAbsoluteTimeGetCurrent() - asked;
                rate = pcm.format.sampleRate;
                if (pcm.floatChannelData) [samples appendBytes:pcm.floatChannelData[0] length:pcm.frameLength * sizeof(float)];
                else if (pcm.int16ChannelData) for (AVAudioFrameCount i = 0; i < pcm.frameLength; i++) {
                    float value = pcm.int16ChannelData[0][i] / 32768.0f;
                    [samples appendBytes:&value length:sizeof value];
                }
                return;
            }
            // An empty buffer ends the piece, and can come twice.
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!speaking) return;
                speaking = nil;
                [times addObject:[NSString stringWithFormat:@"%@ quality %ld: voice found after %.1f, first sound %.1f, all %.1f s", voice.language, (long)voice.quality, looked, first, CFAbsoluteTimeGetCurrent() - asked]];
                if (rate) [said appendData:SGDJResampled(samples, rate, saidRate ?: rate)];
                render(pieces, index + 1, language, said, saidRate ?: rate, times, done);
            });
        }];
    });
}

#pragma mark - When it speaks

NSString *SGDJVoiceSilence(void) {
    if (!SGFlag(SGKeyVitrineDJVoice, NO)) return @"DJ voice is off";
    return UIAccessibilityIsVoiceOverRunning() ? @"VoiceOver is on" : SGDJSoundTaken();
}

NSString *SGDJSoundTaken(void) {
    // Karaoke, Stage and Lossless put sound of their own in the output, which the voice was not tested with.
    if (SGSingRuns()) return @"Karaoke or Stage is on";
    if (SGFlag(SGKeyLossless, NO)) return @"Lossless is on";
    return SGPlayerFades() ? @"the sleep timer fades the sound" : nil;
}

// Those that are recorded, one of each: about 1 MB together. Main queue.
static SGDJClip *sLeads[SGDJLeads];
static NSArray<NSString *> *sLines[SGDJLeads];   // what they say
static NSString *sTongue;                        // and in which language

static double (^const chance)(void) = ^double { return arc4random_uniform(1u << 30) / (double)(1u << 30); };

static void recordLead(SGDJLead lead) {
    static BOOL under[SGDJLeads];
    NSString *language = SGLanguageInUse();
    if (![language isEqualToString:sTongue]) for (int i = 0; i < SGDJLeads; i++) sLeads[i] = nil;
    sTongue = language;
    if (sLeads[lead] || under[lead] || SGDJVoiceSilence()) return;
    NSString *line = SGDJLeadLine(lead, SGDJSaid(), chance);
    if (!line) return;   // each was said for one of the last sets
    under[lead] = YES;
    sLines[lead] = @[line];
    NSMutableArray<NSString *> *times = [NSMutableArray array];
    render(@[@[SGL(line)]], 0, language, [NSMutableData data], 0, times, ^(SGDJClip *clip) {
        under[lead] = NO;
        if (![language isEqualToString:sTongue]) return;
        sLeads[lead] = clip;
        SGLog(@"vitrine dj: lead %d of %.1f s recorded, %@", (int)lead, clip.length, times.firstObject);
    });
}

void SGDJVoiceWake(void) {
    static BOOL woken;
    if (woken || SGDJVoiceSilence()) return;
    woken = YES;
    recordLead(SGDJLeadGreeting);
}

SGDJClip *SGDJTakeLead(SGDJLead lead) {
    SGDJClip *clip = [sTongue isEqualToString:SGLanguageInUse()] ? sLeads[lead] : nil;
    if (clip) SGDJSay(sLines[lead]);
    if (clip) sLeads[lead] = nil;   // the next one is recorded with the next set
    return clip;
}

void SGDJRecord(SGDJSet *set, SGDJFacts facts, NSDictionary<NSString *, NSString *> *names, dispatch_block_t done) {
    NSString *song = set.songs[0];
    NSMutableDictionary<NSString *, NSString *> *all = [NSMutableDictionary dictionaryWithDictionary:names];
    CFAbsoluteTime asked = CFAbsoluteTimeGetCurrent();
    __block double named = 0, sung = 0;
    set.singing = -1;
    dispatch_group_t group = dispatch_group_create();
    if (!all[@"song"] || !all[@"artist"]) {
        dispatch_group_enter(group);
        SGSpotifyMetadata(SGMetadataRequest(@[song], @[@(SGMetadataTrack)]), ^(NSData *data, NSInteger status, NSError *error) {
            SGMetadataEach(data, ^(NSString *uri, uint64_t kind, NSArray<SGPBField *> *track) {
                all[@"song"] = SGDJSpokenTitle(SGPBText(SGPBFirst(track, kTrackName)));
                all[@"artist"] = SGPBText(SGPBFirst(SGPBParse(SGPBFirst(track, kTrackArtist).payload), kArtistName));
            });
            named = CFAbsoluteTimeGetCurrent() - asked;
            dispatch_group_leave(group);
        });
    }
    dispatch_group_enter(group);
    NSString *lyrics = [NSString stringWithFormat:@"color-lyrics/v2/track/%@?format=json&vocalRemoval=false&market=from_token", [song componentsSeparatedByString:@":"].lastObject];
    SGSpotifyJSON(lyrics, ^(id json, NSInteger status) {
        sung = CFAbsoluteTimeGetCurrent() - asked;
        set.singing = SGDJSingingStart(json);
        dispatch_group_leave(group);
    });
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        if (!all[@"song"] || !all[@"artist"]) {
            SGLog(@"vitrine dj: Spotify did not name the first song of a set");
            done();
            return;
        }
        NSArray<NSString *> *lines = set.lines = SGDJIntroduction(facts, SGDJSaid(), chance);
        NSMutableArray<NSString *> *shown = [NSMutableArray array], *times = [NSMutableArray array];
        for (NSString *line in lines) [shown addObject:SGL(line)];
        render(SGDJPieces([shown componentsJoinedByString:@" "], all, set.spoken), 0, set.spoken, [NSMutableData data], 0, times, ^(SGDJClip *clip) {
            SGLog(@"vitrine dj: an introduction of %.1f s was ready after %.1f s: name %.1f, lyrics %.1f; %@", clip.length, CFAbsoluteTimeGetCurrent() - asked, named, sung, [times componentsJoinedByString:@"; "]);
            set.clip = clip;
            done();
            for (int lead = 0; lead < SGDJLeads; lead++) recordLead(lead);
        });
    });
}
