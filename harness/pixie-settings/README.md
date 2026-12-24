# Pixie's settings pages

Pixie's settings pages and Downloaded tracks (`vendor/vitrine-pixie/NativeDownloads/src/UI`, `src/Library`) with the look
they take from Vitrine by name (`src/UI/VitrineLook.h`), without Spotify. The build fails when a type in that list is not
the one Vitrine's header declares. `pixie-stubs.m` stands in for downloads, devices and lyrics; nothing is changed.

    THEOS=$HOME/theos ./build.sh
    xcrun simctl install <udid> build/PixieSettingsHarness.app
    xcrun simctl launch --console-pty <udid> com.vitrine.pixiesettingsharness pixie check
    xcrun simctl launch --console-pty <udid> com.vitrine.pixiesettingsharness lyrics progress

The page: `pixie` (the main page), `status`, `devices`, `lyrics`, `trouble` or `library`. With none of them it shows a page
of Vitrine's own with the main page's rows, for a picture beside it.

- `check`, with `pixie`, compares the rows both pages have (fonts, colors, margins, square, separator, what stands at the
  end, VoiceOver traits), prints the result and ends with status 0 or 1. `alone check` must fail.
- `alone` answers that Vitrine has none of the functions: the plain look.
- `progress` shows the progress panel, `select` the selection, `ask` the question before Offline access goes off, `restart`
  the restart bar, `empty` a page with nothing in it, `bottom` the end of the page.
- `redesign` and `rtl` are the redesigned look and right to left. `-AppleLanguages "(ar)"` turns the text as well.
- `rows` logs every row's name and value for VoiceOver and how it is drawn. `[ready]` in the log: time for the picture.
