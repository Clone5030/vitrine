# EeveeSpotify's app icons

32 more choices for Appearance > App icon, from
[EeveeSpotify Reincarnated](https://github.com/SideloadLabs/EeveeSpotifyReincarnated) (GPL-3.0). They are an optional
extra: an IPA has them only when you ask for them.

**With GitHub Actions.** Tick **Add EeveeSpotify's app icons** before you press **Run workflow**.

**On a Mac.**

    make release EEVEE_ICONS=1       # works with PIXIE=1 and CLOVER=1 too

`scripts/pipeline.sh <ipa> --eevee-icons` does the same.

The pictures are not in this repository. `scripts/eevee-icons.sh` fetches them from GitHub during the build, at the
commit it names, and stops the build when it cannot. It leaves out the pack's SpotifyDisco, the picture
`icons/20th_Anniversary.png` already has. Several show characters and logos that belong to others. Spotify,
Pokémon, Hello Kitty, Superman and the rest are their owners' trademarks, and the pack's license does not cover those.

To move to a newer pack, change `COMMIT` in the script. A new icon also needs a line in its list: the name under the icon
(letters, digits, `_` and `-`; an `_` shows as a space) and the picture.
