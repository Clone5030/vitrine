# Source provenance

[Clover](https://github.com/SpyGdev/Clover) by SpyGdev, version 0.0.2, commit
`c259ed9d`, GPL-3.0 (`LICENSE`). How to build and use it: `docs/clover.md`.

## What is here

| Path | From upstream |
|---|---|
| `harness/shader-port/companion/` | the adapter that finds Vitrine in the running app, without `build.sh` |
| `harness/shader-port/wgsl/` | the WGSL to Metal translator in Rust, without `build.sh`, `README.md` and `tests/smoke.c` |
| `tweak/Sources/Shared/ShaderPort/` | the engine |
| `build.sh`, `host-types.m` | not upstream's: this repo's build, and its check of the types Clover declares by hand |

Left out: upstream's old copies of Vitrine's own files under `tweak/`, and its test programs for the Mac. Clover
compiles against this repo's `tweak/Sources`, so a declaration that changed breaks the build and not the app.

The translator links the crates pinned in `harness/shader-port/wgsl/Cargo.lock`, naga 27.0.3 (MIT or Apache-2.0) and
what it needs. Cargo downloads them; they are not in this repo.

## Changes to upstream's files

In `harness/shader-port/companion/`, to fit Vitrine:

- `Lyrics.m`: `shaderLines` reads the ivar `_anchor` of `SGRKaraokeView`. Upstream reads `_anchorTop`, which Vitrine does not have,
  so a shader that draws the lyric lines got the default height of the sung line where the player sets its own.
- `Player.m`: `layoutLandscape` reads the ivar `_lines` of `SGRLandscapeLyricsController`, YES while the lyrics are open.
  Upstream reads its opposite, `_bare`, which Vitrine had until its landscape player came.

To import a whole shader pack from one ZIP. Upstream takes one shader at a time and reads fonts only from the IPA:

- `Pack.h`, `Pack.m` (new, not upstream's): unpack every shader of a pack with its images and fonts, and import the pack
  that the IPA was built with, one time.
- `Draft.m`, `Draft.h`: the ZIP reader is `CloverZipEntries`, which a pack uses too.
- `Host.m`: with Clover on, the imported shaders are read at launch, off the main thread.
- `SGPortImport.m`: tells a pack from one shader, reports what was imported, and deletes the file picker's copy.
- `SGShaderPortStore.m`, `SGShaderPort.h`: the library can be read off the main thread, a shader's images are looked for
  beside it before `Player`, `SGShaderPortFileName` holds the
  naming `SGPortImport.m` had, and `SGShaderPortFontFolders` lists the imported fonts before the IPA's.
- `SGShaderPortStore.m`: asks for that import before it reads the files (`CloverInstallBundledPack`).
- `SGPortLine.m`: a font that came with a later import is looked for again without a restart (`SGShaderPortImports`).
- `SGPortLine.m`, `SGPortCards.m`, `SGPortNativeCard.m`, `SGPortCardDrawing.m`, `SGPortCardDrawing.h`: use those folders.
- `SGShaderPortSettings.m`: the texts of the import row and of Enable Clover's info button.

To keep Spotify from stopping, and shaders from going away:

- `SGShaderPortStore.m`, `SGShaderPort.h`: the library is only read off the main thread, one reading at a time. Until the
  first one ends no pick is there. Upstream reads it on the main thread when it is first asked for. The saved values of
  the sliders are taken when the library changes.
- `SGPortImport.m`, `SGShaderPortSettings.m`: Rescan and the import of one shader read the files the same way. An open
  picker shows the new list, and a slider also sets the shader that replaced the one its page was made for.
- `SGShaderPortEngine.m`, `SGPortRenderer.m`, `SGPortRenderer.h`: when the player swaps between the Player and the Lyrics
  shader, the compiled shader is kept for the way back if its images take at most 16 MB. It is let go when the shader on
  screen leaves it or iOS warns about memory.
- `SGShaderPortEngine.m`: a shader is marked as broken at its second GPU error in a launch. Upstream does it at the first.

To keep the names of the user's files out of the log, which Share diagnostics hands on:

- `SGShaderPortStore.m`, `SGShaderPort.h`: `SGShaderPortLogName` and `SGShaderPortLogProblem`, used by the log lines of
  `SGShaderPortClip.m`, `SGShaderPortEngine.m`, `SGPortRenderer.m`, `SGPortCards.m` and the companion's `LockScreen.m`.

`harness/clover-pack/build.sh` tests the pack import on the Mac.

`build.sh` differs from upstream's in two ways. It uses Rust's prebuilt iOS standard library, so it needs neither
`rust-src` nor `RUSTC_BOOTSTRAP`. It builds the translator with `panic = "unwind"`: upstream's `abort` closes Spotify
when the translator panics on an imported shader, and with `unwind` the import fails with a message.

## What Clover looks for and Vitrine does not have

`scripts/check-clover.py` lists these as known. Clover does without each of them:

- `SGRSpectrumReadWaveform`: a shader that reads the waveform gets a flat line. The spectrum works.
- `SGLyricsClipWriteWithLayout`, `SGLyricsClipWriteBackdrop`: Lock Screen movies go through `SGLyricsClipWrite`.
- `SGRKaraokeReadsRightToLeft`, the ivar `_lyricWords`: Retrine's names for what Vitrine has under another.
- the notification `spotifyglass.nowPlayingInfoDidChange`: Clover updates the Lock Screen on its other events.

## Updating

Copy the three directories from the new commit, apply the changes above again where upstream has not made them, and build
with `scripts/pipeline.sh <ipa> --clover`. `scripts/check-clover.py` names every function, class, ivar, method and
string the new version looks up and Vitrine lacks, and every ivar it has no type for yet.
