#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Redesigned/Playlist/Playlist.h"
#import "Library.h"

UIViewController *SGRLibrarySettingsPage(void) {
    SGModRow *chips = SGOptionRow(@"Glass playlist chips", @"Liked Songs' genres and a playlist's Add, Mix and Edit on Liquid Glass", SGRKeyPlaylistGlassChips);
    chips.visible = ^BOOL { return SGRedesignAvailable(); };
    SGModRow *add = SGOptionRow(@"Glass add buttons", @"Add songs in a playlist and Import in Local Files on Liquid Glass", SGRKeyGlassAddButtons);
    add.visible = ^BOOL { return SGRedesignAvailable(); };
    return [[SGModPage alloc] initWithTitle:@"Library" intro:SGRestartNote sections:@[
        SGSection(nil, @[
            SGOptionRow(@"Playing song's color", @"Your Library takes the color of the song in the player", SGRKeyLibraryPlayingColour),
            chips,
            add,
        ]),
    ] footer:nil];
}
