# Palette check

    ./build.sh && build/palette-check

runs `Redesigned/Kit/SGRPalette.m` on the Mac (as Mac Catalyst, for UIKit): a blue cover with a pale border along
its foot, read once by its bottom edge (the player's field) and once by its main color (a playlist, album or
artist page, `mainColor`). The edge has to come out gray and the main color blue.
Then a playing row's title takes a blue field's color and, on a gray field, goes back to the accent of the launch, not
one picked since, each light enough to read on the page. A page's color is tried on covers of 24 hues, gray, white and
black: never black, never so light that text of 70% white falls under 4.5:1. It prints PASS or FAIL; the exit
status is the number of failures.
