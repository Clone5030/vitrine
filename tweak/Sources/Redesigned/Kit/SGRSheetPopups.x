// Redesign, iOS < 26: glass for the popups that were still Spotify's opaque grey. Each gets the queue's pane
// (SGRGlassSheetChrome) and the screen's own top corners.
//
// Most are the same Navigation sheet (NavigationUI_SheetImpl.ContainerViewController, id=sheet-view) holding their
// own controller. That class is Swift and generic for SwiftUI pages, so a sheet is recognised by part of the inner
// controller's name (contentMarkers). The pane goes in from the sheet's own passes because its rows are built after
// the first layout; SGRRepaint.x keeps Spotify's grey clear in between. A page presented outside Navigation's sheet
// and not listed keeps its own look.
//
// Not Navigation sheets, so each gets its pane by its own controller: Save in, Share, Listening modes, the library's
// Sort by (a card of SPTSortingFilteringPresentationController), the podcast speed popup, Report a problem, Rate show
// and the Connect device menu.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"

static void clearOpaque(UIView *view) {
    if (view.opaque) view.opaque = NO;
    if (view.layer.opaque) view.layer.opaque = NO;
}

// A part of the class name of the controller that fills each sheet above: the module, where every class of the
// module is that page, and the class itself where the module is UIKit's old picker.
static NSArray<NSString *> *contentMarkers(void) {
    static NSArray<NSString *> *markers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        markers = @[@"Connect_VolumeUXImpl",
                    @"Jam_InvitationFlowImpl",
                    @"Jam_ParticipantSettingsPageImpl",
                    @"AssistedCuration_",
                    @"SPTSortingFilteringPickerViewController",
                    @"FilterAndSort_PresentingImpl",
                    @"SmartShuffle_CoreImpl.PlayModePickerViewController",
                    @"ShowPage_SortAndFilterImpl",
                    @"TrackCredits_CreditsPageImpl",
                    @"PlaylistCuration_AddToPlaylistImpl",
                    @"Offline_ContentOffliningUIImpl",
                    @"PlaylistMixing_MessagingImpl",
                    @"MixingEditMoreMenuViewController",
                    @"SongDNA_AboutSongDNAPageImpl",
                    @"FolderRenameViewController",
                    @"Jam_MessagingSheetImpl",
                    @"SongDNA_ContributorSheetPageImpl",
                    @"SongDNAPages_ContributorSheetPageImpl",
                    @"AccountSwitching_AccountPickerImpl",
                    @"AccountSwitching_AccountPickerPageImpl",
                    @"Settings_ConfirmationDialogPageImpl",
                    @"PlaylistCollaboration_PlaylistEditorsPickerPageImpl",
                    @"MusicVideos_VideoConnectSheetImpl",
                    @"VideoSettingsBottomSheetViewController",
                    @"VideoDisabledByPolicySheetViewController",
                    @"ArtistBadgesSheetViewController",
                    @"Audiobook_SupplementaryContentBottomSheetImpl",
                    @"DSA_MessagingImpl",
                    @"DSA_InlineToggleImpl",
                    @"AdsPlatform_AdsContextMenuKit",
                    @"MarqueeContextMenuViewController",
                    @"DisclaimerSheetViewController",
                    @"Campfire_ChatDisclaimerImpl",
                    @"Campfire_ChatSettingsPageImpl",
                    @"ChatPhotoPickerViewController",
                    @"Campfire_ChatGifPickerPageImpl",
                    @"Campfire_ChatEntityPickerPageImpl",
                    @"Campfire_ChatContentPickerPageImpl",
                    @"PodcastMembershipBottomSheetViewController",
                    @"GatedContent_GatedContentBottomSheetPageImpl",
                    @"ModalReactionPickerViewController",
                    @"PodcastInteractivity_CommentsImpl",
                    @"ScannablesImageViewController",
                    @"ReactionSheetViewController",
                    @"ReactionSheetPageViewController",
                    @"PodcastInteractivity_TermsSheetPageImpl",
                    @"Contribution_ContextMenuImpl",
                    @"Creator_AgentsPresentationImpl",
                    @"Reflection_SurveySheetPageImpl",
                    @"OnTour_MultiEventBottomSheetImpl",
                    @"LiveEvents_FilterSheetImpl",
                    @"Merchandising_BottomSheetDialogKit",
                    @"FontPickerViewController",
                    @"ColorPickerViewController",
                    @"ImagePickerViewController",
                    @"StickerPickerViewController",
                    @"Transcript_TranscriptSelectionImpl",
                    @"AllBoarding_AllBoardingPlatformImpl",
                    @"SocialListeningPartnerIntegrations_UIImpl",
                    @"JamPartnerIntegrations_UIImpl",
                    @"ClientMessagingPlatformBottomSheetPageViewController",
                    @"SongDNA_MapKit",
                    @"Connect_DevicePickerPageImpl",
                    @"DevicePredictability_",
                    @"YourLibrary_YourLibraryXImpl25BottomSheetViewController",
                    @"AIPlaylist_PlaylistCreationPageImpl25BottomSheetViewController",
                    @"Share_MenuImpl",
                    @"ReinventFree_DownloadUpsellPageImpl",
                    @"ContextualShuffle_UpsellImpl",
                    @"Upsells_SheetPageImpl",
                    @"EReader_EReaderPageImpl",
                    @"VersionSunsetting_DialogPageImpl",
                    @"SpotifyTap_AccessoryOnboardingImpl",
                    @"Profile_KidsProfileAvatarPickerImpl",
                    @"HighlightsStats_StatsDetailsPageImpl",
                    @"ModalContainerViewController",
                    @"PodcastUIPlatform_MemberButtonElementKit",
                    @"LiveEvents_MultiEventsBottomSheetPageImpl",
                    @"VenueBadgeDetailsViewController",
                    @"MusicQuiz_",
                    @"SubscriptionManagement_AllocationRequestDialogPageImpl",
                    @"PromptablePlaylists_",
                    @"PromptedPlaylistRefining_",
                    @"PersonalizedEpisodes_",
                    @"Home_PromptEntryKit",
                    @"Blend_SocialPromptingImpl"];
    });
    return markers;
}

static BOOL containsController(UIViewController *root, NSString *marker, int depth) {
    if (!root || depth > 10) return NO;
    if (SGClassNamed(root.class, marker)) return YES;
    for (UIViewController *child in root.childViewControllers) {
        if (containsController(child, marker, depth + 1)) return YES;
    }
    return NO;
}

static BOOL queueReorderUpsell(UIViewController *sheet) {
    UIViewController *presenter = sheet.presentingViewController;
    if (!containsController(presenter, @"Queue_ViewImpl.QueueViewController", 0)) return NO;
    return containsController(sheet, @"InstrumentedUIHostingController", 0);
}

static BOOL isContent(UIViewController *controller) {
    Class cls = controller.class;
    // Spotify 9.2.2 moved About SongDNA into SongDNAPages_AboutSongDNAPageImpl.
    if (SGUseLegacyGlass() && SGClassNamed(cls, @"SongDNAPages_AboutSongDNAPageImpl") &&
        SGClassNamed(cls, @"AboutSongDNASheetViewController")) return YES;
    static NSMutableDictionary *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    NSNumber *cached = cache[(id<NSCopying>)cls];
    if (cached) return cached.boolValue;
    NSString *name = NSStringFromClass(cls);
    BOOL matched = NO;
    for (NSString *marker in contentMarkers()) {
        if ([name containsString:marker]) { matched = YES; break; }
    }
    cache[(id<NSCopying>)cls] = @(matched);
    return matched;
}

// The first controller inside the sheet's that is one of those pages, looked for through the hosting controllers
// and navigation controllers Spotify wraps it in.
static UIViewController *contentIn(UIViewController *controller, int depth) {
    if (depth > 10) return nil;
    for (UIViewController *child in controller.childViewControllers) {
        if (isContent(child)) return child;
        UIViewController *inner = contentIn(child, depth + 1);
        if (inner) return inner;
    }
    return nil;
}

// Whether a page of Spotify's template that loads its content later is in the sheet: Save in is one, and its
// ATPContainerViewController is only added once the page has loaded.
static BOOL loadingIn(UIViewController *controller, int depth) {
    if (depth > 10) return NO;
    for (UIViewController *child in controller.childViewControllers) {
        if (SGClassNamed(child.class, @"LoadableTemplateViewController")) return YES;
        if (loadingIn(child, depth + 1)) return YES;
    }
    return NO;
}

static char kPendingPaneKey;

// The sheet Save in is in, while it is up: what the write-time hooks below test a view against.
static __weak UIView *sg_saveInSheet;

// Save in's wrappers are painted an opaque black, which the pane's strip leaves alone and which would make the popup
// near black over the glass. An opaque view with no fill is drawn black too, so the flag goes as well, on the
// wrappers between the page and the sheet's pane (SGRGlass.m's clearListPaint takes the views below the page).
static void clearOpaqueAbove(UIView *view) {
    UIView *pane = SGRSheetPaneOf(view);
    if (!pane) return;
    if (sg_saveInSheet != pane) sg_saveInSheet = pane;
    for (UIView *v = view; v && v != pane; v = v.superview) {
        clearOpaque(v);
        if (!SGKeepsColor(v) && v.layer.backgroundColor && CGColorGetAlpha(v.layer.backgroundColor) > 0.05) v.backgroundColor = UIColor.clearColor;
    }
}

// Glass is the mod's own: a visual effect view or a view of ours (SGLegacyGlassView and its body, rim and dim).
static BOOL isGlass(UIView *view) {
    return [view isKindOfClass:UIVisualEffectView.class] || SGClassStartsWith(view.class, @"SG");
}

// Every view below `view`, whatever its width: the opaque flag and a page-black fill on narrow views inside a row
// draw black over the glass too. Glass is skipped, its own dim is black on purpose.
static void clearOpaqueBelow(UIView *view, int depth) {
    if (depth > 24 || isGlass(view)) return;
    clearOpaque(view);
    if (!SGKeepsColor(view) && SGIsBaseSurface(view.layer.backgroundColor)) view.backgroundColor = UIColor.clearColor;
    for (UIView *sub in view.subviews) clearOpaqueBelow(sub, depth + 1);
}

static void clearSaveInPaint(UIView *view) {
    UIView *sheet = sgr_sheetChromeRoot;
    if (view && sheet) SGRClearSheetCellPaint(view, sheet);
    if (view) {
        clearOpaqueAbove(view);
        clearOpaqueBelow(view, 0);
        clearOpaque(SGRSheetPaneOf(view));   // clearOpaqueAbove stops below the pane
    }
}

// Spotify marks Save in's views opaque on every layout, so the flag is kept clear as it is written (as SGRRepaint.x
// does the queue's grey fill), for every view inside this sheet.
static BOOL inSaveIn(UIView *view) {
    UIView *sheet = sg_saveInSheet;
    return sheet && view.window && SGIsInside(view, sheet);
}

%group SGRSaveInOpaque
%hook CALayer
- (void)setOpaque:(BOOL)opaque {
    if (opaque && sg_saveInSheet) {
        UIView *view = (UIView *)self.delegate;
        if ([view isKindOfClass:UIView.class] && view.layer == self && !isGlass(view) && !isGlass(view.superview) && inSaveIn(view)) opaque = NO;
    }
    %orig(opaque);
}
%end
%end

// UIKit gives a sheet back its shadow as it moves between detents; a glassed sheet's is kept off (SGRSheetShadowHeld).
%group SGRSheetShadow
%hook CALayer
- (void)setShadowOpacity:(float)opacity {
    if (opacity > 0 && SGRSheetShadowHeld(self)) opacity = 0;
    %orig(opacity);
}
%end
%end

// The page's own views (ATPMainView, and the strip under the list that holds Done) are repainted on every layout: the
// paint, the opaque flag and the fade behind the button go each time, as in the queue (QueueGlass.x).
static void clearSaveInView(UIView *view) {
    if (view.bounds.size.width < 1) return;
    CGColorRef paint = view.layer.backgroundColor;
    if (paint && CGColorGetAlpha(paint) > 0.05) view.backgroundColor = UIColor.clearColor;
    clearOpaque(view);
    if ([view.layer isKindOfClass:CAGradientLayer.class]) {
        CAGradientLayer *gradient = (CAGradientLayer *)view.layer;
        if (gradient.colors) gradient.colors = nil;
    }
    for (CALayer *layer in view.layer.sublayers) {
        if ([layer isKindOfClass:CAGradientLayer.class] && !layer.hidden) layer.hidden = YES;
    }
    clearOpaqueAbove(view);
}

// Each playlist row of Save in (Encore's ListRow, id=Playlist.Row.AddToPlaylist) draws its own fill as a shape layer the
// size of the row, under the row's views: not a background colour, so no clearing of paint reached it, and the rows, one
// under the next, covered the whole list in black over the glass (a CAShapeLayer 390x64 in
// every row, and a second one inset by 4 at opacity 0, the press highlight, which stays).
static void clearSaveInRow(UIView *row) {
    if (![row.accessibilityIdentifier isEqualToString:@"Playlist.Row.AddToPlaylist"] || !SGRSheetPaneOf(row)) return;
    CGRect bounds = row.layer.bounds;
    for (CALayer *layer in row.layer.sublayers) {
        if (![layer isKindOfClass:CAShapeLayer.class] || !CGRectEqualToRect(layer.frame, bounds)) continue;
        CAShapeLayer *fill = (CAShapeLayer *)layer;
        if (fill.fillColor && CGColorGetAlpha(fill.fillColor) > 0) fill.fillColor = UIColor.clearColor.CGColor;
    }
}

static void chrome(UIViewController *sheet) {
    UIViewController *content = contentIn(sheet, 0);
    UIView *root = content.viewIfLoaded;
    if (root) {
        SGRGlassSheetChrome(root);
        if (SGClassNamed(content.class, @"PlaylistCuration_AddToPlaylistImpl")) clearSaveInPaint(root);
        return;
    }
    // SwiftUI queue reorder upsell: the hosting controller has no stable module
    // name, unlike the other popup contents. Its presenting Queue sheet is stable.
    if (queueReorderUpsell(sheet)) {
        UIView *pane = SGRFindByIdentifier(sheet.viewIfLoaded, @"sheet-view", &kPendingPaneKey);
        if (pane) SGRGlassSheetChrome(pane);
        return;
    }
    // The content is not in yet: while a loading page is in the sheet the pane goes in anyway, so no grey shows.
    if (loadingIn(sheet, 0)) {
        UIView *pane = SGRFindByIdentifier(sheet.viewIfLoaded, @"sheet-view", &kPendingPaneKey);
        if (pane) {
            SGRGlassSheetChrome(pane);
            clearSaveInPaint(pane);
        }
    }
}

#pragma mark - the share menu and the listening modes picker

// A view of the class whose name ends in `suffix`, near the top of the controller's view. `suffix` is a string
// literal at every call, as SGClassEndsWith needs.
static UIView *sheetNamed(UIView *root, NSString *suffix, int depth) {
    if (!root || depth > 4) return nil;
    if (SGClassEndsWith(root.class, suffix)) return root;
    for (UIView *sub in root.subviews) {
        UIView *found = sheetNamed(sub, suffix, depth + 1);
        if (found) return found;
    }
    return nil;
}

static void glassNamed(UIViewController *controller, NSString *suffix) {
    UIView *sheet = sheetNamed(controller.viewIfLoaded, suffix, 0);
    if (sheet && sheet.bounds.size.width > 1) SGRGlassSheetView(sheet);
}

static void pickerChrome(UIViewController *controller) {
    UIView *picker = sheetNamed(controller.viewIfLoaded, @"PlayModePickerView", 0);
    if (!picker || picker.bounds.size.width <= 1) return;
    UIView *pane = SGRSheetPaneOf(picker);
    if (pane && pane != picker) {
        // 9.2.2 hosts the picker 24pt inside the grey sheet-view. The
        // outer sheet owns the only material, including its grabber area.
        SGRRemoveSheetGlass(picker);
        SGRGlassSheetChrome(picker);
        clearOpaqueBelow(picker, 0);
    } else SGRGlassSheetView(picker);
}

// On Spotify 9.1.90 the track's Share action opens
// Share_MenuImpl.NativeShareMenuViewController, *not* ShareMenuViewControllerV2.
// Attach the queue-style glass to the
// real Navigation sheet before its first visible frame, then darken its pane.
static char kNativeShareActionGlass, kNativeShareActionDim;
static char kShareFirstAction, kShareThirdAction, kShareCopyLink, kShareMore;

// Identify the row *within the native Share sheet*, not other SwiftUI
// graphics with the same runtime classes elsewhere in the application.
static BOOL inNativeShareSection(UIView *view, BOOL onPlatform) {
    NSString *target = onPlatform ? @"OnPlatformSectionElement" : @"OffPlatformSectionElement";
    NSString *other = onPlatform ? @"OffPlatformSectionElement" : @"OnPlatformSectionElement";
    for (UIView *v = view.superview; v; v = v.superview) {
        if (SGClassNamed(v.class, target)) return YES;
        if (SGClassNamed(v.class, other)) return NO;
    }
    return NO;
}

static BOOL isShareActionRow(UIView *row) {
    return SGClassNamed(row.class, @"PlatformGroupContainer") &&
           row.bounds.size.width >= 300 && row.bounds.size.height >= 90 && row.bounds.size.height < 130;
}

static BOOL shareActionGraphicsReady(UIView *row) {
    if (!row.window || !isShareActionRow(row)) return NO;
    BOOL onPlatform = inNativeShareSection(row, YES);
    BOOL offPlatform = inNativeShareSection(row, NO);
    if (!onPlatform && !offPlatform) return NO;
    const CGFloat positionsOn[] = {32, 112};
    const CGFloat positionsOff[] = {16, 96, 176, 256};
    const CGFloat *positions = onPlatform ? positionsOn : positionsOff;
    NSUInteger expected = onPlatform ? 2 : 4;
    CGFloat width = onPlatform ? 24 : 56;
    CGFloat y = onPlatform ? 16 : 8;
    NSUInteger mask = 0;
    for (UIView *child in row.subviews) {
        if (!SGClassNamed(child.class, @"_UIGraphicsView") ||
            child.hidden || child.alpha < 0.5 || fabs(child.bounds.size.width - width) > 2 ||
            fabs(child.bounds.size.height - width) > 2 || fabs(child.frame.origin.y - y) > 2)
            continue;
        for (NSUInteger i = 0; i < expected; i++) {
            if (fabs(child.frame.origin.x - positions[i]) <= 2) mask |= (1U << i);
        }
    }
    return mask == ((1U << expected) - 1U);
}

static UIView *backingInShareRow(UIView *row, const void *key, CGRect frame) {
    UIView *scroll = row.superview;
    if (!scroll || !SGClassNamed(scroll.class, @"HostingScrollView"))
        return nil;
    UIView *backing = objc_getAssociatedObject(row, key);
    if (!backing) {
        backing = [UIView new];
        backing.userInteractionEnabled = NO;
        backing.accessibilityElementsHidden = YES;
        objc_setAssociatedObject(row, key, backing, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGRect inScroll = [row convertRect:frame toView:scroll];
    if (!CGRectEqualToRect(backing.frame, inScroll)) backing.frame = inScroll;
    if (backing.superview != scroll) [scroll insertSubview:backing belowSubview:row];
    else if ([scroll.subviews indexOfObject:backing] > [scroll.subviews indexOfObject:row])
        [scroll insertSubview:backing belowSubview:row];
    // Glass stays behind the native SwiftUI ImageLayer and cannot consume
    // touches. Only our backdrop view is under the row; the original glyph
    // is neither moved nor hidden, even on the very first Share presentation.
    UIView *glass = SGRGlassFlatBox(backing, key, NO);
    if (glass) SGRDarkenGlass(glass, &kNativeShareActionDim, frame.size.height / 2, 0.38);
    // SwiftUI can create the hosting row well before its image views.
    // Withhold the glass until those native graphics have been laid out.
    backing.hidden = !shareActionGraphicsReady(row);
    return backing;
}

static void shareRowChrome(UIView *row);

// The off-platform More is the fourth SwiftUI graphics item at x256, y8.
// Its bitmap must be left alone; attach the underlay to the parent scroller,
// never to PlatformGroupContainer's dynamically reconciled subview array.
static void shareMoreGraphicsGlass(UIView *image) {
    UIView *row = image.superview;
    // SwiftUI's glyph layouts arrive individually, after their hosting row
    // was first measured. Once both Search and Create-group images exist,
    // re-run the first row's chrome to reveal its already-created glass.
    if (isShareActionRow(row) && inNativeShareSection(row, YES)) {
        shareRowChrome(row);
        return;
    }
    if (!isShareActionRow(row) || !inNativeShareSection(row, NO) ||
        !SGClassNamed(image.class, @"_UIGraphicsView") ||
        fabs(CGRectGetMinX(image.frame) - 256) > 3 ||
        fabs(CGRectGetMinY(image.frame) - 8) > 3 ||
        fabs(image.bounds.size.width - 56) > 3 ||
        fabs(image.bounds.size.height - 56) > 3) return;
    backingInShareRow(row, &kShareMore, image.frame);
    // The fourth icon is installed last on a cold sheet. At that moment the
    // Copy link backing may still be hidden from the row's early layout pass:
    // re-evaluate it without touching any SwiftUI-managed subviews.
    if (objc_getAssociatedObject(row, &kShareCopyLink))
        backingInShareRow(row, &kShareCopyLink, CGRectMake(16, 8, 56, 56));
}

static void shareActionGlass(UIView *circle) {
    // The size checks first: this runs for every SwiftUI hit-testing view in the app.
    if (fabs(circle.bounds.size.width - 56) > 2 || fabs(circle.bounds.size.height - 56) > 2 ||
        (fabs(circle.frame.origin.x - 16) > 2 && fabs(circle.frame.origin.x - 96) > 2) ||
        !isShareActionRow(circle.superview) || !inNativeShareSection(circle, YES)) return;
    // Search (x16) and Create group (x96) are *real* SwiftUI hit-test
    // buttons. Glass these native circles instead of placing a duplicate
    // plate behind Search's opaque #333 fill. Their glyphs stay on top.
    UIView *glass = SGRGlassFlatBox(circle, &kNativeShareActionGlass, NO);
    if (glass) {
        SGRDarkenGlass(glass, &kNativeShareActionDim, 28, 0.38);
        glass.hidden = !shareActionGraphicsReady(circle.superview);
    }
    circle.backgroundColor = UIColor.clearColor;
    circle.layer.backgroundColor = NULL;
    SGRHoldClear(circle);
}

static void shareRowChrome(UIView *row) {
    if (!isShareActionRow(row)) return;
    if (inNativeShareSection(row, YES)) {
        // Round 11 had a second underlay under Search, while the SwiftUI
        // button was drawing its own solid fill above it. Discard the old
        // underlay and glass the actual x16 and x96 hit-test circles.
        UIView *duplicate = objc_getAssociatedObject(row, &kShareFirstAction);
        if (duplicate) {
            [duplicate removeFromSuperview];
            objc_setAssociatedObject(row, &kShareFirstAction, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        for (UIView *child in row.subviews) shareActionGlass(child);
        // Andrew (you) is rendered as a UIImage-backed glyph, not a
        // UIShapeHitTestingView. Keep a single 56pt backing under its image.
        backingInShareRow(row, &kShareThirdAction, CGRectMake(176, 0, 56, 56));
    } else if (inNativeShareSection(row, NO)) {
        // The off-platform row is 328pt wide and its fourth, last graphic
        // (More) begins at x256. Only the real action-row ancestor may own
        // these backings; other SwiftUI graphics remain untouched.
        backingInShareRow(row, &kShareCopyLink, CGRectMake(16, 8, 56, 56));
        // The graphics for More can be installed after the first row pass.
        // When present, put the backdrop immediately below that glyph.
        BOOL foundMore = NO;
        for (UIView *sub in row.subviews) {
            if (SGClassNamed(sub.class, @"_UIGraphicsView") &&
                fabs(CGRectGetMinX(sub.frame) - 256) < 3 &&
                fabs(CGRectGetMinY(sub.frame) - 8) < 3) {
                shareMoreGraphicsGlass(sub);
                foundMore = YES;
                break;
            }
        }
        if (!foundMore) backingInShareRow(row, &kShareMore, CGRectMake(256, 8, 56, 56));
    }
}

// The sheet's view is built before the inner controller finishes its first
// layout. Glass the root ElementView as soon as it is attached so the first
// Share presentation does not briefly show Spotify's grey/white sheet.
static void shareElementChrome(UIView *view) {
    UIView *pane = SGRSheetPaneOf(view);
    if (!pane) return;
    UIView *glass = SGRGlassSheetChrome(view);
    if (glass) SGRDimSheetGlass(glass, 0.52);
}

static void shareMenuChrome(UIViewController *controller) {
    UIView *root = controller.viewIfLoaded;
    if (!root) return;
    UIView *pane = SGRSheetPaneOf(root);
    // On the first opening the SwiftUI content is loaded asynchronously;
    // its initial white backing is briefly presented before the sheet view
    // attaches. Use a dark placeholder for that short pre-attachment phase.
    if (!pane) {
        root.backgroundColor = [UIColor colorWithWhite:0.10 alpha:1];
        return;
    }
    root.backgroundColor = UIColor.clearColor;
    root.opaque = NO;
    UIView *glass = SGRGlassSheetChrome(root);
    if (glass) SGRDimSheetGlass(glass, 0.52);
    UIView *scroller = sheetNamed(root, @"BottomAutoScrollingScrollView", 5);
    if (scroller) {
        if (scroller.backgroundColor && CGColorGetAlpha(scroller.backgroundColor.CGColor) > 0.05)
            scroller.backgroundColor = UIColor.clearColor;
        if (scroller.opaque) scroller.opaque = NO;
        SGForEachView(scroller, ^(UIView *view) { shareRowChrome(view); });
    }
}

// The Share content is built lazily on first invocation. Its own scroll view
// can arrive after the controller's viewWillAppear without another controller
// layout: give the sheet a first-frame pass as soon as this view is attached.
static void shareScrollChrome(UIView *scroll) {
    UIView *pane = SGRSheetPaneOf(scroll);
    if (!pane || !scroll.window) return;
    UIView *glass = SGRGlassSheetChrome(scroll);
    if (glass) SGRDimSheetGlass(glass, 0.52);
    scroll.backgroundColor = UIColor.clearColor;
    if (scroll.opaque) scroll.opaque = NO;
    SGForEachView(scroll, ^(UIView *view) { shareRowChrome(view); });
}

#pragma mark - the library's Sort by

// The Recents button opens SPTSortingFilteringPickerViewController as a card under its own presentation
// controller. The same picker inside a Navigation sheet (a playlist's, Liked Songs') already has the sheet's pane,
// and a second one would lay glass inside glass.
static void sortChrome(UIViewController *controller) {
    if (SGRSheetPaneOf(controller.viewIfLoaded)) return;
    UIPresentationController *presentation = controller.presentationController;
    if (!SGClassIs(presentation.class, @"SPTSortingFilteringPresentationController")) return;
    UIView *card = presentation.presentedView;
    if (card.bounds.size.width > 1) SGRGlassSheetView(card);
}

#pragma mark - the podcast speed popup

// PodcastPlaybackSpeed_UIImpl.PlaybackSpeedView has a strip beside it with the grabber and Spotify's Done button;
// Done goes (alpha, since a hidden Encore view can crash its stack), the swipe and the dimmed area close the
// popup. The round speed buttons are glass circles.
static char kDoneKey;

static void hideDone(UIView *sheet) {
    UIView *host = sheet.superview;
    for (UIView *strip in host.subviews) {
        if (strip == sheet || object_getClass(strip) != UIView.class) continue;
        for (UIView *sub in strip.subviews) {
            if (![sub.accessibilityLabel isEqualToString:@"Done"]) continue;
            if (sub.alpha != 0) sub.alpha = 0;
            sub.userInteractionEnabled = NO;
            objc_setAssociatedObject(strip, &kDoneKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static void speedChrome(UIViewController *controller) {
    UIView *sheet = sheetNamed(controller.viewIfLoaded, @"PlaybackSpeedView", 0);
    if (!sheet || sheet.bounds.size.width < 1) return;
    SGRGlassSheetView(sheet);
    hideDone(sheet);
}

// The buttons: a glass circle inside each, and the translucent white Spotify fills them with taken off.
static char kRoundGlassKey;

%group SGRSpeedButtons
%hook SGRRoundButton
- (void)setBackgroundColor:(UIColor *)color {
    %orig(SGIsFaintWhite(color.CGColor) ? UIColor.clearColor : color);
}

- (void)layoutSubviews {
    %orig;
    UIView *button = (UIView *)self;
    if (button.bounds.size.width < 1) return;
    if (SGIsFaintWhite(button.layer.backgroundColor)) button.backgroundColor = UIColor.clearColor;
    SGRGlassInside(button, &kRoundGlassKey, MIN(button.bounds.size.width, button.bounds.size.height));
}
%end
%end

#pragma mark - Report a problem, and Rate show

// Transcript_ReadAlongImpl.ReportReadAlongView: the controller's own view is the pane; its layer mask of Spotify's
// corners would cut the glass, so it goes.
static void reportChrome(UIViewController *controller) {
    UIView *sheet = controller.viewIfLoaded;
    if (!sheet || sheet.bounds.size.width < 1) return;
    if (sheet.layer.mask) sheet.layer.mask = nil;
    SGRGlassSheetView(sheet);
}

// Ratings_CommonImpl's Rate show page, a page sheet: the page loader's view around the controller's is the pane.
// The footer's fade to #121212 would lay a dark bar over the glass, so the gradient is concealed.
static void rateChrome(UIViewController *controller) {
    UIView *pane = controller.viewIfLoaded.superview;
    if (!pane || pane.bounds.size.width < 300) return;
    SGRGlassSheetView(pane);
    SGForEachView(pane, ^(UIView *view) {
        if (!SGClassEndsWith(view.class, @"GradientView") || view.layer.hidden) return;
        view.layer.hidden = YES;
        if (!view.layer.mask) view.layer.mask = [CALayer layer];
    });
}

// The Rate page is added to the sheet's page loader once it has loaded, so until then the pane is Spotify's #121212.
// As Save in does (chrome, loadingIn), the pane goes in while the spinner shows. A page sheet whose loader holds
// anything but the spinner and the Rate page is left alone.
static BOOL isPageSheet(UIViewController *controller) {
    UIPresentationController *presentation = controller.navigationController.presentationController ?: controller.presentationController;
    Class pageSheet = NSClassFromString(@"_UIPageSheetPresentationController");
    return pageSheet && [presentation isKindOfClass:pageSheet];
}

// Loading, or holding the Rate page: no child of the loader but the spinner, or the one of Ratings_CommonImpl.
static BOOL loaderIsRate(UIViewController *loader) {
    for (UIViewController *child in loader.childViewControllers) {
        NSString *name = NSStringFromClass(child.class);
        if ([name containsString:@"Ratings_CommonImpl"]) return YES;
        if (![name containsString:@"SpinnerLoadingView"]) return NO;
    }
    return YES;
}

// Whether the sheet was opened over a profile page: Edit profile (ProfileEdit.x) opens on the same loader and spinner
// and stays black, so the page it was opened from is the only tell.
static BOOL underneathIsProfile(UIViewController *controller, int depth) {
    if (!controller || depth > 8) return NO;
    if (SGClassNamed(controller.class, @"Profile_CommonImpl")) return YES;
    for (UIViewController *child in controller.childViewControllers) {
        if (underneathIsProfile(child, depth + 1)) return YES;
    }
    return NO;
}

static BOOL openedFromProfile(UIViewController *loader) {
    UIViewController *under = loader.navigationController.presentingViewController ?: loader.presentingViewController;
    return underneathIsProfile(under, 0);
}

static void loaderChrome(UIViewController *loader) {
    UIView *pane = loader.viewIfLoaded;
    if (!pane || pane.bounds.size.width < 300 || !isPageSheet(loader) || !loaderIsRate(loader)) return;
    if (openedFromProfile(loader)) return;
    // The whole app is presented as a page sheet too, and a page sheet is never as tall as the window.
    if (!pane.window || pane.bounds.size.height >= pane.window.bounds.size.height - 1) return;
    if (pane.layer.mask) pane.layer.mask = nil;
    SGRGlassSheetView(pane);
}

#pragma mark - Save in, from the page's own controller

// The page's own controller is passed over too: it is the first to know the content is in.
static void saveInChrome(UIViewController *controller) {
    UIView *view = controller.viewIfLoaded;
    SGRGlassSheetChrome(view);
    clearSaveInPaint(view);
}
#pragma mark - Save in's find bar

// The find field and Sort button over Save in's playlists become glass as the playlist page's find bar does
// (PlaylistHeader.x). The bar is in the page twice (scrolling with the list, and shown while searching), so each is
// looked for from its own root.
static void glassFindBar(UIView *root) {
    static char kFieldKey, kButtonKey, kFieldGlassKey, kButtonGlassKey;
    SGRGlassFlatBox(SGRFindByIdentifier(root, @"Components.Header.UI.Toolbar.SearchField", &kFieldKey), &kFieldGlassKey, NO);
    SGRGlassFlatBox(SGRFindByIdentifier(root, @"Components.Header.UI.Toolbar.ButtonContainer", &kButtonKey), &kButtonGlassKey, NO);
}

// The list's own pass runs on every scroll as well, and the bar is made after the page's first layout.
%group SGRSaveInList
%hook UITableView
- (void)layoutSubviews {
    %orig;
    UIView *list = (UIView *)self;
    if (![list.accessibilityIdentifier isEqualToString:@"AddToPlaylistTableView"]) return;
    glassFindBar(list);
    glassFindBar(list.superview);
    clearOpaque(list);
    if (list.layer.backgroundColor && CGColorGetAlpha(list.layer.backgroundColor) > 0.05) list.backgroundColor = UIColor.clearColor;
    clearOpaqueAbove(list);
}
%end
%end

#pragma mark - the Connect device menu

// A device's menu in the Connect picker (Log out and the like) is pushed onto the picker's stack inside its sheet,
// which does not lay out on a push, so as with Save in the page's own controller puts the pane in and clears the paint.
static void connectMenuChrome(UIViewController *controller) {
    UIView *view = controller.viewIfLoaded;
    if (!view || view.bounds.size.width < 1) return;
    SGRGlassSheetChrome(view);
    clearSaveInPaint(view);
}

// ViewDidLoad is the earliest predictable point before a lazily built
// native Share menu can draw Spotify's temporary light root backing.
@interface SGRNativeShareController : UIViewController @end
%group SGRNativeSharePrefill
%hook SGRNativeShareController
- (void)viewDidLoad {
    %orig;
    UIView *root = ((UIViewController *)self).viewIfLoaded;
    if (root && !SGRSheetPaneOf(root)) {
        root.backgroundColor = [UIColor colorWithWhite:0.10 alpha:1];
        root.opaque = NO;
    }
}
- (void)viewWillAppear:(BOOL)animated {
    UIView *root = ((UIViewController *)self).viewIfLoaded;
    if (root && !SGRSheetPaneOf(root)) {
        root.backgroundColor = [UIColor colorWithWhite:0.10 alpha:1];
        root.opaque = NO;
    }
    %orig;
}
%end
%end

%ctor {
    if (!SGRedesignedUI() || !SGBelowiOS26()) return;
    %init(SGRSheetShadow);
    SGRPassSwiftController(@"NavigationUI_SheetImpl", @"ContainerViewController", ^(UIViewController *c) { chrome(c); });
    // The content can be attached after the container's final layout pass.
    // Use the same pane recipe as Queue, not its queue-only detent follower.
    if (SGUseLegacyGlass()) {
        SGRPassSwiftController(@"SongDNAPages_AboutSongDNAPageImpl", @"AboutSongDNASheetViewController", ^(UIViewController *c) {
            UIView *root = c.viewIfLoaded;
            if (root.window) SGRGlassSheetChrome(root);
        });
    }
    SGRPassSwiftController(@"Connect_ContextMenuPageImpl", @"ContextMenuViewController", ^(UIViewController *c) { connectMenuChrome(c); });
    SGRPassSwiftController(@"SmartShuffle_CoreImpl", @"PlayModePickerViewController", ^(UIViewController *c) { pickerChrome(c); });
    SGRPassController(NSClassFromString(@"SPTSortingFilteringPickerViewController"), ^(UIViewController *c) { sortChrome(c); });
    SGRPassSwiftController(@"PodcastPlaybackSpeed_UIImpl", @"PlaybackSpeedViewController", ^(UIViewController *c) { speedChrome(c); });
    SGRPassSwiftController(@"Transcript_ReadAlongImpl", @"ReportReadAlongViewController", ^(UIViewController *c) { reportChrome(c); });
    SGRPassSwiftController(@"Ratings_CommonImpl", @"RatingsAndReviewsRatePodcastViewController", ^(UIViewController *c) { rateChrome(c); });
    SGRPassSwiftController(@"Tome_PageLoaderViewImpl", @"SPTMusicClientPageLoaderView", ^(UIViewController *c) { loaderChrome(c); });
    SGRPassSwiftController(@"Share_MenuImpl", @"ShareMenuViewControllerV2", ^(UIViewController *c) { glassNamed(c, @"ShareMenuSheetView"); });
    Class nativeShare = SGRSwiftClass(@"Share_MenuImpl", @"NativeShareMenuViewController");
    if (nativeShare) {
        %init(SGRNativeSharePrefill, SGRNativeShareController = nativeShare);
        SGRPassController(nativeShare, ^(UIViewController *c) { shareMenuChrome(c); });
    }
    // Explicit current-build class names are grounded in the Share view tree.
    Class shareElement = NSClassFromString(@"_TtGC13Element_UIKit11ElementViewVV14Share_MenuImpl16ShareMenuElement5PropsVS1_14ShareMenuModelOS1_14ShareMenuEvent_");
    if (shareElement) SGRPassView(shareElement, ^(UIView *v) { shareElementChrome(v); });
    Class actionCircle = NSClassFromString(@"_TtC7SwiftUIP33_A34643117F00277B93DEBAB70EC0697122_UIShapeHitTestingView");
    if (actionCircle) SGRPassView(actionCircle, ^(UIView *v) { shareActionGlass(v); });
    Class actionRow = NSClassFromString(@"_TtCC7SwiftUI17HostingScrollView22PlatformGroupContainer");
    if (actionRow) SGRPassView(actionRow, ^(UIView *v) { shareRowChrome(v); });
    // More is created independently by SwiftUI. Inspect its native graphics
    // view but never add siblings to that view's managed row.
    Class graphics = SGRSwiftClass(@"SwiftUI", @"_UIGraphicsView");
    if (graphics) SGRPassView(graphics, ^(UIView *v) { shareMoreGraphicsGlass(v); });
    SGRPassView(SGRSwiftClass(@"Share_MenuImpl", @"BottomAutoScrollingScrollView"), ^(UIView *view) { shareScrollChrome(view); });
    Class saveIn = SGRSwiftClass(@"PlaylistCuration_AddToPlaylistImpl", @"ATPContainerViewController");
    if (saveIn) {
        SGRPassController(saveIn, ^(UIViewController *c) { saveInChrome(c); });
        %init(SGRSaveInList);
        %init(SGRSaveInOpaque);
    }
    SGRPassView(SGRSwiftClass(@"PlaylistCuration_AddToPlaylistImpl", @"ATPMainView"), ^(UIView *v) { clearSaveInView(v); });
    SGRPassView(SGRSwiftClass(@"PlaylistCuration_AddToPlaylistImpl", @"ATPDoneButtonView"), ^(UIView *v) { clearSaveInView(v); });
    SGRPassView(NSClassFromString(@"_TtCE16Encore_LayoutKitO16EncoreFoundation6Encore7ListRow"), ^(UIView *v) { clearSaveInRow(v); });
    Class round = NSClassFromString(@"_TtCO27PodcastPlaybackSpeed_ECMKit26PodcastDialogPlaybackSpeed11RoundButton");
    if (round) %init(SGRSpeedButtons, SGRRoundButton = round);
}
