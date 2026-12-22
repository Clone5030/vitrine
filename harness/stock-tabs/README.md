# Tab identity check

    ./build.sh
    ./build.sh "/path/to/Payload/Spotify.app"

runs `Shared/Navigation/StockTabs.m` on the Mac: a tab layout stored under English names moved over to identities, and
the same tabs found under their German names. Alone it reads string tables of its own in the shape of Spotify's; with a
Spotify.app it reads that Spotify's, which says whether a new version still keeps them the same way. It exits 1 if any
line fails. What it does not cover: that the label on Spotify's bar is the string in the table.
