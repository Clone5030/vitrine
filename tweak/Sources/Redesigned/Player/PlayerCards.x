// Player redesign: nothing is kept under the player. Every card (about the artist, videos, SongDNA,
// events, explore, credits, merch, the lyrics card, anything Spotify adds later) reports no height, so
// the list closes up around it and the player is one screen; PlayerScroll.x closes off the gaps the
// list leaves between them, and the lyrics come to the player itself (PlayerLyrics.x) instead of
// waiting on a card below it.
//
// A block on everything rather than a list of what to drop: the server decides which cards a track
// gets, and a new kind should not turn up under a redesigned player. The collapse is the one
// Native/Player/PlayerDeclutter.x has shipped.
//
// Tree (trees/clean/player/01.txt:385, lyrics/01.txt:996-999): every card is an Element_List.CollectionViewCell
// whose first subview is an ElementContentView naming NowPlaying_ScrollAPI, then an ElementView, then
// the card's own root: CreatorBiographyCardLayout, song-dna-npv-card, Lyrics_CardElementImpl.CardView
// id=lyrics-card-view and so on (all ten player snapshots). The cells of lists inside a card
// (WatchFeed's) name WatchFeed_ComponentAPI instead, so they are left to their card.
//
// A music video's player is as high as its parts (ModeRendererSpaceSaver): the header, the video at 16:9 and the units,
// so that the cards show under it. With no cards that is an empty stretch under controls that stand too high, so it is as
// high as the screen again, its units end where a song's do, and the video has the cover's band.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Player/PlayerState.h"
#import "Player.h"

static BOOL isPlayerCard(UIView *content) {
    return SGClassNamed(object_getClass(content), @"NowPlaying_ScrollAPI");
}

#pragma mark - a music video's player

// What Spotify leaves under a song's units, as a share of the player's height (61 of 874, 67 of 956).
static const CGFloat kUnderUnits = 0.07;

static NSString *const kUnits = @"npv.bottomStackView";
static char kPlayerKey, kShapeKey, kGapKey;   // the last two on the foot, which every video's player has a new one of

// The units of a player as high as its parts hang from its own bottom; a song's hang from a spacer.
static NSLayoutConstraint *footIn(UIView *host) {
    for (NSLayoutConstraint *c in host.constraints)
        if (c.secondItem == host && c.firstAttribute == NSLayoutAttributeBottom && c.secondAttribute == NSLayoutAttributeBottom && [c.firstItem isKindOfClass:UIStackView.class]) return c;
    return nil;
}

// The video's height by its width.
static NSLayoutConstraint *shapeIn(UIView *host) {
    for (UIView *view in host.subviews)
        for (NSLayoutConstraint *c in view.constraints)
            if (c.firstItem == view && c.secondItem == view && c.firstAttribute == NSLayoutAttributeHeight && c.secondAttribute == NSLayoutAttributeWidth) return c;
    return nil;
}

// A podcast's video, an iPad's column and a phone on its side scroll on as Spotify has them.
static BOOL isMusicVideo(UIView *host) {
    return [SGURIString(SGPlayerState().track.URI) hasPrefix:@"spotify:track:"] && host.traitCollection.horizontalSizeClass != UIUserInterfaceSizeClassRegular
        && host.traitCollection.verticalSizeClass != UIUserInterfaceSizeClassCompact;
}

// Lets the parts take the height given, and gives them Spotify's back once the same player shows something else.
static void stretch(UIView *host, NSLayoutConstraint *foot, BOOL on, CGFloat height) {
    NSNumber *gap = objc_getAssociatedObject(foot, &kGapKey);
    if (!on && !gap) return;
    NSLayoutConstraint *shape = objc_getAssociatedObject(foot, &kShapeKey) ?: shapeIn(host);
    if (!gap) {
        objc_setAssociatedObject(foot, &kGapKey, @(foot.constant), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGLog(@"redesign player: a music video's player from %.0f high to %.0f", host.bounds.size.height, height);
    }
    if (shape) objc_setAssociatedObject(foot, &kShapeKey, shape, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (shape.active == on) shape.active = !on;
    CGFloat constant = on ? -round(height * kUnderUnits) : gap.doubleValue;
    if (foot.constant != constant) foot.constant = constant;
    // The name a song's units have, which their rows are spaced by (PlayerRows.m).
    ((UIView *)foot.firstItem).accessibilityIdentifier = on ? kUnits : nil;
    if (!on) objc_setAssociatedObject(foot, &kGapKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// The player is the list's header. Spotify adds up its height itself and gives the list that, so the list's word stands
// and the header is made higher after it: under it there is nothing.
%hook _TtC12Element_List21SupplementaryItemView
- (void)layoutSubviews {
    UIView *item = (UIView *)self, *list = item.superview;
    if ([list.accessibilityIdentifier isEqualToString:@"scrolling_npv_collection_view_accessibility_identifier"]) {
        UIView *host = SGRFindByIdentifier(item, @"SPTNowPlayingView", &kPlayerKey);
        NSLayoutConstraint *foot = footIn(host);
        CGRect frame = item.frame;
        frame.size.height = list.bounds.size.height;
        BOOL on = foot && isMusicVideo(host);
        if (foot) stretch(host, foot, on, frame.size.height);
        if (on && !CGRectEqualToRect(item.frame, frame)) item.frame = frame;
    }
    %orig;
}
%end

#pragma mark - the cards

%hook _TtC12Element_List18CollectionViewCell
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes {
    UICollectionViewLayoutAttributes *result = %orig;
    UIView *cell = (UIView *)self;
    UIView *content = cell.subviews.firstObject;
    if (!content || !isPlayerCard(content)) return result;
    result.size = CGSizeMake(result.size.width, 0);
    cell.clipsToBounds = YES;

    // By class, so a sizing pass builds the name only for its log line.
    static NSMutableSet *logged;
    if (!logged) logged = [NSMutableSet set];
    UIView *root = content.subviews.firstObject.subviews.firstObject;
    id kind = (id)root.class ?: NSNull.null;
    if (![logged containsObject:kind]) {
        [logged addObject:kind];
        SGLog(@"redesign player: collapsed card root %@ (%lu kinds so far)", root ? NSStringFromClass(root.class) : @"nothing yet", (unsigned long)logged.count);
    }
    return result;
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[@"_TtC12Element_List18CollectionViewCell", @"_TtC12Element_List21SupplementaryItemView"]);
}
