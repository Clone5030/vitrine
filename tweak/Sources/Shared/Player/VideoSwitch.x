// Switch to video hidden from the player, under either look (SGKeyHideVideoSwitch, NO until its row, which shows the chip, is switched off).
//
// The switch is the chip Spotify puts over the track's title for a song with a music video, Switch to
// video and, once switched, Switch to audio. Its accessibility identifier is nowplaying-npv-musicvideos-switch, and it
// is alone in an Element_UIKit.ElementView, one of the chips of FloatingElementsUnit (Redesigned/Player/PlayerLyrics.x),
// a unit of Spotify's player that both looks keep (simulator tree, 9.2.10, 2026-12-22).
//
// The view around the chip is the one made clear. Spotify hides the chip itself on a song with no video and shows it
// again on the next with one, which leaves the chip's alpha at 1 with no layout of the unit to follow: made clear on
// its own, the chip came back at the first such change of track. It goes by alpha, not hidden, since it sits in one of
// Spotify's stacks (AGENTS.md); a clear view takes no touches, and it says nothing to VoiceOver.
#import "Core/SGCore.h"
#import "PlayerSettings.h"

static NSString *const kSwitchIdentifier = @"nowplaying-npv-musicvideos-switch";

static UIView *switchIn(UIView *root, int depth) {
    if ([root.accessibilityIdentifier isEqualToString:kSwitchIdentifier]) return root;
    if (depth > 10) return nil;
    for (UIView *child in root.subviews) {
        UIView *found = switchIn(child, depth + 1);
        if (found) return found;
    }
    return nil;
}

// What holds the chip and nothing else, or the chip itself where Spotify has it beside others.
static UIView *holderOf(UIView *videoSwitch) {
    UIView *holder = videoSwitch.superview;
    return holder.subviews.count == 1 && ![holder isKindOfClass:UIStackView.class] ? holder : videoSwitch;
}

%hook _TtC20NowPlaying_ModesImpl20FloatingElementsUnit
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *videoSwitch = switchIn(((UIViewController *)self).viewIfLoaded, 0);
    if (!videoSwitch) return;
    static BOOL logged;
    if (!logged) {
        logged = YES;
        SGLog(@"player: Switch to video hidden, %@ %@", NSStringFromClass(videoSwitch.class), NSStringFromCGRect(videoSwitch.frame));
    }
    UIView *holder = holderOf(videoSwitch);
    if (holder.alpha != 0) holder.alpha = 0;
    if (holder.userInteractionEnabled) holder.userInteractionEnabled = NO;
    if (!holder.accessibilityElementsHidden) holder.accessibilityElementsHidden = YES;
}
%end

%ctor {
    if (!SGHidden(SGKeyHideVideoSwitch)) return;
    %init;
    SGRequireClasses(@[@"_TtC20NowPlaying_ModesImpl20FloatingElementsUnit"]);
}
