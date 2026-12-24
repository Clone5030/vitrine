#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "AppLook.h"
#import "LookKit.h"

#pragma mark - the tab bar

// Drawn over UIKit's platter: the plate, the chosen tab, and each tab's glyph and name where UIKit has them. UIKit's own
// tabs stay under it for touches and VoiceOver.
@interface SGRLookTabs : UIView
@property (nonatomic, strong) UIImageView *plate, *chosen;
@property (nonatomic, strong) NSMutableArray<UIImageView *> *glyphs;
@property (nonatomic, strong) NSMutableArray<UILabel *> *names;
@property (nonatomic, strong) NSMutableArray<UIView *> *lines;
@property (nonatomic) NSInteger index;
@end

@implementation SGRLookTabs
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    // UIKit puts its bubble and the tab it lights back on top as it moves them.
    self.layer.zPosition = 1000;
    _plate = [UIImageView new];
    _chosen = [UIImageView new];
    _glyphs = [NSMutableArray array];
    _names = [NSMutableArray array];
    _lines = [NSMutableArray array];
    _index = NSNotFound;
    [self addSubview:_plate];
    [self addSubview:_chosen];
    return self;
}

- (void)countTo:(NSUInteger)count {
    while (_glyphs.count > count) {
        [_glyphs.lastObject removeFromSuperview];
        [_names.lastObject removeFromSuperview];
        [_lines.lastObject removeFromSuperview];
        [_lines removeLastObject];
        [_glyphs removeLastObject];
        [_names removeLastObject];
    }
    while (_glyphs.count < count) {
        UIImageView *glyph = [UIImageView new];
        glyph.contentMode = UIViewContentModeScaleAspectFit;
        UILabel *name = [UILabel new];
        name.textAlignment = NSTextAlignmentCenter;
        name.adjustsFontSizeToFitWidth = YES;
        name.minimumScaleFactor = 0.7;
        [_glyphs addObject:glyph];
        [_names addObject:name];
        UIView *line = [UIView new];
        line.backgroundColor = SGRLookNow().divider;
        [_lines addObject:line];
        [self addSubview:line];
        [self addSubview:glyph];
        [self addSubview:name];
    }
}
@end

// UIKit's tabs from the leading side, without the copy it lights under its bubble.
static NSArray<UIView *> *tabsIn(UIView *platter) {
    NSMutableArray<UIView *> *tabs = [NSMutableArray array];
    for (UIView *content in platter.subviews) {
        if (!SGClassNamed(content.class, @"ContentView") || SGClassNamed(content.class, @"SelectedContent")) continue;
        for (UIView *tab in content.subviews) if ([tab isKindOfClass:UIControl.class] && !tab.hidden) [tabs addObject:tab];
    }
    BOOL rightToLeft = platter.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    [tabs sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ax = a.center.x, bx = b.center.x;
        return ax == bx ? NSOrderedSame : (ax < bx) != rightToLeft ? NSOrderedAscending : NSOrderedDescending;
    }];
    return tabs;
}

void SGRLookDressTabBar(UITabBar *bar, UIView *platter, UITabBarItem *chosen) {
    SGRLook *look = SGRLookNow();
    if (!look || !platter) return;
    static char kTabsKey;
    SGRLookTabs *tabs = objc_getAssociatedObject(bar, &kTabsKey);
    if (!tabs) {
        tabs = [SGRLookTabs new];
        objc_setAssociatedObject(bar, &kTabsKey, tabs, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *room = SGRLookRoom(platter);
    if (room.subviews.lastObject != tabs) [room addSubview:tabs];
    CGSize size = platter.bounds.size;
    tabs.frame = platter.bounds;
    tabs.plate.frame = tabs.bounds;
    tabs.plate.image = SGRLookPlate(size, size.height / 2);

    NSArray<UIView *> *theirs = tabsIn(platter);
    NSArray<UITabBarItem *> *items = bar.items;
    NSUInteger count = MIN(theirs.count, items.count);
    [tabs countTo:count];
    NSUInteger index = chosen ? [items indexOfObject:chosen] : NSNotFound;
    if (index >= count) index = NSNotFound;
    // A circle of the minimized bar holds one glyph and no name.
    BOOL circle = size.width < size.height * 1.3, bare = circle || look.nameless;
    UIFont *font = SGRLookFont([UIFont systemFontOfSize:10 weight:UIFontWeightSemibold]);
    // Segments from one end to the other, each around UIKit's own tab. One name without the room beside its glyph puts
    // every name under its glyph.
    const CGFloat small = 16, gap = 5, aside = 8;
    BOOL stacked = NO;
    CGRect segments[MAX(count, 1u)];
    // The tabs run from the leading side, the edges below from the left.
    BOOL rightToLeft = platter.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    NSUInteger leftmost = rightToLeft ? count - 1 : 0, rightmost = rightToLeft ? 0 : count - 1;
    for (NSUInteger i = 0; look.square && i < count; i++) {
        CGFloat (^edge)(NSUInteger, NSUInteger) = ^CGFloat(NSUInteger a, NSUInteger b) {   // between a tab and the one right of it
            return round((CGRectGetMaxX([theirs[a].superview convertRect:theirs[a].frame toView:platter])
                          + CGRectGetMinX([theirs[b].superview convertRect:theirs[b].frame toView:platter])) / 2);
        };
        CGFloat left = i == leftmost ? 3 : edge(rightToLeft ? i + 1 : i - 1, i);
        CGFloat right = i == rightmost ? size.width - 3 : edge(i, rightToLeft ? i - 1 : i + 1);
        segments[i] = CGRectMake(left, 3, right - left, size.height - 6);
        CGFloat wide = items[i].title.length ? ceil([items[i].title sizeWithAttributes:@{NSFontAttributeName: font}].width) : 0;
        if (small + gap + wide + 2 * aside > right - left) stacked = YES;
    }
    // The bar is lower on a phone on its side, where UIKit too has a name beside its glyph.
    BOOL low = size.height < 50;
    for (NSUInteger i = 0; i < count; i++) {
        CGRect frame = [theirs[i].superview convertRect:theirs[i].frame toView:platter];
        BOOL lit = i == index;
        UIImageView *glyph = tabs.glyphs[i];
        UILabel *name = tabs.names[i];
        UIImage *image = items[i].selectedImage ?: items[i].image;
        glyph.image = SGRLookGlyph(image, lit);
        BOOL named = !bare && items[i].title.length;
        BOOL inRow = named && (look.square ? !stacked : low);
        CGFloat side = 28, top = named && !low ? 7 : (size.height - side) / 2;
        glyph.bounds = CGRectMake(0, 0, side, side);
        glyph.center = CGPointMake(circle ? size.width / 2 : CGRectGetMidX(frame), top + side / 2);
        name.hidden = !named;
        name.font = font;
        name.text = items[i].title;
        name.textColor = lit ? look.chosenInk : look.barInk;
        name.frame = CGRectMake(CGRectGetMinX(frame) + 2, top + side + 1, frame.size.width - 4, ceil(font.lineHeight));
        tabs.lines[i].hidden = YES;
        if (look.square) {
            frame = segments[i];
            tabs.lines[i].hidden = i == leftmost;
            tabs.lines[i].frame = CGRectMake(frame.origin.x - 1, 1, 2, size.height - 2);
            side = small;
            glyph.bounds = CGRectMake(0, 0, side, side);
            glyph.center = CGPointMake(CGRectGetMidX(frame), size.height / 2);
            if (named && stacked) {
                glyph.center = CGPointMake(CGRectGetMidX(frame), size.height / 2 - 8);
                name.frame = CGRectMake(frame.origin.x + 2, size.height / 2 + 4, frame.size.width - 4, ceil(font.lineHeight));
            }
        }
        if (inRow) {
            if (!look.square) side = 24;
            CGFloat wide = ceil([name sizeThatFits:CGSizeMake(CGFLOAT_MAX, 30)].width);
            CGFloat x = round(CGRectGetMidX(frame) - (side + gap + wide) / 2);
            glyph.bounds = CGRectMake(0, 0, side, side);
            glyph.center = CGPointMake(x + (rightToLeft ? wide + gap : 0) + side / 2, size.height / 2);
            name.frame = CGRectMake(rightToLeft ? x : x + side + gap, 0, wide, size.height);
        }
        if (!lit) continue;
        CGRect plate = circle ? CGRectInset(tabs.bounds, 5, 5) : CGRectMake(CGRectGetMinX(frame), 4, frame.size.width, size.height - 8);
        if (look.square) {
            plate = frame;
        } else if (bare) {
            CGFloat round = size.height - 14;
            plate = CGRectMake(glyph.center.x - round / 2, 7, round, round);
        } else if (!circle) {
            // The outer tabs' reaches the plate's end as far as its own rim leaves room.
            CGFloat left = i == leftmost ? 4 : CGRectGetMinX(plate), right = i == rightmost ? size.width - 4 : CGRectGetMaxX(plate);
            plate.origin.x = left;
            plate.size.width = right - left;
        }
        void (^move)(void) = ^{ tabs.chosen.frame = plate; };
        BOOL moved = tabs.index != NSNotFound && tabs.index != (NSInteger)i && tabs.window && !UIAccessibilityIsReduceMotionEnabled();
        tabs.chosen.image = SGRLookChosen(plate.size);
        if (moved) SGRAnimate(SGRMotionFade, move, nil);
        else move();
    }
    tabs.chosen.hidden = index == NSNotFound;
    tabs.index = index;
}

#pragma mark - the now playing bar

void SGRLookDressCard(UIView *glass, UIView *bar, CGFloat radius) {
    SGRLook *look = SGRLookNow();
    if (!look || !SGRLookIsGlass(glass)) return;
    UIView *content = SGRLookRoom(glass);
    static char kPlateKey, kDiscKey, kPlayKey;
    UIImageView *plate = objc_getAssociatedObject(glass, &kPlateKey);
    if (!plate) {
        plate = [UIImageView new];
        plate.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(glass, &kPlateKey, plate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [content insertSubview:plate atIndex:0];
    }
    plate.frame = content.bounds;
    plate.image = SGRLookPlate(glass.bounds.size, radius);

    static char kConnectKey, kPlusKey;
    if (look.light) {
        SGRLookInkGlyph(SGRFindByIdentifier(bar, @"Components.ConnectButtonOutputSwitcher", &kConnectKey), look.barInk);
        SGRLookInkGlyph(SGRFindByIdentifier(bar, @"Components.UI.AddToButton", &kPlusKey), look.barInk);
    }

    static char kProgressKey;
    if (look.progress) SGRLookInkGlyph(SGRFindByIdentifier(bar, @"now-playing-bar-duration", &kProgressKey), look.progress);

    UIView *play = SGRFindByIdentifier(bar, @"SPTNowPlayingPlayButton", &kPlayKey);
    if (look.pixels && play) SGRLookCoarsen(play, 1.5);
    if (!look.playDisc || !play) return;
    UIImageView *disc = objc_getAssociatedObject(play, &kDiscKey);
    if (!disc) {
        CGFloat side = 36;
        disc = [[UIImageView alloc] initWithImage:look.playDisc(side)];
        disc.bounds = CGRectMake(0, 0, side, side);
        objc_setAssociatedObject(play, &kDiscKey, disc, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *room = SGRLookRoom(play);
    if (room.subviews.firstObject != disc) [room insertSubview:disc atIndex:0];
    disc.center = CGPointMake(CGRectGetMidX(play.bounds), CGRectGetMidY(play.bounds));
}
