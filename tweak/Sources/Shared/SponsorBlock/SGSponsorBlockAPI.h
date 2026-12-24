// SponsorBlock API client for Spotify podcast skip segments.
// Ported from EeveeSpotify Reincarnated (GPL-3.0) and Spot-SponsorBlock-Extension.
#import <Foundation/Foundation.h>
#import "SGSponsorBlock.h"

// Whether SGSetSponsorBlockServerURL would keep `text` as typed: an https address with a host, or nothing, which
// is the default server. Anything else would be stored as the default.
BOOL SGSponsorBlockServerURLIsValid(NSString *text);

@interface SGSponsorBlockAPI : NSObject

+ (void)forgetCachedSegments;

// The skip segments the server gave for the episode last time, from disk, for the time until it answers again and for when
// it cannot be reached. Empty when none were saved or they are over 30 days old. On the main queue.
+ (void)savedSegmentsForEpisode:(NSString *)episodeID
                     categories:(NSArray<NSString *> *)categories
                     completion:(void (^)(NSArray<SGSponsorBlockSegment *> *segments))completion;

// `actionTypes` nil asks as the server does by default, for "skip" segments only. "full" also keeps the
// server's 0 to 0 segments over a whole episode. The answer for "skip" alone is saved.
+ (void)fetchSegmentsForEpisode:(NSString *)episodeID
                     categories:(NSArray<NSString *> *)categories
                    actionTypes:(NSArray<NSString *> *)actionTypes
                     completion:(void (^)(NSArray<SGSponsorBlockSegment *> *segments, NSError *error))completion;

@end
