# SponsorBlock submitting and voting

`bash build.sh` checks the private id rules, the drafts, both requests and the refusals against `mock.py`,
a local stand-in for SponsorBlockServer; the Keychain is `keychain-stub.m` there. `bash build-sim.sh` builds a
simulator app that drives the segment editor itself (marking during an ad, leaving while it sends, the kinds of
segment, the id in the real Keychain); its header says how to run it. `bash build-saved.sh` checks the segments kept on disk, with the mock reachable, stopped
and without the episode. Never point any of this at a real server: its database is public
and shared.

In Spotify on a simulator: run `python3 mock.py 8123 --episode <episode id>`, set the app's
`spotifyglass.sponsorblock.serverURL` to `http://127.0.0.1:8123` (plain http is taken for this device only),
and switch Submit and vote on. Check `GET /_last` for what was sent.
