// The calls SleepTimer.m makes of PodcastChapters.h, without networking; main.m answers them.
#import <Foundation/Foundation.h>
#import "Headers/SPTPlayer.h"

extern NSNotificationName const SGPodcastChaptersDidLoadNotification;

@interface SGPodcastChapter : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic) NSInteger startMs;
@property (nonatomic) NSInteger endMs;
@end

NSArray<SGPodcastChapter *> *SGPodcastChaptersForURI(NSString *episodeURI);
BOOL SGPodcastChaptersFailedForURI(NSString *episodeURI);
void SGPodcastChaptersPrefetch(NSString *episodeURI);
SGPodcastChapter *SGPodcastChapterAt(SPTPlayerState *state, NSInteger positionMs);
void SGPodcastChapterTrace(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
