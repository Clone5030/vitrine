// Spotify's own lyrics keep running where the redesign hides them: the preview over the player's cover
// (Player/PlayerLyricLine.x), the player's lyrics card at no height and the full page under the karaoke view
// (KaraokePage.x). Each list has a handler whose display link moves the lines along, and their list is laid out again
// each time. The link's work is skipped while no list can be seen. It reads the song's position on every tick, so a
// list that shows again is right at the next one.
#import "Core/SGCore.h"

static NSHashTable<UIView *> *sg_lists;

static BOOL canBeSeen(UIView *list) {
    if (!list.window || list.bounds.size.height < 1) return NO;
    for (UIView *view = list; view; view = view.superview) {
        if (view.hidden || view.alpha < 0.01) return NO;
    }
    return YES;
}

%hook _TtC22Lyrics_TextElementImpl14LyricsTextView
- (void)didMoveToWindow {
    %orig;
    [sg_lists addObject:(UIView *)self];
}
%end

%hook _TtC22Lyrics_TextElementImpl27UpdateProgressEffectHandler
- (void)onDisplayLink {
    for (UIView *list in sg_lists) {
        if (!canBeSeen(list)) continue;
        %orig;
        return;
    }
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    sg_lists = [NSHashTable weakObjectsHashTable];
    %init;
    SGRequireClasses(@[
        @"_TtC22Lyrics_TextElementImpl14LyricsTextView",
        @"_TtC22Lyrics_TextElementImpl27UpdateProgressEffectHandler",
    ]);
}
