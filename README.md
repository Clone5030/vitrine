<h1 align="center">Vitrine</h1>

<p align="center">Spotify, in glass.</p>

<p align="center">
  <img src="https://img.shields.io/badge/iOS-000000?style=for-the-badge&logo=ios&logoColor=white" alt="iOS">
  <img src="https://img.shields.io/badge/Spotify-9.2.10-1ED760?style=for-the-badge&logo=spotify&logoColor=white" alt="Spotify 9.2.10">
  <img src="https://img.shields.io/badge/9.1.90-supported-555555?style=for-the-badge&logo=spotify&logoColor=white" alt="Spotify 9.1.90 supported">
  <img src="https://img.shields.io/badge/9.2.0%20%7C%209.2.2%20%7C%209.2.4%20%7C%209.2.6-likely%20works-555555?style=for-the-badge&logo=spotify&logoColor=white" alt="Spotify 9.2.0, 9.2.2, 9.2.4 and 9.2.6 likely work">
  <img src="https://img.shields.io/badge/Objective--C-3A95E3?style=for-the-badge&logo=apple&logoColor=white" alt="Objective-C">
  <img src="https://img.shields.io/badge/GitHub_Actions-2671E5?style=for-the-badge&logo=githubactions&logoColor=white" alt="GitHub Actions">
  <img src="https://img.shields.io/badge/License-GPL_v3-blue?style=for-the-badge" alt="GPL-3.0">
</p>

<p align="center">
  <a href="#build-it">Build it</a> ·
  <a href="docs/tweaks.md">Hack on it</a>
</p>

<p align="center">
  <img src="docs/screenshots/now-playing.webp" width="16%" alt="Full screen player with lyrics">
  <img src="docs/screenshots/album.webp" width="16%" alt="Album">
  <img src="docs/screenshots/playlist.webp" width="16%" alt="Playlist">
  <img src="docs/screenshots/queue.webp" width="16%" alt="Queue">
  <img src="docs/screenshots/live-activity.webp" width="16%" alt="Live Activity on the lock screen">
  <img src="docs/screenshots/home.webp" width="16%" alt="Home">
</p>

A no-jailbreak Theos tweak that rebuilds Spotify for iOS in Liquid Glass, injected into your own
decrypted IPA and signed with your own certificate.

Vitrine is a fork of [spoti.pw](https://github.com/skopevoj/spoti.pw) by Vojtěch Škopek, taken from
0.21.1 (commit `c790445`, 2026-09-23), the last version released under GPL-3.0, and modified since.

Vitrine is made for Spotify **9.2.10** and also supports **9.1.90**. **9.2.0**, **9.2.2**, **9.2.4** and **9.2.6** likely work. 9.1.78 and 9.1.88 are
not supported or tested. The mod has code for them, so injecting into them may work. Use 9.2.10 if you can, and
9.1.90 if something on 9.2.10 does not work yet.
The mod hooks Spotify's own classes, which change between releases, so any other version may build and then break.

| | |
|---|---|
| The redesign | **iOS 26+** |
| Legacy look | iOS 16.1+ |
| Live Activity | iOS 17+ |

The redesign is `UIGlassEffect`, which only exists from iOS 26. Below that the Redesigned UI switch
turns it on only after a warning that it is untested there, and a launch with it that hangs goes back
to Spotify's own screens with everything else the mod adds on top. Both live in Settings → Vitrine settings.

## Build it

No IPA is distributed. Bring a decrypted **Spotify 9.1.90**, **9.2.0**, **9.2.2**, **9.2.4**, **9.2.6** or **9.2.10** IPA; you get an unsigned
`vitrine-<mod version>.ipa` to sign with SideStore, Feather or any certificate signer. Releases have no `.deb`:
injected by hand, the tweak alone misses the app changes the redesign needs (its glass tab bar), the Live
Activity, Music Haptics in the background and Connect's local discovery, so build the IPA instead.

### Build with GitHub Actions

Fork the repo, enable Actions, run **Build IPA from your own Spotify IPA**. It takes a direct link to
your decrypted `.ipa` and hands the built IPA back as a workflow artifact. No Mac needed; the link is
masked in the log and the result stays in your fork.

To build in [Pixie](docs/pixie.md), the download manager, tick **Build in Pixie** before you press
**Run workflow**. The workflow runs on one of GitHub's macOS machines, so you still need no Mac.
For [Clover](docs/clover.md), shader effects behind the player and the lyrics, tick **Build in Clover**.
To have a shader pack in it from the start, also give the direct link to its ZIP
([a pack in the IPA](docs/clover.md#a-pack-in-the-ipa)). Use your own pack or one you may use: anyone signed in to
GitHub can download what a public fork built, and anyone with the link what went to filebin.net.
For 32 more [app icons](docs/eevee-icons.md), EeveeSpotify's, tick **Add EeveeSpotify's app icons**.
To open Spotify links from Safari in the app, tick **Open Spotify links from Safari in the app**
([Safari links](docs/safari-links.md)); it takes one more App ID when you sign.

### Build on a Mac

Theos in `~/theos` and Xcode with an iPhoneOS 26+ SDK (`xcode-select` it). An SDK in `~/theos/sdks`
alone builds too, but without the Live Activity. Then:

    brew install make ldid xz zsign libimobiledevice
    uv tool install "cyan @ git+https://github.com/asdfzxcvbn/pyzule-rw"

Put the decrypted `.ipa` in `ipa/`, then:

    make release    # out/vitrine-<version>.ipa, ready to sign
    make install    # the same, signed with your certificate and installed over USB or Wi-Fi

Add `PIXIE=1` to either one to build in Pixie: `make release PIXIE=1`. Add `CLOVER=1` to build in Clover, which also
needs [Rust](https://rustup.rs) and `rustup target add aarch64-apple-ios`; `CLOVER=1 SHADERS=pack.zip` also builds a
shader pack of yours in. Add `EEVEE_ICONS=1` for EeveeSpotify's app icons and
`SAFARI_LINKS=1` for [Safari links](docs/safari-links.md). All four work together.

`scripts/pipeline.sh <ipa> --no-flex --keep-watch` keeps Spotify's Apple Watch app (**untested**). Only its
arm64 build survives decryption on an iPhone, so it can run only on an Apple Watch Series 9, Ultra 2 or newer, and
it needs a signer that renames the Watch app to your App ID and signs it with a profile of its own that includes the
Watch. `make install` does not do that yet.

`make install` reads `SIGN_P12`, `SIGN_PROFILE` and `SIGN_P12_PASSWORD` from `.signing.env`; copy
`.signing.env.example` and fill it in.

The first build spends a minute reading Spotify's flags out of your IPA. `make flags` regenerates it.

### Install from Linux or Windows with xtool (**untested**)

The build needs Xcode, so it can't run on Linux or Windows. Build the IPA with GitHub Actions instead (see
**Build with GitHub Actions**), download the workflow artifact and unzip it to get `vitrine-<version>.ipa`. Then
sign and install it with [xtool](https://xtool.sh), which runs on Linux and on Windows through WSL.

Set up xtool by its [Linux guide](https://github.com/xtool-org/xtool/blob/main/Documentation/xtool.docc/Installation-Linux.md):
Swift, `usbmuxd` and the xtool AppImage. Then run `xtool auth` to log in with your Apple ID. Skip the guide's
`Xcode.xip` step: it is only for building apps. On WSL, pass the iPhone's USB through with
[usbipd-win](https://github.com/dorssel/usbipd-win). Plug in the iPhone, trust the computer, then run:

    xtool install vitrine-<version>.ipa

Before the first launch, turn on Developer Mode (Settings → Privacy & Security; the switch appears after the
install) and trust your Apple ID under Settings → General → VPN & Device Management. With a free Apple ID the app
expires after 7 days; run `xtool install` again. A free Apple ID also allows only one App Group, so xtool may refuse
the IPA, or the Live Activity and widgets may stop updating. A paid Apple Developer Program account avoids both
limits. Tell us how it went in [the issues](https://github.com/My-Name-Is-Jeff/vitrine/issues).

### Signing

Sign with a bundle id matching your certificate's App ID. If it doesn't match, the app still works
but tapping the player on the lock screen won't open it — and it tells you on first launch which id
to use. In Feather, copy the App ID into **Identifier** and leave **PPQ protection** off; AltStore,
SideStore and Sideloadly get this right on their own.

The app keeps Spotify's bundle id, so it installs over the real Spotify.

## Credits

[cyan](https://github.com/asdfzxcvbn/pyzule-rw) injects, [Theos](https://theos.dev) builds, and
[FLEX](https://github.com/FLEXTool/FLEX), as hopeless's AutoFLEX build in `vendor/`, is the inspector
the view trees are read through. The ad blocking, the Premium state, and SponsorBlock are ported from
[EeveeSpotify Reincarnated](https://github.com/SideloadLabs/EeveeSpotifyReincarnated). Pixie, the download manager, is
[Glongq](https://github.com/Glongq)'s [Vitrine-Pixie](https://github.com/Glongq/Vitrine-Pixie). Clover, the shader effects,
is [SpyGdev](https://github.com/SpyGdev)'s [Clover](https://github.com/SpyGdev/Clover).
The AMLL lyrics source reads [AMLL TTML DB](https://github.com/amll-dev/amll-ttml-db) (CC0), lyrics its
contributors timed word by word.

GPL-3.0. Not affiliated with Spotify.
