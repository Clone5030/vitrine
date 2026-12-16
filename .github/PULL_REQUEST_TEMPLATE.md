## What changed and why

<!-- One or two sentences. Link the issue it fixes, if any. -->

**Commit type:** <!-- feat, fix or perf bump version.txt and fill CHANGELOG.md; chore, refactor and docs stay out (AGENTS.md, Releases) -->

**Look:** <!-- Native, Redesigned, both, or neither when it changes no screen (AGENTS.md, Two looks) -->

## Checked

- [ ] `scripts/check-layers.sh tweak/Sources` (imports between layers, `%ctor` gates)
- [ ] `scripts/check-languages.py tweak/Sources` (the translation tables)
- [ ] Built (`make quick`, `make install` or `env -u MAKELEVEL gmake -C tweak clean package`)
- [ ] Ran it on a device / the simulator: Spotify version ___, iOS version ___
