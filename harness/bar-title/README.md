# Bar title check

    ./build.sh

Runs on the Mac. A page 402 and 1000pt wide with a list, a field, a pinned ⋯ and a header with a title in the list is
scrolled a point at a time, down and back up, and jumped. It fails when the name shows in the bar before the page's
title is under it, when the name is not the same at the same place in both directions, when the shade is not in before
the name, when the page's own title is faded with its header,
when the shade covers a pinned ⋯ or tabs, when the name reaches a button, or when Spotify's own name still
shows. The stand-ins (check.m) are for the views; the arithmetic, the order of the views and the offset follower are
the tweak's.
