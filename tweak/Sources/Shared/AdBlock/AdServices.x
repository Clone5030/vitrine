// The services behind every ad surface and Premium prompt, each an SPTService Spotify starts by
// sending it -load. Hooked to do nothing, the surface is never built: the brand ad on Home, the card
// under the player, the sponsored playlist header, the sponsorship on the now playing bar, the
// in-stream ad, and the sheets and cards that sell Premium. The two views are a fallback for a
// header or banner already on screen before its service was silenced.
#import "Core/SGCore.h"
#import "AdBlock.h"
#import "Core/SGSpotifyBuild.h"

static void takeDown(UIView *view) {
    view.hidden = YES;
    view.userInteractionEnabled = NO;
    if (view.superview) [view removeFromSuperview];
}

%group Ads

%hook _TtC19AdsPlatform_AdsImpl14AdsServiceImpl
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
%hook _TtC29AdsNowPlaying_InStreamAdsImpl18InStreamAdsService
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
%hook _TtC29AdsNowPlaying_EmbeddedNPVImpl22EmbeddedNPVServiceImpl
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
%hook _TtC36AdsStandalone_LeavebehindAdsBaseImpl25LeavebehindAdsBaseService
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
%hook _TtC36AdsStandalone_LeavebehindAdsBaseImpl33LeavebehindAdsBaseInternalService
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
%hook _TtC35AdsEmbedded_AdsSponsoredContextImpl30AdsSponsoredContextServiceImpl
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
%hook _TtC48AdsEmbedded_AdsSponsoredContextNPBAttachmentImpl43AdsSponsoredContextNPBAttachmentServiceImpl
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
%hook _TtC42AdsEmbedded_AdsSponsoredPlaylistHeaderImpl37AdsSponsoredPlaylistHeaderServiceImpl
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
%hook _TtC20NativeAds_LoggerImpl26NativeAdsLoggerServiceImpl
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
// The services that hand the player an audio ad slot (rewarded, on app open, embedded playlist, the
// audio ad's picture in picture and the base they share), checked in 9.1.78 to 9.2.4. The base was
// renamed by 9.2.2; 9.2.0 was not checked, so its new name there is assumed. The two rewarded
// services are not in 9.1.78 (nor the logger in 9.1.88), so they are kept off the required list.
%hook _TtC28AdsPlatform_AdsBaseSwiftImpl23AdsBaseSwiftServiceImpl
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
%hook _TtC23AdsPlatform_AdsBaseImpl18AdsBaseServiceImpl
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
%hook _TtC46Betamax_AudioAdPictureInPictureCoordinatorImpl41AudioAdPictureInPictureCoordinatorService
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
%hook _TtC28AdsStandalone_RewardedAdImpl32RewardedAdFetchControllerService
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
%hook _TtC28AdsStandalone_RewardedAdImpl28OnDemandAdEventLoggerService
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
%hook _TtC29AdsStandalone_AdOnAppOpenImpl22AdOnAppOpenServiceImpl
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
%hook _TtC32AdsEmbedded_EmbeddedPlaylistImpl27EmbeddedPlaylistServiceImpl
- (void)load { SGAdBlockCountOne(@"Ad services"); }
%end
// The leavebehind card among the player's scroll cards. It has no -load; its card is added the way
// lyrics and credits add theirs, so it is kept off the list instead.
%hook _TtC32AdsEmbedded_EmbeddedCTACardsImpl23EmbeddedCTACardsService
- (void)registerScrollProviderIn:(id)registry { SGAdBlockCountOne(@"Ad services"); }
%end

%hook _TtC18AdsPlatform_ECMKit37AdsSponsoredPlaylistHeaderCentralView
- (void)didMoveToSuperview {
    %orig;
    takeDown((UIView *)self);
}
%end

%end

%group Upsells

%hook _TtC19Upsells_ServiceImpl18UpsellsServiceImpl
- (void)load { SGAdBlockCountOne(@"Upsell services"); }
%end
%hook _TtC31PremiumUpsell_UpsellServiceImpl17UpsellServiceImpl
- (void)load { SGAdBlockCountOne(@"Upsell services"); }
%end
%hook _TtC45ReinventFree_ContextualUpsellPremiumPromoImpl39ContextualUpsellPremiumPromoServiceImpl
- (void)load { SGAdBlockCountOne(@"Upsell services"); }
%end
%hook _TtC40Referrals_ReferralsUpsellCardElementImpl37ReferralsUpsellCardElementServiceImpl
- (void)load { SGAdBlockCountOne(@"Upsell services"); }
%end
%hook _TtC31ReinventFree_DownloadUpsellImpl21DownloadUpsellService
- (void)load { SGAdBlockCountOne(@"Upsell services"); }
%end
%hook _TtC28Jam_FreeHostedJamsUpsellImpl31FreeHostedJamsUpsellServiceImpl
- (void)load { SGAdBlockCountOne(@"Upsell services"); }
%end
%hook _TtC30Jam_FreeUserSkipUpsellPageImpl29FreeUserSkipUpsellPageService
- (void)load { SGAdBlockCountOne(@"Upsell services"); }
%end
%hook _TtC38Jam_FreeUserShuffleUpsellSheetPageImpl37FreeUserShuffleUpsellSheetPageService
- (void)load { SGAdBlockCountOne(@"Upsell services"); }
%end

%hook _TtC13Upsells_UIKit29SelfLoadingUpsellBannerUIView
- (void)didMoveToSuperview {
    %orig;
    takeDown((UIView *)self);
}
%end

%end

%ctor {
    if (SGHidden(SGKeyHideAds)) {
        %init(Ads);
        SGRequireClasses(@[
            @"_TtC19AdsPlatform_AdsImpl14AdsServiceImpl",
            @"_TtC29AdsNowPlaying_InStreamAdsImpl18InStreamAdsService",
            @"_TtC29AdsNowPlaying_EmbeddedNPVImpl22EmbeddedNPVServiceImpl",
            @"_TtC36AdsStandalone_LeavebehindAdsBaseImpl25LeavebehindAdsBaseService",
            @"_TtC36AdsStandalone_LeavebehindAdsBaseImpl33LeavebehindAdsBaseInternalService",
            @"_TtC35AdsEmbedded_AdsSponsoredContextImpl30AdsSponsoredContextServiceImpl",
            @"_TtC48AdsEmbedded_AdsSponsoredContextNPBAttachmentImpl43AdsSponsoredContextNPBAttachmentServiceImpl",
            @"_TtC42AdsEmbedded_AdsSponsoredPlaylistHeaderImpl37AdsSponsoredPlaylistHeaderServiceImpl",
            @"_TtC20NativeAds_LoggerImpl26NativeAdsLoggerServiceImpl",
            SGSpotifyUses92Architecture() ? @"_TtC23AdsPlatform_AdsBaseImpl18AdsBaseServiceImpl"
                                          : @"_TtC28AdsPlatform_AdsBaseSwiftImpl23AdsBaseSwiftServiceImpl",
            @"_TtC46Betamax_AudioAdPictureInPictureCoordinatorImpl41AudioAdPictureInPictureCoordinatorService",
            @"_TtC29AdsStandalone_AdOnAppOpenImpl22AdOnAppOpenServiceImpl",
            @"_TtC32AdsEmbedded_EmbeddedPlaylistImpl27EmbeddedPlaylistServiceImpl",
            @"_TtC32AdsEmbedded_EmbeddedCTACardsImpl23EmbeddedCTACardsService",
            @"_TtC18AdsPlatform_ECMKit37AdsSponsoredPlaylistHeaderCentralView",
        ]);
    }
    if (SGHidden(SGKeyHideUpsells)) {
        %init(Upsells);
        SGRequireClasses(@[
            @"_TtC19Upsells_ServiceImpl18UpsellsServiceImpl",
            @"_TtC31PremiumUpsell_UpsellServiceImpl17UpsellServiceImpl",
            @"_TtC45ReinventFree_ContextualUpsellPremiumPromoImpl39ContextualUpsellPremiumPromoServiceImpl",
            @"_TtC40Referrals_ReferralsUpsellCardElementImpl37ReferralsUpsellCardElementServiceImpl",
            @"_TtC31ReinventFree_DownloadUpsellImpl21DownloadUpsellService",
            @"_TtC28Jam_FreeHostedJamsUpsellImpl31FreeHostedJamsUpsellServiceImpl",
            @"_TtC30Jam_FreeUserSkipUpsellPageImpl29FreeUserSkipUpsellPageService",
            @"_TtC38Jam_FreeUserShuffleUpsellSheetPageImpl37FreeUserShuffleUpsellSheetPageService",
            @"_TtC13Upsells_UIKit29SelfLoadingUpsellBannerUIView",
        ]);
    }
}
