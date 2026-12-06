// The redesign's Library page of Mod Settings: one switch, read when the app starts (SGRestartNote).
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Library.h"

UIViewController *SGRLibrarySettingsPage(void) {
    return [[SGModPage alloc] initWithTitle:@"Library" intro:SGRestartNote sections:@[
        SGSection(nil, @[SGOptionRow(@"Playing song's color", @"Your Library takes the color of the song in the player", SGRKeyLibraryPlayingColour)]),
    ] footer:nil];
}
