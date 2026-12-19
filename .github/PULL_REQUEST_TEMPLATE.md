## What changed and why

<!-- One or two sentences. Link the issue it fixes, if any. -->

**Commit type:** <!-- feat, fix or perf bump version.txt and fill CHANGELOG.md; chore, refactor and docs stay out (the Releases bullet in AGENTS.md) -->

**Look:** <!-- Native, Redesigned, both, or neither when it changes no screen (AGENTS.md, Two looks) -->

## Checked

- [ ] The checks pass (a build runs all three first; if you did not build, run them by hand):
      `sh scripts/check-layers.sh tweak/Sources`, `sh scripts/check-traps.sh tweak/Sources`,
      `python3 scripts/check-languages.py tweak/Sources`
- [ ] Built (`make quick`, `make install` or `env -u MAKELEVEL gmake -C tweak clean package`)
- [ ] Ran it on a device / the simulator: Spotify version ___, iOS version ___
