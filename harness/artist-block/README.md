# Blocked artists and songs check

    ./build.sh

runs four checks on the Mac. `check.m`, with `Shared/ArtistBlock/ArtistBlock.m` as the tweak compiles it: the list of
blocked songs, and the skip limit, driven one call per track as `ArtistSkip.x` drives it, with a repeating list of
nothing but blocked tracks. `sheet.swift`, with `SheetSong.swift`: the song a menu is for, read off stand-ins of
Spotify's menu rows in the shape 9.1.78, 9.1.90 and 9.2.10 give them, and nil for an album's menu, for rows that
disagree and for another shape. `footer.m`, with `Core/SGMenuFooter.m` for Mac Catalyst: the mod's rows stacked at the
foot of a menu's table, put back when the footer goes, and Spotify's own footer left alone. Rows that an album's menu
places by itself join them, also while each change of the footer lays the menu out again: taking the footer away in between
made Spotify hang. `skip.m`, with
`ArtistSkip.x`'s hooks and the list for Mac Catalyst, over a stand-in player and metadata server: the same recording
on another album skipped by its ISRC, an answer that comes late, none at all, the limit, and unblocking from a copy.

All fail if any line does. What they do not cover: Spotify's own player and metadata, and the row in the menu, which
need Spotify.
