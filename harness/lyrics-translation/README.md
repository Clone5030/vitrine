# Lyrics translation check

`./build.sh` checks the parts of lyrics translation that need no network: Musixmatch's community
translations matched onto a song's lines by their folded text, as copies that leave the lines kept
before untouched (`SGMusixmatchTranslatedLines`); each AI provider's request (`SGAITranslationRequest`:
the URL, the key's header, the body, what the plain retry leaves out, a server URL that could carry a
secret refused) and its reply read into one translation per line or a reason to show
(`SGAITranslationsIn`): Gemini's blocked prompt, recitation or safety stop, OpenAI-compatible and
Anthropic refusals and length stops, a line count that does not match, the key, the limit; and saved
translation files with their source and from before sources were kept (`SGSavedTranslationLines`), one
for a local file whose address is too long for a file name, and one that cannot be written, which is
told to whoever saved it and takes no translation off the lines. Against a stand-in for Musixmatch it also checks its
limit: the token is kept, nothing is asked during the pause, the pause grows and ends, a 403 pauses it as a 429 does, and only a refused token is
replaced. It runs on the Mac as a Mac Catalyst binary, with no
simulator and no network.

It does not cover the requests themselves, the lines taking the translations as they are kept
(`Shared/Lyrics/KaraokeSource.x`), or the lyrics view picking them up.
