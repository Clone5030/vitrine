// Native artist downloads use a non-arranged control in Spotify's existing action row.
// Spotify owns the row and its arranged views; none of those views are moved or hidden here.
#import <objc/runtime.h>
#import <objc/message.h>
#import "Core/SGCore.h"
#import "Artist.h"
#import "Shared/Navigation/TabIcons.h"
#import "Shared/Pixie/PixieDownloads.h"

static char kNativeArtistDownloadContext;
static NSString *const kArtistMenuPrefix = @"Components.UI.ContextMenuButton-";
static NSString *const kArtistPageIdentifier = @"creator-page";
static NSString *const kShuffleIdentifier = @"Components.UI.ShuffleButton";
static NSString *const kTitleIdentifier = @"Encore.AdaptiveTitle";

static NSCharacterSet *invalidArtistIdentifierCharacters(void) {
    static NSCharacterSet *invalid;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        invalid = [NSCharacterSet characterSetWithCharactersInString:
            @"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"].invertedSet;
    });
    return invalid;
}

static NSString *artistURI(NSString *value) {
    NSString *prefix = @"spotify:artist:";
    if (![value isKindOfClass:NSString.class] || ![value hasPrefix:prefix]) return nil;
    NSString *identifier = [value substringFromIndex:prefix.length];
    return identifier.length == 22 && [identifier rangeOfCharacterFromSet:invalidArtistIdentifierCharacters()].location == NSNotFound
        ? value : nil;
}

static SEL pageURISelector(void) {
    static SEL selector;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ selector = NSSelectorFromString(@"spt_pageURI"); });
    return selector;
}

// The page and presenter classes are stable across a layout pass. Cache only method metadata;
// the page URI itself is read again when identity needs refreshing.
static Method pageURIMethodForClass(Class cls) {
    static NSMapTable<Class, id> *methods;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        methods = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality
                                        valueOptions:NSPointerFunctionsStrongMemory];
    });

    @synchronized (methods) {
        id cached = [methods objectForKey:cls];
        if (cached) return (Method)[cached pointerValue];

        SEL selector = pageURISelector();
        Method method = class_getInstanceMethod(cls, selector);
        char type[16] = {0};
        BOOL valid = method && method_getNumberOfArguments(method) == 2;
        if (valid) {
            method_getReturnType(method, type, sizeof(type));
            valid = type[0] == '@';
        }
        if (valid) [methods setObject:[NSValue valueWithPointer:method] forKey:cls];
        return valid ? method : NULL;
    }
}

@interface SGNativeArtistDownloadContext : NSObject
@property(nonatomic, weak) UIView *header, *menu, *shuffle, *titleView, *row, *page;
@property(nonatomic, weak) UIView *menuParent, *shuffleParent;
@property(nonatomic, weak) UIView *constraintMenu, *constraintRow;
@property(nonatomic, weak) UILabel *titleLabel;
@property(nonatomic, weak) UIViewController *presenter;
@property(nonatomic, strong) UIButton *button;
@property(nonatomic, copy) NSArray<NSLayoutConstraint *> *constraints;
@property(nonatomic, copy) NSString *uri, *name, *menuIdentifier, *headerURI;
- (void)open;
@end

static BOOL isDescendant(UIView *view, UIView *ancestor) {
    return view && ancestor && view != ancestor && [view isDescendantOfView:ancestor];
}

static UIView *creatorPageForHeader(UIView *header) {
    for (UIView *view = header; view; view = view.superview) {
        if ([view.accessibilityIdentifier isEqualToString:kArtistPageIdentifier]) return view;
    }
    return nil;
}

static BOOL isHorizontalActionRow(UIView *row, UIView *header, UIView *menu, UIView *shuffle) {
    if (!row || row == header || !isDescendant(row, header) || !isDescendant(menu, row) || !isDescendant(shuffle, row)) return NO;
    return ![row isKindOfClass:UIStackView.class] || ((UIStackView *)row).axis == UILayoutConstraintAxisHorizontal;
}

static UIView *commonActionRow(UIView *header, UIView *menu, UIView *shuffle) {
    for (UIView *row = menu.superview; row && row != header; row = row.superview) {
        if ([shuffle isDescendantOfView:row] && isHorizontalActionRow(row, header, menu, shuffle)) return row;
    }
    return nil;
}

static BOOL cachedAnchorsValid(SGNativeArtistDownloadContext *context, UIView *header) {
    UIView *menu = context.menu, *shuffle = context.shuffle, *title = context.titleView;
    UILabel *label = context.titleLabel;
    if (context.header != header || !isDescendant(menu, header) || ![menu.accessibilityIdentifier hasPrefix:kArtistMenuPrefix] ||
        !isDescendant(shuffle, header) || ![shuffle.accessibilityIdentifier isEqualToString:kShuffleIdentifier] ||
        !isDescendant(title, header) || ![title.accessibilityIdentifier isEqualToString:kTitleIdentifier] ||
        !(label == title || isDescendant(label, title)) ||
        context.menuParent != menu.superview || context.shuffleParent != shuffle.superview) return NO;
    if (!isHorizontalActionRow(context.row, header, menu, shuffle)) return NO;
    return YES;
}

static void cacheAnchors(SGNativeArtistDownloadContext *context, UIView *header) {
    __block UIView *menu = nil, *shuffle = nil, *title = nil;
    __block UILabel *label = nil;
    SGForEachView(header, ^(UIView *view) {
        NSString *identifier = view.accessibilityIdentifier;
        if (!menu && [identifier hasPrefix:kArtistMenuPrefix]) menu = view;
        if (!shuffle && [identifier isEqualToString:kShuffleIdentifier]) shuffle = view;
        if (!title && [identifier isEqualToString:kTitleIdentifier]) title = view;
        if (title && !label && [view isKindOfClass:UILabel.class] && (view == title || isDescendant(view, title))) {
            label = (UILabel *)view;
        }
    });

    UIView *row = commonActionRow(header, menu, shuffle);
    context.header = header;
    context.menu = menu;
    context.shuffle = shuffle;
    context.menuParent = menu.superview;
    context.shuffleParent = shuffle.superview;
    context.titleView = title;
    context.titleLabel = label;
    context.row = row;
}

static NSString *freshPageURI(UIView *page, UIViewController **presenterOut) {
    NSString *pageURI = nil;
    UIViewController *firstPresenter = nil;
    UIViewController *uriPresenter = nil;
    SEL selector = pageURISelector();
    for (UIResponder *responder = page; responder; responder = responder.nextResponder) {
        if (![responder isKindOfClass:UIViewController.class]) continue;
        UIViewController *controller = (UIViewController *)responder;
        if (!firstPresenter) firstPresenter = controller;
        Method method = pageURIMethodForClass(object_getClass(responder));
        if (!method) continue;
        id value = ((id (*)(id, SEL))objc_msgSend)(responder, selector);
        if (![value isKindOfClass:NSURL.class]) continue;
        NSString *candidate = artistURI([value absoluteString]);
        if (!candidate) continue;
        pageURI = candidate;
        uriPresenter = controller;
        break;
    }
    if (presenterOut) *presenterOut = uriPresenter ?: firstPresenter;
    return pageURI;
}

static void setUnavailable(SGNativeArtistDownloadContext *context) {
    if (!context) return;
    context.uri = nil;
    if (!context.button.hidden) context.button.hidden = YES;
    if (context.button.enabled) context.button.enabled = NO;
}

static void updateDownloads(UIView *header, BOOL readPage);

@implementation SGNativeArtistDownloadContext
- (void)open {
    UIView *header = self.header;
    if (!header) return;
    updateDownloads(header, YES);
    if (!self.button.hidden && self.button.enabled && self.uri && self.presenter) {
        SGPixieShowArtistDownloads(self.uri, self.name ?: @"Artist", self.presenter);
    }
}
@end

// `readPage` asks the page controller for its URI again. Layout passes skip that while the header's artist is the
// same, and a tap always reads it before Pixie opens.
static void updateDownloads(UIView *header, BOOL readPage) {
    if (!header || !SGNativeUI() || !SGPixieCanShowArtistDownloads()) return;
    SGNativeArtistDownloadContext *context = objc_getAssociatedObject(header, &kNativeArtistDownloadContext);
    UIView *page = creatorPageForHeader(header);
    if (!page) {
        setUnavailable(context);
        if (context) context.page = nil;
        return;
    }

    if (!context || !cachedAnchorsValid(context, header)) {
        if (!context) {
            context = [SGNativeArtistDownloadContext new];
            context.header = header;
            objc_setAssociatedObject(header, &kNativeArtistDownloadContext, context, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        cacheAnchors(context, header);
    }

    UIView *menu = context.menu, *shuffle = context.shuffle, *row = context.row;
    NSString *menuIdentifier = menu.accessibilityIdentifier;
    if (![context.menuIdentifier isEqualToString:menuIdentifier]) {
        readPage = YES;
        context.menuIdentifier = [menuIdentifier copy];
        context.headerURI = artistURI([menuIdentifier hasPrefix:kArtistMenuPrefix]
            ? [@"spotify:artist:" stringByAppendingString:[menuIdentifier substringFromIndex:kArtistMenuPrefix.length]] : nil);
    }

    if (!menu || !shuffle || !isHorizontalActionRow(row, header, menu, shuffle)) {
        setUnavailable(context);
        return;
    }

    if (readPage || page != context.page || !context.uri || !context.presenter) {
        UIViewController *presenter = nil;
        NSString *pageURI = freshPageURI(page, &presenter);
        context.page = page;
        context.presenter = presenter;
        // A reused header between two artists must settle before its action can run.
        context.uri = pageURI && context.headerURI && ![pageURI isEqualToString:context.headerURI]
            ? nil : pageURI ?: context.headerURI;
        if (!context.uri || !presenter) {
            setUnavailable(context);
            return;
        }
    }

    if (!context.button) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        UIColor *color = [UIColor colorWithWhite:1 alpha:0.7];
        UIView *glyph = SGTabIconView(@"download", NO, color);
        glyph.translatesAutoresizingMaskIntoConstraints = NO;
        glyph.userInteractionEnabled = NO;
        glyph.accessibilityElementsHidden = YES;
        [button addSubview:glyph];
        [NSLayoutConstraint activateConstraints:@[
            [glyph.widthAnchor constraintEqualToConstant:24],
            [glyph.heightAnchor constraintEqualToConstant:24],
            [glyph.centerXAnchor constraintEqualToAnchor:button.centerXAnchor],
            [glyph.centerYAnchor constraintEqualToAnchor:button.centerYAnchor]
        ]];
        button.tintColor = color;
        button.translatesAutoresizingMaskIntoConstraints = NO;
        button.accessibilityIdentifier = @"PixieNativeArtistDownload";
        button.accessibilityLabel = @"Artist downloads";
        [button addTarget:context action:@selector(open) forControlEvents:UIControlEventTouchUpInside];
        context.button = button;
    }

    NSString *name = context.titleLabel.text;
    if (![context.name isEqualToString:name]) context.name = name;
    if (context.constraintRow != row || context.constraintMenu != menu || context.button.superview != row) {
        [NSLayoutConstraint deactivateConstraints:context.constraints ?: @[]];
        if (context.button.superview != row) {
            [context.button removeFromSuperview];
            [row addSubview:context.button];
        }
        context.menu = menu;
        context.row = row;
        context.constraintMenu = menu;
        context.constraintRow = row;
        context.constraints = @[
            [context.button.leadingAnchor constraintEqualToAnchor:menu.trailingAnchor],
            [context.button.centerYAnchor constraintEqualToAnchor:menu.centerYAnchor],
            [context.button.widthAnchor constraintEqualToConstant:44],
            [context.button.heightAnchor constraintEqualToConstant:44]
        ];
        [NSLayoutConstraint activateConstraints:context.constraints];
    }

    CGRect menuFrame = [menu convertRect:menu.bounds toView:row];
    CGRect shuffleFrame = [shuffle convertRect:shuffle.bounds toView:row];
    // The button follows ⋯ on its trailing side, which is the left in a right-to-left row.
    BOOL rtl = row.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    BOOL fits = CGRectGetWidth(menuFrame) > 0 && (rtl
        ? CGRectGetMinX(menuFrame) - 44 >= CGRectGetMaxX(shuffleFrame) - 0.5
        : CGRectGetMaxX(menuFrame) + 44 <= CGRectGetMinX(shuffleFrame) + 0.5);
    if (context.button.hidden == fits) context.button.hidden = !fits;
    if (!context.button.enabled) context.button.enabled = YES;
}

void SGArtistUpdateDownloads(UIView *header) {
    updateDownloads(header, NO);
}
