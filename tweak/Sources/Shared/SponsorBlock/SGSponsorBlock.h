// SponsorBlock for Spotify podcast episodes.
// Ported from EeveeSpotify Reincarnated (GPL-3.0) and Spot-SponsorBlock-Extension.

#import <UIKit/UIKit.h>

#define SGKeySponsorBlockEnabled          @"spotifyglass.sponsorblock.enabled"
#define SGKeySponsorBlockOverlay          @"spotifyglass.sponsorblock.overlay"
#define SGKeySponsorBlockShowToast        @"spotifyglass.sponsorblock.showToast"
#define SGKeySponsorBlockToastDuration    @"spotifyglass.sponsorblock.toastDuration"
#define SGKeySponsorBlockPromptDuration   @"spotifyglass.sponsorblock.promptDuration"
#define SGKeySponsorBlockHaptics          @"spotifyglass.sponsorblock.haptics"
#define SGKeySponsorBlockMinDuration      @"spotifyglass.sponsorblock.minDuration"
#define SGKeySponsorBlockRespectManual    @"spotifyglass.sponsorblock.respectManualSeek"
#define SGKeySponsorBlockSkipCount        @"spotifyglass.sponsorblock.skipCount"
#define SGKeySponsorBlockTimeSaved        @"spotifyglass.sponsorblock.timeSaved"
#define SGKeySponsorBlockServerURL        @"spotifyglass.sponsorblock.serverURL"

#define SGSponsorBlockPromptDurationInfinite 65.0

typedef NS_ENUM(NSInteger, SGSponsorBlockBehavior) {
    SGSponsorBlockBehaviorSkip = 0,
    SGSponsorBlockBehaviorPrompt = 1,
    SGSponsorBlockBehaviorShowOnly = 2,
    SGSponsorBlockBehaviorOff = 3,
};

@interface SGSponsorBlockSegment : NSObject
@property (nonatomic) double start;
@property (nonatomic) double end;
@property (nonatomic, copy) NSString *category;
@property (nonatomic, copy) NSString *actionType;
@property (nonatomic, copy) NSString *uuid;
@property (nonatomic) BOOL draft;   // marked on this phone and not sent, drawn outlined
- (NSTimeInterval)duration;
@end

NSArray<NSString *> *SGSponsorBlockAllCategories(void);
SGSponsorBlockBehavior SGSponsorBlockCategoryBehavior(NSString *category);
void SGSetSponsorBlockCategoryBehavior(NSString *category, SGSponsorBlockBehavior behavior);
void SGResetSponsorBlockCategoriesToDefaults(void);

UIColor *SGSponsorBlockCategoryColor(NSString *category);
void SGSetSponsorBlockCategoryColor(NSString *category, NSInteger rgb);
void SGResetSponsorBlockCategoryColors(void);
NSString *SGSponsorBlockCategoryDisplayName(NSString *category);

BOOL SGSponsorBlockSubSwitchEnabled(NSString *key);

NSUInteger SGSponsorBlockSkipCount(void);
NSTimeInterval SGSponsorBlockTimeSaved(void);
NSString *SGSponsorBlockFormattedTimeSaved(void);
// A length of time as that writes it.
NSString *SGFormattedTimeSaved(NSTimeInterval saved);
void SGRecordSponsorBlockSkip(NSTimeInterval duration);
void SGUndoRecordSponsorBlockSkip(NSTimeInterval duration);
void SGResetSponsorBlockStats(void);

NSTimeInterval SGSponsorBlockToastDuration(void);
void SGSetSponsorBlockToastDuration(NSTimeInterval duration);

NSTimeInterval SGSponsorBlockPromptDuration(void);
void SGSetSponsorBlockPromptDuration(NSTimeInterval duration);

NSTimeInterval SGSponsorBlockMinDuration(void);
void SGSetSponsorBlockMinDuration(NSTimeInterval duration);

NSString *SGSponsorBlockSummary(void);
UIViewController *SGSponsorBlockSettingsPage(void);

void SGSponsorBlockStart(void);
void SGSponsorBlockPreferencesDidChange(void);
// Fetches the episode's segments again, after a submission or a vote.
void SGSponsorBlockReload(void);
void SGSponsorBlockSeek(double seconds);
// The mod is about to step back from `from` to `to` in the episode playing: returns where to, which is no earlier than the
// end of a segment that would be skipped again, and does not take the seek for the listener's.
double SGSponsorBlockStepBack(double from, double to);

NSString *SGSponsorBlockServerURL(void);
void SGSetSponsorBlockServerURL(NSString *url);

