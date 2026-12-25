#import <Foundation/Foundation.h>

// How Spotify's DJ circle takes the loudness of a voice (PlayerVoiceCircle.x): a value of 0 to 255 for each 0.04 s.
static const double kSGVoiceLevelLength = 0.04;
// `samples` are floats, `rate` of them a second. One byte a value: the root mean square, 255 for a full scale of 1.
NSData *SGVoiceLevels(NSData *samples, double rate);
// spotify.analyzer_esperanto.proto.LoudnessResponse: loudness (1, repeated int32) and playback_id (2, string).
NSData *SGVoiceLoudnessResponse(NSData *levels, NSString *playbackId);
