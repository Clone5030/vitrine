// Album redesign: how often each track was played on Spotify, on the row's second line, where Spotify's artist page has it.
// Off until switched on, as the Music app's rows have a title alone. The counts are Spotify's own
// (Shared/SpotifyMetadata), asked for once a page, and matched to a row by the track's id, which ends the
// identifier of its ⋯.
//
// The line is a label of the mod's on the row, over the place of Spotify's artists, which go by alpha (AlbumRows.x): the
// count alone where the artists only repeat the album's, else before them.
#import <stdatomic.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"
#import "Album.h"

static NSString *const kTrack = @"spotify:track:";
// The second line is kept free this long for counts to come: offline, Spotify's servers are never asked.
static const NSTimeInterval kWait = 5;
// Counts that did not come are asked for again as a row is laid out, this long after the last time.
static const NSTimeInterval kAgain = 30;

static char kCountsKey, kLabelKey, kMoreKey;

@interface SGRAlbumPlays : NSObject
@property (nonatomic, copy) NSString *albumID;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *counts;   // by track id, written out; nil while the rows wait for them
@property (nonatomic) CFTimeInterval askedAt;
@property (nonatomic) BOOL answered;
@end
@implementation SGRAlbumPlays
@end

// The switch applies at once, and a page left open in another tab has no pass when it comes back: every open one is laid
// out when the switch changes, which asks for its counts or lets go of them.
static void followSwitch(UIView *page) {
    static NSHashTable<UIView *> *pages;
    static atomic_bool seen;
    if (!pages) {
        pages = [NSHashTable weakObjectsHashTable];
        atomic_store(&seen, SGFlag(SGRKeyAlbumPlayCounts, NO));
        [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:nil queue:nil
                                                    usingBlock:^(NSNotification *note) {
            SGPrefsChanged();
            bool now = SGFlag(SGRKeyAlbumPlayCounts, NO);
            if (atomic_exchange(&seen, now) == now) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                for (UIView *open in pages) [open setNeedsLayout];
            });
        }];
    }
    [pages addObject:page];
}

static void ask(UIView *page, SGRAlbumPlays *plays) {
    plays.askedAt = CACurrentMediaTime();
    __weak UIView *weakPage = page;
    __weak SGRAlbumPlays *weakPlays = plays;
    SGSpotifyPlayCounts([@"spotify:album:" stringByAppendingString:plays.albumID], ^(NSDictionary<NSString *, NSNumber *> *counts) {
        SGRAlbumPlays *now = weakPlays;
        if (!now || objc_getAssociatedObject(weakPage, &kCountsKey) != now || now.answered) return;
        now.answered = counts != nil;
        if (!counts && now.counts) return;   // the rows wait no more
        NSMutableDictionary<NSString *, NSString *> *written = [NSMutableDictionary dictionary];
        [counts enumerateKeysAndObjectsUsingBlock:^(NSString *uri, NSNumber *count, BOOL *stop) {
            written[[uri substringFromIndex:kTrack.length]] = [NSNumberFormatter localizedStringFromNumber:count numberStyle:NSNumberFormatterDecimalStyle];
        }];
        now.counts = written;
        SGRAlbumLayRows(weakPage);
    });
}

void SGRAlbumAskCounts(UIView *page, NSString *albumID) {
    followSwitch(page);
    SGRAlbumPlays *plays = objc_getAssociatedObject(page, &kCountsKey);
    if (!SGFlag(SGRKeyAlbumPlayCounts, NO)) {
        if (!plays) return;
        objc_setAssociatedObject(page, &kCountsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGRAlbumLayRows(page);
        return;
    }
    if ([plays.albumID isEqualToString:albumID]) return;
    plays = [SGRAlbumPlays new];
    plays.albumID = albumID;
    objc_setAssociatedObject(page, &kCountsKey, plays, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ask(page, plays);
    if (plays.counts) return;
    __weak UIView *weakPage = page;
    __weak SGRAlbumPlays *weakPlays = plays;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kWait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!weakPage || !weakPlays || weakPlays.counts) return;
        weakPlays.counts = @{};
        SGRAlbumLayRows(weakPage);
    });
}

NSString *SGRAlbumCountOf(UIView *page, UIView *row, BOOL *coming) {
    SGRAlbumPlays *plays = objc_getAssociatedObject(page, &kCountsKey);
    *coming = plays && !plays.counts;
    if (plays && !plays.answered && CACurrentMediaTime() - plays.askedAt >= kAgain) {
        plays.askedAt = CACurrentMediaTime();
        // Not in the row's own pass: one that another page got meanwhile answers at once and lays the rows out.
        dispatch_async(dispatch_get_main_queue(), ^{ ask(page, plays); });
    }
    if (!plays.counts.count) return nil;
    NSString *more = SGRFindByIdentifier(row, @"Components.UI.ContextMenuButton*", &kMoreKey).accessibilityIdentifier;
    NSString *trackID = [more componentsSeparatedByString:@"-"].lastObject;
    return trackID ? plays.counts[trackID] : nil;
}

UIView *SGRAlbumLayCount(UIView *row, UILabel *artists, NSString *text, CGFloat end) {
    UILabel *label = (UILabel *)SGLazyChild(row, &kLabelKey, ^UIView *{
        UILabel *made = [UILabel new];
        made.isAccessibilityElement = NO;
        made.textColor = SGRPageSecondary();
        return made;
    });
    BOOL rtl = row.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    label.textAlignment = rtl ? NSTextAlignmentRight : NSTextAlignmentLeft;
    if (![label.font isEqual:artists.font]) label.font = artists.font;
    if (![label.text isEqualToString:text]) label.text = text;
    CGRect place = [artists convertRect:artists.bounds toView:row];
    CGFloat start = rtl ? CGRectGetMaxX(place) : place.origin.x;
    CGRect frame = CGRectMake(MIN(start, end), place.origin.y, fabs(end - start), place.size.height);
    if (!CGRectEqualToRect(label.frame, frame)) label.frame = frame;
    if (label.superview != row) [row addSubview:label];
    label.hidden = NO;
    return label;
}
