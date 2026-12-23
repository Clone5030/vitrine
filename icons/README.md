# Alternate icons

Each `NAME.png` here becomes an app icon that Appearance > App icon offers. `scripts/add-icons.sh`
scales it for iPhone and iPad and adds it to Spotify's `Info.plist`; the IPA build (`pipeline.sh`) and the
simulator build (`sim-build.sh`) both run it. `--eevee-icons` adds EeveeSpotify's
([docs/eevee-icons.md](../docs/eevee-icons.md)), which are not kept here.

- Square, 1024 × 1024, no transparency.
- `NAME` is letters, digits, `_` and `-`. An `_` shows as a space in the list.

`Vitrine.png` is colored light seen through ribbed glass, drawn by `source/reeded-light.html` (the idea is
in `source/reeded-light.md`) with seed 7. Open the page to try other seeds and settings, or render one
headless at 1024 × 1024 from the repository's root:

    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --hide-scrollbars \
      --window-size=1024,1024 --virtual-time-budget=60000 --screenshot=icons/Vitrine.png \
      "file://$PWD/icons/source/reeded-light.html?render=1&seed=7"

`Vitrine_Aqua.png`, `Vitrine_Lime.png` and `Vitrine_Gold.png` are `Vitrine.png` with its hues turned by
220, 120 and 40 degrees. `source/hue.py` makes them:

    uv run --with pillow python icons/source/hue.py icons/Vitrine.png icons \
      Vitrine_Aqua=220 Vitrine_Lime=120 Vitrine_Gold=40

`Vitrine_Disco.png` comes from the same page with seed 3. The light is mixed from three colors, and the
page's `palette` address setting replaces them, as hex without `#`. Here they are magenta, cyan and gold:

    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --hide-scrollbars \
      --window-size=1024,1024 --virtual-time-budget=60000 --screenshot=icons/Vitrine_Disco.png \
      "file://$PWD/icons/source/reeded-light.html?render=1&seed=3&palette=ff2bd6,22d3ee,ffd23f"

`source/vitrine-mark.svg` is the mark in one color: the icon's ball sliced by reeded glass, in four
reeds so it reads at 24pt. The tweak
draws the same shape in code (`vitrineMark` in `App/ModSettings.x`).
