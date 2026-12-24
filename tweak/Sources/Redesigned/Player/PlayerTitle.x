// Player redesign: the title and the artist in the Music app's type: Title 3 (20 pt), semibold over regular, the artist in
// a light tint of the player's color. Beside the lyrics' small cover they are 17 and 15 pt.
//
// Tree: the element PlayerLyrics.x moves holds a TrackInfoContainerView with two of Encore's marquee labels, one over the
// other, and a stack of badges (explicit, Jam, speed) in front of the artist. A marquee holds one UILabel. It writes the
// label's text again, in Spotify's type, only when it is asked for its height or laid out after a new song or a new text
// size (SpotifyShared 9.1.90, UUID 2E074234, 0x1E9A60). Its height, its frames, its glide and its fade are then all
// measured from that label. So the type is put on the label right after it is written, and Spotify measures the rest.
#import <CoreText/CoreText.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Theme/AppLook.h"
#import "Player.h"

// The two sizes beside the small cover, as shares of the ones under the large one.
static const CGFloat kSmallTitle = 17.0 / 20, kSmallArtist = 15.0 / 20;
static const CGFloat kMostOver = 0.3;   // the most a line grows by at each side, as a share of the type's size

static NSString *const kTitleName = @"now-playing-title-label", *const kArtistName = @"now-playing-subtitle-label";
static NSHashTable<UIView *> *sg_artists;   // the artist's marquees: the AI DJ's player has its own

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
    CGRect over = placed(title), under = placed(artist);
    CGFloat first = small ? kSmallTitle : 1, second = small ? kSmallArtist : 1;
    CGFloat firstWide = small ? first * widening(title, first) : 1, secondWide = small ? second * widening(artist, second) : 1;
    CGFloat edge = title.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? CGRectGetMaxX(over) : CGRectGetMinX(over);
    // The two lines stay one over the other, with the middle of the two where it was.
    CGFloat height = over.size.height * first + under.size.height * second;
    CGFloat top = CGRectGetMidY(CGRectUnion(over, under)) - height / 2, between = top + over.size.height * first;
    for (UIView *view in info.subviews) {
        CGAffineTransform t = CGAffineTransformIdentity;
        if (small) {
            // The badges go with the artist's line.
            CGFloat scale = view == title ? first : second, wide = view == title ? firstWide : secondWide;
            CGFloat y = view == title ? (top + between) / 2 : between + under.size.height * second / 2 + (view.center.y - CGRectGetMidY(under)) * second;
            t = CGAffineTransformMakeTranslation((edge - view.center.x) * (1 - wide), y - view.center.y);
            t = CGAffineTransformScale(t, wide, scale);
        }
        if (!CGAffineTransformEqualToTransform(view.transform, t)) view.transform = t;
    }
}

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
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    sg_artists = [NSHashTable weakObjectsHashTable];
    // A new cover's color, which comes after the song's name.
    [NSNotificationCenter.defaultCenter addObserverForName:SGRFieldColorChangedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (note.object != SGRPlayerField()) return;
        for (UIView *marquee in sg_artists.allObjects) {
            BOOL artist = NO;
            UILabel *label = labelOf(marquee, &artist);
            if (label) dress(label, artist);
        }
    }];
    SGRequireClasses(@[@"_TtCE14Encore_TextKitO16EncoreFoundation6Encore12MarqueeLabel"]);
}
