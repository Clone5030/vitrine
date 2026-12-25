# Clover, shader effects

[Clover](https://github.com/SpyGdev/Clover) by SpyGdev draws moving shader backgrounds behind the redesigned player
and its lyrics, and can put a shader or a lyrics card on the Lock Screen. It is an optional extra: an IPA has it only
when you ask for it. It comes with one shader, Prism, and a lyrics card. You bring any others yourself.

It is a dylib of its own, `Shaders.dylib`, injected next to the tweak. The source is a copy of one upstream commit in
`vendor/clover/`; `vendor/clover/SOURCE.md` names the commit and what differs from upstream.

## Build

**With GitHub Actions.** Tick **Build in Clover** before you press **Run workflow**.

**On a Mac.** Clover's importer translates WGSL shaders with a Rust library, so the build needs
[Rust](https://rustup.rs) and its iOS target:

    rustup target add aarch64-apple-ios
    make release CLOVER=1            # with Pixie too: make release CLOVER=1 PIXIE=1

`scripts/pipeline.sh <ipa> --clover` does the same. The first build downloads the crates that
`vendor/clover/harness/shader-port/wgsl/Cargo.lock` pins, and compiles them in about half a minute. A build without
Clover needs no Rust and does not touch `vendor/clover/`.

The build stops when Clover and the tweak no longer fit together. The compiler checks the functions and types against
the tweak's headers (`vendor/clover/build.sh`, `host-types.m`), and `scripts/check-clover.py` looks in the built tweak
for every function, class, method, ivar and string Clover finds by name. After a rename in the player or the lyrics,
change the name in `vendor/clover/` too and list it in `SOURCE.md`.

### A pack in the IPA

You can build your own shader pack into the IPA. Its shaders are then in Clover without an import in the app.

- **With GitHub Actions**, tick **Build in Clover** and give the direct link to the pack's ZIP. The link is hidden in the
  log. A link without Clover ticked stops the run.
- **On a Mac**, `make release CLOVER=1 SHADERS=pack.zip`, or `scripts/pipeline.sh <ipa> --clover --shaders pack.zip`.

The ZIP is laid out as **Use** says, with the same limits. The build first tries the app's own import on it, and stops
with the reason when no shader of it can be used. A pack must be your own or one you may use: Vitrine comes with none.
Anyone signed in to GitHub can download what a public fork built, the pack included. With filebin.net as the upload,
anyone who has the link can.

The pack is copied to Clover's folder in the background, the first time Clover's page is opened or Spotify starts with
Clover on. This happens once for each pack. A shader you delete afterwards stays deleted, and importing the same ZIP by
hand brings nothing twice. The same shaders zipped again count as a new pack, so deleted ones come back with it.
An update with another pack adds that one, and replaces the shaders both have. The ZIP stays in the app, so a pack takes
its space there too.

The shaders you already imported count towards the 64 MB limit below. If the pack stops there, only a part of it comes
in, and the log says why. Delete some shaders and import the same ZIP by hand to get the rest. A pack that the iPhone
has no room for is not copied, and Clover tries again at a later start.

## Use

Mod Settings > Clover, the last row under More.

1. Turn on **Enable Clover** and pick a shader for the player, the lyrics or the Lock Screen. The player and the lyrics
   need the redesigned look; the Lock Screen needs iOS 26.
2. **Import shader from Files** takes a whole shader pack as one ZIP, or one shader: a Workshop JSON package, a draft ZIP
   or a Metal file.

A pack's ZIP has the folders `Player`, `Lyrics` and `LockScreen` with the packages, each package's images in a folder
named after it, and `Fonts` with a folder for each family. They can be inside one outer folder. The import takes a few
seconds and then says how many shaders it added for each place. A shader it cannot use is counted and the rest are kept.
Importing the same pack again replaces its shaders.

Clover reads the imported files in the background when Spotify starts. With a large pack, a picked shader comes on a
moment later. A shader that stops with a GPU error is tried once more, and after a second error the picker shows it as
broken until **Rescan library** or a restart.

While Clover has a Lock Screen pick, it sets Vitrine's own Lock Screen artwork to Off, and puts the old choice back
when the pick is turned off.

Clover says "Experimental support" and names Vitrine 1.0.0-beta.22 as its reference release. That is upstream's text:
beta.22 is the version its author tested. "Missing host functions" in the same place means that Clover cannot work
with this build.

## Cost

The IPA grows by about 1 MB (139.2 to 140.2 MB on Spotify 9.1.90).

A shader draws the whole screen up to 60 times a second for as long as the player or the lyrics show, so it uses
battery. **Performance** limits it to 20, 30 or 60 frames a second. Low Power Mode and heat pause it. An imported shader
can be much heavier than Prism.

## Shaders are code

An imported shader runs on the GPU inside Spotify, so import only files from people you trust. The importer takes a
single shader of at most 8 MB, or a pack of at most 8 MB a shader, 16 MB an image or font, and 512 MB in all. All imported shaders together, without images and fonts, can be 64 MB. It writes
only under Spotify's `Documents/ChromaShaders`. Clover has no
network code. A lyrics card set to **Original** is drawn by WebKit with scripts off and a content policy that blocks
everything but the card's own styles, fonts and images. Nothing limits how much GPU time or memory a shader asks for:
a bad one can make Spotify slow or close it. If that happens, pick another in Mod Settings. Clover has no way to
delete an imported shader: delete its file, or the whole `ChromaShaders` folder, in the Files app under On My iPhone >
Spotify, and open Spotify again.
