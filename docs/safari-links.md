# Safari links

A re-signed Spotify loses the right to open open.spotify.com links, which belongs to Spotify's own signature. A tap on
one in Safari then opens the web page. This optional extra is a Safari extension inside the app that hands the link over.

**With GitHub Actions.** Tick **Open Spotify links from Safari in the app** before you press **Run workflow**.

**On a Mac.**

    make release SAFARI_LINKS=1       # works with PIXIE=1, CLOVER=1 and EEVEE_ICONS=1 too

`scripts/pipeline.sh <ipa> --safari-links` does the same. A build without it has neither the extension, nor its URL scheme,
nor its settings row.

## Signing

The extension needs no entitlement and no App Group, but it is one more app extension. Most signing tools use an App ID for
each, and a free Apple ID can register 10 in 7 days. Without the extra, Vitrine takes 6 on Spotify 9.1.90 and 7 on 9.2.10
(the app, Spotify's own extensions and the Live Activity), and SideStore or AltStore take some for themselves. That is
why the extra is off unless asked for. When the tool says that no App IDs are left, build without it. When the tool offers
to remove app extensions, keep them, or the extension is gone; the **Safari links** row in Mod Settings is then gone too.

## Turning it on

1. In the Settings app, open Safari (under Apps on iOS 18 and later), then Extensions, then Vitrine.
2. Turn on Allow Extension.
3. Under Permissions, set open.spotify.com to Allow.

Mod Settings > Outside Spotify > Safari links says the same. From iOS 26.2 it also shows whether the extension is on, and
its Open Settings goes there. If Vitrine is not in Safari's list after an install, restart the phone.

## What it does

`extension/SafariLinks/web/open.js` runs on open.spotify.com only, when a link was followed there. It reads the page's
address, and for a song, album, playlist, artist, episode, show or profile it opens
`vitrine://open.spotify.com/<kind>/<id>`. It does not read the page and it sends nothing anywhere. `Shared/Navigation/Links.x`
turns the address into the `spotify:` one the app opens.

- An invitation to edit a playlist, a part of an artist's page and every other kind of page stay on the web.
- Short links (spotify.link, spotify.app.link) and addresses with a language (`intl-de`) end on open.spotify.com by
  themselves, so the extension needs no right to those sites.
- Safari asks before it opens another app, and no extension can change that. Cancel leaves the web page. Reload and Back
  do not ask again.
- `vitrine:` is a scheme of the mod's own, because the App Store Spotify has `spotify:` too. When two apps share a
  scheme, [Apple does not say which one opens](https://developer.apple.com/documentation/xcode/defining-a-custom-url-scheme-for-your-app).

It works in Safari only. Other apps that show pages in a view of their own do not run Safari's extensions.

## Why an extension

| Way | Why not |
|---|---|
| Spotify's own link right (associated domains) | Spotify's site names Spotify's team, so no other signature can have it |
| Share or Action extension | Two more taps on each link, one more App ID all the same, and iOS gives such an extension no supported way to open its app |
| Shortcut in the share sheet | No App ID, but the user has to build it and pick it for each link |
| A redirect rule in the extension (declarativeNetRequest) | Needs the same permission, and cannot tell a followed link from Reload or Back |

## Testing

`harness/safari-links/build.sh` checks which addresses are handed over and what the app makes of them.
In a simulator slimmed with simslim, On or Off and Open Settings do not answer until `com.apple.WebBookmarks.webbookmarksd`
runs again; the links themselves work without it.
