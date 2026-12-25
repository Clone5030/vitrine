// Artist: hides parts of the artist page, one switch each in Mod Settings > Home & Library > Artist.
//
// Trees (trees/continuous/*.txt): the page is a CreativeWorkPlatform TemplateView with the
// identifier creator-page. Its header is an ImageHeaderView whose badge, listeners and buttons carry
// accessibility identifiers. Below the Music/Video tabs every row is an Element_List cell: a titled
// section is one cell for its heading (SectionHeadingHome), then its tracks, carousel or card, then
// a 16pt spacer, each a cell of its own.
//
// Only the heading names the section, so the list remembers the heading above every cell it sizes
// and a hidden section's cells all answer height 0, down to the next heading. The headings are
// told apart by their English titles.
#import <objc/runtime.h>
#import <CoreImage/CoreImage.h>
#import "Core/SGCore.h"
#import "Artist.h"

static BOOL onArtistPage(UIView *view) {
    for (UIView *v = view.superview; v; v = v.superview) {
        if ([v.accessibilityIdentifier isEqualToString:@"creator-page"]) return YES;
    }
    return NO;
}

#pragma mark - header

static const struct { __unsafe_unretained NSString *ident, *key; } buttons[] = {
    {@"Components.UI.WatchFeedEntityExplorerButton", SGHideArtistExplore},
    {@"Curation.FollowButtonElementKit.FollowButton", SGHideArtistFollow},
    {@"Components.UI.ContextMenuButton", SGHideArtistMore},
    {@"Components.UI.ShuffleButton", SGHideArtistShuffle},
};
enum { kButtons = sizeof(buttons) / sizeof(buttons[0]) };

// The header's parts, each remembered on the header once found (Core/SGViewTree.h).
static char kBadgeKey, kMetadataKey, kTitleKey, kArtworkKey, kButtonKeys[kButtons];
static NSString *const kBadge = @"ImageHeaderView.VerifiedBadge", *const kMetadata = @"Components.Header.UI.Metadata";

// The identifier sits on the button; the action is the view the button row arranges around it.
static UIView *actionHolding(UIView *button, UIView *header) {
    for (UIView *v = button; v.superview && v.superview != header; v = v.superview) {
        if (v.superview.superview == header) return v;
        if (SGClassNamed(v.superview.class, @"OverflowStackView")) return v;
    }
    return nil;
}

static void applyHeader(UIView *header) {
    // Every part with a switch on, looked for in one walk; hiding one changes no view's place or identifier.
    BOOL hideBadge = SGHidden(SGHideArtistVerified), hideListeners = SGHidden(SGHideArtistListeners);
    NSString *idents[kButtons + 2];
    const void *keys[kButtons + 2];
    NSUInteger count = 0;
    if (hideBadge) {
        idents[count] = kBadge;
        keys[count++] = &kBadgeKey;
    }
    if (hideListeners) {
        idents[count] = kMetadata;
        keys[count++] = &kMetadataKey;
    }
    for (size_t i = 0; i < kButtons; i++) {
        if (!SGHidden(buttons[i].key)) continue;
        idents[count] = buttons[i].ident;
        keys[count++] = &kButtonKeys[i];
    }
    if (!count) {
        // Downloads are independent of the optional artist visibility switches.
        SGArtistUpdateDownloads(header);
        return;
    }
    UIView *found[count];
    SGFindIdentifiers(header, count, idents, keys, found);

    NSUInteger at = 0;
    if (hideBadge) found[at++].hidden = YES;
    // Its AutoLayoutStackView traps like OverflowStackView below once the label goes hidden.
    if (hideListeners) found[at++].alpha = 0;
    for (; at < count; at++) {
        UIView *action = actionHolding(found[at], header);
        if (!action) continue;
        // OverflowStackView traps in updateConstraints once its views go hidden (crash 2026-09-15),
        // so those only turn invisible and keep their place.
        if (SGClassNamed(action.superview.class, @"OverflowStackView")) {
            action.alpha = 0;
            action.userInteractionEnabled = NO;
        } else {
            action.hidden = YES;
        }
    }
    SGArtistUpdateDownloads(header);
}

static CGFloat bottomOf(UIView *v) {
    return v.center.y + CGRectGetHeight(v.bounds) / 2;
}

static UIView *childOfHeader(UIView *view, UIView *header) {
    for (UIView *v = view; v; v = v.superview) {
        if (v.superview == header) return v;
    }
    return nil;
}

// The header keeps Spotify's height, so the room the hidden badge and listeners leave is given to
// the photo: the title block slides down to sit where the lowest of them sat. Transforms, because
// the header's stack views crash on anything that changes their layout.
static void closeUpTitle(UIView *header) {
    // The badge first: an artist without one is left alone before anything else is looked for.
    UIView *badge = SGFindIdentifier(header, kBadge, &kBadgeKey);
    if (!badge || badge.superview != header) return;
    UIView *title = childOfHeader(SGFindIdentifier(header, @"Encore.AdaptiveTitle", &kTitleKey), header);
    UIView *listeners = SGFindIdentifier(header, kMetadata, &kMetadataKey);
    UIView *metadata = childOfHeader(listeners, header);
    if (!title || !metadata) return;

    // Walks up from the listeners' line: each shown line lands on the bottom edge the line under it
    // left free, keeping its own gap to the line above.
    CGFloat edge = listeners.alpha > 0 ? bottomOf(badge) : bottomOf(metadata);
    CGFloat move = 0;
    if (!badge.hidden) {
        move = edge - bottomOf(badge);
        badge.transform = CGAffineTransformMakeTranslation(0, move);
        edge = bottomOf(title) + move;
    }
    title.transform = CGAffineTransformMakeTranslation(0, MAX(0, edge - bottomOf(title)));
}

#pragma mark - photo fade

// The photo sits in a clipping view shorter than the header, and Spotify's gradient over it is cut by
// the same clip, so the picture ends in a straight line well above the buttons. With the switch on,
// the photo's lower part dissolves into a blurred copy of itself that reaches the header's bottom
// and fades out there.

// The blurred copy is drawn from a small version of the photo: blurred this much, the full size adds no detail
// and only costs time. The sigma is scaled with the picture, so the look is the one a blur of the full size gives.
static const CGFloat kBlurSide = 256;

static UIImage *blurred(UIImage *image) {
    static CIContext *context;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ context = [CIContext contextWithOptions:nil]; });
    CIImage *input = [CIImage imageWithCGImage:image.CGImage];
    if (!input) return nil;
    CGFloat sigma = MAX(input.extent.size.width / 18, 6);
    CGFloat scale = MIN(1, kBlurSide / MAX(input.extent.size.width, input.extent.size.height));
    if (scale < 1) input = [input imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
    CIImage *output = [[input imageByClampingToExtent] imageByApplyingGaussianBlurWithSigma:sigma * scale];
    CGImageRef cg = [context createCGImage:[output imageByCroppingToRect:input.extent] fromRect:input.extent];
    if (!cg) return nil;
    UIImage *result = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    return result;
}

static CAGradientLayer *fadeMask(CALayer *host, NSArray<NSNumber *> *locations) {
    CAGradientLayer *mask = [host.mask isKindOfClass:CAGradientLayer.class] ? (CAGradientLayer *)host.mask : nil;
    if (!mask) {
        mask = [CAGradientLayer layer];
        mask.colors = @[(id)UIColor.blackColor.CGColor, (id)UIColor.blackColor.CGColor, (id)UIColor.clearColor.CGColor];
        host.mask = mask;
    }
    // Every layout of the header comes here, so only a changed value is written.
    if (![mask.locations isEqualToArray:locations]) mask.locations = locations;
    if (!CGRectEqualToRect(mask.frame, host.bounds)) mask.frame = host.bounds;
    return mask;
}

static void applyPhotoFade(UIView *header) {
    if (!SGFlag(SGKeyArtistPhotoFade, NO)) return;
    UIView *artwork = SGFindIdentifier(header, @"Components.Header.UI.ArtworkImage", &kArtworkKey);
    UIView *clip = childOfHeader(artwork, header);
    if (!artwork || !clip || clip == artwork) return;
    UIImageView *source = (UIImageView *)SGFirstView(artwork, ^BOOL(UIView *v) {
        return [v isKindOfClass:UIImageView.class] && ((UIImageView *)v).image;
    });

    static char backdropKey, sourceKey;
    UIImageView *backdrop = objc_getAssociatedObject(header, &backdropKey);
    if (!backdrop) {
        backdrop = [[UIImageView alloc] init];
        backdrop.contentMode = UIViewContentModeScaleAspectFill;
        backdrop.clipsToBounds = YES;
        backdrop.userInteractionEnabled = NO;
        UIView *shade = [[UIView alloc] init];
        shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.3];
        shade.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [backdrop addSubview:shade];
        objc_setAssociatedObject(header, &backdropKey, backdrop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (header.subviews.firstObject != backdrop) [header insertSubview:backdrop atIndex:0];
    UIImage *image = source.image;
    if (image && objc_getAssociatedObject(header, &sourceKey) != image) {
        // The blur runs off the main thread. The photo is kept under sourceKey while it runs, so later layout
        // passes do not start it again, and its result is shown only if the header still holds that photo.
        // Until then the backdrop keeps what it showed, as it does while the photo loads.
        objc_setAssociatedObject(header, &sourceKey, image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIView *weakHeader = header;
        __weak UIImageView *weakBackdrop = backdrop;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            UIImage *soft = blurred(image);
            dispatch_async(dispatch_get_main_queue(), ^{
                UIView *liveHeader = weakHeader;
                UIImageView *liveBackdrop = weakBackdrop;
                if (!liveHeader || !liveBackdrop || objc_getAssociatedObject(liveHeader, &sourceKey) != image) return;
                // A photo that could not be blurred leaves no backdrop, and is not tried again at every layout.
                liveBackdrop.image = soft;
            });
        });
    }

    // Every layout of the header comes here, so only a changed value is written.
    static NSArray<NSNumber *> *backdropStops, *clipStops;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        backdropStops = @[@0, @0.7, @1];
        clipStops = @[@0, @0.55, @1];
    });
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGRect photo = [artwork convertRect:artwork.bounds toView:header];
    CGFloat side = MAX(CGRectGetWidth(photo), CGRectGetHeight(header.bounds));
    CGRect frame = CGRectMake(CGRectGetMidX(photo) - side / 2, 0, side, CGRectGetHeight(header.bounds));
    if (!CGRectEqualToRect(backdrop.frame, frame)) backdrop.frame = frame;
    UIView *shade = backdrop.subviews.firstObject;
    if (!CGRectEqualToRect(shade.frame, backdrop.bounds)) shade.frame = backdrop.bounds;
    CGFloat alpha = MIN(1, MAX(0, artwork.alpha));
    if (backdrop.alpha != alpha) backdrop.alpha = alpha;
    fadeMask(backdrop.layer, backdropStops);
    fadeMask(clip.layer, clipStops);
    [CATransaction commit];
}

%hook _TtC35CreativeWorkPlatform_ImageHeaderKit15ImageHeaderView
- (void)layoutSubviews {
    %orig;
    applyHeader((UIView *)self);
    closeUpTitle((UIView *)self);
    applyPhotoFade((UIView *)self);
}
%end

// The buttons arrive after the header has laid out, and a row that keeps its size never lays the
// header out again.
static Class sg_imageHeaderClass;

%hook UIStackView
- (void)layoutSubviews {
    %orig;
    UIView *header = self.superview;
    if (!sg_imageHeaderClass || ![header isKindOfClass:sg_imageHeaderClass]) return;
    applyHeader(header);
    closeUpTitle(header);
}
%end

#pragma mark - tab bar

// Trees (trees/continuous/1.txt): the strip (Components.UI.TabsSectionHeading) sits above a paging
// scroll view holding one list per tab. The strip lives in a LegacyUI AutoLayoutStackView, so it
// goes invisible rather than hidden; the pages move up into its place and stop swiping, which
// leaves the Music list.
static void hideTabBar(UIView *strip) {
    strip.alpha = 0;
    strip.userInteractionEnabled = NO;
    for (UIView *v in strip.superview.subviews) {
        if (![v isKindOfClass:UIScrollView.class]) continue;
        ((UIScrollView *)v).scrollEnabled = NO;
        v.transform = CGAffineTransformMakeTranslation(0, -CGRectGetHeight(strip.bounds));
    }
}

%hook _TtCOOOE16PodcastUI_ECMKitO19LegacyUI_ECMCoreKit10Components18TabsSectionHeading2UI7Private9TabButton
- (void)layoutSubviews {
    %orig;
    if (!SGHidden(SGHideArtistTabBar)) return;
    for (UIView *v = ((UIView *)self).superview; v; v = v.superview) {
        if (![v.accessibilityIdentifier isEqualToString:@"Components.UI.TabsSectionHeading"]) continue;
        if (onArtistPage(v)) hideTabBar(v);
        return;
    }
}
%end

#pragma mark - sections

static const struct { __unsafe_unretained NSString *title, *key; BOOL prefix; } sections[] = {
    {@"Popular", SGHideArtistPopular, NO},
    {@"Artist pick", SGHideArtistPick, NO},
    {@"Popular releases", SGHideArtistReleases, NO},
    {@"Featuring ", SGHideArtistFeaturing, YES},
    {@"Music videos", SGHideArtistVideos, NO},
    {@"Watch more from ", SGHideArtistVideos, YES},
    {@"About", SGHideArtistAbout, NO},
    {@"Artist playlists", SGHideArtistPlaylists, NO},
    {@"Fans also like", SGHideArtistFansAlsoLike, NO},
    {@"Appears on", SGHideArtistAppearsOn, NO},
    {@"Discovered on", SGHideArtistDiscoveredOn, NO},
};

static BOOL sectionHidden(NSString *title) {
    for (size_t i = 0; i < sizeof(sections) / sizeof(sections[0]); i++) {
        NSString *wanted = sections[i].title;
        BOOL match = sections[i].prefix
            ? [title rangeOfString:wanted options:NSCaseInsensitiveSearch | NSAnchoredSearch].location != NSNotFound
            : [title caseInsensitiveCompare:wanted] == NSOrderedSame;
        if (match) return SGHidden(sections[i].key);
    }
    return NO;
}

static BOOL anySectionSwitch(void) {
    for (size_t i = 0; i < sizeof(sections) / sizeof(sections[0]); i++) {
        if (SGHidden(sections[i].key)) return YES;
    }
    return NO;
}

static BOOL anyRowSwitch(void) {
    return SGHidden(SGHideArtistLikedSongs) || anySectionSwitch();
}

static NSNumber *cellKey(NSInteger section, NSInteger item) {
    return @(((uint64_t)(uint32_t)section << 32) | (uint32_t)item);
}

static BOOL onArtistList(UICollectionView *list) {
    static char kOnArtistListKey;
    NSNumber *cached = objc_getAssociatedObject(list, &kOnArtistListKey);
    if (cached) return cached.boolValue;
    BOOL on = onArtistPage(list);
    if (list.window) objc_setAssociatedObject(list, &kOnArtistListKey, @(on), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return on;
}

// The heading's title, or @"" for a cell that is not a heading.
static NSString *headingIn(UIView *cell) {
    __block NSString *title = nil;
    SGFirstView(cell, ^BOOL(UIView *v) {
        if (SGClassNamed(v.class, @"SectionHeadingHome") && v.accessibilityLabel.length) title = v.accessibilityLabel;
        return title != nil;
    });
    return title ?: @"";
}

// Per list: packed (section, item) -> heading title, @"" for every other cell sized so far.
static NSMutableDictionary<NSNumber *, NSString *> *headingsOf(UICollectionView *list) {
    static char key;
    NSMutableDictionary *headings = objc_getAssociatedObject(list, &key);
    if (!headings) {
        headings = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(list, &key, headings, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return headings;
}

// The title of the section the cell falls under; nil above the first heading, or where a cell
// between it and its heading has not been sized yet.
static NSString *sectionOf(NSIndexPath *path, NSDictionary<NSNumber *, NSString *> *headings) {
    NSInteger section = path.section;
    for (NSInteger item = path.item; item >= 0; item--) {
        NSString *title = headings[cellKey(section, item)];
        if (!title) return nil;
        if (title.length) return title;
    }
    return nil;
}

static BOOL collapsed(UICollectionViewCell *cell, NSIndexPath *path) {
    static SGPrefsAnswer any;
    if (!SGPrefsAnswered(&any, anyRowSwitch)) return NO;
    BOOL hideLiked = SGHidden(SGHideArtistLikedSongs), anySection = anySectionSwitch();
    UICollectionView *list = nil;
    for (UIView *v = cell.superview; v; v = v.superview) {
        if ([v isKindOfClass:cell.class]) return NO;   // a card inside a carousel: its row decides
        if (!list && [v isKindOfClass:UICollectionView.class]) list = (UICollectionView *)v;
    }
    if (!list || !onArtistList(list)) return NO;
    static char likedKey;
    if (hideLiked && SGFindIdentifier(cell, @"Components.UI.LikedSongs.Row", &likedKey)) return YES;
    if (!anySection || !path) return NO;

    NSMutableDictionary *headings = headingsOf(list);
    headings[cellKey(path.section, path.item)] = headingIn(cell);
    NSString *section = sectionOf(path, headings);
    return section && sectionHidden(section);
}

%hook _TtC12Element_List18CollectionViewCell
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes {
    UICollectionViewLayoutAttributes *result = %orig;
    if (!collapsed((UICollectionViewCell *)self, attributes.indexPath)) return result;
    result.size = CGSizeMake(result.size.width, 0);
    ((UIView *)self).clipsToBounds = YES;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ SGLog(@"artist page: collapsed the first row"); });
    return result;
}
%end

%ctor {
    if (!SGNativeUI()) return;
    sg_imageHeaderClass = NSClassFromString(@"_TtC35CreativeWorkPlatform_ImageHeaderKit15ImageHeaderView");
    %init;
    SGRequireClasses(@[
        @"_TtC35CreativeWorkPlatform_ImageHeaderKit15ImageHeaderView",
        @"_TtC12Element_List18CollectionViewCell",
        @"_TtCOOOE16PodcastUI_ECMKitO19LegacyUI_ECMCoreKit10Components18TabsSectionHeading2UI7Private9TabButton",
    ]);
}
