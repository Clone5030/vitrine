# Stage page harness

The Sing page (`tweak/Sources/Shared/Sing/SingSettings.m`) and the Stage page (`StageSettings.m`) under it, with its
drawing (`SGStageView.m`, `SGStageArt.m`), on the real Settings/ framework. `stubs.m` stands in for Sing's state (a model on the
phone, Sing off) and for HeadGestures' motion, which it plays from a script of the head's yaw at 25 motions a
second while the drawing listens. It makes up each part's loudness for the lights, and also answers Motion & Fitness's permission as the launch line says.

    ./build.sh
    xcrun simctl install <udid> build/StagePageHarness.app
    xcrun simctl launch <udid> com.vojta.stagepageharness on allowed head=60 stage
    xcrun simctl io <udid> screenshot shot.png

Other agents use the simulator too: make a device of your own (`xcrun simctl create`) and address it by UDID.

The Karaoke page (Sing in the code) also has a Voice model card, where the user picks, downloads and removes the model
that takes the voice out of a song. This opens the page scrolled to that card, with Instruments chosen and its download
paused at 12 MB:

    xcrun simctl launch <udid> com.vojta.stagepageharness model=2 paused=12 scroll

- `scroll` brings the card on screen. Without it the page opens at the top.
- `model=` is the model chosen: 0 Best quality (used when `model=` is left out), 1 Light, 2 Instruments, 3 Combined.
- The card shows the model downloaded unless one of these is given: `state=1` not downloaded, `state=2` downloading,
  `state=2 waiting` for a network, `state=2 checking` the finished files, `paused=<MB>` paused with that much
  in, `failed` the last try failed, `-update 1` an update to download. `-partly 1` with Combined chosen leaves only
  Instruments missing. The `state` numbers are `SGSingState`'s in `Shared/Sing/Sing.h`.
- `others=<MB>` is the size on the phone of the models not chosen, together. It shows Remove the other models.
- After `scroll`, `choose=<0 to 3>` picks a model as a tap on its segment does, and `press=<title>` taps the card's
  button with that title, `_` for each space: `press=Remove_voice_model`.

`main.m` lists the setup words (`on`, `allowed`, `denied`, `head=sweep`, `head=<degrees>`, `width=<points>`,
`slow`) and the actions, played one every 0.7 s from 1 s in: `stage` opens the page, `move=<part>.<degrees>.<tenths of a
meter>` places a part, `toggle`, `pop`, and `dump`, which logs the rows, the header's size and what VoiceOver reads. The
stub logs each listener coming and going, and each part placed:

    xcrun simctl launch --console-pty <udid> com.vojta.stagepageharness model=2 on allowed head=sweep stage move=1.-60.55 dump pop

More for the Stage page. `model=2` draws four parts, the other models two. `state=7` has the song playing, which
the lights need. The log says when the page asks the engine to separate (`the page is shown`) and lets it rest.
A part is `<part>.<degrees>.<tenths of a meter>`, degrees to the left below 0:

- `venue=<0 to 5>` changes the venue as its picture does: Off, Voice only, Studio, Club, Concert hall, Open air.
- `hold=<part>` keeps a part in the hand there, with its line, the arc through it and its picture faint at its home.
- `loud=<percent>` has every part that loud, and `solo=<part>` one part at full with the others silent.
- `names` logs, for each name, the contrast of white on the brightest light under it (the drawings hidden) and the
  gray of the floor at its part, and says where a name is missing or over another one.
- `quiet` (setup) has the model resting, so no loudness is known. `reads` logs how often the lights asked for it since
  the last `reads`: 10 times a second, and 0 under Reduce Motion.
- `lowpower=1` and `lowpower=0` switch Low Power Mode, `spatial=1` and `spatial=0` iOS's Spatialize Stereo, each announced
  off the main thread as iOS does. `spatialize` (setup) starts with Spatialize Stereo on.
- `voiceover` calls what VoiceOver calls on every part, and logs what each then says. It is not VoiceOver itself.
- `picture=<name>` draws the window into `<name>.png` in the app's Documents, for a `width=` wider than the screen.

This checks the names at the lights' brightest, on a phone 393 points wide:

    xcrun simctl launch --console-pty <udid> com.vojta.stagepageharness model=2 on state=7 width=393 loud=100 venue=4 stage names

This logs about 10 reads a second, then 0 once Low Power Mode is on (the first `reads` after it still counts the 0.7 s before):

    xcrun simctl launch --console-pty <udid> com.vojta.stagepageharness model=2 on state=7 stage reads wait wait reads lowpower=1 reads wait wait reads

Increase Contrast: `xcrun simctl ui <udid> increase_contrast enabled` (and `disabled` after). Right to left and the largest text
go after the actions: `-AppleLanguages "(ar)" -NSForceRightToLeftWritingDirection YES`, and
`-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL`.

The Sing page's card: `state=7 playing` has Sing on and a made-up song's levels traced; `chunk=<ms>` moves the
song's tenths on in renders that long, a part of a tenth out of step with the wall clock, as the engine's own do;
`busy` holds the main thread up to 30 ms at a time; `none` is no track and none ever played, `last` no track with
Holocene the last one played, `title=<text>` the playing track's title. `lines` reads the lines every frame for
5 s and logs the frames where they jumped back or ahead:

    xcrun simctl launch --console-pty <udid> com.vojta.stagepageharness chunk=85 state=7 playing wait wait lines

2026-10-06, `lines` with chunk=85: the card that slid the lines one tenth on every wall-clock tenth jumped 8 times
back and 11 ahead in 5 s (49 of its 200 draws over 20 s slid a tenth when the levels had not, or not when they had);
drawn as the levels move on and glided from where they are on screen, 0 back and 2 ahead (a catch-up past two
tenths). With chunk=0 both are smooth, and so is the old card under `busy`: its timer stayed in step.

Reduce Motion: `xcrun simctl spawn <udid> defaults write com.apple.Accessibility ReduceMotionEnabled -bool true`,
then launch again (and `false` after).

What it does not cover: real AirPods (which way the head turns is not yet seen, see SGStageHeadAngle), how often they
send motion, and any sound. The loudness the lights show is made up here: `harness/sing` checks the real one.
