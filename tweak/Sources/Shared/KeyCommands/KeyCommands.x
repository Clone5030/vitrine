// Keyboard shortcuts for an iPad or a phone with a keyboard, the Music app's: Space plays or pauses, ⌘→ and ⌘← skip
// to the next and the previous track. They are added to the root view controller's own commands (seven of Spotify's on 9.1.90), so they
// show in the list the ⌘ key holds up. The window itself did not take a keyCommands hook. Either look.
//
// All three are given back while text is being typed: canPerformAction: says no, and the key goes on to the field,
// where ⌘← and ⌘→ move the cursor to the start and the end of the line.
#import "Core/SGCore.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerState.h"

static BOOL typing(UIViewController *root) {
    return [[root.viewIfLoaded.window valueForKey:@"firstResponder"] conformsToProtocol:@protocol(UITextInput)];
}

%hook ContainerUI_RootUIInternalImpl_RootViewController

- (NSArray<UIKeyCommand *> *)keyCommands {
    NSArray<UIKeyCommand *> *theirs = %orig ?: @[];
    UIKeyCommand *play = [UIKeyCommand commandWithTitle:@"Play/Pause" image:nil action:@selector(sg_playPause) input:@" " modifierFlags:0 propertyList:nil];
    UIKeyCommand *next = [UIKeyCommand commandWithTitle:@"Next Track" image:nil action:@selector(sg_next) input:UIKeyInputRightArrow modifierFlags:UIKeyModifierCommand propertyList:nil];
    UIKeyCommand *previous = [UIKeyCommand commandWithTitle:@"Previous Track" image:nil action:@selector(sg_previous) input:UIKeyInputLeftArrow modifierFlags:UIKeyModifierCommand propertyList:nil];
    return [theirs arrayByAddingObjectsFromArray:@[play, next, previous]];
}

- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
    if (action == @selector(sg_playPause) || action == @selector(sg_next) || action == @selector(sg_previous)) {
        return !typing((UIViewController *)self) && SGKaraokePlayer() != nil;
    }
    return %orig;
}

%new
- (void)sg_playPause {
    id<SPTPlayer> player = SGKaraokePlayer();
    SPTPlayerState *state = [player respondsToSelector:@selector(state)] ? player.state : nil;
    if (!state) return;
    if (state.isPaused) [player resume:nil];
    else [player pause:nil];
}

%new
- (void)sg_next {
    [SGKaraokePlayer() skipToNextTrackWithOptions:nil];
}

%new
- (void)sg_previous {
    [SGKaraokePlayer() skipToPreviousTrackWithOptions:nil];
}

%end

%ctor {
    Class root = objc_getClass("ContainerUI_RootUIInternalImpl.RootViewController");
    if (!root) {
        SGLog(@"key commands: no root view controller class, no shortcuts");
        return;
    }
    %init(ContainerUI_RootUIInternalImpl_RootViewController = root);
}
