#!/usr/bin/env bash
# eevee-icons.sh <folder>: puts the app icons of EeveeSpotify Reincarnated (GPL-3.0) in that folder as NAME.png, for
# add-icons.sh. pipeline.sh runs it for --eevee-icons. Nothing of the pack is in this repository: it is fetched from
# GitHub at the commit below, and only its pictures. See docs/eevee-icons.md.
set -euo pipefail
REPO=https://github.com/SideloadLabs/EeveeSpotifyReincarnated.git
COMMIT=f733e46063398fd64e86e7e520cb51652aead8af
DIR="$1"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
echo "==> fetching EeveeSpotify Reincarnated's app icons"
git init -q "$WORK/repo"
git -C "$WORK/repo" remote add origin "$REPO"
{ git -C "$WORK/repo" fetch -q --depth 1 --filter=blob:none origin "$COMMIT" \
    && git -C "$WORK/repo" archive -o "$WORK/icons.tar" "$COMMIT" Assets/AppIcon; } \
  || { echo "the icon pack could not be fetched from $REPO: build without it, or try again" >&2; exit 1; }
tar -xf "$WORK/icons.tar" -C "$WORK"
rm -rf "$DIR"
mkdir -p "$DIR"
# The name in the App icon menu, and the picture: the one the pack made for a home screen where that is large enough,
# since some are cropped closer than their source, and else the source. Left out: SpotifyDisco, which is
# icons/20th_Anniversary.png again, smaller, and zxcvbn, a photo.
while read -r name file; do
  cp "$WORK/Assets/AppIcon/$file" "$DIR/$name.png"
done <<'LIST'
Asta_Liebe_Green sources/Asta_Liebe(Green).png
Asta_Liebe_Red sources/Asta_Liebe(Red).png
Eevee_Custom EeveeCustom@3x.png
Eevee_Spotify_Anime sources/EeveeSpotifyAnime.png
Eevify Eevify@3x.png
Evil_Spotify EvilSpotify@3x.png
Evil_Spotify_Disco EvilSpotifyDisco@3x.png
Goldify Goldify@3x.png
Greenify Greenify@3x.png
Hello_Kittify HelloKittify@3x.png
Miku_Spotify sources/MikuSpotify.png
Pinkly Pinkly@3x.png
Smallville_Spotify SmallvilleSpotify@3x.png
Spotify_2012 Spotify2012@3x.png
Spotify_Blue_Diamond SpotifyBlueDiamond@3x.png
Spotify_Dark_Blue sources/SpotifyDarkBlue.png
Spotify_Deep_Green sources/SpotifyDeepGreen.png
Spotify_Frieren SpotifyFrieren@3x.png
Spotify_Gloss SpotifyGloss@3x.png
Spotify_Juicy sources/SpotifyJuicy.png
Spotify_Light SpotifyLight@3x.png
Spotify_Miku SpotifyMiku@3x.png
Spotify_Monochrome SpotifyMonochrome@3x.png
Spotify_Pink SpotifyPink@3x.png
Spotify_Platinum sources/SpotifyPlatinum.png
Spotify_Purple_Neon sources/SpotifyPurpleNeon.png
Spotify_Scribble sources/SpotifyScrible.png
Spotify_Tennis SpotifyTennis@3x.png
Spotify_Toys SpotifyToys@3x.png
Superman_Spotify SupermanSpotify@3x.png
Superman_Spotify_2 SupermanSpotify2@3x.png
Supermanify Supermanify@3x.png
LIST
