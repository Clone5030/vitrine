// Player redesign: the title and the artist in the Music app's type: Title 3 (20 pt), semibold over regular, the artist in
// a light tint of the player's color. Beside the lyrics' small cover they are 17 and 15 pt.
//
// Tree: the element PlayerLyrics.x moves holds a TrackInfoContainerView with two of Encore's marquee labels, one over the
// other, and a stack of badges (explicit, Jam, speed) in front of the artist. A marquee holds one UILabel. It writes the
// label's text again, in Spotify's type, only when it is asked for its height or laid out after a new song or a new text
// size (SpotifyShared 9.1.90, UUID 2E074234, 0x1E9A60). Its height, its frames, its glide and its fade are then all
// measured from that label. So the type is put on the label right after it is written, and Spotify measures the rest.
//
// An explicit song's badge stands after the title, as the Music app's does, and is ours: Spotify's stays where it is at
// alpha 0 and still says whether there is one. Beside another badge (Jam, speed) it is left to Spotify.
#import <CoreText/CoreText.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Player/PlayerEvents.h"
#import "Redesigned/Theme/AppLook.h"
#import "Player.h"

// The two sizes beside the small cover, as shares of the ones under the large one, which count up to XXXL: the cover, and
// so the room beside it, does not grow with the text.
static const CGFloat kSmallTitle = 17.0 / 20, kSmallArtist = 15.0 / 20;
static const CGFloat kMostOver = 0.3;   // the most a line grows by at each side, as a share of the type's size

static NSString *const kTitleName = @"now-playing-title-label", *const kArtistName = @"now-playing-subtitle-label";
static const CGFloat kBadgeShare = 0.65, kBadgeGap = 6;   // its size, as a share of the title's, and the room before it
static char kBadgeKey, kLeadingKey, kScrollKey, kRoomKey;

static NSHashTable<UIView *> *sg_artists;   // the artist's marquees: the AI DJ's player has its own
static NSHashTable<SGMarqueeLabel *> *sg_scrolling;   // the lines drawn over them, of every such player

UIFont *SGRPlayerTitleFont(UIContentSizeCategory largest) {
    return SGRLookFont(SGRFont(UIFontTextStyleTitle3, UIFontWeightSemibold, largest));
}

UIFont *SGRPlayerArtistFont(UIContentSizeCategory largest) {
    return SGRLookFont(SGRFont(UIFontTextStyleTitle3, UIFontWeightRegular, largest));
}

// As bright as SGRSecondary over the field, with the field's hue: over a gray or a black one it is that color.
UIColor *SGRPlayerArtistColor(SGRArtworkField *field) {
    CGFloat r = 0, g = 0, b = 0;
    if (SGRIncreaseContrast() || ![field.fieldColor getRed:&r green:&g blue:&b alpha:NULL]) return SGRSecondary();
    CGFloat white = 0.93 - (r + g + b) / 3;
    return [UIColor colorWithRed:MIN(1, white + r) green:MIN(1, white + g) blue:MIN(1, white + b) alpha:0.7];
}

static void dress(UILabel *label, BOOL artist) {
    NSAttributedString *text = label.attributedText;
    if (!text.length) return;
    // Up to about the size Spotify's own type grew to.
    UIContentSizeCategory largest = UIContentSizeCategoryAccessibilityExtraLarge;
    UIFont *font = artist ? SGRPlayerArtistFont(largest) : SGRPlayerTitleFont(largest);
    NSDictionary<NSAttributedStringKey, id> *has = [text attributesAtIndex:0 effectiveRange:NULL];
    UIColor *color = artist ? SGRPlayerArtistColor(SGRPlayerField()) : has[NSForegroundColorAttributeName];
    if ([has[NSFontAttributeName] isEqual:font] && (!color || [has[NSForegroundColorAttributeName] isEqual:color])) return;

    NSMutableAttributedString *dressed = [text mutableCopy];
    NSRange all = NSMakeRange(0, text.length);
    [dressed addAttribute:NSFontAttributeName value:font range:all];
    if (color) [dressed addAttribute:NSForegroundColorAttributeName value:color range:all];
    // Made for Spotify's font.
    for (NSAttributedStringKey key in @[NSKernAttributeName, NSTrackingAttributeName, NSBaselineOffsetAttributeName]) [dressed removeAttribute:key range:all];
    NSMutableParagraphStyle *lines = [has[NSParagraphStyleAttributeName] mutableCopy] ?: [NSMutableParagraphStyle new];
    lines.minimumLineHeight = lines.maximumLineHeight = lines.lineHeightMultiple = lines.lineSpacing = 0;
    // Thai marks and stacked accents reach out of the font's line, and the marquee cuts what does: such a line is higher.
    CTLineRef line = CTLineCreateWithAttributedString((CFAttributedStringRef)dressed);
    CGRect ink = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
    CFRelease(line);
    CGFloat most = ceil(font.pointSize * kMostOver);
    CGFloat above = MIN(most, MAX(0, ceil(CGRectGetMaxY(ink) - font.ascender))), below = MIN(most, MAX(0, ceil(font.descender - CGRectGetMinY(ink))));
    if (above + below > 0) {
        lines.minimumLineHeight = lines.maximumLineHeight = font.lineHeight + above + below;
        [dressed addAttribute:NSBaselineOffsetAttributeName value:@(below) range:all];
    }
    [dressed addAttribute:NSParagraphStyleAttributeName value:lines range:all];
    label.attributedText = dressed;
}

// The marquee's label when it is one of the player's two, and which.
static UILabel *labelOf(UIView *marquee, BOOL *artist) {
    NSString *name = marquee.accessibilityIdentifier;
    *artist = [name isEqualToString:kArtistName];
    if (!*artist && ![name isEqualToString:kTitleName]) return nil;
    for (UIView *view in marquee.subviews) if ([view isKindOfClass:UILabel.class]) return (UILabel *)view;
    return nil;
}

// Spotify's marquee glides to the line's end and back. The mod's scrolls it in its place, and Spotify's label stays at
// alpha 0, where Spotify goes on measuring it, with the fade Spotify masks the marquee with taken off.
// Ours ends where the row's room does (SGRPlayerTitleRoom), and the title's before its badge.
static void scrollAsOurs(UIView *marquee, UILabel *label) {
    SGMarqueeLabel *ours = objc_getAssociatedObject(marquee, &kScrollKey);
    if (!ours) {
        ours = [SGMarqueeLabel new];
        ours.userInteractionEnabled = NO;
        ours.isAccessibilityElement = NO;
        objc_setAssociatedObject(marquee, &kScrollKey, ours, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [marquee addSubview:ours];
        ours.paused = SGPlayerState().isPaused;
        [sg_scrolling addObject:ours];
        for (UIView *beside in marquee.superview.subviews) {
            SGMarqueeLabel *other = beside == marquee ? nil : objc_getAssociatedObject(beside, &kScrollKey);
            if (!other) continue;
            ours.partner = other;
            other.partner = ours;
        }
    }
    CGRect frame = marquee.bounds;
    NSNumber *room = objc_getAssociatedObject(marquee.superview, &kRoomKey);
    if (room) {
        // The room is the row's, and the marquee may be drawn smaller than it is (SGRPlayerPlaceTitle).
        CGFloat most = room.doubleValue / (marquee.transform.a ?: 1);
        UIView *badge = objc_getAssociatedObject(marquee.superview, &kBadgeKey);
        if (badge && !badge.hidden && [marquee.accessibilityIdentifier isEqualToString:kTitleName]) most -= badge.bounds.size.width + kBadgeGap;
        frame.size.width = MAX(0, MIN(frame.size.width, most));
        if (marquee.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) frame.origin.x = CGRectGetMaxX(marquee.bounds) - frame.size.width;
    }
    if (!CGRectEqualToRect(ours.frame, frame)) [UIView performWithoutAnimation:^{ ours.frame = frame; }];
    ours.attributedText = label.attributedText;
    if (label.alpha != 0) label.alpha = 0;
    if (marquee.layer.mask) marquee.layer.mask = nil;
}

static UIView *childNamed(UIView *view, NSString *name) {
    for (UIView *child in view.subviews) if ([child.accessibilityIdentifier isEqualToString:name]) return child;
    return nil;
}

// The view of Spotify's badge stack that holds the explicit badge, when it is the only one showing.
static UIView *explicitAlone(UIStackView *badges) {
    UIView *found = nil;
    for (UIView *holder in badges.arrangedSubviews) {
        if (holder.hidden) continue;
        if (found || !childNamed(holder, @"Components.UI.ExplicitIcon")) return nil;
        found = holder;
    }
    return found;
}

static NSLayoutConstraint *constraintOf(UIView *info, UIView *view, NSLayoutAttribute side, UIView *to) {
    for (NSLayoutConstraint *c in info.constraints)
        if (c.active && c.firstItem == view && c.firstAttribute == side && c.secondItem == to) return c;
    return nil;
}

static void setConstant(NSLayoutConstraint *constraint, CGFloat constant) {
    if (constraint && constraint.constant != constant) constraint.constant = constant;
}

// Beside the lyrics' cover the two lines and the badge are drawn smaller about the row's edge, by their widths and places,
// which a song with a badge and one without change.
static void placeAgain(UIView *title) {
    if (!CGAffineTransformIsIdentity(title.transform)) SGRPlayerPlaceTitle(title, YES);
}

// `info` holds the two marquees and the badges. The title's window ends sooner for the badge, so a title that glides
// never runs under it, and the artist starts where the title does.
static void placeBadge(UIView *info) {
    UIView *title = childNamed(info, kTitleName), *artist = childNamed(info, kArtistName);
    UIStackView *badges = nil;
    for (UIView *view in info.subviews) if ([view isKindOfClass:UIStackView.class]) badges = (UIStackView *)view;
    if (!title || !artist || !badges) return;
    NSLayoutConstraint *end = constraintOf(info, title, NSLayoutAttributeTrailing, info);
    NSLayoutConstraint *start = constraintOf(info, artist, NSLayoutAttributeLeading, badges);
    UIView *theirs = end && start ? explicitAlone(badges) : nil;
    UIImageView *ours = objc_getAssociatedObject(info, &kBadgeKey);

    // Spotify's own gap, for when another badge joins.
    if (start && !objc_getAssociatedObject(start, &kLeadingKey)) objc_setAssociatedObject(start, &kLeadingKey, @(start.constant), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (UIView *holder in badges.arrangedSubviews) {
        CGFloat alpha = holder == theirs ? 0 : 1;
        if ((holder == theirs || childNamed(holder, @"Components.UI.ExplicitIcon")) && holder.alpha != alpha) holder.alpha = alpha;
    }
    if (!theirs) {
        ours.hidden = YES;
        setConstant(end, 0);
        if (start) setConstant(start, [objc_getAssociatedObject(start, &kLeadingKey) doubleValue]);
        placeAgain(title);
        return;
    }
    if (!ours) {
        ours = [UIImageView new];
        objc_setAssociatedObject(info, &kBadgeKey, ours, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [info addSubview:ours];
    }
    BOOL artistToo = NO;
    UILabel *label = labelOf(title, &artistToo);
    UIFont *font = label.font ?: SGRPlayerTitleFont(UIContentSizeCategoryAccessibilityExtraLarge);
    UIImageSymbolConfiguration *type = [UIImageSymbolConfiguration configurationWithPointSize:round(font.pointSize * kBadgeShare) weight:UIImageSymbolWeightRegular];
    if (![ours.preferredSymbolConfiguration isEqualToConfiguration:type]) {
        ours.preferredSymbolConfiguration = type;
        ours.image = [UIImage systemImageNamed:@"e.square.fill"];
    }
    UIColor *color = SGRPlayerArtistColor(SGRPlayerField());
    if (![ours.tintColor isEqual:color]) ours.tintColor = color;
    ours.hidden = NO;
    CGSize size = ours.intrinsicContentSize;
    setConstant(end, -ceil(size.width + kBadgeGap));
    setConstant(start, -[badges systemLayoutSizeFittingSize:UILayoutFittingCompressedSize].width);

    // Where the title ends: at its last letter, or at its window's end when it is too long.
    NSNumber *room = objc_getAssociatedObject(info, &kRoomKey);
    CGFloat most = info.bounds.size.width;
    if (room) most = MIN(most, room.doubleValue / (title.transform.a ?: 1));
    CGFloat window = most - ceil(size.width + kBadgeGap), wide = MIN(ceil(label.intrinsicContentSize.width), window);
    CGFloat middle = wide + kBadgeGap + size.width / 2;
    if (title.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) middle = info.bounds.size.width - middle;
    ours.bounds = (CGRect){CGPointZero, size};
    ours.center = CGPointMake(middle, title.center.y);
    placeAgain(title);
}

// How much wider than its height says the font is at `scale`: San Francisco spaces small type wider.
static CGFloat widening(UIView *marquee, CGFloat scale) {
    static NSCache<UIFont *, NSNumber *> *known;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ known = [NSCache new]; });
    BOOL artist = NO;
    UIFont *font = labelOf(marquee, &artist).font;
    if (!font) return 1;
    NSNumber *wide = [known objectForKey:font];
    if (!wide) {
        CGFloat (^width)(UIFont *) = ^CGFloat(UIFont *f) { return [@"The Quick Brown Fox" sizeWithAttributes:@{NSFontAttributeName: f}].width; };
        wide = @(width([font fontWithSize:font.pointSize * scale]) / (width(font) * scale));
        [known setObject:wide forKey:font];
    }
    return wide.doubleValue;
}

void SGRPlayerPlaceTitle(UIView *title, BOOL small) {
    UIView *info = title.superview;
    CGRect (^placed)(UIView *) = ^CGRect(UIView *v) {
        CGSize size = v.bounds.size;
        return CGRectMake(v.center.x - size.width / 2, v.center.y - size.height / 2, size.width, size.height);
    };
    UIView *artist = nil;
    for (UIView *view in info.subviews) if ([view.accessibilityIdentifier isEqualToString:kArtistName]) artist = view;
    if (!artist) return;
    UIView *badge = objc_getAssociatedObject(info, &kBadgeKey);
    CGRect over = placed(title), under = placed(artist);
    CGFloat (^counted)(UIView *, UIFont *) = ^CGFloat(UIView *marquee, UIFont *most) {
        BOOL isArtist = NO;
        CGFloat has = labelOf(marquee, &isArtist).font.pointSize;
        return has > 0 ? MIN(1, most.pointSize / has) : 1;
    };
    CGFloat first = small ? kSmallTitle * counted(title, SGRPlayerTitleFont(UIContentSizeCategoryExtraExtraExtraLarge)) : 1;
    CGFloat second = small ? kSmallArtist * counted(artist, SGRPlayerArtistFont(UIContentSizeCategoryExtraExtraExtraLarge)) : 1;
    CGFloat firstWide = small ? first * widening(title, first) : 1, secondWide = small ? second * widening(artist, second) : 1;
    CGFloat edge = title.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? CGRectGetMaxX(over) : CGRectGetMinX(over);
    // The two lines stay one over the other, with the middle of the two where it was.
    CGFloat height = over.size.height * first + under.size.height * second;
    CGFloat top = CGRectGetMidY(CGRectUnion(over, under)) - height / 2, between = top + over.size.height * first;
    for (UIView *view in info.subviews) {
        CGAffineTransform t = CGAffineTransformIdentity;
        if (small) {
            // Spotify's badges go with the artist's line, ours with the title's.
            BOOL upper = view == title || view == badge;
            CGFloat scale = upper ? first : second, wide = upper ? firstWide : secondWide;
            CGFloat y = upper ? (top + between) / 2 : between + under.size.height * second / 2 + (view.center.y - CGRectGetMidY(under)) * second;
            t = CGAffineTransformMakeTranslation((edge - view.center.x) * (1 - wide), y - view.center.y);
            t = CGAffineTransformScale(t, wide, scale);
        }
        if (!CGAffineTransformEqualToTransform(view.transform, t)) view.transform = t;
    }
}

void SGRPlayerTitleRoom(UIView *title, CGFloat width) {
    UIView *info = title.superview;
    if (!info) return;
    objc_setAssociatedObject(info, &kRoomKey, width < CGFLOAT_MAX ? @(width) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    placeBadge(info);
    for (NSString *name in @[kTitleName, kArtistName]) {
        BOOL artist = NO;
        UIView *marquee = childNamed(info, name);
        UILabel *label = marquee ? labelOf(marquee, &artist) : nil;
        if (label) scrollAsOurs(marquee, label);
    }
}

// A line that scrolls keeps the screen drawing, so long ones stand still while the song does.
@interface SGRPlayerTitleWatcher : NSObject <SGPlayerStateObserver>
@end
@implementation SGRPlayerTitleWatcher {
    NSString *_uri;
}
- (void)playerStateDidChange:(SPTPlayerState *)state {
    // The next song's lines may read the same.
    NSString *uri = SGURIString(state.track.URI) ?: _uri;
    BOOL same = uri == _uri || [uri isEqualToString:_uri];
    _uri = uri;
    for (SGMarqueeLabel *line in sg_scrolling) {
        line.paused = state.isPaused;
        if (!same) [line scrollAgain];
    }
}
@end

%hook _TtCE14Encore_TextKitO16EncoreFoundation6Encore12MarqueeLabel
- (CGSize)intrinsicContentSize {
    CGSize size = %orig;
    BOOL artist = NO;
    UILabel *label = labelOf((UIView *)self, &artist);
    if (!label) return size;
    dress(label, artist);
    size.height = label.intrinsicContentSize.height;
    return size;
}

- (void)layoutSubviews {
    BOOL artist = NO;
    UILabel *label = labelOf((UIView *)self, &artist);
    if (label) {
        // Asked for its height, the marquee writes a new text now and not in its own pass, so that pass measures our type.
        CGFloat before = label.intrinsicContentSize.height;
        [(UIView *)self intrinsicContentSize];
        if (label.intrinsicContentSize.height != before) [(UIView *)self invalidateIntrinsicContentSize];
        if (artist) [sg_artists addObject:(UIView *)self];
    }
    %orig;
    if (label) {
        scrollAsOurs((UIView *)self, label);
        placeBadge([(UIView *)self superview]);
    }
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    sg_artists = [NSHashTable weakObjectsHashTable];
    sg_scrolling = [NSHashTable weakObjectsHashTable];
    static SGRPlayerTitleWatcher *watcher;
    watcher = [SGRPlayerTitleWatcher new];
    SGAddPlayerStateObserver(watcher);
    // A swipe down that is let go is announced as a close and then an open: the player was open all along. In a wide window
    // only the end is announced.
    static BOOL wasOpen;
    void (^opens)(void) = ^{
        if (!wasOpen && SGPlayerIsOpen()) for (SGMarqueeLabel *line in sg_scrolling) [line scrollAgain];
    };
    SGRObservePlayerTransition(watcher, ^(id owner) {
        opens();
        wasOpen |= SGPlayerIsOpen();
    }, ^(id owner) {
        opens();
        wasOpen = SGPlayerIsOpen();
    });
    // A new cover's color, which comes after the song's name.
    [NSNotificationCenter.defaultCenter addObserverForName:SGRFieldColorChangedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (note.object != SGRPlayerField()) return;
        for (UIView *marquee in sg_artists.allObjects) {
            BOOL artist = NO;
            UILabel *label = labelOf(marquee, &artist);
            if (label) {
                dress(label, artist);
                scrollAsOurs(marquee, label);
            }
            placeBadge(marquee.superview);
        }
    }];
    SGRequireClasses(@[@"_TtCE14Encore_TextKitO16EncoreFoundation6Encore12MarqueeLabel"]);
}
