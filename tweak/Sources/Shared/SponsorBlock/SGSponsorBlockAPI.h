// SponsorBlock API client for Spotify podcast skip segments.
// Ported from EeveeSpotify Reincarnated (GPL-3.0) and Spot-SponsorBlock-Extension.
#import <Foundation/Foundation.h>
#import "SGSponsorBlock.h"

// Whether SGSetSponsorBlockServerURL would keep `text` as typed: an https address with a host, or nothing, which
// is the default server. Anything else would be stored as the default.
BOOL SGSponsorBlockServerURLIsValid(NSString *text);

@interface SGSponsorBlockAPI : NSObject

+ (void)forgetCachedSegments;

// `actionTypes` nil asks as the server does by default, for "skip" segments only. "full" also keeps the
// server's 0 to 0 segments over a whole episode.
+ (void)fetchSegmentsForEpisode:(NSString *)episodeID
                     categories:(NSArray<NSString *> *)categories
                    actionTypes:(NSArray<NSString *> *)actionTypes
                     completion:(void (^)(NSArray<SGSponsorBlockSegment *> *segments, NSError *error))completion;

@end
