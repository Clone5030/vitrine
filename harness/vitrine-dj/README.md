# Vitrine DJ

Vitrine is a mod for the Spotify iOS app. Spotify has a DJ that picks songs and talks between them, but its server
refuses it to Free accounts. Vitrine DJ is a replacement that runs on the phone. It is switched on in Vitrine settings › DJ, and
then plays instead of Spotify's DJ, on Premium accounts too. It picks songs in short sets, from the account's playlists, Spotify's
charts and radios (a radio is an endless list that Spotify makes from one song or artist), and shows them in the screen Spotify made for its DJ. With the setting "DJ voice" on, it says a sentence before each set: what the set
is, then its first song. The listener starts the DJ from a row in Your
Library, and can type a request such as "music for work" or "songs like Radiohead". Requests are looked up in Spotify's search; where
the iPhone has it, Apple's language model reads them first. With the setting "Song match" on, the DJ also uses a downloaded file, the match file,
to pick songs that go together.
[docs/tweaks.md](../../docs/tweaks.md#vitrine-dj) describes the feature; the code is in `tweak/Sources/Shared/VitrineDJ/`.

The program in this directory checks, on the Mac and without Spotify:

- which songs are picked for a set, and from which song or artist the DJ takes a radio (`SGDJSets.m`)
- that a mix, such as the one of a decade, plays only when enough of its songs are by artists the listener knows, and what plays when none does (`SGDJSets.m`)
- that a set goes in the queue before the songs the listener had queued when the DJ started (`SGDJSets.m`)
- that no song the listener queued is lost or comes back twice (`SGDJKeeper.m`, checked by `queue.m`; see below)
- what a request is taken to mean, and what plays next when the listener skips two songs in a row, which the DJ takes
  as a wrong guess (`SGDJRequest.m`)
- which lines the DJ says of a set, that they are true of it and never say "Mix", and how titles and names go into them (`SGDJLines.m`)
- whether the DJ says its sentence over the first bars of a song or before the song starts, and that the music, which is turned down or silent under the voice, always gets its sound back (`SGDJTalk.m`, checked by `talk.m`; see below)
- the reason shown for a set, that no line comes twice within 10 sets, "More like this" and "Less like this", and when "Not me tonight" ends, also after a relaunch and in another time zone (`SGDJMemory.m`, checked by `memory.m`)
- what the DJ writes down and learns: that a file cut short or too long is read, what a skip says by its time, that the skips of a search lower nothing, that few songs decide little, that what the listener says goes first,
  that a refused song says more than a skip and less than leaving its artist out, is not picked again, still plays when asked for by name, and leaves nothing behind when it is taken back; and that two accounts on one phone share nothing of it (`SGDJNotebook.m`, `SGDJTaste.m`, `SGDJLearning.m`, checked by `learn.m`); and which of Spotify's calls are a like, a hidden song or a playlist's change (`SGDJMessages.m`)
- that the loudness given to Spotify's DJ circle is that of the voice at the moment it is heard, and 0 between words (`VoiceLevels.m`, checked by `talk.m`)
- when the player shows the DJ in place of a song that is silent under its words (`SGDJShow.m`, checked by `talk.m`)
- that three quick skips start a search, what ends it, and that a set can take the place of the songs to come without losing the listener's own (`talk.m`, `queue.m`)
- how many songs a set gets, by their lengths
- when the DJ makes its next set, when that plays, and when its introduction is said or left out (`SGDJShow.m`, checked by `talk.m`; see below)
- which songs of a list go together best, by a match file, and that a damaged file does no harm (`SGDJMatch.m`, checked by `match.m` with a small file it makes)
- that Vitrine recognises the two requests to Spotify's server with which the app starts its DJ and lists Your Library, and answers
  them itself (`SGDJMessages.m`)

Spotify's own playback and how the voice sounds are not checked; they need Spotify. With Xcode installed, run from this directory:

    ./build.sh && ./build/vitrine-dj

It prints each check, and at the end `all passed` or how many failed. Two more commands show what the code makes of requests:

- `./build/vitrine-dj words <file>` reads a text file with one request a line and prints the words that Spotify's search is
  asked for. For `play some Drake` these are `Drake` and `drake mix`; the search ignores capitals.
- `./build/vitrine-dj heard requests.json` prints what each request in the file is taken to mean: `play some Drake`
  gives `artist Drake`. Another file in the same form works too, see [requests.json](#requestsjson).

## queue.m

When the DJ starts, the listener may have songs queued. They wait behind the DJ's songs, and are lost when Spotify is closed or, in Spotify 9.1.90, when the
listener starts something else, such as an album. `SGDJKeeper.m` stores those songs, and the ones the listener queues while the DJ plays. It puts them back once
something else plays, or when Spotify was closed and opened during the DJ's session. It also takes the DJ's own songs out of the queue when something else plays.
`queue.m` runs that file against a stand-in for Spotify's player, on a made-up clock, so that waits of many seconds take no time.

The stand-in copies what was seen in Spotify 9.1.90 (2026-12-22) and 9.2.10 (2026-12-23), which
[docs/tweaks.md](../../docs/tweaks.md#playing-and-the-listeners-queue) describes. It can refuse a command, carry it out late, carry it out and
never answer, or lose it. For a moment after something else starts, it reports three songs of the queue at most. When an album plays after the DJ, it drops the listener's
songs that waited behind the DJ's, as 9.1.90 does, or keeps them as songs of the album, as 9.2.10 does; half of the random runs have each. When it is closed during a session, it keeps the songs queued
since the DJ started, as 9.1.90 does, or drops them too, since not every version was tried. Spotify may do more than was seen, so a change to
`SGDJKeeper.m` also needs a try in Spotify.

`./build/vitrine-dj` first runs cases written by hand, each a short story such as "the DJ starts, Spotify is closed, an album plays". Then it makes
16,000 random runs, 4,000 in each of four groups: one or two devices, with a Spotify that keeps the songs queued by hand when it is closed or one that drops them (`closing drops all that waits`). Two devices
stand for two phones with Vitrine DJ on one account. They share Spotify's queue, and each stores the listener's songs for itself.

A run has 25 steps. In a step the listener starts the DJ, skips, plays an album, taps a song in the queue, or queues, moves or removes a song; or the stand-in
refuses or loses a command; or Spotify is closed, suspended (it hears of no change to the queue) or woken. At the end an album plays, and the program
compares the songs the listener queued with those that played or are in the queue. It should print these lines (2026-12-23), where `ok` is what counts and the numbers are known limits:

    ok    4000 sessions at random (one device, closing keeps what was queued by hand; in 265 a removed song came back, in 0 a song came twice, in 243 one of several copies was lost)
    ok    4000 sessions at random (one device, closing drops all that waits; in 298 a removed song came back, in 0 a song came twice, in 335 one of several copies was lost)
    ok    4000 sessions at random (two devices, closing keeps what was queued by hand; in 325 a removed song came back, in 25 a song came twice, in 294 one of several copies was lost)
    ok    4000 sessions at random (two devices, closing drops all that waits; in 315 a removed song came back, in 27 a song came twice, in 365 one of several copies was lost)

- **`FAIL` instead of `ok`** means that in some run a song of the listener's was lost, a song of the DJ's was left in the queue, or a song was still stored at the end. The line then has the number of runs for each of these, for example `0 lost, 0 twice, 0 with the DJ's, 3 saved` (`with the DJ's`: a song of the DJ's was left; `saved`: a song was still stored), and the first of them are listed, see [When a random run fails](#when-a-random-run-fails). With one device it also means that a song
  came twice. A case written by hand that fails prints what it got and what it should have got.
  The program makes the same runs every time, so a failure comes from a change to the code.
- **The three numbers at the end of a line** count known limits, which do not fail. A change to `SGDJKeeper.m` should not raise them. A removed song comes back mostly when it was
  removed while Spotify was suspended, so that `SGDJKeeper.m` did not hear of it. With two devices a song can come twice, because both put it back at the same time.
  A song that was queued more than once can lose some of its copies.
- **Two losses are left out of the count,** because the code cannot prevent them. A song is lost when it was queued while Spotify was suspended, or
  before Spotify had reported the whole queue, and Spotify then drops it on closing. And when a song was queued several times and all copies but one were lost, it is gone once the listener removes that one.

[docs/tweaks.md](../../docs/tweaks.md#playing-and-the-listeners-queue) has all known limits.

### When a random run fails

For the first few runs that fail, the program prints a line such as this:

    seed 29177: -w after 1 1 0 6 13 9 10 3 12 12 8 11 5 11 4 12 7 12 9 0 1 6 2 5 5

The `seed` is the run's number. The songs have letters for names: `-w` means that song w was lost, `+w` that it came twice. The numbers are the steps, and the function
`random_` in `queue.m` shows what each does. To run one seed alone, change the first loop in `random_` to
`for (int seed = 29177; seed < 29178; seed++)`, build again, and change it back afterwards. It then runs once in each group.

For a longer test, change 4000 to 40000 in the last lines of `queue.m`. All of those 160,000 runs pass (2026-12-23). They take about 10 minutes.

## talk.m

Before a set, the DJ says a sentence. When the singing starts after the sentence is over, it is said over the first bars of the song, with the music turned down. Else
it is said before the song: the song plays without sound under the sentence, and then goes back to its start. When the start of the singing is not known, only a
sentence shorter than 5 s is said over the song.

`talk.m` runs both ways against a stand-in for Spotify's player and sound output, on a made-up clock. It uses `SGDJTalk.m`, and the code that mixes the voice into the music, which
`build.sh` copies out of `tweak/Sources/Shared/Player/SpeedPitch.x`. In the stand-in, the song and the voice are two constant levels, so a check can tell from the output which of them is heard.

After each case the music must have its sound again. The cases are:

- the listener pauses, skips, or jumps to another place in the song
- the song loads slowly, or stops for a moment
- the song plays on another device
- the mod asks Spotify to go back to the start of the song, and Spotify does not do it
- Spotify reports the song before once more, after the new song has begun. That report must not end the sentence.

After that, `talk.m` runs whole sessions with `SGDJShow.m`: the listener starts the DJ, asks for another set, skips slowly and fast, and plays an album. Songs, introductions and the queue take some seconds to come, or never come. The checks compare what was heard, for example `album voice s1a`: the album, the voice, then the first song of set 1. They also cover what is said first: a greeting, that something else comes after skips, or that a request is looked up. The last ones go back to an earlier set and count how many sets are introduced under each choice of "DJ talks".

Each check prints `ok` or `FAIL` and what it is about. All cases run twice. iOS takes sound in short pieces, and Spotify can label a piece as silence.
In one of the two runs the stand-in sets that label on silent pieces, in the other it does not, and the voice has to be heard in both.

## song_match.py

Makes the match files, from which the DJ tells how well songs go together. There are two, and the listener picks one to download: 500,000 songs or 1 million.
You need this script only to make new ones. The numbers in them come from Track2Vec, a model of which songs people put in the same playlists, which the
[Embeat](https://huggingface.co/GD-Studio/embeat-track2vec) project published under the MIT license. The comment at the top of the script says how to run it. The app refuses a new file until its SHA-256 is in `SGDJMatches.m`. [Song match](../../docs/tweaks.md#song-match) in docs/tweaks.md says how the DJ uses the files and where they go.

## requests.json

The requests for the check of what a request is taken to mean. Each has the meaning it should get and what Spotify's search answered to it on 2026-12-22. The Spotify ids
in it are made up, but keep the beginning Spotify gives them: `37i9dQZF1` for its own playlists, with an `E` after it for those it
makes for one listener. An entry, shortened:

    {"ask": "play some Drake", "want": "artist Drake",
     "found": [{"uri": "spotify:artist:20", "name": "Drake"},
               {"uri": "spotify:playlist:21", "name": "BEST OF DRAKE", "count": 107}],
     "mixes": [{"uri": "spotify:playlist:37i9dQZF1EI30", "name": "Drake Mix", "made": true, "count": 50}]}

- `ask` is what the listener types.
- `want` is the meaning it should get, one of these:
  - `artist`, `song` or `album` and its name, `like` and the name of what the songs should resemble, or `without` and what to leave out
  - `playlists` and a regular expression, which has to match the name or a tag of each picked playlist (`tags`, below).
    The DJ picks up to three, and at most one of those made for one listener
  - `kind 1` for songs the listener knows, `kind 2` for new ones, `kind 4` for popular ones. The numbers are those of `SGDJKind` in
    `SGDJSets.h`; no request asks for the other kinds
  - `anything` for a request that leaves the choice to the DJ, and `nothing` for one that nothing fits
- `found` is what the search answered to the request's words (`Drake`), and `mixes` what it answered to them with "mix" after them (`drake mix`), which finds
  playlists Spotify makes for the listener. In a result, `count` is a
  playlist's number of songs, `made` marks a playlist that Spotify made, for one listener or for all, `tags` says what one of Spotify's playlists
  is about, and `artist` and `artists` are those of a song or an album.
- Some entries also hold what Apple's language model read in the request, recorded on a Mac, since this program does not run
  the model: `names` are the artists and songs it named, and `searched` are the searches it suggested, each with its
  answers. `artists` holds the search's answers for `names`. For "Afternoon energy boost with ROSÉ", for example, `names` is
  `["ROSÉ"]`, `searched` starts with the search "Afternoon Boost", and `artists` has what the search gave for "ROSÉ".

To add a request, copy an entry whose `want` starts with the word you need and change it. Write a few results by hand: the one that should be picked, and some that should not. The program reads
the file when it runs, so it need not be built again.
