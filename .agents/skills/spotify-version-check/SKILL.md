---
name: spotify-version-check
description: >
  Check Vitrine against a new Spotify version: sweep every class, selector and ivar the tweak hooks or calls
  against the new build's class dump, and read a Spotify method's body from the binary when a selector is gone.
  Use when Vitrine moves to or adds a Spotify version, when a feature works on one version and not another, when
  9.1.x code is to be removed, or when a selector or class the tweak needs has disappeared.
---

# Checking a new Spotify version

`AGENTS.md` lists the versions Vitrine is made for, supports and likely works on. Spotify renames and removes classes and
selectors between versions, and each kind of break shows differently:

- A missing class that the tweak hooks: the log says `class … not found, its hooks are inactive` at launch, for the classes
  given to `SGRequireClasses`.
- A missing selector that the tweak calls: the call sits behind `respondsToSelector:`, so it does nothing and logs nothing.
- A new class, module name or default beside the old one: nothing is missing, so no sweep finds it. Only a look at the
  screens does.

So sweep the hooks, sweep the calls, then run the app.

You need your own decrypted IPAs of both versions, as Spotify made them. Never open an upstream build or an IPA that
another mod changed: the clean-room rule (`clean-room-describer`) holds here too.

## The dumps

Unpack each version outside the repo and dump its Objective-C metadata (seconds; needs Xcode):

    repo=$PWD; work=$(mktemp -d); cd "$work"
    dump() {    # dump <ipa> <version>
      unzip -oq "$1" 'Payload/Spotify.app/Spotify' 'Payload/Spotify.app/Frameworks/SpotifyShared.framework/SpotifyShared' -d "$2"
      find "$2" -type f -exec xcrun dyld_info -objc {} \; > "$2.txt"
      grep -oE '[-+]\[[^]]+\]' "$2.txt" | sed -E 's/.* (.*)\]/\1/' | sort -u > "$2.selectors"
    }
    dump <old.ipa> <old>; dump <new.ipa> <new>

`<version>.txt` has a line `<address>  -[Class selector]` for each method and an `@interface` line for each class. Keep the
dumps out of the repo, or in `notes/`, which git ignores.

## The sweep

1. What the tweak hooks and looks up by name:

       python3 "$repo/.agents/skills/spotify-version-check/scripts/hook-sweep.py" <old>.txt <new>.txt

   The first two lists are what the new version lost. Go through every entry: the code has another path for it, or the
   feature is broken. The lists of names in neither version hold inherited methods and code for other versions.

2. What the tweak calls. This prints each selector named in the source that no class of the new version has any more:

       grep -rhoE '(@selector\(|NSSelectorFromString\(@")[A-Za-z_][A-Za-z0-9_:]*' "$repo/tweak/Sources" | sed -E 's/.*[("]//' | sort -u > called
       comm -23 <old>.selectors <new>.selectors | comm -12 - called

   It misses a selector that the class lost and another class still has. For a feature you doubt, find the class in the code
   and count the method in the new dump. 0 where the old version has 1 is a silent break:

       grep -c '\[SPTLinkDispatcherImplementation navigateToURI:options:reason:completionHandler:resultHandler:\]' <new>.txt

3. Swift ivars are not in the dump. List what the tweak reads, and look for each in the class's `ivars` in the output of
   `otool -arch arm64 -ov <new>/Payload/Spotify.app/Spotify` (about 180 MB, so write it to a file):

       grep -rhoE 'class_getInstanceVariable\([^,]+, "[^"]+"\)' "$repo/tweak/Sources" | sort -u

4. Run the new version in the Simulator and on a phone (`phone-check`). Open Home, Search, Library, a playlist, an album, an
   artist, the player, its menu and the queue, in both looks, with the old version beside it.

Two traps when a hook exists and still does nothing:

- The dump lists an Objective-C `-init` for a Swift class, but Swift code makes the object without calling it, so a hook
  there never fires. Hook a method that is sent as a message, such as a service's `load`.
- A selector that still exists can be off the path. Compare the class's selectors in the two dumps, and read the body of
  each new, longer variant (below).

## Reading a method in the binary

When a selector is gone, read what the old version's method did. It is often a thin wrapper around one the new
version still has. Take its address from the old dump, and the next higher address in the dump as the end:

    grep 'SPTLinkDispatcherImplementation navigateToURI' <old>.txt
    python3 "$repo/.agents/skills/spotify-version-check/scripts/dis.py" <old>/Payload/Spotify.app/Spotify <start> <end>

`dis.py` names the selector of each `objc_msgSend` stub. `x0` is self, `x1` the selector, and `x2` onward the arguments in
order.

The worked example is Spotify 9.1.78's link dispatcher, behind `Shared/Navigation/Links.x`:

    navigateToURI:options:interactionID:
      -> navigateToURI:sourceApplication:nil options: interactionID: completionHandler:nil resultHandler:nil
         -> reason = [[SPTUBINavigationReason alloc] initWithSourceApplication:nil interactionID:]
         -> navigateToURI:options:reason:completionHandler:resultHandler:

Only the last one is left in 9.1.90, and a nil reason crashes there (`swift_getEnumCaseMultiPayload`): a Swift argument is
not optional just because the selector takes an object. Build the argument the old wrapper built.

## After the sweep

- A fix for a new Spotify version leaves the code path of every version Vitrine has code for unchanged where that
  path exists: the supported, the likely-works and the unsupported 9.1.x versions `AGENTS.md` lists.
  `SGSpotifyUses92Architecture()` (`Core/SGSpotifyBuild.h`) is the gate for code that differs on 9.2.0 and later.
- A version joins one of the two lists in `App/Onboarding/Onboarding.h`. The same versions are named in `AGENTS.md`,
  `README.md`, `docs/tweaks.md` and `.github/ISSUE_TEMPLATE/bug_report.yml`.
- Say which versions were run, on what, and which were not.

## History: what earlier versions broke

Found on 9.2.10; some may date from an earlier 9.2.x. A sweep finds only the last row:

| Feature | Cause | How it showed |
|---|---|---|
| Home's tint and header | A second class for Home's page, `HomeIAEvoLoadableResourceViewController`, beside the one that was hooked | They did not follow the page |
| Hide Song DNA, Hide credits | The cards' modules were renamed (`SongDNAElements_NPVCardElementKit`, `CreatorElements_CreditsElementAPI`), and the tweak knows them by a part of the class name | The cards stayed |
| Library header | Spotify can add a Download Center button | Search lay on top of it |
| Row of pinned covers | Spotify's Pins section starts off and makes the pins from another card | The row never showed |
| Tab bar page on an iPhone Duo | UIKit's own tab bar in place of Spotify's | Nothing on the page had an effect |
| A flag of the queue | Renamed from `…is_play_next_context_menu_enabled` to `…is_play_next_in_context_menus_enabled` | Its row left the settings |
| Queue of Spotify's DJ (`Shared/Player/DJQueue.x`) | `QueuedTracksObserver` and `onSwipePanGestureWithGesture:` gone | The hook sweep caught it. The effect was not tested |

9.2.4:

| Feature | Cause | How it showed |
|---|---|---|
| Player gestures, blocked-artist skip | `SPTNowPlayingPlaybackControllerImplementation` gone (the controller is Swift only) | Nothing happened: the calls sat behind a nil controller. They go to `SGPlayer()` now |
| Redesigned playlist | The list class is `FTPPlaylistCollectionView`, was `FTPTouchCancellingCollectionView` | The hook sweep caught it |
| Redesigned player on a Free account | Every Free account gets the Reinvented Free player, and no flag turns it off | Spotify's Free player drew over the redesign. `Redesigned/Player/PlayerFree.x` skips the `load` that registers it |
| Seeks | `seekToIngested:options:` goes straight to the longest `seekTo:…` and passes the older ones by | Hooks on the older ones miss those seeks |

9.1.88:

| Feature | Cause | How it showed |
|---|---|---|
| Player morph from the now playing bar | `SPTBarOverlayPresentationTransition` gone; the player opens through `CompactOverlayTransition` | No morph; the hook sweep caught it |
| Tabs of the mod's own | `navigateToURI:options:interactionID:` gone | A tap did nothing. The selector is called, not hooked, so the hook sweep missed it |

Not every such report is a break: Karaoke was reported broken on 9.2.4 and ran there. A likely cause was an install without
its voice model. Run the feature on the new version before you read the binary.
