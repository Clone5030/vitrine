# Appearance page harness

Mod Settings > Appearance as `App/Pages.m` builds it: either look's accent rows (`Native/Appearance/AppearanceSettings.m`,
`Redesigned/Kit/SGRAppearanceSettings.m`), the Font card, its preview and its import (`Shared/Fonts/FontImport.m`, `App/SGFontPreview.m`) and the real
Settings/ framework (the pull-down menu row, the swatch, the color sheet), with `stubs.m` reading the accent and
font keys the way the Logos files do.

    ./build.sh
    xcrun simctl install <udid> build/AppearancePageHarness.app
    xcrun simctl launch --console <udid> com.vojta.appearancepageharness accent=123456 menu=1.1:0 dump menu=1.1:3 dump
    xcrun simctl io <udid> screenshot shot.png

Make a simulator of your own (`xcrun simctl create`) and address it by UDID. `main.m` lists the setup words
(`redesign`, `accent=`, `raccent=`, `font=`, `keep`) and the actions: an accent circle tapped, a menu item picked, a row tapped, the
color sheet moved, confirmed or closed, a font file handed to the import as Files would (after `card=` on Add font, the card reloads too), `delete=<section>.<row>:<n>` (the card's Delete), `gone` (a font preview freed before the listening log answers it), and `dump`, which logs the
stored keys, the color in effect, what the launch would register for the font and what every row reads.

`albums` opens the redesign's Albums page (rows with thumbnails) and `pictures` a page of four and six picture
cards, the second row waiting on a switch; `narrow` makes the window 375 pt wide. `card=<section>.<row>:<n>` taps a
card, `show=<section>.<row>` scrolls to a row and `toggle=<section>.<row>` flips a switch. The log says `drew` for
each picture drawn, which should be once each.

    xcrun simctl launch --console-pty <udid> com.vojta.appearancepageharness redesign card=1.2:0
    xcrun simctl launch --console-pty <udid> com.vojta.appearancepageharness pictures narrow toggle=0.1 card=0.2:4

Some switches have an ⓘ beside them that opens a popover with two drawings: what Spotify looks like with the setting off,
and with it on. `looks` opens a page of all these drawings, two settings to a row. `info=<section>.<row>`, counted from 0,
taps a row's ⓘ. After it, `pick=0` taps the Off drawing and `pick=1` the On drawing: the popover closes and the switch goes
to that side.

    xcrun simctl launch --console-pty <udid> com.vojta.appearancepageharness looks redesign
    xcrun simctl launch --console-pty <udid> com.vojta.appearancepageharness albums redesign info=0.0 pick=1

The second line turns on CD cover, the first row of the Albums page. Launched again without `pick`, the popover has the
ring round On. Seen on 2026-12-22, iPhone 17 on iOS 27.0.

2026-10-05, iPhone 17 Pro on iOS 27.0 (before Apple Music (Classic) was added and Custom moved to index 3): an old Apple Music red reads Apple Music, an old #123456 reads Custom, nothing
stored reads Spotify (native) or Custom #37F200 (redesign); Custom → Spotify → Custom brings #123456 back; the sheet's
close keeps the color, its checkmark stores it as Custom; a text file named .ttf is refused with nothing stored;
Chalkduster.ttf (a face iOS already has) and then a Noto .otf import, the second replacing the first, and a deleted
file leaves no face.

What it does not cover: a finger on the pull-down (UIKit opens it only from a touch), the document picker itself,
and Fonts.x's hooks, which `harness/fonts/check.sh` runs.
