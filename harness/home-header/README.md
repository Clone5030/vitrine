# Where Home's first cards stand

    ./build.sh

Below iOS 26 the mod lets Home's feed run under the header to the top of the page and pushes its content down by as much
(`liftFeed` and `insetFeed`, `Redesigned/Home/HomeHeader.x`). The check runs both as the tweak compiles them, on the Mac, over a
page of stand-ins whose header changes its height with the page's size: upright, on its side and in a narrow window, the first
cards have to start where the header ends. Spotify's own page, and its layout on a system below iOS 26, are not in it.
