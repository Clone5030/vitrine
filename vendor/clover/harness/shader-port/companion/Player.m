#import "Host.h"
#import <AVFoundation/AVFoundation.h>

static UIView *(*playerField)(void);
static UIView *(*coverList)(void);
static CGRect (*coverFrame)(UIView *);
static BOOL (*lyricsOpen)(void);
static UIImage *(*nowPlayingArtwork)(NSString **, NSString **);
static NSInteger (*accentRGB)(void);
static uint64_t (*readBands)(float *);
static uint64_t (*readWave)(float *);
static void (*fieldLayout)(UIView *, SEL);
static void (*overlayMove)(UIView *, SEL);
static void (*fullLayout)(UIView *, SEL);
static void (*landscapeLayout)(UIViewController *, SEL);
static void (*playMotion)(UIView *, SEL, NSURL *, UIImage *);
static Class overlayClass, fullscreenClass, landscapeClass;
static __weak UIView *motionView;
static NSString *motionTrack;
static NSMapTable<UIView *, UIView *> *landscapeCovers;
static void (*coverLayout)(UIView *, SEL);
static __weak UICollectionView *maskedList;
static CALayer *listMask;
static NSHashTable<UIView *> *disabledCells;
static NSHashTable<UITapGestureRecognizer *> *disabledTaps;
static BOOL restoreSelection;
static NSMapTable<UIView *, CALayer *> *coverMasks;
static NSMapTable<UIView *, UIView *> *fieldOwners;
static char fieldMasksKey;

// Only the artwork plane belongs to us. Keep the host's motion and spectrum
// sources available to shaders, without drawing their original effects too.
static void reconcileField(UIView *field) {
    NSMapTable<CALayer *, CALayer *> *masks = objc_getAssociatedObject(field, &fieldMasksKey);
    BOOL active = NO;
    for (UIView *owner in fieldOwners) {
        if ([fieldOwners objectForKey:owner] == field) { active = YES; break; }
    }
    for (CALayer *layer in masks.keyEnumerator.allObjects) {
        CALayer *mask = [masks objectForKey:layer];
        if (active && layer.superlayer == field.layer && layer.mask == mask) continue;
        if (layer.mask == mask) layer.mask = nil;
        [masks removeObjectForKey:layer];
    }
    if (!active) return;
    if (!masks) {
        masks = [NSMapTable weakToStrongObjectsMapTable];
        objc_setAssociatedObject(field, &fieldMasksKey, masks, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // The companion's player and lyric backdrop use z=1 and z=2 respectively.
    for (CALayer *layer in field.layer.sublayers) {
        if (layer.zPosition > 0 || layer.mask) continue;
        CALayer *mask = [CALayer layer];
        [masks setObject:mask forKey:layer];
        layer.mask = mask;
    }
}

void ShaderHostOwnField(UIView *shader, UIView *field) {
    UIView *old = [fieldOwners objectForKey:shader];
    if (field && ![field isKindOfClass:NSClassFromString(@"SGRArtworkField")]) field = nil;
    if (old == field) return;
    [fieldOwners removeObjectForKey:shader];
    if (old) reconcileField(old);
    if (field) {
        [fieldOwners setObject:field forKey:shader];
        reconcileField(field);
    }
}

void SGRShaderAudio(__unused BOOL need) {
    // Both stock hosts own a single output reader. Reuse its snapshots without
    // claiming the reader or changing which player background the user selected.
}

uint64_t SGRSpectrumRead(float levels[24]) {
    return readBands ? readBands(levels) : 0;
}

void SGRSpectrumShaderRead(float spectrum[128], float wave[256], __unused float keys[12]) {
    float bands[24];
    if (readBands && readBands(bands))
        for (NSUInteger i = 0; i < 128; i++) spectrum[i] = fmaxf(0, (bands[i * 24 / 128] + 60) / 60);
    if (readWave) {
        float samples[128] = {0};
        if (readWave(samples))
            for (NSUInteger i = 0; i < 256; i++) wave[i] = samples[i / 2];
    }
}

AVPlayerItem *SGRShaderMotionItem(void) {
    UIView *field = playerField ? playerField() : nil;
    UIView *motion = motionView;
    if (!motion.window || motion.window != field.window || motion.hidden ||
        ![motion isDescendantOfView:field.superview] || ![motionTrack isEqual:SGShaderPortCurrentFeed().trackURI]) return nil;
    AVPlayer *player = ShaderHostObject(motion, "_player");
    return [player isKindOfClass:AVPlayer.class] ? player.currentItem : nil;
}

CGRect SGRShaderCover(UIView *view) {
    UIView *field = view.superview;
    if (playerField && field == playerField() && coverFrame) return coverFrame(view);
    UIView *cover = [landscapeCovers objectForKey:field];
    return cover ? [view convertRect:cover.bounds fromView:cover] : CGRectNull;
}

static UIImage *artwork(NSString *track, NSString **identity) {
    NSString *owner = nil;
    UIImage *image = nowPlayingArtwork ? nowPlayingArtwork(&owner, identity) : nil;
    return track && [track isEqualToString:owner] ? image : nil;
}

UIImage *SGRShaderArtworkForURI(NSString *uri) { return artwork(uri, NULL); }

static UIViewController *controllerOf(UIView *view) {
    for (UIResponder *next = view.nextResponder; next; next = next.nextResponder) {
        if ([next isKindOfClass:UIViewController.class]) return (UIViewController *)next;
    }
    return nil;
}

UIView *SGRShaderLyricsCanvas(UIView *page) {
    for (UIView *view = page.superview; view; view = view.superview) {
        if (fullscreenClass && [view isKindOfClass:fullscreenClass]) return view;
        if (overlayClass && [view isKindOfClass:overlayClass]) return playerField ? playerField() : nil;
    }
    UIViewController *controller = controllerOf(page);
    return landscapeClass && [controller isKindOfClass:landscapeClass] ? ShaderHostObject(controller, "_field") : nil;
}

BOOL ShaderHostIsFullLyrics(UIView *page) {
    for (UIView *view = page.superview; view; view = view.superview) {
        if (fullscreenClass && [view isKindOfClass:fullscreenClass]) return YES;
        if (overlayClass && [view isKindOfClass:overlayClass]) return !lyricsOpen || lyricsOpen();
    }
    return landscapeClass && [controllerOf(page) isKindOfClass:landscapeClass];
}

static void maskCover(UIView *view, BOOL hide) {
    CALayer *mask = [coverMasks objectForKey:view];
    if (!hide) {
        if (mask && view.layer.mask == mask) view.layer.mask = nil;
        [coverMasks removeObjectForKey:view];
    } else if (!view.layer.mask) {
        mask = [CALayer layer];
        [coverMasks setObject:mask forKey:view];
        view.layer.mask = mask;
    }
}

static void restoreCarousel(void) {
    UICollectionView *list = maskedList;
    maskedList = nil;
    if (listMask && list.layer.mask == listMask) list.layer.mask = nil;
    listMask = nil;
    if (restoreSelection) list.allowsSelection = YES;
    restoreSelection = NO;
    for (UIView *cell in disabledCells) cell.userInteractionEnabled = YES;
    for (UITapGestureRecognizer *tap in disabledTaps) tap.enabled = YES;
    [disabledCells removeAllObjects];
    [disabledTaps removeAllObjects];
    for (UIView *view in coverMasks.keyEnumerator.allObjects)
        if ([view isKindOfClass:UICollectionViewCell.class]) maskCover(view, NO);
}

// Keep the scroll view's pan recognizer and Clover's window taps alive. An
// empty layer mask alone does not remove Spotify's artwork from hit testing.
static void suppressCell(UICollectionView *list, UIView *cell) {
    if (!list.layer.mask) {
        listMask = [CALayer layer];
        list.layer.mask = listMask;
    }
    // The host may already own the list mask during a motion transition.
    maskCover(cell, YES);
    if (cell.userInteractionEnabled) {
        [disabledCells addObject:cell];
        cell.userInteractionEnabled = NO;
    }
    if (list.allowsSelection) {
        restoreSelection = YES;
        list.allowsSelection = NO;
    }
    for (UIGestureRecognizer *gesture in list.gestureRecognizers) {
        if (gesture.enabled && [gesture isKindOfClass:UITapGestureRecognizer.class]) {
            [disabledTaps addObject:(UITapGestureRecognizer *)gesture];
            gesture.enabled = NO;
        }
    }
}

static void updateCovers(UIView *field) {
    BOOL hide = SGShaderPortReplacesCover(field);
    UIView *landscapeCover = [landscapeCovers objectForKey:field];
    if (landscapeCover) {
        maskCover(landscapeCover, hide);
        return;
    }
    if (playerField && playerField() && field != playerField()) return;
    if (!hide) { restoreCarousel(); return; }
    UICollectionView *list = coverList ? (id)coverList() : nil;
    // The host can't find the centered tilt view midway through paging.
    if (![list isKindOfClass:UICollectionView.class]) return;
    if (list != maskedList) {
        restoreCarousel();
        maskedList = list;
    }
    Class cellClass = NSClassFromString(@"_TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl");
    for (UIView *cell in list.visibleCells)
        if ([cell isKindOfClass:cellClass]) suppressCell(list, cell);
}

// Paging can lay out a new artwork cell without laying out the field.
static void layoutCover(UIView *cell, SEL cmd) {
    coverLayout(cell, cmd);
    UIView *field = playerField ? playerField() : nil;
    if (!field || !SGShaderPortReplacesCover(field)) return;
    UICollectionView *list = maskedList;
    if (list && [cell isDescendantOfView:list]) suppressCell(list, cell);
    else updateCovers(field);
}

void ShaderHostCoverChanged(UIView *field) { if (field) updateCovers(field); }

static void layoutField(UIView *field, SEL cmd) {
    fieldLayout(field, cmd);
    if (fieldOwners.count || objc_getAssociatedObject(field, &fieldMasksKey)) reconcileField(field);
    if (!playerField || field != playerField()) return;
    SGPortShader *pick = SGShaderPortOn() && lyricsOpen && lyricsOpen() ? SGShaderPortPick(SGShaderPortSpotLyrics) : nil;
    SGShaderPortAttach(field, pick && !pick.linePass ? SGShaderPortSpotLyrics : SGShaderPortSpotPlayer, YES);
    updateCovers(field);
}

static void moveOverlay(UIView *overlay, SEL cmd) {
    overlayMove(overlay, cmd);
    if (playerField) [playerField() setNeedsLayout];
}

static void layoutFull(UIView *view, SEL cmd) {
    fullLayout(view, cmd);
    SGShaderPortAttach(view, SGShaderPortSpotLyrics, NO);
}

static void layoutLandscape(UIViewController *controller, SEL cmd) {
    landscapeLayout(controller, cmd);
    UIView *field = ShaderHostObject(controller, "_field");
    UIView *cover = ShaderHostObject(controller, "_cover");
    if (![field isKindOfClass:UIView.class] || ![cover isKindOfClass:UIView.class]) return;
    [landscapeCovers setObject:cover forKey:field];
    SGPortShader *pick = SGShaderPortOn() && ShaderHostBool(controller, "_lines") ? SGShaderPortPick(SGShaderPortSpotLyrics) : nil;
    SGShaderPortAttach(field, pick && !pick.linePass ? SGShaderPortSpotLyrics : SGShaderPortSpotPlayer, YES);
    updateCovers(field);
}

static void startMotion(UIView *view, SEL cmd, NSURL *file, UIImage *poster) {
    playMotion(view, cmd, file, poster);
    if (!SGShaderPortOn()) return;
    UIView *field = playerField ? playerField() : nil;
    if (!field.superview || ![view isDescendantOfView:field.superview]) return;
    motionView = view;
    motionTrack = SGURIString(SGPlayerState().track.URI);
}

// Keep this independent of SGRPaletteRequest: its struct layout differs across forks.
static void updatePalette(SGShaderPortFeed *feed, UIImage *image) {
    feed.color0 = feed.color1 = feed.color2 = nil;
    if (!image.CGImage) return;
    uint8_t pixels[16] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixels, 2, 2, 8, 8, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!ctx) return;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0, 0, 2, 2), image.CGImage);
    CGContextRelease(ctx);
    feed.color0 = [UIColor colorWithRed:pixels[0] / 255.0 green:pixels[1] / 255.0 blue:pixels[2] / 255.0 alpha:1];
    feed.color1 = [UIColor colorWithRed:pixels[4] / 255.0 green:pixels[5] / 255.0 blue:pixels[6] / 255.0 alpha:1];
    feed.color2 = [UIColor colorWithRed:pixels[8] / 255.0 green:pixels[9] / 255.0 blue:pixels[10] / 255.0 alpha:1];
}

void ShaderHostRefreshFeed(void) {
    if (!SGShaderPortOn()) return;
    SGShaderPortFeed *feed = SGShaderPortCurrentFeed();
    NSInteger rgb = accentRGB ? accentRGB() : 0x1ed760;
    feed.accent = [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0
                                 blue:(rgb & 255) / 255.0 alpha:1];
    NSString *track = SGURIString(SGPlayerState().track.URI), *identity = nil;
    UIImage *image = artwork(track, &identity);
    feed.trackURI = track;
    feed.artworkID = image ? identity : nil;
    if (feed.artwork == image) return;
    feed.artwork = image;
    updatePalette(feed, image);
    [NSNotificationCenter.defaultCenter postNotificationName:SGShaderPortPaletteReadyNotification object:track];
}

void ShaderHostInstallPlayer(void) {
    nowPlayingArtwork = ShaderHostSymbol("SGRNowPlayingArtwork");
    accentRGB = ShaderHostSymbol("SGRAccentRGB");
    readBands = ShaderHostSymbol("SGRSpectrumRead");
    readWave = ShaderHostSymbol("SGRSpectrumReadWaveform");
    for (NSString *name in @[@"spotifyglass.redesign.nowPlayingArtworkDidChange", SGShaderPortDidChangeNotification,
                             UIApplicationDidBecomeActiveNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
            dispatch_async(dispatch_get_main_queue(), ^{ ShaderHostRefreshFeed(); });
        }];
    }
    if (!SGRedesignedUI()) return;
    playerField = ShaderHostSymbol("SGRPlayerField");
    coverList = ShaderHostSymbol("SGRPlayerCoverList");
    coverFrame = ShaderHostSymbol("SGRPlayerCoverFrameIn");
    lyricsOpen = ShaderHostSymbol("SGRPlayerLyricsOpen");
    overlayClass = NSClassFromString(@"SGRPlayerLyricsOverlay");
    fullscreenClass = NSClassFromString(@"_TtC32Lyrics_FullscreenElementPageImpl14FullscreenView");
    landscapeClass = NSClassFromString(@"SGRLandscapeLyricsController");
    coverMasks = [NSMapTable weakToStrongObjectsMapTable];
    disabledCells = [NSHashTable weakObjectsHashTable];
    disabledTaps = [NSHashTable weakObjectsHashTable];
    ShaderHostHook(NSClassFromString(@"_TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl"),
        @selector(layoutSubviews), (IMP)layoutCover, (IMP *)&coverLayout);
    fieldOwners = [NSMapTable weakToWeakObjectsMapTable];
    landscapeCovers = [NSMapTable weakToWeakObjectsMapTable];
    ShaderHostHook(NSClassFromString(@"SGRArtworkField"), @selector(layoutSubviews), (IMP)layoutField, (IMP *)&fieldLayout);
    ShaderHostHook(overlayClass, @selector(didMoveToWindow), (IMP)moveOverlay, (IMP *)&overlayMove);
    ShaderHostHook(fullscreenClass, @selector(layoutSubviews), (IMP)layoutFull, (IMP *)&fullLayout);
    ShaderHostHook(landscapeClass, @selector(viewDidLayoutSubviews), (IMP)layoutLandscape, (IMP *)&landscapeLayout);
    ShaderHostHook(NSClassFromString(@"SGRPlayerMotionView"), @selector(playFile:poster:), (IMP)startMotion, (IMP *)&playMotion);
}
