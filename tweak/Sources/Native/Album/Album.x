// Album: hides parts of the album page, one switch each in Mod Settings > Home & Library > Album,
// and puts the blurred cover behind its header.
//
// Trees (trees/continuous/*.txt): the page is a CreativeWorkTemplateView with that identifier (the
// artist page is TemplateKit's TemplateView instead). Its first child is the header's background,
// a HeaderView holding Spotify's GradientView; the header itself scrolls with the list, its buttons
// one UIStackView of element views, each holding a button with an accessibility identifier.
//
// Below the tracks every row is an Element_List cell, sectioned the way Artist/Artist.x describes: a
// heading cell (SectionHeadingHome), the carousel or card, a 16pt spacer. The copyright closes the
// page right after the last section, so it counts as a heading of its own and stays.
#import "Core/SGCore.h"
#import "Album.h"

static NSString *const kTemplate = @"CreativeWorkPlatform.CreativeWorkTemplateView";

static UIView *albumPageOf(UIView *view) {
    for (UIView *v = view.superview; v; v = v.superview) {
        if ([v.accessibilityIdentifier isEqualToString:kTemplate]) return v;
    }
    return nil;
}

#pragma mark - header buttons

static const struct { __unsafe_unretained NSString *ident, *key; } buttons[] = {
    {@"Components.UI.WatchFeedEntityExplorerButton", SGHideAlbumExplore},
    {@"Components.UI.AddToButton", SGHideAlbumAddTo},
    {@"DownloadButton.Granular", SGHideAlbumDownload},
    {@"Components.UI.ContextMenuButton", SGHideAlbumMore},
};

static NSString *keyFor(UIView *action) {
    NSString *ident = action.subviews.firstObject.accessibilityIdentifier;
    for (size_t i = 0; ident && i < sizeof(buttons) / sizeof(buttons[0]); i++) {
        if ([ident hasPrefix:buttons[i].ident]) return buttons[i].key;
    }
    return nil;
}

static BOOL buttonHidden(UIView *action) {
    NSString *key = keyFor(action);
    return key && SGHidden(key);
}

static BOOL anyButtonSwitch(void) {
    for (size_t i = 0; i < sizeof(buttons) / sizeof(buttons[0]); i++) {
        if (SGHidden(buttons[i].key)) return YES;
    }
    return NO;
}

// The buttons arrive after the page has laid out, and a row that keeps its size lays nothing else out.
%hook UIStackView
- (void)layoutSubviews {
    %orig;
    static SGPrefsAnswer anySwitch;
    if (!SGPrefsAnswered(&anySwitch, anyButtonSwitch)) return;
    BOOL any = NO;
    for (UIView *action in self.subviews) {
        if ((any = buttonHidden(action))) break;
    }
    if (!any || !albumPageOf(self)) return;
    for (UIView *action in self.subviews) {
        if (buttonHidden(action)) action.hidden = YES;
    }
}
%end

#pragma mark - the cover behind the header

static char kBackdropKey, kSourceKey, kArtworkKey;

static void applyBackdrop(UIView *page) {
    if (!SGFlag(SGKeyAlbumBackdrop, NO)) return;
    __block UIImage *image = nil;
    SGFirstView(SGFindIdentifier(page, @"CreativeWorkPlatform.Components.UI.ArtWorkElement.WithCoverArt", &kArtworkKey), ^BOOL(UIView *v) {
        if ([v isKindOfClass:UIImageView.class]) image = ((UIImageView *)v).image;
        return image != nil;
    });
    UIView *header = page.subviews.firstObject;
    if (!image || !SGClassNamed(header.class, @"HeaderView")) return;

    UIView *backdrop = objc_getAssociatedObject(header, &kBackdropKey);
    if (!backdrop) {
        backdrop = SGBackdropMake(header.bounds, 1);
        objc_setAssociatedObject(header, &kBackdropKey, backdrop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (backdrop.superview != header) [header insertSubview:backdrop atIndex:1];

    UIImageView *sample = SGBackdropImageView(backdrop);
    if (objc_getAssociatedObject(sample, &kSourceKey) == image) return;
    objc_setAssociatedObject(sample, &kSourceKey, image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    sample.image = SGBackdropSample(image);
}

%hook _TtC28CreativeWorkPlatform_PageKit24CreativeWorkTemplateView
- (void)layoutSubviews {
    %orig;
    applyBackdrop((UIView *)self);
}
%end

// The cover loads after the page is laid out, and a new image lays nothing out. Only the 248pt
// cover is wide enough to be worth walking up from.
%hook UIImageView
- (void)setImage:(UIImage *)image {
    %orig;
    if (!image || self.bounds.size.width < 200 || !SGFlag(SGKeyAlbumBackdrop, NO)) return;
    UIView *page = albumPageOf(self);
    if (page) applyBackdrop(page);
}
%end

#pragma mark - sections

static const struct { __unsafe_unretained NSString *title, *key; BOOL prefix; } sections[] = {
    {@"More by ", SGHideAlbumMoreBy, YES},
    {@"Related Music Videos", SGHideAlbumVideos, NO},
    {@"Concerts", SGHideAlbumConcerts, NO},
    {@"Merch", SGHideAlbumMerch, NO},
    {@"You might also like", SGHideAlbumYouMightLike, NO},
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

static NSNumber *cellKey(NSInteger section, NSInteger item) {
    return @(((uint64_t)(uint32_t)section << 32) | (uint32_t)item);
}

static BOOL onAlbumList(UICollectionView *list) {
    static char kOnAlbumListKey;
    NSNumber *cached = objc_getAssociatedObject(list, &kOnAlbumListKey);
    if (cached) return cached.boolValue;
    BOOL on = albumPageOf(list) != nil;
    if (list.window) objc_setAssociatedObject(list, &kOnAlbumListKey, @(on), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return on;
}

// The heading's title, the copyright's identifier, or @"" for any other cell.
static NSString *headingIn(UIView *cell) {
    __block NSString *title = nil;
    SGFirstView(cell, ^BOOL(UIView *v) {
        if ([v.accessibilityIdentifier isEqualToString:@"Album.Copyright"]) title = v.accessibilityIdentifier;
        else if (SGClassNamed(v.class, @"SectionHeadingHome") && v.accessibilityLabel.length) title = v.accessibilityLabel;
        return title != nil;
    });
    return title ?: @"";
}

static NSMutableDictionary<NSNumber *, NSString *> *headingsOf(UICollectionView *list) {
    static char key;
    NSMutableDictionary *headings = objc_getAssociatedObject(list, &key);
    if (!headings) {
        headings = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(list, &key, headings, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return headings;
}

// nil above the first heading, or where a cell between this one and its heading is not sized yet.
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
    if (!path || !SGPrefsAnswered(&any, anySectionSwitch)) return NO;
    UICollectionView *list = nil;
    for (UIView *v = cell.superview; v; v = v.superview) {
        if ([v isKindOfClass:cell.class]) return NO;   // a card inside a carousel: its row decides
        if (!list && [v isKindOfClass:UICollectionView.class]) list = (UICollectionView *)v;
    }
    if (!list || !onAlbumList(list)) return NO;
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
    return result;
}
%end

%ctor {
    if (!SGNativeUI()) return;
    %init;
    SGRequireClasses(@[
        @"_TtC28CreativeWorkPlatform_PageKit24CreativeWorkTemplateView",
        @"_TtC12Element_List18CollectionViewCell",
    ]);
}
