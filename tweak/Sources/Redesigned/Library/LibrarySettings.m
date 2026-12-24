#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Redesigned/Kit/SGRMiniatures.h"
#import "Redesigned/Playlist/Playlist.h"
#import "Library.h"

UIViewController *SGRLibrarySettingsPage(void) {
    SGModRow *chips = SGOptionRow(@"Glass playlist chips", @"Liked Songs' genres and a playlist's Add, Mix and Edit on Liquid Glass", SGRKeyPlaylistGlassChips);
    chips.visible = ^BOOL { return SGRedesignAvailable(); };
    SGModRow *add = SGOptionRow(@"Glass add buttons", @"Add songs in a playlist and Import in Local Files on Liquid Glass", SGRKeyGlassAddButtons);
    add.visible = ^BOOL { return SGRedesignAvailable(); };
    SGModRow *pinned = SGOptionRow(@"Pinned items in a row", @"Large covers above the list in Your Library, scrolled sideways", SGRKeyLibraryPinnedRow);
    pinned.visible = ^BOOL { return SGRLibraryPinnedRowAvailable(); };
    SGModRow *liked = SGAppliesAtOnce(SGPictureRow(@"Liked Songs colors",
        @[@"Spotify", @"Sunset", @"Ocean", @"Forest", @"Berry", @"Graphite", @"Accent"],
        ^NSInteger { return SGInt(SGRKeyLikedColors, 0); },
        ^(NSInteger index) {
            UIImage *before = SGRLikedSongsCover();
            SGSetInt(SGRKeyLikedColors, index);
            SGRLikedSongsCoverChanged();
            SGRLikedCoversChanged(before, SGRLikedSongsCover());
        },
        // The cover is square and the card is not: drawn square, the card cuts its sides.
        ^UIImage *(NSInteger index, CGSize size) { return SGRLikedSongsPicture(index, size.height); }));
    return [[SGModPage alloc] initWithTitle:@"Library" intro:SGRestartNote sections:@[
        SGSection(nil, @[
            SGRWithLooks(SGOptionRow(@"Playing song's color", @"Your Library takes the color of the song in the player", SGRKeyLibraryPlayingColour),
                         SGRMiniatureLibrary, SGRMiniatureLibraryColor),
            pinned,
            liked,
            chips,
            add,
        ]),
    ] footer:@"To move a pinned item in Your Library, hold it until it lifts, then drag right away. The order stays on this device."];
}
