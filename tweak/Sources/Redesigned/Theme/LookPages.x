// A look on Home and Library (AppLook.h): its backdrop at the back of the page, the black the list, the rows and the sort
// bar paint over it kept clear, a finish over the covers, and dark text where the look is light.
#import "Core/SGCore.h"
#import "Core/SGUIMode.h"
#import "Settings/SGModPage.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRPass.h"
#import "Redesigned/Home/Home.h"
#import "Redesigned/Library/Library.h"
#import "AppLook.h"
#import "LookKit.h"
#import "SkinView.h"

#pragma mark - the backdrop

static void inkLabel(UILabel *label);
static void dressCard(UIView *button);

@interface SGRLookBackdrop : UIView
@property (nonatomic, readonly) UIImageView *picture;
@property (nonatomic) CGFloat travel;
@end

@implementation SGRLookBackdrop
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    self.clipsToBounds = YES;
    self.backgroundColor = SGRLookNow().ground;
    _picture = [UIImageView new];
    if (SGRLookNow().pixels) _picture.layer.magnificationFilter = kCAFilterNearest;
    [self addSubview:_picture];
    return self;
}

// The page goes down with its first scrolling, slower and slower, until the picture's foot is reached.
- (void)follow:(CGFloat)scrolled {
    CGFloat t = MAX(0, scrolled) / MAX(1, _travel);
    CGFloat moved = t < 0.7 ? t : MIN(1, 0.7 + 0.3 * (1 - exp(-(t - 0.7) / 0.3)));
    if (UIAccessibilityIsReduceMotionEnabled()) moved = 0;
    CGPoint origin = CGPointMake(0, -round(moved * _travel * 2) / 2);
    if (!CGPointEqualToPoint(_picture.frame.origin, origin)) _picture.frame = (CGRect){origin, _picture.bounds.size};
}
@end

// The pages that have a backdrop, weakly: what is painted inside them is looked at.
static NSHashTable<UIView *> *sg_pages;
static char kBackdropKey, kPictureKey, kFollowKey;

// The playing cover's own backdrop: drawn when the page first shows with a song and once for each other cover. A page off
// screen catches up when it is laid out on its way back.
static void followCover(UIView *page, SGRLookBackdrop *backdrop, CGSize size) {
    static BOOL following;
    if (!following) {
        following = YES;
        for (NSNotificationName name in @[SGRNowPlayingArtworkDidChangeNotification, UIApplicationDidBecomeActiveNotification]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    for (UIView *shown in sg_pages.allObjects) if (shown.window) [shown setNeedsLayout];
                });
            }];
        }
    }
    // Nobody sees it in the background; the page catches up as the app comes back.
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
    NSString *identity = nil;
    UIImage *cover = SGRNowPlayingArtwork(NULL, &identity);
    NSString *key = [NSString stringWithFormat:@"look cover %@ %.0f %.0f", cover ? identity : @"", size.width, size.height];
    if ([objc_getAssociatedObject(backdrop, &kPictureKey) isEqual:key]) return;
    BOOL first = !backdrop.picture.image;
    UIImage *(^draw)(UIImage *, CGSize) = SGRLookNow().coverBackdrop;
    SGRSkinDraw(backdrop, &kPictureKey, key, ^UIImage *{ return draw(cover, size); }, ^(UIImage *image) {
        if (first || !backdrop.window || UIAccessibilityIsReduceMotionEnabled()) {
            backdrop.picture.image = image;
            return;
        }
        [UIView transitionWithView:backdrop.picture duration:0.6 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                        animations:^{ backdrop.picture.image = image; } completion:nil];
    });
}

static SGRLookBackdrop *backdropIn(UIView *page, NSUInteger index, BOOL home) {
    CGSize size = page.bounds.size;
    if (size.width < 100 || size.height < 100) return nil;
    SGRLookBackdrop *backdrop = objc_getAssociatedObject(page, &kBackdropKey);
    if (!backdrop) {
        backdrop = [SGRLookBackdrop new];
        objc_setAssociatedObject(page, &kBackdropKey, backdrop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [sg_pages addObject:page];
    }
    if (backdrop.superview != page || [page.subviews indexOfObjectIdenticalTo:backdrop] != index) [page insertSubview:backdrop atIndex:index];
    if (SGRLookNow().coverBackdrop) followCover(page, backdrop, size);
    if (CGSizeEqualToSize(backdrop.bounds.size, size)) return backdrop;
    // What the page held before it was one of ours.
    SGForEachView(page, ^(UIView *view) {
        if ([view isKindOfClass:UILabel.class]) inkLabel((UILabel *)view);
        else if ([view.accessibilityIdentifier isEqualToString:@"Components.UI.HomeCard"]) dressCard(view);
    });
    backdrop.frame = page.bounds;
    SGRLook *look = SGRLookNow();
    backdrop.travel = home && look.travel ? look.travel(size) : 0;
    backdrop.picture.frame = CGRectMake(0, 0, size.width, size.height + backdrop.travel);
    if (look.coverBackdrop) return backdrop;
    SGRSkinDraw(backdrop, &kPictureKey, [NSString stringWithFormat:@"look %ld %d %.0f %.0f", (long)look.kind, home, size.width, size.height],
                ^UIImage *{ return look.backdrop(size, home); },
                ^(UIImage *image) {
        backdrop.picture.image = image;
        backdrop.picture.alpha = 0;
        SGRAnimate(SGRMotionFade, ^{ backdrop.picture.alpha = 1; }, nil);
    });
    return backdrop;
}

#pragma mark - the black over it

static UIView *pageAround(UIView *view) {
    for (UIView *up = view; up; up = up.superview) if ([sg_pages containsObject:up]) return up;
    return nil;
}

// From this width on a view in `page` is one of its rows. Sideways they keep clear of the camera.
static CGFloat rowWidth(UIView *page) {
    return UIEdgeInsetsInsetRect(page.bounds, page.safeAreaInsets).size.width * 0.9;
}

// The base surface under `view`, as wide as the page's rows, taken off; a cover's or a tile's own black is narrower.
static void clearPaint(UIView *view, CGFloat width, NSUInteger depth) {
    if (depth > 8 || view.bounds.size.width < width) return;
    if (SGIsBaseSurface(view.layer.backgroundColor)) view.backgroundColor = nil;
    for (UIView *sub in view.subviews) clearPaint(sub, width, depth + 1);
}

#pragma mark - text

typedef NS_ENUM(NSInteger, SGRTextPlace) { SGRTextElsewhere, SGRTextInk, SGRTextShelf };

static SGRTextPlace placeOf(UILabel *label) {
    UIView *host = label.superview;
    if (!host) return SGRTextElsewhere;
    // The redesign's own title and tile labels stand right in these (HomeHeader.x, HomeTiles.m).
    if (SGClassEndsWith(host.class, @"HomeHeaderView") || [host.accessibilityIdentifier isEqualToString:@"Shortcut.Card.Home"]) return SGRTextInk;
    UIView *page = pageAround(host);
    if (!page) return SGRTextElsewhere;
    return SGClassEndsWith(page.class, @"YourLibraryView") ? SGRTextInk : SGRTextShelf;
}

// The accent, which names the playing row, dark enough to read on a light page.
static UIColor *darkAccent(void) {
    static UIColor *dark;
    if (dark) return dark;
    CGFloat r = 0, g = 0, b = 0;
    [SGColorRGB(SGRAccentRGB()) getRed:&r green:&g blue:&b alpha:NULL];
    while (0.2126 * pow(r, 2.2) + 0.7152 * pow(g, 2.2) + 0.0722 * pow(b, 2.2) > 0.035) r *= 0.95, g *= 0.95, b *= 0.95;
    return dark = [UIColor colorWithRed:r green:g blue:b alpha:1];
}

// White and Spotify's grays in the look's own; nil for any other color.
static UIColor *inked(UIColor *color, SGRTextPlace place) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!color || ![color getRed:&r green:&g blue:&b alpha:&a]) return nil;
    SGRLook *look = SGRLookNow();
    if (MAX(r, MAX(g, b)) - MIN(r, MIN(g, b)) > 0.03) return look.light && place == SGRTextInk && MAX(r, MAX(g, b)) > 0.6 ? darkAccent() : nil;
    if (r < 0.4) return nil;
    if (r * a > 0.88) return place == SGRTextInk ? look.ink : nil;
    return place == SGRTextInk ? look.dimInk : look.shelfDim;
}

static NSAttributedString *inkedText(NSAttributedString *text, SGRTextPlace place) {
    __block NSMutableAttributedString *changed = nil;
    if (SGRLookNow().type) [text enumerateAttribute:NSFontAttributeName inRange:NSMakeRange(0, text.length) options:0 usingBlock:^(UIFont *font, NSRange range, BOOL *stop) {
        UIFont *styled = SGRLookFont(font);
        if (styled == font) return;
        if (!changed) changed = [text mutableCopy];
        [changed addAttribute:NSFontAttributeName value:styled range:range];
    }];
    [text enumerateAttribute:NSForegroundColorAttributeName inRange:NSMakeRange(0, text.length) options:0 usingBlock:^(UIColor *color, NSRange range, BOOL *stop) {
        UIColor *ink = inked(color, place);
        if (!ink) return;
        if (!changed) changed = [text mutableCopy];
        [changed addAttribute:NSForegroundColorAttributeName value:ink range:range];
    }];
    return changed;
}

static void inkLabel(UILabel *label) {
    SGRTextPlace place = placeOf(label);
    if (place == SGRTextElsewhere) return;
    UIColor *ink = inked(label.textColor, place);
    NSAttributedString *text = inkedText(label.attributedText, place);
    UIFont *font = SGRLookFont(label.font);
    if (font != label.font) label.font = font;
    if (ink) label.textColor = ink;
    if (text) label.attributedText = text;
}

#pragma mark - glyphs

static char kPlateKey;

// A light plate lets some of the glass through; it goes where the glass has lost its effect (SGRShowGlass).
static CGFloat plateAlpha(UIView *glass) {
    if ([glass isKindOfClass:UIVisualEffectView.class] && !((UIVisualEffectView *)glass).effect) return 0;
    return SGRLookNow().square || SGRReduceTransparency() ? 1 : 0.82;
}

// With Reduce Transparency the redesign's glass is a plain view with a fill (Kit/SGRGlass.m).
static BOOL isPane(UIView *view) {
    return SGRLookIsGlass(view) || (SGRReduceTransparency() && [view.backgroundColor isEqual:SGRSolidGlassFill()]);
}

static UIImageView *plateFor(UIView *glass) {
    UIImageView *plate = objc_getAssociatedObject(glass, &kPlateKey);
    if (!plate) {
        plate = [UIImageView new];
        objc_setAssociatedObject(glass, &kPlateKey, plate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return plate;
}

// In the chip's own glass, which Spotify hides while the chip is picked.
static void plateChip(UIView *glass) {
    SGRLook *look = SGRLookNow();
    UIImageView *plate = plateFor(glass);
    if (look.square) {
        SGShapeGlass(glass, 0, NO);
        glass.superview.layer.cornerRadius = 0;
    }
    UIView *content = SGRLookRoom(glass);
    if (plate.superview != content) [content addSubview:plate];
    plate.frame = content.bounds;
    plate.image = SGRLookPlate(glass.bounds.size, glass.bounds.size.height / 2);
    // The cross that takes the filter off again.
    if (look.light) for (UIView *view in glass.superview.subviews) if (SGClassIs(view.class, @"SPTEncoreIconView")) SGRLookInkGlyph(view, look.ink);
}

// The pill in a page's header: the look's plate under its glyphs, and those dark on a light one. The avatar keeps its
// colors.
void SGRLookDressHeader(UIView *header) {
    SGRLook *look = SGRLookNow();
    if (!(look.light || look.square) || !header) return;
    __block BOOL plated = NO;
    NSMutableArray<UIView *> *glyphs = [NSMutableArray array];
    SGForEachView(header, ^(UIView *view) {
        if (isPane(view) && fabs(view.bounds.size.height - 44) < 1 && view.bounds.size.width > 43) {
            UIImageView *plate = plateFor(view);
            // The glass is round and cuts what is in it, so square plates lie over it.
            UIView *content = look.square ? view.superview : SGRLookRoom(view);
            if (plate.superview != content) {
                plate.alpha = plateAlpha(view);
                if (look.square) [content insertSubview:plate aboveSubview:view];
                else [content insertSubview:plate atIndex:0];
            }
            plate.frame = look.square ? view.frame : content.bounds;
            plate.image = SGRLookPlate(view.bounds.size, 22);
            plated = YES;
        } else if ([view.accessibilityIdentifier hasPrefix:@"YourLibraryHeader."] && ![view.accessibilityIdentifier containsString:@"title"]) {
            [glyphs addObject:view];
        } else if (SGClassEndsWith(view.class, @"ChipGlassView")) {
            plateChip(view);
        } else if (SGClassIs(view.class, @"SGRHomeFilterButton")) {
            [glyphs addObject:view];
        }
    });
    if (look.light) for (UIView *glyph in glyphs) SGRLookInkGlyph(glyph, plated ? look.ink : nil);
}

// A chip keeps the width its name had in Spotify's type, and a wider type has to shrink to fit it. Every name in the row
// shrinks by what the tightest needs, so they stay one size, and takes some of the chip's side padding first.
static char kChipNameKey;

static void sizeChipNames(UIView *inChip) {
    UIView *list = inChip;
    while (list && ![list isKindOfClass:UICollectionView.class]) list = list.superview;
    NSMutableArray<UILabel *> *names = [NSMutableArray array];
    CGFloat fits = 1;
    for (UIView *cell in ((UICollectionView *)list).visibleCells) {
        __block UILabel *name = nil;
        __block BOOL cross = NO;
        SGForEachView(cell, ^(UIView *view) {
            if ([view isKindOfClass:UILabel.class]) name = (UILabel *)view;
            else if (!view.hidden && SGClassIs(view.class, @"SPTEncoreIconView")) cross = YES;
        });
        CGFloat wide = name.attributedText.size.width, room = name.superview.bounds.size.width;
        if (wide < 1 || room < 1) continue;
        [names addObject:name];
        fits = MIN(fits, (room + (cross ? 4 : 16)) / wide);
    }
    for (UILabel *name in names) {
        UIView *holder = name.superview;
        objc_setAssociatedObject(holder, &kChipNameKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        name.adjustsFontSizeToFitWidth = YES;
        name.minimumScaleFactor = 0.5;
        name.textAlignment = NSTextAlignmentCenter;
        CGFloat wide = name.attributedText.size.width * fits + (fits < 1 ? 0 : 1);
        CGRect frame = CGRectMake((holder.bounds.size.width - wide) / 2, 0, wide, holder.bounds.size.height);
        if (!CGRectEqualToRect(name.frame, frame)) name.frame = frame;
    }
}

#pragma mark - covers

// A circle leaves out the corners of a cover, where a playlist's name is printed; from this width on they stay.
static const CGFloat kCutSoftFrom = 140;

// The picture in a cover's holder. An artist's is round whatever its holder is.
static UIImageView *pictureIn(UIView *holder) {
    for (UIView *sub in holder.subviews) if ([sub isKindOfClass:UIImageView.class]) return (UIImageView *)sub;
    return nil;
}

static BOOL holdsRound(UIView *holder) {
    static char kRoundKey;
    UIImage *image = pictureIn(holder).image;
    if (!image) return NO;
    NSNumber *round = objc_getAssociatedObject(image, &kRoundKey);
    if (!round) objc_setAssociatedObject(image, &kRoundKey, round = @(SGRPictureIsRound(image)), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return round.boolValue;
}

// Lies over a cover and follows its size, which Spotify gives it after the pass that finds it. Not an image view: Home's
// tiles and Top picks take the last of those in a cover for its picture.
@interface SGRLookOver : UIView
@property (nonatomic) CGFloat radius;   // below 0: its holder's
@end

@implementation SGRLookOver
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    UIView *holder = self.superview;
    CGFloat side = MIN(size.width, size.height), radius = _radius < 0 ? holder.layer.cornerRadius : _radius;
    if (side < 1) return;
    if (radius > side * 0.45 || holdsRound(holder)) radius = side / 2;
    if (SGRLookNow().round) {
        if (radius < side / 2) radius = side < kCutSoftFrom ? side / 2 : round(side * 0.14);
        if (holder.layer.cornerRadius != radius) holder.layer.cornerRadius = radius;
        holder.layer.cornerCurve = kCACornerCurveCircular;
        holder.layer.masksToBounds = YES;
    }
    UIImage *image = size.width < 30 ? nil : SGRLookOverCover(size, radius);
    if (self.layer.contents != (__bridge id)image.CGImage) self.layer.contents = (__bridge id)image.CGImage;
    if (!SGRLookNow().pixels || size.width < 20) return;
    // About as many squares across a large cover as across a small one, and none under a point and a half. A shelf's cover
    // has a playlist's name printed on it, which squares over two and a half points break up.
    SGRLookCoarsen(holder, size.width >= 200 ? 4 : MIN(2.5, MAX(1.5, round(size.width / 44 * 2) / 2)));
    for (UIView *sub in holder.subviews) if ([sub isKindOfClass:UIImageView.class]) sub.layer.minificationFilter = kCAFilterTrilinear;
}
@end

static char kOverKey;

static void finishCover(UIView *holder, CGFloat radius) {
    if (!holder || (!SGRLookNow().overCover && !SGRLookNow().pixels)) return;
    SGRLookOver *over = objc_getAssociatedObject(holder, &kOverKey);
    if (!over) {
        over = [[SGRLookOver alloc] initWithFrame:holder.bounds];
        over.userInteractionEnabled = NO;
        over.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(holder, &kOverKey, over, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    over.radius = radius;
    // The picture comes after the pass, and its shape decides the finish's.
    static char kShapeKey;
    __weak SGRLookOver *weakOver = over;
    UIImageView *picture = pictureIn(holder);
    if (picture && SGRLookNow().overCover) SGRObserveImage(picture, &kShapeKey, ^(UIImageView *view) { [weakOver setNeedsLayout]; });
    UIView *room = SGRLookRoom(holder);
    if (room.subviews.lastObject != over) [room addSubview:over];
    // Its own gray stands in black corners under the picture's round ones.
    if (radius > 0 && !SGRLookNow().round && holder.layer.cornerRadius != radius) holder.layer.cornerRadius = radius;
    if (!CGRectEqualToRect(over.frame, holder.bounds)) over.frame = holder.bounds;
    [over setNeedsLayout];
}

// Core Animation draws an image view smooth whatever its raster scale says, as Top picks' cover is one. A plain view over
// it holds the same picture and is drawn in squares.
static void coarsenPicture(UIImageView *picture) {
    static char kCoarseKey, kSourceKey;
    UIImageView *copy = objc_getAssociatedObject(picture, &kCoarseKey);
    if (!copy) {
        UIView *holder = [[UIView alloc] initWithFrame:picture.bounds];
        copy = [[UIImageView alloc] initWithFrame:holder.bounds];
        holder.autoresizingMask = copy.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        holder.userInteractionEnabled = NO;
        holder.clipsToBounds = YES;
        copy.contentMode = picture.contentMode;
        copy.layer.minificationFilter = kCAFilterTrilinear;
        [holder addSubview:copy];
        [picture addSubview:holder];
        objc_setAssociatedObject(picture, &kCoarseKey, copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIImageView *weakCopy = copy;
        SGRObserveImage(picture, &kSourceKey, ^(UIImageView *view) { weakCopy.image = view.image; });
        SGRLookCoarsen(holder, 4);
    }
    if (copy.image != picture.image) copy.image = picture.image;
}

#pragma mark - Home

static char kFeedKey, kCardCoverKey;

static void dressHome(UIView *page) {
    if (![page.accessibilityIdentifier hasPrefix:@"HomePageView"]) return;
    // Over the redesign's own color (HomeHeader.x), under the feed.
    NSUInteger index = SGClassIs(page.subviews.firstObject.class, @"SGRHomeTintView") ? 1 : 0;
    SGRLookBackdrop *backdrop = backdropIn(page, index, YES);
    UICollectionView *feed = SGRPageListIn(page, &kFeedKey);
    if (!backdrop || !feed) return;
    if (feed.backgroundColor) feed.backgroundColor = nil;
    __weak SGRLookBackdrop *weakBackdrop = backdrop;
    void (^follow)(UIScrollView *) = ^(UIScrollView *scroll) { [weakBackdrop follow:scroll.contentOffset.y + scroll.adjustedContentInset.top]; };
    SGRFollowOffset(feed, &kFollowKey, follow);
    follow(feed);
}

// A tile's green marks, and its progress as it stands on the light plate.
static void darkenMarks(UIView *tile) {
    static char kPlayingKey, kNewKey, kProgressKey;
    SGRLookInkFlat(SGRFindByIdentifier(tile, @"Shortcut.Card.Home.Content.playback", &kPlayingKey), darkAccent());
    SGRLookInkFlat(SGRFindByIdentifier(tile, @"Shortcut.Card.Home.Content.unplayed", &kNewKey), darkAccent());
    UIProgressView *progress = (UIProgressView *)SGFindRemembered(tile, &kProgressKey, ^BOOL(UIView *view) { return [view isKindOfClass:UIProgressView.class]; });
    if (!progress) return;
    if (![progress.progressTintColor isEqual:darkAccent()]) progress.progressTintColor = darkAccent();
    UIColor *track = [SGRLookNow().ink colorWithAlphaComponent:0.22];
    if (![progress.trackTintColor isEqual:track]) progress.trackTintColor = track;
}

static void dressCard(UIView *button) {
    if (!pageAround(button)) return;
    if (SGIsBaseSurface(button.layer.backgroundColor)) button.backgroundColor = nil;
    if (SGRLookNow().light && [button.accessibilityIdentifier isEqualToString:@"Shortcut.Card.Home"]) darkenMarks(button);
    if ((SGRLookNow().pixels || SGRLookNow().round) && [button.accessibilityIdentifier isEqualToString:@"Shortcut.Card.Home"]) {
        UIView *cover = SGRFindByIdentifier(button, @"Encore.ImageView", &kCardCoverKey);
        // Its box shows dark corners around a round one, and Spotify paints it after this pass but before the picture.
        if (SGRLookNow().round && cover) {
            void (^clear)(UIImageView *) = ^(UIImageView *view) {
                UIView *box = view.superview.superview;
                if (box.backgroundColor) box.backgroundColor = nil;
            };
            for (UIView *sub in cover.subviews) if ([sub isKindOfClass:UIImageView.class]) {
                clear((UIImageView *)sub);
                SGRObserveImage((UIImageView *)sub, &kFollowKey, clear);
            }
        }
        finishCover(cover, 0);
        return;
    }
    if (![button.accessibilityIdentifier isEqualToString:@"Components.UI.HomeCard"]) return;
    UIView *holder = SGRFindByIdentifier(button, @"Encore.ImageView", &kCardCoverKey);
    if (!holder) return;
    // Top picks (HomeTopPicks.x) rounds the card itself and draws a cover of its own over this one.
    UIImageView *large = SGRHomeLargeCardCover(button);
    if (large) {
        [(UIView *)objc_getAssociatedObject(holder, &kOverKey) removeFromSuperview];
        SGRLookCoarsen(holder, 0);
        if (SGRLookNow().pixels) coarsenPicture(large);
        return;
    }
    finishCover(holder, SGRRadiusCover);
}

#pragma mark - Library

static char kThumbKey, kGridKey;

// A plate that fills its holder and follows its size, which Spotify gives it after the pass that finds it.
@interface SGRLookAddPlate : UIImageView
@end

@implementation SGRLookAddPlate
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    UIImage *image = size.width < 30 ? nil : SGRLookPlate(size, MIN(self.superview.superview.layer.cornerRadius, size.width / 2));
    if (self.image != image) self.image = image;
}
@end

// "Add artists" and the rows like it: Spotify's box behind their glyph is dark, and so is the redesign's glass
// (LibraryRows.x). The plate lies in the box, over its fill, which Spotify paints again as it likes, and under the glyph.
static void plateAddRow(UIView *cell, UIView *thumb) {
    UIView *row = thumb.superview;
    while (row && row != cell && ![row.accessibilityIdentifier hasSuffix:@".Row.Library"]) row = row.superview;
    NSString *name = row.accessibilityIdentifier;
    BOOL adds = [name hasPrefix:@"Add"] || [name hasPrefix:@"Import"];
    UIView *plate = objc_getAssociatedObject(thumb, &kPlateKey), *box = nil, *glyph = nil;
    if (!adds && !plate) return;
    for (UIView *sub in thumb.subviews) {
        if (![sub isMemberOfClass:UIView.class]) continue;
        for (UIView *inside in sub.subviews) if (inside != plate && [inside isKindOfClass:UIImageView.class]) box = sub, glyph = inside;
    }
    SGRLookInkGlyph(glyph, adds ? SGRLookNow().ink : nil);
    if (!adds) {
        [plate removeFromSuperview];
        return;
    }
    if (!box) return;
    if (!plate) {
        plate = [SGRLookAddPlate new];
        plate.backgroundColor = SGRLookNow().addGround;
        plate.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(thumb, &kPlateKey, plate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (box.subviews.firstObject != plate) [box insertSubview:plate atIndex:0];
    plate.frame = box.bounds;
}

static void dressLibraryCell(UIView *cell) {
    // The row takes its size in a pass after its cell's, and what is not a row's width yet is not told apart.
    for (UIView *sub in cell.subviews) [sub layoutIfNeeded];
    clearPaint(cell, cell.bounds.size.width * 0.9, 0);
    UIView *thumb = SGRFindByIdentifier(cell, @"Artwork.Row.Library", &kThumbKey) ?: SGRFindByIdentifier(cell, @"Components.UI.CardLibrary.Artwork", &kGridKey);
    if (!thumb) return;
    if (SGRLookNow().addGround) plateAddRow(cell, thumb);
    if (SGRLookNow().light) {
        static char kPinKey, kPlayingKey;
        SGRLookInkFlat(SGRFindByIdentifier(cell, @"Components.UI.PinIcon", &kPinKey), darkAccent());
        SGRLookInkFlat(SGRFindByIdentifier(cell, @"Components.UI.PlayIndicator", &kPlayingKey), darkAccent());
    }
    finishCover(thumb, -1);
}

%group Look

%hook _TtC16Home_EvoPageImpl33EvoLoadableResourceViewController
- (void)viewDidLayoutSubviews {
    %orig;
    dressHome(((UIViewController *)self).view);
}
%end

%hook _TtC19LegacyUI_ECMCoreKit31InteractableLayoutBackingButton
- (void)layoutSubviews {
    %orig;
    dressCard((UIView *)self);
}
%end

%hook _TtC28YourLibrary_YourLibraryXImpl15YourLibraryView
- (void)layoutSubviews {
    %orig;
    UIView *page = (UIView *)self;
    // Over the playing song's color (LibraryPlayingColour.x), which keeps itself at the back.
    if (!backdropIn(page, SGClassIs(page.subviews.firstObject.class, @"SGRLibraryWashView") ? 1 : 0, NO)) return;
    for (UIView *sub in page.subviews) clearPaint(sub, rowWidth(page), 5);
}
%end

%hook _TtC21YourLibrary_CommonKit47YourLibrarySwipeableCollectionViewCellContainer
- (void)layoutSubviews {
    %orig;
    dressLibraryCell((UIView *)self);
}
%end

// Home's header takes its glass away as it scrolls off (SGRShowGlass): the plate goes with it.
%hook UIVisualEffectView
- (void)setEffect:(UIVisualEffect *)effect {
    %orig;
    UIView *plate = objc_getAssociatedObject(self, &kPlateKey);
    if (plate) plate.alpha = plateAlpha((UIView *)self);
}
%end

%hook _TtCO22Reprise_LiquidGlassKit11LiquidGlass13ChipGlassView
- (void)layoutSubviews {
    %orig;
    if (!pageAround((UIView *)self)) return;
    if (SGRLookNow().light || SGRLookNow().square) plateChip((UIView *)self);
    if (SGRLookNow().type) sizeChipNames((UIView *)self);
}
%end

// Lays a chip's name out in the width it had, after the chip's own pass.
%hook SPTEncoreLabel
- (void)layoutSubviews {
    %orig;
    if (objc_getAssociatedObject(self, &kChipNameKey)) sizeChipNames((UIView *)self);
}
%end

// Library's sort bar.
%hook _TtC21YourLibrary_CommonKit62YourLibraryCollectionReusableViewSupplementaryElementContainer
- (void)layoutSubviews {
    %orig;
    if (!SGRLookNow().light) return;
    static char kArrowsKey, kGridKey;
    SGRLookInkGlyph(SGRFindByIdentifier((UIView *)self, @"Components.UI.SortArrowsIcon", &kArrowsKey), SGRLookNow().ink);
    SGRLookInkGlyph(SGRFindByIdentifier((UIView *)self, @"YourLibraryContent.gridToggle", &kGridKey), SGRLookNow().ink);
}
%end

%hook _TtC19Home_FunkisPageImpl20FunkisViewController
- (void)viewDidLayoutSubviews {
    %orig;
    static char kHeaderKey;
    SGRLookDressHeader(SGFindRemembered(((UIViewController *)self).view, &kHeaderKey, ^BOOL(UIView *v) { return SGClassEndsWith(v.class, @"HomeHeaderView"); }));
}
%end

%hook UILabel
- (void)setTextColor:(UIColor *)color {
    SGRTextPlace place = placeOf(self);
    %orig(place ? inked(color, place) ?: color : color);
}
- (void)setAttributedText:(NSAttributedString *)text {
    SGRTextPlace place = text ? placeOf(self) : SGRTextElsewhere;
    %orig(place ? inkedText(text, place) ?: text : text);
}
- (void)setFont:(UIFont *)font {
    %orig(SGRLookNow().type && placeOf(self) ? SGRLookFont(font) : font);
}
- (void)didMoveToWindow {
    %orig;
    if (self.window) inkLabel(self);
}
%end

// Rows, the sort bar and the list paint their black again as they are pressed, let go and reused.
%hook CALayer
- (void)setBackgroundColor:(CGColorRef)color {
    if (color && NSThread.isMainThread && SGIsBaseSurface(color)) {
        UIView *view = (UIView *)self.delegate;
        if ([view isKindOfClass:UIView.class] && view.layer == self) {
            // Library's grid gives each card a black of its own.
            BOOL card = [view isKindOfClass:%c(_TtC19LegacyUI_ECMCoreKit31InteractableLayoutBackingButton)];
            UIView *page = card || view.bounds.size.width > 280 ? pageAround(view) : nil;
            if (page && view != page && (card || view.bounds.size.width > rowWidth(page))) color = NULL;
        }
    }
    %orig(color);
}
%end

%end

// 9.2.10 has a second class for Home's page, with the same methods.
%group LookHomeIA
%hook _TtC16Home_EvoPageImpl39HomeIAEvoLoadableResourceViewController
- (void)viewDidLayoutSubviews {
    %orig;
    dressHome(((UIViewController *)self).view);
}
%end
%end

%ctor {
    if (!SGRedesignedUI() || !SGRLookNow()) return;
    sg_pages = [NSHashTable weakObjectsHashTable];
    if (SGRLookNow().square) SGRHomeTileRadius = SGRHomeCardRadius = 0;
    %init(Look);
    if (objc_getClass("_TtC16Home_EvoPageImpl39HomeIAEvoLoadableResourceViewController")) %init(LookHomeIA);
}
