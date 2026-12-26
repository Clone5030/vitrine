#!/bin/sh
set -e
# DJLabels.x is linked last, as in the tweak: PlayerHeader.x hooks the DJ's header first there.
# SRC may point at another checkout of tweak/Sources (an older commit, to see a bug before its fix).
SRC=${SRC:-$(cd "$(dirname "$0")/../../tweak/Sources" && pwd)}
OUT=${OUT:-$(dirname "$0")/build}
rm -rf "$OUT"; mkdir -p "$OUT/gen" "$OUT/PlayerHarness.app"

for f in Redesigned/Player/PlayerLyrics.x Redesigned/Player/PlayerCards.x Redesigned/Player/PlayerArtwork.x Redesigned/Player/PlayerFooter.x \
         Redesigned/Player/PlayerScroll.x Redesigned/Player/PlayerField.x Redesigned/Player/PlayerMotion.x Redesigned/Player/PlayerLandscape.x Redesigned/Player/PlayerControls.x Redesigned/Player/PlayerChorusBar.x Redesigned/Player/PlayerHeader.x Redesigned/Player/PlayerTitle.x Redesigned/Player/PlayerCoverAccent.x Redesigned/Player/PlayerLyricLine.x Redesigned/Kit/SGRBridges.x Shared/VitrineDJ/DJLabels.x Shared/Haptics/ControlHaptics.x; do
    name=$(basename "$f" .x)
    "$THEOS/bin/logos.pl" -c generator=internal "$SRC/$f" > "$OUT/gen/$name.m"
done

SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun -sdk iphonesimulator clang -target arm64-apple-ios17.0-simulator -fobjc-arc -g -O0 \
    -I"$SRC" -I"$SRC/Redesigned/Player" -I"$SRC/Redesigned/Kit" -I"$SRC/Shared/VitrineDJ" -I"$SRC/Shared/Haptics" -I"$OUT/gen" -I"$(dirname "$0")" -isysroot "$SDK" \
    -Wno-deprecated-declarations \
    "$(dirname "$0")/../app-stubs.m" "$(dirname "$0")/main.m" "$(dirname "$0")/../scene.m" "$(dirname "$0")/stubs.m" "$(dirname "$0")/queue.m" "$(dirname "$0")/../tabbar/touch.m" \
    "$OUT"/gen/[!D]*.m "$OUT"/gen/DJLabels.m \
    "$SRC"/Core/SGLog.m "$SRC"/Core/SGPrefs.m "$SRC"/Core/SGViewTree.m "$SRC"/Core/SGVitrineMark.m "$SRC"/Core/SGGlass.m "$SRC"/Core/SGBackdropLuma.m "$SRC"/Core/SGLegacyGlass.m "$SRC"/Core/SGGlassTouch.m \
    "$SRC"/Core/SGBackdrop.m "$SRC"/Core/SGFlagForce.m "$SRC"/Core/SGUIMode.m \
    "$SRC"/Redesigned/Kit/SGRTokens.m "$SRC"/Redesigned/Kit/SGRPalette.m "$SRC"/Redesigned/Kit/SGRField.m "$SRC"/Redesigned/Kit/SGRFlow.m "$SRC"/Redesigned/Kit/SGRFluid.m "$SRC"/Shared/AnimatedArtwork/SGMotionCatalog.m "$SRC"/Shared/AnimatedArtwork/SGAlbumAbout.m "$SRC"/Core/SGEntities.m "$SRC"/Shared/AnimatedArtwork/SGMotionStore.m "$SRC"/Shared/AnimatedArtwork/SGCatalogStore.m "$SRC"/Core/SGLRU.m "$SRC"/Core/SGFolderLimit.m \
    "$SRC"/Shared/AnimatedArtwork/SGMotionFollower.m "$SRC"/Shared/AnimatedArtwork/SGMotionClip.m "$SRC"/Shared/Player/SGLastTrack.m "$SRC"/Shared/Player/SGVideoSurface.m "$SRC"/Shared/Player/PlayerVoice.m \
    "$SRC"/Redesigned/Kit/SGRGlass.m "$SRC"/Settings/SGMarquee.m "$SRC"/Shared/Navigation/TabIcons.m "$SRC"/Redesigned/Kit/SGRGlyph.m "$SRC"/Redesigned/Kit/SGRRestyle.m \
    "$SRC"/Redesigned/Kit/SGRedesign.m "$SRC"/Redesigned/Kit/SGRPass.m \
    "$SRC"/Redesigned/Player/PlayerQueue.m "$SRC"/Shared/Player/SGQueueEdit.m "$SRC"/Shared/Player/Autoplay.m "$SRC"/Shared/SpotifyMetadata/SGExtendedMetadata.m "$SRC"/Shared/SpotifyMetadata/SGShowCover.m "$SRC"/Shared/SpotifyMetadata/SGSongCovers.m "$SRC"/Redesigned/Player/PlayerDeviceName.m "$SRC"/Redesigned/Player/PlayerSettings.m "$SRC"/Redesigned/Player/PlayerCustomize.m "$SRC"/Redesigned/Player/BackgroundPictures.m "$SRC"/Redesigned/Theme/SkinPictures.m "$SRC"/Redesigned/Theme/SkinView.m "$SRC"/Redesigned/Theme/SkinControls.m "$SRC"/Redesigned/Theme/SkinHandheld.m "$SRC"/Redesigned/Theme/SkinWater.m "$SRC"/Redesigned/Theme/SkinTextures.m "$SRC"/Redesigned/Theme/SkinArt.m "$SRC"/Redesigned/Theme/SkinVis.m "$SRC"/Redesigned/Theme/SkinRetro.m "$SRC"/Redesigned/Theme/SkinAmp.m "$SRC"/Redesigned/Theme/SkinMedia9.m "$SRC"/Redesigned/Theme/SkinMedia11.m "$SRC"/Redesigned/Player/PlayerVisualiser.m "$SRC"/Redesigned/Player/SGRSpectrum.m "$SRC"/Redesigned/Player/PlayerVolume.m "$SRC"/Redesigned/Player/PlayerRows.m "$SRC"/Redesigned/Player/PlayerLandscapeCover.m "$SRC"/Redesigned/Kit/SGROrientation.m "$SRC"/Redesigned/Player/PlayerScrubber.m "$SRC"/Redesigned/Player/SGRLyricLine.m "$SRC"/Redesigned/Player/LyricLineTiming.m "$SRC"/Redesigned/Player/PlayerChorus.m "$SRC"/Shared/Lyrics/LyricsChorus.m "$SRC"/Redesigned/NowPlayingBar/NowPlayingBarSettings.m \
    "$SRC"/Settings/SGPage.m "$SRC"/Settings/SGPageStyle.m "$SRC"/Settings/SGRestartBar.m "$SRC"/Settings/SGModPage.m "$SRC"/Settings/SGPictureCell.m "$SRC"/Redesigned/Kit/SGRMiniatures.m "$SRC"/Settings/SGGlowSwitch.m \
    "$SRC"/Redesigned/Lyrics/SGRKaraokeView.m "$SRC"/Shared/Lyrics/KaraokeLines.m "$SRC"/Redesigned/Lyrics/LyricsLook.m "$SRC"/Redesigned/Lyrics/SGRSingButton.m "$SRC"/Redesigned/Lyrics/MeaningSheet.m "$SRC"/Redesigned/Lyrics/LyricsShare.m "$SRC"/Redesigned/Lyrics/LyricsText.m "$SRC"/Shared/Lyrics/KaraokeTiming.m "$SRC"/Shared/Lyrics/Rhymes.m "$SRC"/Shared/Lyrics/KaraokeBody.m "$SRC"/Shared/Lyrics/Romanise.m "$SRC"/Shared/Lyrics/Furigana.m "$SRC"/Shared/AdBlock/Protobuf.m \
    "$SRC"/Shared/LyricsSources/SGTTML.m \
    -framework UIKit -framework IOKit -framework QuartzCore -framework CoreGraphics -framework CoreText -framework CoreImage -framework Foundation -framework Symbols -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework Accelerate -framework MediaPlayer -framework NaturalLanguage -framework Metal \
    -o "$OUT/PlayerHarness.app/PlayerHarness"

cat > "$OUT/PlayerHarness.app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>PlayerHarness</string>
<key>CFBundleIdentifier</key><string>com.vojta.playerharness</string>
<key>CFBundleName</key><string>PlayerHarness</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>UIUserInterfaceStyle</key><string>Dark</string>
<key>UILaunchScreen</key><dict/>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
<key>UIApplicationSceneManifest</key><dict>
  <key>UIApplicationSupportsMultipleScenes</key><false/>
  <key>UISceneConfigurations</key><dict>
    <key>UIWindowSceneSessionRoleApplication</key><array><dict>
      <key>UISceneConfigurationName</key><string>Default</string>
      <key>UISceneDelegateClassName</key><string>SGRHarnessScene</string>
    </dict></array>
  </dict>
</dict>
</dict></plist>
PLIST
echo "built $OUT/PlayerHarness.app"
