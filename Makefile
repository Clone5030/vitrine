# The IPA to build from: IPA="path.ipa", else the only one in ipa/ (scripts/find-ipa.sh). The recipes read it from the
# environment, so its name can hold spaces and brackets.
export IPA
FIND_IPA := IPA="$$(./scripts/find-ipa.sh)"

# What goes on the phone is the mod alone. FLEX is the inspector `make trees` reads the screens
# through, so it rides along only when it is asked for: make install FLEX=1. (A make target cannot
# take --flex; make would read that as an option of its own.)
FLEX ?= 0
FLEX_ARG := $(if $(filter 0,$(FLEX)),--no-flex,)

# Pixie, the download manager (docs/pixie.md), is built in only when asked for: make release PIXIE=1.
PIXIE ?= 0
PIXIE_ARG := $(if $(filter 1,$(PIXIE)),--pixie,)

# Clover, the shader effects (docs/clover.md), the same way: make release CLOVER=1. Needs Rust.
CLOVER ?= 0
CLOVER_ARG := $(if $(filter 1,$(CLOVER)),--clover,)
# A shader pack of your own for Clover, in the app from the start: make release CLOVER=1 SHADERS=pack.zip.
SHADERS ?=
SHADERS_ARG := $(if $(SHADERS),--shaders "$(patsubst ~/%,$(HOME)/%,$(SHADERS))",)

# EeveeSpotify's app icons (docs/eevee-icons.md), the same way: make release EEVEE_ICONS=1.
EEVEE_ICONS ?= 0
EEVEE_ICONS_ARG := $(if $(filter 1,$(EEVEE_ICONS)),--eevee-icons,)

# The Safari extension that opens Spotify links in the app (docs/safari-links.md), the same way: make release SAFARI_LINKS=1.
SAFARI_LINKS ?= 0
SAFARI_LINKS_ARG := $(if $(filter 1,$(SAFARI_LINKS)),--safari-links,)

# A local install is renamed and re-iconed so it is told apart from the released app on the home
# screen.
DEV_NAME ?= spoti.dev
DEV_ICON ?= docs/icon.png

.PHONY: build release install quick trees session log flags check check-harnesses
build:    ## FLEX + glass IPA into out/
	$(FIND_IPA) && ./scripts/pipeline.sh "$$IPA" $(PIXIE_ARG) $(CLOVER_ARG) $(SHADERS_ARG) $(EEVEE_ICONS_ARG) $(SAFARI_LINKS_ARG)
release:  ## glass only, no FLEX (PIXIE=1 to build Pixie in, CLOVER=1 for Clover, with SHADERS=pack.zip for a shader pack in it, EEVEE_ICONS=1 for EeveeSpotify's icons, SAFARI_LINKS=1 for Safari links)
	$(FIND_IPA) && ./scripts/pipeline.sh "$$IPA" --no-flex $(PIXIE_ARG) $(CLOVER_ARG) $(SHADERS_ARG) $(EEVEE_ICONS_ARG) $(SAFARI_LINKS_ARG)
install:  ## build, sign with your certificate, push to the phone on USB (FLEX=1 to take FLEX too)
	$(FIND_IPA) && ./scripts/pipeline.sh "$$IPA" --install $(FLEX_ARG) $(PIXIE_ARG) $(CLOVER_ARG) $(SHADERS_ARG) $(EEVEE_ICONS_ARG) $(SAFARI_LINKS_ARG) --name "$(DEV_NAME)" --icon "$(DEV_ICON)" -o out/spoti.dev.ipa
quick:    ## a tweak-only change into the app the last build made: rebuild, sign, install in seconds
	./scripts/quick.sh
check:    ## every check of the sources and the C tests, as a pull request runs them
	./scripts/check.sh
check-harnesses: ## run the harnesses that run on the Mac (needs THEOS); scripts/check-harnesses.sh --apps builds the simulator ones
	./scripts/check-harnesses.sh
trees:    ## record per-screen view trees into trees/ (needs a FLEX build on the phone)
	./scripts/record-trees.py
session:  ## record clean trees screen by screen into trees/clean/, Enter per snapshot, n for the next screen (SCREENS="playlist artist" for some)
	./scripts/record-session.py $(SCREENS)
log:     ## stream the tweak's log lines from the phone
	./scripts/dump-log.sh
flags:    ## regenerate tweak/Sources/Shared/Flags/SGFlagList.m, Spotify's remote-config flags, from the IPA
	$(FIND_IPA) && ./scripts/extract-flags.py "$$IPA"
