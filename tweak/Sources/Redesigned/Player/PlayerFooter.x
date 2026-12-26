// Player redesign: the footer as the Music app's row of three glyphs, lyrics, devices and queue, spread
// evenly across the player, and no share button.
//
// Spotify's footer is Connect with the device's name at the leading edge, share, and the queue at the
// trailing edge. Connect and the queue stay Spotify's controls (the device sheet, the remote device
// tint, the Jam avatars) and are only moved, by a translation of the arranged view that holds each: a
// transform survives the stack view laying them out again, and moving the holder keeps its touches
// inside its own bounds. The device name goes transparent, since the glyph alone sits in the middle, and
// Connect's holder takes touches only in a square over the glyph (SGRPlayerCoverConnect). The queue's control is
// 32pt high, so it takes them in a square of the same size as well (coverQueue).
// Both draw the Music app's glyphs, AirPlay audio and a bulleted list (issue #109): a stand-in inside each of
// Spotify's glyph views, so it is hidden, faded and pulsed with Spotify's own, while Spotify's drawing goes
// clear at its source. Connect's glyph is an image Spotify draws the color into: each new one is read once for
// that color, and is swapped for a clear image of its size. With Color the device button (SGRKeyPlayerLitDevice, on
// by default), a lit glyph lights in the accent (or the cover's, PlayerCoverAccent.x); when switched off, the stand-in
// stays the uniform footer color like Apple Music's route button.
// The queue's is an SPTEncoreIconView: its foreground colors are kept
// for the stand-in and Spotify's drawn clear.
// Connect's glyph follows what the audio plays through, as the Music app's route button does: the system's own name for
// the active route (fetchAppleRouteSymbol, which asks in Apple's order: Shared Audio, the phone's speaker, then the devices),
// the audio session's port where that does not answer, and while Spotify plays on another device, the type it reports for
// it (connectEntitySymbol). It is worked out when the route, Spotify's glyph or the device's name changes, not per pass.
// Spotify has no lyrics control down here, so that one is the Kit's glyph button, and it turns the
// lyrics in the player on and off (PlayerLyrics.x): filled while they are up, dimmed and dead for a
// track that has none.
// Spotify's icons (SGRKeyPlayerSpotifyIcons) leaves Connect's and the queue's glyphs Spotify's, and draws the Lyrics
// glyph as Spotify's Encore "quote" / "quoteActive", lit in the primary color while lyrics are up.
//
// The row sits lower than Spotify puts it, just over the home indicator the way the Music app's does
// (issue #54): the footer unit's view is translated down, the controls follow it part of the way, and a
// band of the redesign's hands the touches below the bottom stack's bounds back to the row.
//
// Tree (trees/clean/player/01.txt:295-320): FooterElementsUnit's view 402x44 > UIStackView 382x44 >
// ElementView > ConnectButtonOutputSwitcherViewHolder id=Components.ConnectButtonOutputSwitcher 153x36
// (a 19x19 UIImageView glyph and a MarqueeLabel with the device name), a spacer, a hidden media trimmer,
// ElementView > EncoreButton id=ShareButtonNowPlayingView 44x44, ElementView > Queue control
// id=QueueButtonNowPlaying 47x32 (an 18x18 SPTEncoreIconView id=Encore.IconView glyph, out/rep/ptree.txt:1228-1279).
#import <substrate.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Headers/SPTEncoreIconView.h"
#import "Player.h"
#import "Redesigned/Theme/PlayerSkin.h"
#import "Shared/Navigation/TabIcons.h"
#import "Shared/Navigation/Links.h"
#import "Shared/Navigation/TabItems.h"
#import "Shared/Player/PlayerState.h"
#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>

static const CGFloat kLyricsGlyphSize = 20;
static const CGFloat kSpotifyQuoteVisualScale = 0.875;
// Filled and at full strength while the lyrics are up, the way the Music app marks the control that is on.
static NSString *const kLyricsSymbol = @"quote.bubble", *const kLyricsSymbolOpen = @"quote.bubble.fill";
// Where the three glyphs sit, as parts of the footer's width.
static const CGFloat kLeading = 0.2, kMiddle = 0.5, kTrailing = 0.8;
static const CGFloat kGlyphMaxWidth = 30;

// Issue #54: Spotify ends its bottom stack 61pt above the screen's bottom (01.txt:127, 576.67 + 236 of
// 874), so the row's middle sat 83pt up, well clear of the home indicator, and the controls crowded it.
// The Music app keeps that row just over the home indicator: its middle this far above the safe area's
// bottom, and never less than kRowMinBottom above the screen's on a phone without a home indicator.
static const CGFloat kRowAboveSafeArea = 20, kRowMinBottom = 34;
// The controls follow a share of the row's move when nothing stands between them, so the gaps above
// and below them even out instead of all the room opening under them.
static const CGFloat kControlsShare = 0.3;
// And the controls go up this much over it, so the gaps above and below the volume row match.
static const CGFloat kVolumeLift = 10;

// "airplayaudio" is the name iOS 16 knows; iOS 18 calls it airplay.audio and keeps this one as its alias. iOS 27.2's own
// MediaControls still asks for airplayaudio (MRUAssetsProvider airplay, and the route button's speaker case), so it stays.
static NSString *const kConnectSymbol = @"airplayaudio", *const kQueueSymbol = @"list.bullet";
// What the system shows for Shared Audio, a route split between two sets of headphones (MRUNowPlayingController).
static NSString *const kSharedAudioSymbol = @"person.2.fill";

static char kEncoreKey, kEncoreNameKey;
static char kConnectKey, kShareKey, kTrimmerKey, kSharedByKey, kQueueKey, kQueueIconKey, kLyricsGlyphKey, kReachKey, kRowKey;
static __weak SGRGlyphButton *sg_lyricsGlyph;

// The view the footer's stack view arranges around `view`.
static UIView *arrangedAround(UIView *view, UIView *host) {
    for (UIView *v = view; v && v != host; v = v.superview) {
        if ([v.superview isKindOfClass:UIStackView.class]) return v;
    }
    return nil;
}

// Where `point` of `view` is in the host with the arranged view's own transform left out.
static CGFloat untransformedX(UIView *arranged, UIView *view, CGPoint point, UIView *host) {
    CGPoint local = [view convertPoint:point toView:arranged];
    CGPoint inRow = CGPointMake(arranged.center.x + local.x - CGRectGetMidX(arranged.bounds), arranged.center.y);
    return [arranged.superview convertPoint:inRow toView:host].x;
}

CGFloat SGRPlayerTranslateArranged(UIView *arranged, UIView *view, CGPoint point, UIView *host, CGFloat x) {
    if (!arranged) return -1;
    CGFloat from = untransformedX(arranged, view, point, host);
    CGAffineTransform transform = CGAffineTransformMakeTranslation(round(x - from), 0);
    if (!CGAffineTransformEqualToTransform(arranged.transform, transform)) arranged.transform = transform;
    return from;
}

#pragma mark - Spotify's icons

BOOL SGRPlayerSpotifyIcons(void) {
    static BOOL on;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ on = SGHidden(SGRKeyPlayerSpotifyIcons); });
    return on;
}

UIView *SGRPlayerEncoreGlyphIn(SGRGlyphButton *button, NSString *name) {
    if (!button || !name.length) return nil;
    SPTEncoreIconView *encore = objc_getAssociatedObject(button, &kEncoreKey);
    NSString *oldName = objc_getAssociatedObject(button, &kEncoreNameKey);
    if (!encore || ![oldName isEqualToString:name]) {
        Class icons = NSClassFromString(@"SPTEncoreIcon"), view = NSClassFromString(@"SPTEncoreIconView");
        SEL glyphSel = NSSelectorFromString(name);
        if (!icons || !view || ![icons respondsToSelector:glyphSel]) {
            SGLog(@"redesign player: no Encore glyph %@, the existing glyph stays", name);
            return encore;
        }
        id icon = ((id (*)(id, SEL))objc_msgSend)(icons, glyphSel);
        if (!icon) return encore;
        if (encore) {
            if (![encore respondsToSelector:@selector(setIcon:)]) return encore;
            [encore setIcon:icon];
        } else {
            encore = [[view alloc] initWithIcon:icon];
            if (!encore) return nil;
            encore.userInteractionEnabled = NO;
            encore.isAccessibilityElement = NO;
            CGSize size = encore.intrinsicContentSize;
            encore.bounds = CGRectMake(0, 0, size.width > 0 ? size.width : 24, size.height > 0 ? size.height : 24);
            encore.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin
                                    | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
            objc_setAssociatedObject(button, &kEncoreKey, encore, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        objc_setAssociatedObject(button, &kEncoreNameKey, [name copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Hidden rather than clear: the button puts its glyph's alpha back as it is pressed.
    button.glyph.hidden = YES;
    if (encore.superview != button) [button addSubview:encore];
    encore.center = CGPointMake(CGRectGetMidX(button.bounds), CGRectGetMidY(button.bounds));
    BOOL lyricsQuote = [name isEqualToString:@"quote"] || [name isEqualToString:@"quoteActive"];
    encore.foregroundColor = lyricsQuote ? SGRPrimary() : (button.glyph.tintColor ?: SGRPrimary());
    // Encore's quote icon is 24pt; match the neighbouring footer glyphs
    // without resizing the button's hit target or the Apple fallback.
    CGAffineTransform scale = lyricsQuote ? CGAffineTransformMakeScale(kSpotifyQuoteVisualScale, kSpotifyQuoteVisualScale)
                                          : CGAffineTransformIdentity;
    if (!CGAffineTransformEqualToTransform(encore.transform, scale)) encore.transform = scale;
    return encore;
}

#pragma mark - lyrics

// The id of the podcast episode playing, nil for anything else. The Lyrics glyph opens its transcript instead:
// Spotify's Read Along page (Transcript_ReadAlongImpl.ReadAlongViewController), the one the episode page's
// Episode Transcript row pushes, at spotify:readalong:<id>.
static NSString *playingEpisode(void) {
    NSString *uri = SGURIString(SGPlayerState().track.URI), *prefix = @"spotify:episode:";
    return [uri hasPrefix:prefix] && uri.length > prefix.length ? [uri substringFromIndex:prefix.length] : nil;
}

BOOL SGRPlayerOpenTranscript(void) {
    NSString *episode = playingEpisode();
    return episode && SGOpenSpotifyURI([NSURL URLWithString:[@"spotify:readalong:" stringByAppendingString:episode]]);
}

static void lyricsTapped(void) {
    if (SGRPlayerLyricsOpen() || !SGRPlayerOpenTranscript()) SGRPlayerToggleLyrics();
}

static void followQueue(BOOL animated);

void SGRPlayerLyricsChanged(void) {
    SGRPlayerMotionLyricsChanged();
    SGRPlayerVisualiserUpdate();
    SGRPlayerSkinUpdate();
    SGRPlayerLyricLineUpdate();
    SGRPlayerLandscapeLyricsChanged();
    SGRPlayerLyricsButtonFollow(sg_lyricsGlyph);
    followQueue(YES);
}

void SGRPlayerLyricsButtonFollow(SGRGlyphButton *glyph) {
    if (!glyph) return;
    BOOL episode = playingEpisode() != nil;
    glyph.accessibilityLabel = glyph.largeContentTitle = SGL(episode ? @"Transcript" : @"Lyrics");
    BOOL enabled = SGRPlayerLyricsAvailable() || SGRPlayerLyricsComing() || SGRPlayerLyricsOpen() || episode, open = SGRPlayerLyricsOpen();
    BOOL wasOpen = [glyph.glyph.symbol isEqualToString:kLyricsSymbolOpen];
    if (glyph.enabled == enabled && wasOpen == open) return;
    // Lyrics turn up once the player has fetched them, well after the footer laid out: a fade, not a pop.
    // While the player opens or closes the glyph and the lyrics come and go together, so nothing animates.
    BOOL animated = glyph.window && !SGRPlayerIsTransitioning();
    [glyph.glyph setSymbol:open ? kLyricsSymbolOpen : kLyricsSymbol animated:animated];
    void (^mark)(void) = ^{
        glyph.enabled = enabled;
        // After -setEnabled:, which writes the traits afresh: VoiceOver hears the open lyrics as the filled glyph shows them.
        glyph.accessibilityTraits = (glyph.accessibilityTraits & ~UIAccessibilityTraitSelected) | (open ? UIAccessibilityTraitSelected : 0);
        glyph.glyph.tintColor = open ? SGRPrimary() : SGRSecondary();
        if (SGRPlayerSpotifyIcons())
            SGRPlayerEncoreGlyphIn(glyph, open ? @"quoteActive" : @"quote");
    };
    if (animated) SGRAnimate(SGRMotionFade, mark, nil);
    else mark();
}

SGRGlyphButton *SGRPlayerMakeLyricsButton(void) {
    SGRGlyphButton *glyph = [SGRGlyphButton buttonWithSymbol:kLyricsSymbol pointSize:kLyricsGlyphSize title:SGL(@"Lyrics")];
    glyph.glyph.tintColor = SGRSecondary();
    glyph.onTap = ^{ lyricsTapped(); };
    SGRPlayerLyricsMenuWatch(glyph);
    return glyph;
}

SGRGlyphButton *SGRPlayerLyricsGlyphIn(UIView *host) {
    SGRGlyphButton *glyph = objc_getAssociatedObject(host, &kLyricsGlyphKey);
    if (!glyph) {
        glyph = SGRPlayerMakeLyricsButton();
        objc_setAssociatedObject(host, &kLyricsGlyphKey, glyph, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glyph.superview != host) [host addSubview:glyph];
    if (SGRPlayerSpotifyIcons()) {
        SGRPlayerEncoreGlyphIn(glyph, SGRPlayerLyricsOpen() ? @"quoteActive" : @"quote");
    } else {
        UIView *encore = objc_getAssociatedObject(glyph, &kEncoreKey);
        if (encore) {
            [encore removeFromSuperview];
            objc_setAssociatedObject(glyph, &kEncoreKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(glyph, &kEncoreNameKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        glyph.glyph.hidden = NO;
    }
    sg_lyricsGlyph = glyph;
    return glyph;
}

SGRGlyphButton *SGRPlayerLyricsGlyph(void) { return sg_lyricsGlyph; }

#pragma mark - the Music app's glyphs

static char kStandInKey, kClearKey, kQueueActiveColorKey, kConnectLitKey, kConnectShownLitKey, kConnectInkKey, kConnectNameKey;

// The Kit's glyph centered inside `drawn`: it takes `drawn`'s hidden, alpha and animations with it.
static SGRGlyphView *standIn(UIView *drawn, NSString *symbol) {
    if (!drawn) return nil;
    SGRGlyphView *glyph = objc_getAssociatedObject(drawn, &kStandInKey);
    if (!glyph) {
        glyph = [[SGRGlyphView alloc] initWithSymbol:symbol pointSize:kLyricsGlyphSize weight:UIImageSymbolWeightRegular];
        glyph.userInteractionEnabled = NO;
        glyph.isAccessibilityElement = NO;
        glyph.tintColor = SGRSecondary();   // at rest, as the Lyrics glyph while it is off
        // Kept centered when Spotify resizes the view between the footer's passes (a new Connect image of another size).
        glyph.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin
                               | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        objc_setAssociatedObject(drawn, &kStandInKey, glyph, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glyph.superview != drawn) [drawn addSubview:glyph];
    CGPoint middle = CGPointMake(CGRectGetMidX(drawn.bounds), CGRectGetMidY(drawn.bounds));
    if (!CGPointEqualToPoint(glyph.center, middle)) glyph.center = middle;
    return glyph;
}

// The color Spotify drew its glyph in (SGRPlayerImageInk, kept on the image, so an image Spotify hands over again costs
// a lookup). One drawn from the tint answers the tint.
static UIColor *inkOf(UIImageView *view, UIImage *image) {
    if (image.isSymbolImage || image.renderingMode == UIImageRenderingModeAlwaysTemplate) return view.tintColor;
    return SGRPlayerImageInk(image) ?: SGRPrimary();
}

// A lit glyph as a bitmap in its color, the way Spotify draws its own: Follow the cover finds lit controls by their
// pixels, and a symbol image has none to read. The symbol's alignment insets are kept, so it sits where it did.
// Drawn in the glyph's traits (Bold Text, contrast), as its template image is.
static UIImage *litImage(SGRGlyphView *glyph, UIImage *symbol, UIColor *color) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat formatForTraitCollection:glyph.traitCollection];
    format.scale = symbol.scale;
    UIImage *tinted = [symbol imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
    __block UIImage *bitmap;
    [glyph.traitCollection performAsCurrentTraitCollection:^{
        bitmap = [[[UIGraphicsImageRenderer alloc] initWithSize:symbol.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [tinted drawAtPoint:CGPointZero];
        }];
    }];
    return [bitmap imageWithAlignmentRectInsets:symbol.alignmentRectInsets];
}

static NSString *const kSpeakerSymbol = @"hifispeaker.fill";
static NSHashTable<UIImageView *> *sg_connectViews;
static NSString *sg_routeSymbol;
static BOOL sg_routeIsLocalAccessory;
static __weak id sg_connectAggregator;
// What MediaPlayer names the active route's glyph (fetchAppleRouteSymbol), nil until it answers or when it cannot.
static NSString *sg_appleRouteSymbol;
static NSUInteger sg_appleRouteRequest;
static NSString *sg_routeUID;   // the first output's, to tell another device from the same one with a new category
static NSString *sg_routePortName;

// A symbol by name, drawn in `config`. A public one loads as it always did here; any other (the system loads a route's glyph
// with _systemImageNamed:, so some are private) goes through the tabs' lookup, with `config` on top, since the Kit's own
// finds public names only. A template, as the tabs draw every symbol (symbolView in TabIcons.m), so the glyph's tint reaches it.
static UIImage *routeGlyph(NSString *name, UIImageSymbolConfiguration *config) {
    if (!name.length) return nil;
    UIImage *image = [UIImage systemImageNamed:name withConfiguration:config];
    if (!image) {
        image = SGSymbolImage(name);
        if (image && config) image = [image imageByApplyingSymbolConfiguration:config] ?: image;
    }
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

// Whether a name draws. Hits and misses are both remembered, so a name this iOS lacks is looked up once.
static BOOL symbolDraws(NSString *name) {
    if (!name.length) return NO;
    static NSMutableDictionary<NSString *, NSNumber *> *draws;
    NSNumber *known = draws[name];
    if (known) return known.boolValue;
    UIImage *image = routeGlyph(name, nil);
    if (!draws) draws = [NSMutableDictionary dictionary];
    draws[name] = @(image != nil);
    if (image && ![UIImage systemImageNamed:name]) {
        SGLog(@"redesign player: %@ is not a public symbol; loaded %@, symbol image %d", name, NSStringFromCGSize(image.size), image.isSymbolImage);
    }
    return image != nil;
}

// Spotify's device types: ConnectAggregatorEntityDeviceType's cases in declaration order from 0. The binary does not show
// the values themselves, so the log below prints the number the entity reports. Unconfirmed until those numbers are read
// off a phone for each type (review of #229, item 5).
enum {
    kConnectUnknown, kConnectComputer, kConnectTablet, kConnectSmartphone, kConnectSpeaker, kConnectTV, kConnectAVR,
    kConnectSetTopBox, kConnectAudioDongle, kConnectGameConsole, kConnectCastVideo, kConnectCastAudio, kConnectAutomobile,
    kConnectSmartwatch, kConnectTypeCount
};

// The glyph for the device Spotify plays on, by what Spotify reports of it: the aggregator's active entity
// (SPTConnectAggregatorEntity) has a deviceType and an isGroup. The system picker names a third-party route from five types
// (MediaControls in iOS 27.2, symbolNameForVendorSpecificRoute:): a group is hifispeaker.2.fill, a set-top box
// tv.and.mediabox, a TV tv, a laptop laptopcomputer, a desktop desktopcomputer, and anything else hifispeaker.fill. Those are
// used as they are. The types the picker has no glyph for take the symbol of the thing itself (a phone, a tablet, a watch, a
// car, a console), and a receiver takes the picker's glyph for devices it has no name for, tv.and.hifispeaker.fill
// (MRUAssetsProvider genericDevices). An unknown type takes the picker's hifispeaker.fill; nil with no entity, and the route
// decides. The aggregator, the entity and these selectors are in 9.1.78, 9.1.88 and 9.1.90.
static NSString *connectEntitySymbol(void) {
    static NSString *const symbols[kConnectTypeCount] = {
        [kConnectComputer] = @"laptopcomputer", [kConnectTablet] = @"ipad", [kConnectSmartphone] = @"iphone",
        [kConnectSpeaker] = @"hifispeaker.fill", [kConnectTV] = @"tv", [kConnectAVR] = @"tv.and.hifispeaker.fill",
        [kConnectSetTopBox] = @"tv.and.mediabox", [kConnectAudioDongle] = @"hifispeaker.fill",
        [kConnectGameConsole] = @"gamecontroller.fill", [kConnectCastVideo] = @"tv", [kConnectCastAudio] = @"hifispeaker.fill",
        [kConnectAutomobile] = @"car.fill", [kConnectSmartwatch] = @"applewatch",
    };
    id aggregator = sg_connectAggregator;
    if (![aggregator respondsToSelector:@selector(activeConnectEntity)]) return nil;
    id entity = ((id (*)(id, SEL))objc_msgSend)(aggregator, @selector(activeConnectEntity));
    if (![entity respondsToSelector:@selector(deviceType)]) return nil;
    NSUInteger type = ((NSUInteger (*)(id, SEL))objc_msgSend)(entity, @selector(deviceType));
    BOOL group = [entity respondsToSelector:@selector(isGroup)] && ((BOOL (*)(id, SEL))objc_msgSend)(entity, @selector(isGroup));
    NSString *symbol = group ? @"hifispeaker.2.fill" : (type < kConnectTypeCount ? symbols[type] : nil) ?: kSpeakerSymbol;
    static NSUInteger loggedType = NSNotFound;
    static BOOL loggedGroup;
    if (type != loggedType || group != loggedGroup) {
        loggedType = type;
        loggedGroup = group;
        SGLog(@"redesign player: connect device type %lu%@ -> %@", (unsigned long)type, group ? @", group" : @"", symbol);
    }
    return symbol;
}

// The port's glyph, for a route the system does not name: a few port types, and AirPlay's glyph for the rest. Bluetooth
// gets the speaker the system's picker uses for a device it does not know, as a port cannot tell earbuds from a speaker.
static NSString *routeSymbolForPort(NSString *type) {
    if ([type isEqualToString:AVAudioSessionPortBluetoothA2DP] || [type isEqualToString:AVAudioSessionPortBluetoothLE] ||
        [type isEqualToString:AVAudioSessionPortBluetoothHFP]) return kSpeakerSymbol;
    if ([type isEqualToString:AVAudioSessionPortHeadphones]) return @"headphones";
    if ([type isEqualToString:AVAudioSessionPortCarAudio]) return @"car.fill";
    if ([type isEqualToString:AVAudioSessionPortHDMI] || [type isEqualToString:AVAudioSessionPortDisplayPort]) return @"tv";
    if ([type isEqualToString:AVAudioSessionPortUSBAudio] || [type isEqualToString:AVAudioSessionPortLineOut]) return @"cable.connector";
    return kConnectSymbol;
}

static void refreshRouteSymbol(void) {
    AVAudioSessionPortDescription *port = AVAudioSession.sharedInstance.currentRoute.outputs.firstObject;
    NSString *pt = port.portType;
    sg_routePortName = [port.portName copy];
    sg_routeIsLocalAccessory = pt && ![pt isEqualToString:AVAudioSessionPortBuiltInSpeaker] && ![pt isEqualToString:AVAudioSessionPortBuiltInReceiver];
    // The system's own name for the glyph outranks the port's; the phone's own speaker keeps AirPlay's glyph.
    sg_routeSymbol = sg_appleRouteSymbol.length && sg_routeIsLocalAccessory ? sg_appleRouteSymbol : routeSymbolForPort(pt);
}

// Whether Spotify plays on another device. Without the aggregator the glyph follows the route.
static BOOL isRemoteConnectTarget(void) {
    id aggregator = sg_connectAggregator;
    return [aggregator respondsToSelector:@selector(isPlayingRemotely)] && ((BOOL (*)(id, SEL))objc_msgSend)(aggregator, @selector(isPlayingRemotely));
}

BOOL SGRPlayerPlaysElsewhere(void) { return isRemoteConnectTarget(); }

// What Connect's glyph shows: the device Spotify plays on while it is lit and elsewhere, else what the audio plays through.
static NSString *connectTargetSymbol(BOOL lit) {
    if (lit && isRemoteConnectTarget()) {
        NSString *device = connectEntitySymbol();
        if (device) return device;
    }
    return sg_routeSymbol ?: kConnectSymbol;
}

static void applyConnectSymbol(UIImageView *drawn, SGRGlyphView *glyph, BOOL lit, UIColor *ink, BOOL animated, BOOL forceRedraw) {
    if (!glyph) return;
    BOOL showLit = lit && SGEnabled(SGRKeyPlayerLitDevice);
    NSString *target = connectTargetSymbol(lit);
    NSNumber *shownLit = objc_getAssociatedObject(drawn, &kConnectShownLitKey);
    if (!forceRedraw && shownLit && showLit == shownLit.boolValue && [glyph.symbol isEqualToString:target] && glyph.image) return;
    UIImage *symbol = routeGlyph(target, glyph.preferredSymbolConfiguration);
    if (!symbol) {
        target = kConnectSymbol;
        symbol = routeGlyph(target, glyph.preferredSymbolConfiguration);
    }
    if (!symbol) return;
    BOOL changed = ![glyph.symbol isEqualToString:target];
    UIImage *before = glyph.image;
    objc_setAssociatedObject(drawn, &kConnectShownLitKey, @(showLit), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [glyph setSymbol:target animated:NO];   // the Kit sets a public symbol's image at once and clears the image for any other
    if (showLit) {
        glyph.image = litImage(glyph, symbol, ink ?: SGRPrimary());
        SGRPlayerPaintCover(glyph);
    } else {
        UIColor *footerColor = SGRSecondary();
        if (![glyph.tintColor isEqual:footerColor]) glyph.tintColor = footerColor;
        if (@available(iOS 17.0, *)) {
            if (changed && animated && glyph.window && !SGRReduceMotion()) {
                glyph.image = before;   // the old glyph back, for the transition to replace
                [glyph setSymbolImage:symbol withContentTransition:[NSSymbolReplaceContentTransition transition] options:[NSSymbolEffectOptions optionsWithSpeed:2]];
                return;
            }
        }
        glyph.image = symbol;
    }
}

NSNotificationName const SGRPlayerRouteDidChangeNotification = @"SGRPlayerRouteDidChange";

static void reapplyRouteSymbols(BOOL animated) {
    for (UIImageView *drawn in sg_connectViews.allObjects) {
        SGRGlyphView *glyph = objc_getAssociatedObject(drawn, &kStandInKey);
        BOOL lit = [objc_getAssociatedObject(drawn, &kConnectLitKey) boolValue];
        applyConnectSymbol(drawn, glyph, lit, objc_getAssociatedObject(drawn, &kConnectInkKey), animated, NO);
    }
    [NSNotificationCenter.defaultCenter postNotificationName:SGRPlayerRouteDidChangeNotification object:nil];
}

void SGRPlayerRefreshConnect(void) {
    reapplyRouteSymbols(NO);
}

// The order Apple's own route buttons ask in (MediaControls' MRUNowPlayingController, outputDevicesSymbolName, in iOS 27.2; the
// Music app's MPRouteButton keeps the app's AirPlay glyph for the phone's speaker the same way): a split route, Shared Audio,
// is person.2.fill, the phone's own speaker is airplayaudio, and any other route is named from its output devices by
// MediaPlayer. A selector this iOS lacks is skipped, which leaves the last step.
static id appleRouteSymbolName(Class controller, SEL nameFor, id route) {
    SEL split = NSSelectorFromString(@"isSplitRoute"), speaker = NSSelectorFromString(@"isDeviceSpeakerRoute");
    if ([route respondsToSelector:split] && ((BOOL (*)(id, SEL))objc_msgSend)(route, split)) return kSharedAudioSymbol;
    if ([route respondsToSelector:speaker] && ((BOOL (*)(id, SEL))objc_msgSend)(route, speaker)) return kConnectSymbol;
    return ((id (*)(id, SEL, id))objc_msgSend)(controller, nameFor, route);
}

// The glyph the system draws for the active route, as the Music app's route button does. MediaPlayer names it from the route's
// output devices (MediaRemote's MRAVOutputDeviceSymbolProvider) and loads it with _systemImageNamed:, so it may be private.
// Without the two selectors, or where MediaRemote does not answer, the guess from the port stays.
static void fetchAppleRouteSymbol(void) {
    Class controller = NSClassFromString(@"MPAVRoutingController");
    SEL getRoute = NSSelectorFromString(@"getActiveRouteWithCompletion:"), nameFor = NSSelectorFromString(@"_symbolNameForRoute:");
    if (![controller respondsToSelector:getRoute] || ![controller respondsToSelector:nameFor]) return;
    NSUInteger request = ++sg_appleRouteRequest;
    void (^completion)(id) = ^(id route) {
        // Called back off the main queue; a reply to a route that has since changed is dropped.
        dispatch_async(dispatch_get_main_queue(), ^{
            if (request != sg_appleRouteRequest) return;
            id name = route ? appleRouteSymbolName(controller, nameFor, route) : nil;
            // AirPlay's glyph is what the system answers for a device it does not know, and where the port's guess ends anyway.
            NSString *symbol = ([name isKindOfClass:NSString.class] && symbolDraws(name) && ![name isEqualToString:kConnectSymbol]) ? name : nil;
            SGLog(@"redesign player: system route glyph %@, %@", name ?: @"none", symbol ? @"used" : @"not used");
            if (symbol == sg_appleRouteSymbol || [symbol isEqualToString:sg_appleRouteSymbol]) return;
            sg_appleRouteSymbol = [symbol copy];
            refreshRouteSymbol();
            reapplyRouteSymbols(YES);
        });
    };
    ((void (*)(id, SEL, id))objc_msgSend)(controller, getRoute, completion);
}

// AVAudioSessionRouteChangeNotification may post from a background thread; queue:nil + dispatch_async
// to main avoids deadlocking at launch (AGENTS.md). The same goes for MediaPlayer's own route notification.
static void ensureRouteObserver(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sg_connectViews = [NSHashTable weakObjectsHashTable];
        sg_routeUID = [AVAudioSession.sharedInstance.currentRoute.outputs.firstObject.UID copy];
        refreshRouteSymbol();
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:AVAudioSessionRouteChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            (void)note;
            dispatch_async(dispatch_get_main_queue(), ^{
                NSString *uid = AVAudioSession.sharedInstance.currentRoute.outputs.firstObject.UID;
                if (uid != sg_routeUID && ![uid isEqualToString:sg_routeUID]) {
                    sg_routeUID = [uid copy];
                    sg_appleRouteSymbol = nil;   // the last device's
                }
                refreshRouteSymbol();
                reapplyRouteSymbols(YES);
                fetchAppleRouteSymbol();
            });
        }];
        [center addObserverForName:@"MPAVRoutingControllerActiveSystemRouteDidChangeNotification" object:nil queue:nil usingBlock:^(NSNotification *note) {
            (void)note;
            dispatch_async(dispatch_get_main_queue(), ^{ fetchAppleRouteSymbol(); });
        }];
        dispatch_async(dispatch_get_main_queue(), ^{ fetchAppleRouteSymbol(); });
    });
}

// Spotify's new Connect glyph: its color kept on the view so SGRKeyPlayerLitDevice can toggle at once and
// connectTargetSymbol picks a remote device glyph, and a clear image of the same size and alignment insets in its place so
// nothing moves. A button sets its own image back on each layout pass, and with other insets the swap asks for one more
// pass every time, without end (issue #658).
static BOOL takeConnectImage(UIImageView *drawn) {
    UIImage *image = drawn.image;
    UIImage *clear = objc_getAssociatedObject(drawn, &kClearKey);
    if (!image.CGImage || image == clear) return NO;
    SGRGlyphView *glyph = objc_getAssociatedObject(drawn, &kStandInKey);
    UIColor *ink = inkOf(drawn, image);
    BOOL lit = SGRPlayerAccentLike(ink);
    objc_setAssociatedObject(drawn, &kConnectLitKey, @(lit), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(drawn, &kConnectInkKey, ink, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    applyConnectSymbol(drawn, glyph, lit, ink, NO, YES);
    if (!clear || !CGSizeEqualToSize(clear.size, image.size) || clear.scale != image.scale
        || !UIEdgeInsetsEqualToEdgeInsets(clear.alignmentRectInsets, image.alignmentRectInsets)) {
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
        format.scale = image.scale;
        clear = [[[UIGraphicsImageRenderer alloc] initWithSize:image.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {}];
        clear = [clear imageWithAlignmentRectInsets:image.alignmentRectInsets];
        objc_setAssociatedObject(drawn, &kClearKey, clear, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    drawn.image = clear;
    [NSNotificationCenter.defaultCenter postNotificationName:SGRPlayerRouteDidChangeNotification object:nil];
    return YES;
}

// Spotify draws a new glyph when the device changes, with no layout pass of the footer to tell it, so its setImage:
// tells the stand-in; the clear image set back in reports too, and stops there. Each pass looks too, at the cost of a
// compare, for a view the image cannot be watched on. The glyph is worked out again only when Spotify's image, the route
// (reapplyRouteSymbols) or the device's name changes; the name is a change key only, so a pass costs one compare.
static void standInForConnect(UIImageView *drawn, NSString *connectName) {
    if (SGRPlayerSpotifyIcons()) return;
    ensureRouteObserver();
    BOOL made = objc_getAssociatedObject(drawn, &kStandInKey) != nil;
    NSString *prevName = objc_getAssociatedObject(drawn, &kConnectNameKey);
    BOOL nameChanged = (connectName != prevName) && ![connectName isEqualToString:prevName];
    if (nameChanged) objc_setAssociatedObject(drawn, &kConnectNameKey, connectName, OBJC_ASSOCIATION_COPY_NONATOMIC);
    // Made with a public symbol: the Kit sizes the glyph from the image it loads and loads no private one.
    // applyConnectSymbol puts the route's own on it.
    SGRGlyphView *glyph = standIn(drawn, kConnectSymbol);
    if (!glyph) return;
    if (![sg_connectViews containsObject:drawn]) [sg_connectViews addObject:drawn];
    BOOL handled = takeConnectImage(drawn);
    if (!made) SGRObserveImage(drawn, NULL, ^(UIImageView *view) { takeConnectImage(view); });
    if (!handled && (!made || nameChanged)) {
        BOOL lit = [objc_getAssociatedObject(drawn, &kConnectLitKey) boolValue];
        UIColor *ink = objc_getAssociatedObject(drawn, &kConnectInkKey);
        applyConnectSymbol(drawn, glyph, lit, ink, made && nameChanged, nameChanged && lit && SGEnabled(SGRKeyPlayerLitDevice));
    }
}

// The queue's state as Spotify sets it, for the stand-in; Spotify's own glyph is drawn in clear.
static void tintQueueStandIn(SPTEncoreIconView *icon) {
    SGRGlyphView *glyph = objc_getAssociatedObject(icon, &kStandInKey);
    // Lit by Spotify's own state, not by a color a cover could make look gray. Lit, it is drawn in the color, as Connect
    // is, so Follow the cover finds it by its pixels and repaints it.
    UIColor *active = objc_getAssociatedObject(icon, &kQueueActiveColorKey);
    UIImage *symbol = [UIImage systemImageNamed:glyph.symbol withConfiguration:glyph.preferredSymbolConfiguration];
    BOOL lit = icon.isActive && active;
    glyph.image = lit ? litImage(glyph, symbol, active) : symbol;
    if (lit) SGRPlayerPaintCover(glyph);
}

static void standInForQueue(SPTEncoreIconView *icon) {
    if (SGRPlayerSpotifyIcons()) return;
    if (![icon isKindOfClass:%c(SPTEncoreIconView)]) return;
    BOOL made = objc_getAssociatedObject(icon, &kStandInKey) != nil;
    if (!standIn(icon, kQueueSymbol) || made) return;
    UIColor *color = icon.foregroundColor, *active = icon.activeForegroundColor;
    // Through the setters below, which now keep each color and hand Spotify's drawing clear.
    if (color) icon.foregroundColor = color;
    if (active) icon.activeForegroundColor = active;
    tintQueueStandIn(icon);
}

%hook SPTEncoreIconView
// The stand-in does not take the color at rest, only the active one.
- (void)setForegroundColor:(UIColor *)color {
    %orig(objc_getAssociatedObject(self, &kStandInKey) ? UIColor.clearColor : color);
}
- (void)setActiveForegroundColor:(UIColor *)color {
    BOOL ours = objc_getAssociatedObject(self, &kStandInKey) != nil;
    if (ours) objc_setAssociatedObject(self, &kQueueActiveColorKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig(ours ? UIColor.clearColor : color);
    if (ours) tintQueueStandIn(self);
}
- (void)setIsActive:(BOOL)active {
    %orig;
    if (objc_getAssociatedObject(self, &kStandInKey)) tintQueueStandIn(self);
}
%end

#pragma mark - the row

static UIView *connectGlyphIn(UIView *holder) {
    return SGFirstView(holder, ^BOOL(UIView *view) {
        return [view isKindOfClass:UIImageView.class] && ![view isKindOfClass:SGRGlyphView.class] &&
               view.bounds.size.width > 0 && view.bounds.size.width <= kGlyphMaxWidth;
    });
}

// Connect is Spotify's control as wide as the device's name, with the glyph near its leading edge. With the
// name hidden and the glyph in the middle, its touches would reach far past the glyph, over the queue, and
// hardly before it. So the row's view that holds it takes touches only in a square over the glyph, the size
// of the row's other two; Spotify's own views inside still handle them. The square is kept on that view, and
// its class answers from it, as it does for every other view of the class.
static char kConnectHitKey, kQueueHitKey, kHitHookKey;

static void takeTouchesIn(UIView *view, const void *key, CGRect square) {
    // The ordinary footer and the DJ's can hand over views of different classes; each class is hooked once, with an
    // original of its own, so a class and its superclass can both be hooked.
    Class cls = view.class;
    if (!objc_getAssociatedObject(cls, &kHitHookKey)) {
        __block IMP orig = NULL;
        IMP hook = imp_implementationWithBlock(^BOOL(UIView *hit, CGPoint point, UIEvent *event) {
            NSValue *only = objc_getAssociatedObject(hit, &kConnectHitKey);
            if (only) return CGRectContainsPoint(only.CGRectValue, point);
            NSValue *also = objc_getAssociatedObject(hit, &kQueueHitKey);
            if (also && CGRectContainsPoint(also.CGRectValue, point)) return YES;
            return ((BOOL (*)(UIView *, SEL, CGPoint, UIEvent *))orig)(hit, @selector(pointInside:withEvent:), point, event);
        });
        MSHookMessageEx(cls, @selector(pointInside:withEvent:), hook, &orig);
        objc_setAssociatedObject(cls, &kHitHookKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(view, key, [NSValue valueWithCGRect:square], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static CGRect touchSquare(UIView *glyph, UIView *view) {
    CGRect drawn = [glyph convertRect:glyph.bounds toView:view];
    return CGRectMake(CGRectGetMidX(drawn) - 22, CGRectGetMidY(drawn) - 22, 44, 44);
}

void SGRPlayerCoverConnect(UIView *arranged, UIView *glyph) {
    if (arranged && glyph) takeTouchesIn(arranged, &kConnectHitKey, touchSquare(glyph, arranged));
}

// Spotify's queue control is only 32pt high, and the row's view that holds it can be as low: a touch just over or under
// the glyph went to nothing. Both take the square over the glyph too, on top of what they took.
static void coverQueue(UIView *queue, UIView *glyph, UIView *arranged) {
    if (!arranged) return;
    for (UIView *view = queue; view; view = view == arranged ? nil : view.superview)
        takeTouchesIn(view, &kQueueHitKey, touchSquare(glyph, view));
}

// Over Spotify's queue button, for the queue in the player (PlayerQueue.h). No control, so that SGRActivate and the
// landscape player still find Spotify's own, which opens Spotify's page.
@interface SGRQueueFront : UIView
@property (nonatomic, weak) UIView *queue;
@property (nonatomic, readonly) UIView *disc;   // behind the glyph while the queue is open
@end
@implementation SGRQueueFront
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _disc = [UIView new];
    _disc.backgroundColor = [UIColor colorWithWhite:1 alpha:SGRIncreaseContrast() ? 1 : 0.62];
    _disc.userInteractionEnabled = NO;
    _disc.alpha = 0;
    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(sgr_tapped)]];
    return self;
}
- (void)sgr_tapped {
    if (!SGRPlayerToggleQueue()) SGRActivate(self.queue);
}
@end

static __weak SGRQueueFront *sg_queueFront;

static void followQueue(BOOL animated) {
    SGRQueueFront *front = sg_queueFront;
    UIView *queue = front.queue;
    if (!queue) return;
    BOOL open = SGRPlayerQueueOpen();
    if ((front.disc.alpha > 0) == open) return;
    queue.accessibilityTraits = (queue.accessibilityTraits & ~UIAccessibilityTraitSelected) | (open ? UIAccessibilityTraitSelected : 0);
    SGRGlyphView *glyph = objc_getAssociatedObject(SGRFindByIdentifier(queue, @"Encore.IconView", &kQueueIconKey), &kStandInKey);
    void (^mark)(void) = ^{
        front.disc.alpha = open ? 1 : 0;
        glyph.tintColor = open ? [UIColor colorWithWhite:0 alpha:0.8] : SGRSecondary();
    };
    if (animated && queue.window && !SGRPlayerIsTransitioning()) SGRAnimate(SGRMotionRespond, mark, nil);
    else mark();
}

static void placeQueueFront(UIView *queue, UIView *glyph) {
    static char kFrontKey;
    SGRQueueFront *front = objc_getAssociatedObject(queue, &kFrontKey);
    if (!queue || !SGEnabled(SGRKeyPlayerQueue)) {
        [front.disc removeFromSuperview];
        [front removeFromSuperview];
        return;
    }
    if (!front) {
        front = [SGRQueueFront new];
        front.queue = queue;
        objc_setAssociatedObject(queue, &kFrontKey, front, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    sg_queueFront = front;
    if (front.disc.superview != queue) [queue insertSubview:front.disc atIndex:0];
    if (front.superview != queue || queue.subviews.lastObject != front) [queue addSubview:front];
    front.frame = touchSquare(glyph, queue);
    // As high as the button, which clips.
    CGFloat side = MIN(36, queue.bounds.size.height);
    front.disc.bounds = CGRectMake(0, 0, side, side);
    front.disc.layer.cornerRadius = side / 2;
    front.disc.center = CGPointMake(front.center.x, CGRectGetMidY(queue.bounds));
    followQueue(NO);
}

static __weak UIView *sg_connect;

// The device's name on Connect: a MarqueeLabel on the phone's speaker and a plain Encore label on AirPods.
static NSString *connectName(UIView *connect) {
    UIView *label = SGFirstView(connect, ^BOOL(UIView *view) {
        return ([view isKindOfClass:UILabel.class] || SGClassNamed(view.class, @"MarqueeLabel"))
            && [view respondsToSelector:@selector(text)] && ((UILabel *)view).text.length > 0;
    });
    NSString *name = ((UILabel *)label).text ?: connect.accessibilityLabel;
    return name.length ? name : nil;
}

// Connect's glyph, ready to be moved: Connect laid out first, since the glyph is unsized until it is (the first time the
// player opens), and its device name hidden; Connect holds nothing else that draws text. With no glyph yet the caller
// leaves Connect where Spotify put it, and `host` looks again on the next turn of the run loop.
UIView *SGRPlayerConnectGlyphIn(UIView *host, UIView *connect) {
    if (connect) sg_connect = connect;
    // From the host's own child down: until the view holding Connect is laid out, Connect sits half its width too far left
    // in it, and the glyph measured there was moved that much too far right (over the DJ's Queue glyph with a long name).
    UIView *child = connect;
    while (child.superview && child.superview != host) child = child.superview;
    [child layoutIfNeeded];
    UIView *glyph = connectGlyphIn(connect);
    static NSUInteger lookedAgain;   // a Connect with no glyph at all is left alone after this many
    if (glyph) lookedAgain = 0;
    if (connect && !glyph && lookedAgain++ < 20) {
        __weak UIView *weakHost = host;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakHost setNeedsLayout]; });
    }
    SGForEachView(connect, ^(UIView *view) {
        if ([view isKindOfClass:UILabel.class] || SGClassNamed(view.class, @"MarqueeLabel")) SGRPlayerVanish(view);
    });
    NSString *name = connectName(connect);
    if (glyph) standInForConnect((UIImageView *)glyph, name);
    // Another device of the same kind has the same glyph, and only its name says so.
    static NSString *lastName;
    if (name != lastName && ![name isEqualToString:lastName]) {
        lastName = [name copy];
        [NSNotificationCenter.defaultCenter postNotificationName:SGRPlayerRouteDidChangeNotification object:nil];
    }
    return glyph;
}

void SGRPlayerShowRoute(SGRGlyphView *glyph) {
    ensureRouteObserver();
    BOOL lit = isRemoteConnectTarget() || sg_routeIsLocalAccessory;
    UIImage *symbol = routeGlyph(connectTargetSymbol(lit), glyph.preferredSymbolConfiguration)
                   ?: routeGlyph(kConnectSymbol, glyph.preferredSymbolConfiguration);
    if (glyph.image != symbol) glyph.image = symbol;
    glyph.tintColor = lit && SGEnabled(SGRKeyPlayerLitDevice) ? SGRPlayerLitColor() : SGRSecondary();
}

NSString *SGRPlayerRouteName(void) {
    if (!isRemoteConnectTarget()) {
        ensureRouteObserver();
        return sg_routeIsLocalAccessory ? sg_routePortName : nil;
    }
    // Spotify's button spells the device out, its label vanished by the portrait footer but kept up to date.
    return connectName(sg_connect);
}

// The view around the button has the tap that opens the picker (9.2.10); the button itself answers nothing.
void SGRPlayerOpenConnect(void) {
    if (!fireTapRecognizers(sg_connect)) SGRActivate(sg_connect);
}

#pragma mark - lower down

// Moved down, the row is drawn partly below the bottom stack it is arranged in, and UIKit does not look
// into a view for a touch outside its bounds. This band over the part that hangs out hands such a touch
// to the row itself, and lets every other one through.
@interface SGRFooterReach : UIView
@property (nonatomic, weak) UIView *row;
@end

@implementation SGRFooterReach
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *row = self.row;
    if (!row.window || row.alpha < 0.01 || row.hidden) return nil;
    UIView *name = SGRPlayerDeviceNameIn(row);   // outside the row's own bounds
    UIView *named = [name hitTest:[name convertPoint:point fromView:self] withEvent:event];
    if (named) return named;
    UIView *hit = [row hitTest:[row convertPoint:point fromView:self] withEvent:event];
    return hit == row ? nil : hit;
}
@end

static UIViewController *unitOf(UIView *view) {
    UIResponder *next = view.nextResponder;
    return [next isKindOfClass:UIViewController.class] && ((UIViewController *)next).viewIfLoaded == view ? (UIViewController *)next : nil;
}

// The arranged view drawn right above `row` in its stack, by where the stack put them.
static UIView *rowAbove(UIView *row) {
    UIView *best = nil;
    CGFloat top = row.center.y - row.bounds.size.height / 2, bestBottom = -CGFLOAT_MAX;
    // The volume row lives in the same stack, between the controls and the footer: it is not what is above, or the
    // controls would be taken for something else whenever it ends within a point of the footer (the AI DJ's gap does).
    static Class volumeRow;
    if (!volumeRow) volumeRow = NSClassFromString(@"SGRVolumeRow");
    for (UIView *sibling in row.superview.subviews) {
        if (sibling == row || sibling.hidden || sibling.alpha < 0.01 || sibling.bounds.size.height < 1) continue;
        if (volumeRow && [sibling isKindOfClass:volumeRow]) continue;
        CGFloat bottom = sibling.center.y + sibling.bounds.size.height / 2;
        if (bottom <= top + 1 && bottom > bestBottom) {
            best = sibling;
            bestBottom = bottom;
        }
    }
    return best;
}

// The stack moves its arranged views around with no pass of the footer.
static void followStack(UIView *stack, UIView *row) {
    static NSMapTable<UIView *, UIView *> *rows;
    if (!rows) rows = [NSMapTable weakToWeakObjectsMapTable];
    [rows setObject:row forKey:stack];
    if (SGRObservesLayout(stack)) return;
    SGRObserveLayout(stack, ^(UIView *laidOut) {
        UIView *footer = [rows objectForKey:laidOut];
        if (footer.superview == laidOut) SGRPlayerLowerRow(footer);
    });
}

void SGRPlayerLowerRow(UIView *row) {
    UIView *stack = row.superview, *player = stack.superview;
    UIWindow *window = row.window;
    if (![stack isKindOfClass:UIStackView.class] || !player || !window) return;
    // Where the stack put the row, the row's own transform left out, and where it belongs.
    CGFloat middle = [stack convertPoint:row.center toView:player].y;
    CGFloat height = player.bounds.size.height;
    CGFloat target = height - MAX(window.safeAreaInsets.bottom + kRowAboveSafeArea, kRowMinBottom);
    // An iPad's player is a column that scrolls on to the cards: its row stays where Spotify puts it.
    CGFloat move = row.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassRegular ? 0 : MAX(0, round(target - middle));
    CGAffineTransform down = CGAffineTransformMakeTranslation(0, move);
    if (!CGAffineTransformEqualToTransform(row.transform, down)) row.transform = down;

    // Only the controls, and only straight above: a volume row between them keeps its place and theirs.
    UIView *above = rowAbove(row);
    // The ordinary player's controls unit, or the AI DJ's head unit (DJPlayer.x), which holds the same buttons.
    Class unit = unitOf(above).class;
    BOOL controls = SGClassNamed(unit, @"PlaybackControlsElementsUnit") || SGClassNamed(unit, @"DJMHeadUnitViewController");
    // With the volume row, the controls stay where Spotify put them and the row takes the room the footer leaves.
    // The volume row is placed against the controls where they would stand for it; one that does not show leaves them
    // following the footer as they do without it.
    BOOL volume = SGRPlayerVolumeOn() && controls;
    CGFloat share = volume ? 0 : kControlsShare, lift = volume ? kVolumeLift : 0;
    CGAffineTransform follow = CGAffineTransformMakeTranslation(0, controls ? round(move * share) - lift : 0);
    if (above && controls && !CGAffineTransformEqualToTransform(above.transform, follow)) above.transform = follow;
    if (controls) SGRPlayerSpaceRows((UIStackView *)stack, above);
    followStack(stack, row);
    SGRPlayerPaintCover(stack);
    CGFloat side = SGRPlayerSide((UIStackView *)stack);
    if (volume && !SGRPlayerPlaceVolume(stack, above, row, side)) {
        share = kControlsShare;
        follow = CGAffineTransformMakeTranslation(0, round(move * share));
        if (!CGAffineTransformEqualToTransform(above.transform, follow)) above.transform = follow;
    } else if (!volume) {
        SGRPlayerPlaceVolume(stack, nil, row, side);
    }

    SGRFooterReach *reach = objc_getAssociatedObject(row, &kReachKey);
    if (!reach) {
        reach = [SGRFooterReach new];
        reach.row = row;
        objc_setAssociatedObject(row, &kReachKey, reach, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Over the stack and Spotify's empty view under it. A switch to video and back to audio takes both out and puts them
    // in again over the band, which then handed on no touch: the glyphs took only one that landed inside the stack.
    NSArray<UIView *> *views = player.subviews;
    if (reach.superview != player || [views indexOfObjectIdenticalTo:reach] < [views indexOfObjectIdenticalTo:stack]) [player addSubview:reach];
    CGRect stackFrame = [stack convertRect:stack.bounds toView:player];
    UIView *name = SGRPlayerDeviceNameIn(row);
    CGRect drawn = [row convertRect:name ? CGRectUnion(row.bounds, name.frame) : row.bounds toView:player];
    CGFloat from = CGRectGetMaxY(stackFrame);
    CGRect band = CGRectMake(CGRectGetMinX(drawn), from, drawn.size.width, MAX(0, CGRectGetMaxY(drawn) - from));
    if (!CGRectEqualToRect(reach.frame, band)) reach.frame = band;

    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SGLog(@"redesign player: footer row from %.0f to %.0f of %.0f (safe area %.0f), controls %@ %.0f, volume %@", middle, middle + move, height,
              window.safeAreaInsets.bottom, controls ? @"follow" : @"stay", controls ? round(move * share) : 0, SGRPlayerVolumeOn() ? @"on" : @"off");
    });
}

#pragma mark - shuffle and repeat on the queue button

static __weak UIView *sg_badgedQueue;

// A light disc with `symbol` cut out of it.
static UIImage *cutDisc(NSString *symbol) {
    UIImage *glyph = [UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10 weight:UIImageSymbolWeightBold]];
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(21, 21)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor colorWithWhite:1 alpha:SGRIncreaseContrast() ? 1 : 0.62] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 21, 21)] fill];
        CGSize size = glyph.size;
        [glyph drawInRect:CGRectMake((21 - size.width) / 2, (21 - size.height) / 2, size.width, size.height)
                blendMode:kCGBlendModeDestinationOut alpha:1];
    }];
}

// Shuffle and repeat switched off under On the player leave nothing to say they are on: the queue button says it
// for the hidden one, with a disc over its glyph's top right and a VoiceOver value.
static void keepQueueBadge(SPTPlayerState *state) {
    static char kBadgeViewKey, kShownKey, kContrastKey;
    UIView *queue = sg_badgedQueue;
    if (!queue) return;
    SPTPlayerOptions *options = [state respondsToSelector:@selector(options)] ? state.options : nil;
    NSMutableArray<NSString *> *on = [NSMutableArray array];
    NSString *symbol = nil;
    if (SGHidden(SGRKeyPlayerHideShuffle) && options.shufflingContext) {
        symbol = @"shuffle";
        [on addObject:SGL(@"Shuffle on")];
    }
    if (SGHidden(SGRKeyPlayerHideRepeat) && (options.repeatingTrack || options.repeatingContext)) {
        symbol = symbol ?: options.repeatingTrack ? @"repeat.1" : @"repeat";
        [on addObject:options.repeatingTrack ? SGL(@"Repeat one on") : SGL(@"Repeat on")];
    }
    NSString *value = on.count ? [on componentsJoinedByString:@", "] : nil;
    UIImageView *badge = objc_getAssociatedObject(queue, &kBadgeViewKey);
    NSString *shown = objc_getAssociatedObject(queue, &kShownKey);
    // A button that never had a badge keeps whatever value Spotify gave it.
    if (!value && !shown) return;
    if (!badge) {
        badge = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 21, 21)];
        objc_setAssociatedObject(queue, &kBadgeViewKey, badge, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        queue.clipsToBounds = NO;
    }
    if (badge.superview != queue) [queue addSubview:badge];
    badge.center = CGPointMake(CGRectGetMidX(queue.bounds) + 20.5, CGRectGetMidY(queue.bounds) - 17.5);
    if (![queue.accessibilityValue isEqualToString:value] && (value || queue.accessibilityValue)) queue.accessibilityValue = value;
    // The disc is a picture, so it is drawn again when Increase Contrast changes too.
    NSNumber *contrast = @(SGRIncreaseContrast());
    if ((value == shown || [value isEqualToString:shown]) && [contrast isEqual:objc_getAssociatedObject(queue, &kContrastKey)]) return;
    objc_setAssociatedObject(queue, &kShownKey, value, OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(queue, &kContrastKey, contrast, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // The last disc stays in the view as it fades out.
    if (symbol) badge.image = cutDisc(symbol);
    void (^change)(void) = ^{ badge.alpha = symbol ? 1 : 0; };
    if (!shown) badge.alpha = 0;
    if (queue.window) SGRAnimate(SGRMotionRespond, change, nil);
    else change();
}

// Repeat alone changing is a report, not a change (PlayerState.h), so every report is looked at.
@interface SGRQueueBadgeWatcher : NSObject <SGPlayerStateObserver>
@end
@implementation SGRQueueBadgeWatcher
- (void)playerStateDidReport:(SPTPlayerState *)state { keepQueueBadge(state); }
- (void)playerStateDidChange:(SPTPlayerState *)state {}
@end
static SGRQueueBadgeWatcher *sg_badgeWatcher;

%hook _TtC20NowPlaying_ModesImpl18FooterElementsUnit
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *host = ((UIViewController *)self).viewIfLoaded;
    if (!host) return;
    // The unit lays out before its row does, and the moves are measured from where the row put things.
    [SGFindRemembered(host, &kRowKey, ^BOOL(UIView *v) { return SGIsRow(v); }) layoutIfNeeded];
    CGFloat width = host.bounds.size.width, middleY = CGRectGetMidY(host.bounds);
    BOOL rtl = host.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;

    // Share; Spotify's clip button, hidden in every clean tree, which would turn up where the queue moves to; and
    // "From <friend>" on a track a friend shared, which sits in the middle of the row, over Connect, which the row
    // moves there (the Music app has no such chip). Found in one walk: nothing between them touches the tree.
    static const void *const goneKeys[] = {&kShareKey, &kTrimmerKey, &kSharedByKey};
    UIView *gone[3];
    static NSArray<NSString *> *goneIdentifiers;
    if (!goneIdentifiers) goneIdentifiers = @[@"ShareButtonNowPlayingView", @"nowplaying-npv-media-trimmer-navigation-button", @"Components.UI.SharedByChip"];
    SGRFindByIdentifiers(host, goneIdentifiers, goneKeys, gone);
    UIView *share = gone[0];
    for (NSUInteger i = 0; i < 3; i++) {
        SGRPlayerVanish(gone[i]);
        // The arranged view goes too: a view that takes touches swallows them even with nothing on it.
        SGRPlayerVanish(arrangedAround(gone[i], host));
    }

    UIView *connect = SGRFindByIdentifier(host, @"Components.ConnectButtonOutputSwitcher", &kConnectKey);
    UIView *glyph = SGRPlayerConnectGlyphIn(host, connect);
    CGFloat connectFrom = glyph ? SGRPlayerTranslateArranged(arrangedAround(connect, host), glyph, CGPointMake(CGRectGetMidX(glyph.bounds), CGRectGetMidY(glyph.bounds)), host, round(width * kMiddle)) : -1;

    UIView *queue = SGRFindByIdentifier(host, @"QueueButtonNowPlaying", &kQueueKey);
    UIView *queueIcon = SGRFindByIdentifier(queue, @"Encore.IconView", &kQueueIconKey);
    standInForQueue((SPTEncoreIconView *)queueIcon);
    CGFloat queueFrom = SGRPlayerTranslateArranged(arrangedAround(queue, host), queue, CGPointMake(CGRectGetMidX(queue.bounds), CGRectGetMidY(queue.bounds)), host, round(width * (rtl ? kLeading : kTrailing)));

    // Lyrics on the line of Spotify's own glyphs, not the unit's middle: with Spotify's AI prompt bar on the player
    // (Labs > Agent button) the unit is taller than the row and its middle falls on the bar. The queue's arranged view
    // is moved sideways only, so its middle is the row's.
    CGFloat rowY = queue.window ? round([queue convertPoint:CGPointMake(CGRectGetMidX(queue.bounds), CGRectGetMidY(queue.bounds)) toView:host].y) : middleY;
    SGRGlyphButton *lyrics = SGRPlayerLyricsGlyphIn(host);
    lyrics.bounds = CGRectMake(0, 0, 44, 44);
    lyrics.center = CGPointMake(round(width * (rtl ? kTrailing : kLeading)), rowY);
    SGRPlayerLyricsChanged();

    sg_badgedQueue = queue;
    keepQueueBadge(SGPlayerState());

    SGRPlayerPlaceDeviceName(host, glyph, width * (kMiddle - kLeading));
    SGRPlayerLowerRow(host);
    SGRPlayerCoverConnect(arrangedAround(connect, host), glyph);
    UIView *queueDrawn = CGRectIsEmpty(queueIcon.bounds) ? queue : queueIcon;
    coverQueue(queue, queueDrawn, arrangedAround(queue, host));
    placeQueueFront(queue, queueDrawn);

    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SGLog(@"redesign player: footer lyrics at %.0f,%.0f (unit middle %.0f), connect %.0f (%@) to %.0f, queue %.0f to %.0f, share %@", lyrics.center.x, lyrics.center.y, middleY,
              connectFrom, glyph ? @"glyph" : @"button", round(width * kMiddle), queueFrom, round(width * (rtl ? kLeading : kTrailing)), share ? @"gone" : @"not found");
    });
}
%end

// The Connect button lays itself out again when the device changes (its name comes or goes, another device's glyph,
// the button's width with them),
// with no pass of the footer around it: the glyph moved inside it while the footer's transform, worked out from where
// the glyph was, stayed, so Connect slid off its place (the phone, 2026-10-24: switched to another device from
// elsewhere, the DJ footer's Connect 11pt left of its slot). The footer is laid out again whenever the glyph moves, and
// its pass puts the button back on its place, the ordinary player's and the DJ's alike.
static char kGlyphSeenKey;

%hook _TtC23Connect_EntryPointsImpl37ConnectButtonOutputSwitcherViewHolder
- (void)layoutSubviews {
    %orig;
    UIView *connect = (UIView *)self;
    UIView *glyph = connectGlyphIn(connect);
    if (!glyph) return;
    // The glyph's place in the button and the button's size: the glyph keeps its place at the button's leading edge while
    // the button grows and shrinks with the device's name (101.5pt with "iPhone", 51 without, the phone, 2026-10-24), and
    // the element holding it is laid out again round its new size, so either one moving is a move of the glyph.
    CGRect seen = [glyph convertRect:glyph.bounds toView:connect];
    seen.size = connect.bounds.size;
    NSValue *was = objc_getAssociatedObject(connect, &kGlyphSeenKey);
    if (was && CGRectEqualToRect(was.CGRectValue, seen)) return;
    objc_setAssociatedObject(connect, &kGlyphSeenKey, [NSValue valueWithCGRect:seen], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // The footer unit's view: the first ancestor a controller owns.
    for (UIView *v = connect.superview; v; v = v.superview) {
        if (!unitOf(v)) continue;
        [v setNeedsLayout];
        break;
    }
}
%end

%group VolumeSlider
%hook UISlider
- (void)setValue:(float)value animated:(BOOL)animated {
    %orig;
    SGRPlayerVolumeSliderSet(self);
}
%end

%hook _TtC18Connect_VolumeImpl17VolumeServiceImpl
- (id)provideVolumeImpl {
    id volume = %orig;
    SGRPlayerConnectVolumeProvided(volume);
    return volume;
}
%end

%hook _TtC18Connect_VolumeImpl10VolumeImpl
- (void)add:(id)observer {
    %orig;
    SGRPlayerConnectVolumeProvided(self);
}
%end

%hook _TtC18Connect_VolumeImpl21AggregatorEventSource
- (void)aggregator:(id)aggregator didUpdateActiveConnectEntity:(id)entity {
    %orig;
    SGRPlayerConnectEntityChanged(aggregator, entity);
}
%end

%hook _TtC20Connect_VolumeUXImpl21VolumeUXPresenterImpl
- (void)systemVolumeChangedTo:(double)volume {
    if (SGRPlayerConnectVolumeActive()) return;
    %orig;
}
%end

%hook _TtC20Connect_VolumeUXImpl28SmartControlVolumeController
- (void)systemVolumeChangedTo:(double)volume {
    if (SGRPlayerConnectVolumeActive()) return;
    %orig;
}
%end

%end

%group RemoteVolumePopup
%hook _TtC20Connect_VolumeUXImpl27RemoteVolumePopupController
- (void)remoteMediaSessionVolumeDidChangeToValue:(double)volume {
    if (SGRPlayerConnectVolumeActive()) return;
    %orig;
}
%end
%end

%group ConnectAggregator
%hook _TtC22Connect_AggregatorImpl24ConnectAggregatorService
- (id)provideConnectAggregatorLegacyAPI {
    id aggregator = %orig;
    sg_connectAggregator = aggregator;
    if (SGRPlayerVolumeOn()) SGRPlayerConnectAggregatorProvided(aggregator);
    return aggregator;
}
%end
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    if (SGHidden(SGRKeyPlayerHideShuffle) || SGHidden(SGRKeyPlayerHideRepeat)) {
        sg_badgeWatcher = [SGRQueueBadgeWatcher new];
        SGAddPlayerStateObserver(sg_badgeWatcher);
    }
    if (SGRPlayerVolumeOn()) {
        %init(VolumeSlider);
        if (NSClassFromString(@"_TtC20Connect_VolumeUXImpl27RemoteVolumePopupController")) {
            %init(RemoteVolumePopup);
        }
        SGRPlayerConnectVolumeInit();
        SGRequireClasses(@[
            @"_TtC18Connect_VolumeImpl10VolumeImpl",
            @"_TtC18Connect_VolumeImpl17VolumeServiceImpl",
            @"_TtC18Connect_VolumeImpl21AggregatorEventSource",
            @"_TtC20Connect_VolumeUXImpl21VolumeUXPresenterImpl",
            @"_TtC20Connect_VolumeUXImpl28SmartControlVolumeController",
            @"_TtC22Connect_AggregatorImpl24ConnectAggregatorService",
        ]);
    }
    if (NSClassFromString(@"_TtC22Connect_AggregatorImpl24ConnectAggregatorService")) %init(ConnectAggregator);
    SGRequireClasses(@[@"_TtC20NowPlaying_ModesImpl18FooterElementsUnit", @"SPTEncoreIconView"]);
}
