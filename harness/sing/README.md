# Sing harness

Three parts: the separator and the engine on the Mac, Sing end to end in the simulator, and the mic button.

## The separator and the engine on the Mac (`main.m`)

Karaoke, called Sing in the code, turns a song's vocals down as it plays. A Core ML model finds them in windows of two
seconds, a new window every 1.75 s, a few seconds ahead of what is heard.

Sing's loader, separator and engine (`tweak/Sources/Shared/Sing/SGSingLoader.m`, `SGSingSeparator.m`,
`SGSingEngine.m`) as the tweak compiles them, their log lines printed through `shim/Core/SGLog.h`, on the Mac, over the voice model as the app downloads it (the `separator-ane.mlmodelc` folder of
five files from https://huggingface.co/My-Name-Is-Jeff/vitrine-sing, the 6-bit Neural Engine export, MIT), which is both
the CPU copy and the Neural Engine copy. Each check prints a line:

- the STFT: a cosine's peak bin at torch.stft's size (the amplitude times the Hann window's sum over two), noise
  through the STFT and back unchanged, its edges included;
- the loader: a load past a deadline of 0.2 s abandoned and Sing Failed, Failed kept until the mic goes off and on,
  then a fresh load beside the abandoned one with a second want joining it, the CPU copy loaded and warmed with a
  window of silence, the abandoned load let go when it comes back (the separator stays the fresh one's), the Neural
  Engine copy of the same model loaded beside it (none with `cpu`), the copies kept over a quick off and on and dropped
  after the time kept, a load purged on its way let go, and another model wanted (as the update replaces the old one)
  dropping the first's copies and loading; then a window on the Neural Engine copy, one it fails done
  again on the CPU's and the failed copy not tried again, the Neural Engine copy dropped when none is asked for, and
  one past its deadline timing out with Sing Ready on the CPU's (`ane` only);
- the model: its input and output shapes, the plan Core ML makes for the copy that runs the windows (how many
  operations go to the CPU, the GPU and the Neural Engine), the time a two second window takes, a voice mixed over
  synthetic chords taken apart (the vocals found scored against the voice, beside the mix's own score), and with
  `ane` the Neural Engine copy against the CPU copy on the same window;
- the engine: the mix pulled through `SGSingEngineRender` in buffers of 1024 on a thread that keeps real time,
  with Sing on from the start: the mix plays dry while the lead fills, then exactly the mix less the vocals the
  offline pass finds, the lead kept after Sing is switched off and the mix playing on where it was, nothing skipped, the
  top of the slider playing the vocals alone, a flush dropping the lead, and no allocation on the render thread
  (`malloc_logger`);
- the lead, without the model: the lead reported is the frames pulled and not played, to the frame; held (the heat,
  resting), given up or switched off, it is kept and played on as it is, every frame in order and none built; a flush
  (a pause, a seek) drops it at once and the next frame pulled plays next; it is built again when it separates; and
  the lead to take off a position Spotify counted at a moment is the lead held then, less what was dropped since;
- the lead's cap, without the model (Sing.x caps it at 0 while a seek or a skip is on its way, and at the time left on
  the queue's last track): capped at 0, the lead held drains in twice its length with the mixer pulled at half speed,
  then the mixer is pulled as it plays; 12 s capped while separating spends none of the 8 s budget; lifted, the lead
  is built again; switched off with a cap of 1 s, the lead kept drains to it; every frame plays in order throughout;
- 48 kHz, without the model (the rate Spotify 9.2.4 and later hand Sing on an iPhone, as read from 9.2.6's code; 44.1 kHz before): the lead is reported in 48000 frames a second,
  a 1 s cap holds 48000 frames, and each window, converted to 44.1 kHz for the model and its vocals back to 48, lines
  up with the song: the mix is a 440 Hz tone, the separator hands every window back whole as vocals and the vocals
  level is 0, so what plays must be the tone less itself, at least 50 dB down (a conversion a few hundred frames out
  of line leaves the tone about 6 dB down, and fails);
- reading ahead of a slow decoder, without the model (the mock mixer marks what is past the decoded sound silent and
  does not move on there, as Spotify's does): decoded at 1.5 times what plays, the lead is the frames the decoder
  handed over and not played, to the frame, none of the silence taken in; reading ahead stops at the decoder and tries
  again at the next render, so the lead still fills; a 2 s stall of the decoder plays through on the lead, which is
  read again after it; what plays is the song with no gap, every frame in order; nothing is allocated on the render
  thread;
- a track reached as the last one ends, without the model: Spotify reports it 0.1 s after its first frame is handed
  over, with the last one's end still held; its position as Sing.x's -position takes it (Spotify's own run on from the
  report, less the lead held then, never below 0) starts where its first frame plays and reads 2 s two seconds on,
  where the lead taken off before running on, as it was, started it at the report, the lead early;
- the stage in the engine, without the model, at 44.1 and 48 kHz: off, on with every part home, and with the model
  stopped, the song plays exactly, to the bit; the voice 90 degrees right is 7.75 dB louder in the right ear at the same
  power and 31 frames later in the left (the 28.7 frames around a head and the low-pass's own lag), 90 degrees left
  mirrors it, and back ahead it is exact again; each part of four tones leans to its own side; no turn clicks; and
  nothing is allocated on the render thread;
- the Neural Engine copy loading, without the model (copies of the model that take a set time a window and hand back
  silence): a Neural Engine copy keeping up, dropped at 6 s, another loading until 24 s (a first compile) and the
  CPU's taking 2.2 s a window meanwhile; with the budget held (as Sing.x holds it while the loader reads Loading) the
  vocals go out and none of the 8 s is spent, the copy in brings them back, and a load that fails instead starts the
  budget then, full, so the engine gives up 8 s on;
- what Sing.x drops a Neural Engine copy on, without the model: a copy slowed to 2.2 s a window until the engine
  gives up reads unfailed (falling behind is the budget's, and the copy keeps its place); one that fails a window has
  the window done on the CPU's, and it still reads failed after the next window ran on the CPU's; a fresh copy put
  in its place reads unfailed;
- the instruments' levels, without a model, at 44.1 and 48 kHz: the song is four tones, and a separator written for the
  check hands three of them back as the vocals, the drums and the bass; the fourth is the rest of the song. With every
  level at 100% the song plays unchanged; each level, the vocals' too, moves its own tone alone; with a separator
  that hands back the vocals alone, the drums' and the bass's levels do nothing; the loudness the Karaoke page draws for
  everything but the vocals follows the levels; each part's loudness for the Stage page's lights (SGSingEngineReadParts) is
  unknown before a window is in, then its own tone's, and follows its level; and nothing is allocated on the render thread;
- how soon the vocals go after a seek, without a model, for models of 0.28, 0.33, 0.7 and 1.2 s a window and for a
  decoder at 1.5x: within each one's limit, and not back in after;
- the worker's sleep, without a model: while it separates, the process switches threads fewer than 60 times a second more
  than with the engine off (it slept 10 ms at a time until 2026-12-24, 88 to 97 times a second more);
- a model that fails every window, without a model: it is tried again after a second more of the song, and not while nothing
  renders (Spotify paused);
- an engine with no memory for one of its buffers, each in turn: none is made, and nothing crashes;
- the loads, without a model: with the first hanging, the model wanted last waits for it, those wanted between never begin,
  and the last begins once the hung one is past its deadline and Spotify is in front;
- a silence of 8 s in a song, without a model: its windows pass without the separator, it plays as silence, it is kept with
  the song, and the song then plays without the separator;
- a break (SGSingEngineSetBreak), without a model: the windows inside it pass without the model, the song whole, none
  around it does, and a flush ends it;
- the front the stage is held off as the head turns (SGStageHeadAngle, shared with the Stage page's drawing), fed at
  25 Hz: a head turned 60 degrees left has the stage 60 degrees right, and 20 s on 22 (the front's 1/e); yaw wrapping
  across 180 degrees moves it by the 1 degree it turned; a gap of 2 s starts it ahead again.

`build/stage` (stage.m) checks the stage's own sound, SGSingStage.m, at both rates: nothing to do with every part home and
exact again once they are back; a moved part's power, its near ear, its distance and the bass's mono sum; no click with
the parts thrown about and the venues switched while it plays; parts stacked on one spot never past full scale; each
venue's level and how long it rings; the time a render takes; and nothing allocated. `build/stage listen <dir>` writes short
examples of all of it, made from sounds of its own, as WAV files.

`THEOS=$HOME/theos ./settings.sh` runs Sing.x itself on the Mac, as a Mac Catalyst program with no window, no sound
and no model: what a user of Spatial voice finds once the stage has taken it over, when the engine is wanted, and when
nothing on the stage changes the song (settings.m). Then the Stage page's drawing and the head with the engine running
on a stand-in for the voice model (page.m): the page open keeps the parts told apart; a pause, a closed page and a
locked phone stop the lights' timer and the drawing's listener; and Head tracking alone runs the model only while a
head is heard. Both check when the player's ⋯ menu has Karaoke: with a voice model, for a song, not for an episode or an
ad. It takes about half a minute.

The voice is macOS's own speech, `say -o speech.aiff "..."` (any file ExtAudioFile reads will do), repeated a
second apart over 30 seconds.

    ./build.sh && build/sing <separator-ane.mlmodelc> <voice> <out dir> [ane|cpu]   (both copies, the default, or the CPU's alone)
    ./build.sh thread && build/sing-thread <separator-ane.mlmodelc> <voice> <out dir> ane     (ThreadSanitizer)
    ./build.sh && build/sing spatial                                        (the lead, its cap, 48 kHz, the stage and falling behind)

    ./check.sh                                                              (the same without a model, side by side: a minute)
    ./build.sh && build/sing start                                          (one of them: `build/sing names` lists them)
    ./build.sh && build/sing cost                                           (model runs, thread switches and CPU, against the engine off)
    ./build.sh && build/sing skipped <separator-stems.mlmodelc>             (a Neural Engine copy with no memory for it at first)
    ./build.sh && build/sing memory <model> <another> ...                   (what changing the model leaves in memory)
    ./build.sh && build/sing stems <separator-stems.mlmodelc> <song> <out dir> [ane|cpu]   (a song split into vocals.wav, drums.wav and bass.wav)
    ./build.sh && build/sing both <separator-ane.mlmodelc> <separator-stems.mlmodelc> <folder of stems> [ane|cpu]   (Combined scored beside Instruments)
    ./build.sh && build/sing page <the same>   (Instruments in as the Karaoke page opens)

`uv run harness/sing/export_stems.py <out dir>` downloads the checkpoint and writes the `separator-stems.mlmodelc` that
`stems` takes. It also plays the song through the engine and compares the loudness the Stage page's lights read, a tenth of
a second at a time, with that of the stems it wrote: within 10%, and at least twice as far off three tenths late or against
another part's stem. On two pieces of songs, each looped to 24 s, it was within 3% (2026-12-22). The song has to be longer than about 10 s.

The out dir gets `mix.wav`, `vocals.wav`, `accompaniment.wav`, `engine.wav` (what played) and `spatial.wav` (the
tone turned; the temporary folder's with `spatial` alone).

2026-10-05, spatial voice: everything passes, under ThreadSanitizer too. The full run passes with it; one run on a
Mac loaded far past its cores had the model fall behind (790 ms a window, 3.6 s played dry) and failed the two
vocals scores; the harness built from before spatial voice passed right after it, and this one on the next run.

2026-10-06, the front: `build/sing spatial` passes with its four checks.

2026-10-07, the lead's cap: `build/sing spatial` passes, the cap's checks with it: 2.75 s held drain in 5.52 s at 0.50x,
then at most 0 frames held, the budget unspent over 12 s capped, 2.75 s built again, 1.00 s kept off with a cap of 1 s.

2026-10-07, reading ahead of a slow decoder: `build/sing spatial` passes, the new checks with it: off by 0 frames,
reading ahead stopped 200 times by 6 s with 2.75 s held, the 2 s stall played through on the lead (down to 1.23 s),
nothing skipped. The same checks against the engine before the change fail: 66939 frames of silence counted into the
lead, and a gap in what plays.

2026-10-07, a track boundary: `build/sing spatial` passes, the new checks with it: reported 0.11 s into the next track
with 2.75 s held, its position starts at 8.011 s played (its first frame at 8.000 s) and reads 2.005 s two seconds on;
taken off before running on, it started at 5.39 s, 2.61 s early. The simulator harness builds with the hook; not run.

2026-12-13, 48 kHz: on an iPhone, Spotify 9.2.4 and later hand the music's output to Sing at 48 kHz, the audio
session's rate (read from Spotify 9.2.6's code, which sets its converter and mixer to the session's rate; not yet
seen in a phone's log, and Sing at 48 kHz has not run on a phone). Sing.x tells the engine that rate (SGSingEngineSetRate; other rates play as they are, without Sing). At 48 kHz the engine's worker converts each 2 s window to
44.1 kHz for the model, which was trained at 44.1, and converts the vocals back; the lead and every other time the engine reports
in seconds count frames at the rate it is told. The model was scored three ways on the 50 test tracks of MUSDB18's 7 s previews
(MUSDB18-7-STEMS.zip, zenodo.org/records/3270814). Each track was decoded to 44.1 and 48 kHz with ffmpeg's swr
resampler (filter_size 256, phase_shift 12, cutoff 0.97), with the backing as the other three stems summed. The model
ran on the CPU (the shipped `separator-ane.mlmodelc`, weights/weight.bin sha256 bb4a0eff, first 8 hex digits). Each way was
scored over the same seconds of each track (the first 5.97 s, what every way covers), as the SNR of the
vocals found and of the mix less them (the music). The scoring program was a one-off and is not kept.

| the model given | vocals, median | music, median | music against 44.1 kHz |
|---|---|---|---|
| 44.1 kHz | 11.62 dB | 16.16 dB | |
| 48 kHz, unconverted | 10.89 dB | 15.81 dB | worse on 45 of 50, median -0.53 dB, worst -3.16 dB |
| 48 kHz, each window converted to 44.1 and back | 11.62 dB | 16.16 dB | worse on 26 of 50 by rounding noise, median -0.00 dB, worst -0.05 dB |

The conversion is AVAudioConverter's Normal algorithm at Max quality, which takes 1.6 ms a window on an M4 Mac (its
Mastering algorithm took 40 ms and scored the same). `build/sing spatial` passes with the 48 kHz checks; the tone
plays 134 dB down, where the check asks for 50.

2026-10-05, a MacBook with an M4, macOS 27: everything passes under `gpu` and under ThreadSanitizer.

| compute units | Core ML's plan | a window, warm |
|---|---|---|
| `gpu` (CPU and GPU) | 1996 operations on the GPU | 405-525 ms |
| `all` | 1303 on the GPU, 693 on the Neural Engine | 2500 ms |
| `ane` (CPU and Neural Engine) | 1755 on the CPU | 6250 ms |

The model card keeps normalization, attention, softmax and the matrix products in float32, which the Neural
Engine does not run, so splitting the graph between it and the GPU costs more than it saves on the Mac; Sing asks
for the CPU and GPU unless the Sing page's Runs on says otherwise (`SGKeySingComputeUnits`). The vocals found score 28.1 dB against the voice where the mix scores
7.6 dB, and the mix less them 20.5 dB against the chords where the mix scores -7.6 dB. In the engine the lead
settled at 2.84 s (a window plus 1.5 times the model's time and a quarter second); since 2026-10-06 the spare is
0.75 s, for the hysteresis, and the lead settles at 3.4-3.7 s.

2026-10-06, the runtime (a CPU copy first, a faster one beside it): everything passes under `gpu`, and the model-free
checks under ThreadSanitizer, the new checks with them: the loader's cases above; each window on the faster copy in
the foreground and on the CPU's in the background; a window the faster copy fails done again on the CPU's, the faster
copy resting until the app has been in the background; a model that keeps up and then falls behind fading the vocals
out once and giving up after 8 s short of them; a NaN from the model playing as silence; the loudness the Sing page
draws. The Mac was shared with other work and its load average swung between 6 and 830 through the day, so the times
below were each taken when it was low (under 30) and are a guide, not a benchmark:

| copy | load (cold, then from Core ML's cache) | warm-up window of silence | a window, warm |
|---|---|---|---|
| CPU only | 0.5-5.2 s, then 0.0 s | 0.5-2.3 s | 470-480 ms (the first after the copy sat idle: 1.7-3.7 s) |
| GPU (CPU and GPU) | 0.4-3.7 s | 0.6-1.2 s | 450-760 ms |
| GPU and Neural Engine | 0.2-0.7 s | 1.3-1.4 s | 1260-1600 ms |
| Neural Engine (CPU and Neural Engine) | 139.5 s, then 20.5 s | 6.3-18.0 s | 4000-6800 ms |

Footprint, from a probe that loads copies one after the other and keeps them: one copy 1.40-1.50 GB, a second copy
1.07-1.20 GB more, whatever the units. So the loader wants 1.6 GB left to the process before a second copy. A window
of silence took as long as a window of noise.

Not measured: the iPhone. Its GPU is slower than the M4's, and a window must take under 1.75 s (the hop) for the
vocals to keep up; when they do not, what plays is dry until they catch up.

2026-10-06, the lead kept while not separating and taken off by the report's moment: everything passes under `gpu`,
and `spatial` under ThreadSanitizer. The lead was off by 0 frames from what was pulled and not played; held from 8 s
to 12 s it stayed at 2.75 s with every frame played in order; a flush read 0 at once, and a position counted at 1 s
then had -1.73 s taken off (the 1.02 s held then less the 2.75 s dropped).

2026-10-06, the Neural Engine's model (`build/sing <separator.mlmodelc> <voice> <out dir> ane <separator-ane.mlmodelc>`, the 6-bit export
compiled for iOS 18): everything passes, the new checks with it. The loader takes it as the faster copy on the CPU and
Neural Engine: Core ML's plan puts all 2815 operations on the Neural Engine; its first load compiled it in 39.5 s (a
loaded Mac), and the next process loaded it from Core ML's cache in 0.3 s. A window takes 184-292 ms, 215 ms on
average, where the CPU copy took 0.6-2.3 s; the vocals score 27.9 dB against the voice (the mix 7.1 dB), and on the
same window it finds the vocals the first model's CPU copy does within 39.1 dB. Missing, cut short (Core ML fails to
compile it: a file missing altogether crashes Core ML instead, which is why a dev copy needs every file) or past its
deadline, its copy fails or times out and Sing stays Ready on the CPU's, and the first model's GPU copy then loads in
its place and takes the windows, as Sing.x falls back. The `gpu` run and `spatial` pass as before.

2026-10-06, one model (the FLEX test `spotifyglass.sing.oneModel`): the Neural Engine's model as every copy, with
`build/sing <separator-ane.mlmodelc> <voice> <out dir> cpu|gpu|ane [separator-ane.mlmodelc]`; every run passes, and
`ane` with it in both places has its CPU, Neural Engine and fallback GPU copies all of the one model. The checks now
expect a Neural Engine copy to keep background windows (dd486a3). Same Mac, same hour, load 3-7; memory is the whole
harness process (`/usr/bin/time -l`), the loader's lines log footprint and resident size:

| copy | model | a window, warm (5 logged) | average offline | peak footprint | peak resident |
|---|---|---|---|---|---|
| CPU | shipped | 450-469 ms | 534 ms (819-977 at load 6-7) | 0.35 GB | 1.03-1.47 GB |
| CPU | 6-bit | 461-474 ms | 531 ms (638-758 at load 6-7) | 0.22 GB | 0.68-1.02 GB |
| GPU | shipped | 344-377 ms | 354 ms | 0.72 GB | 1.96 GB |
| GPU | 6-bit | 371-419 ms | 382 ms | 0.64 GB | 2.93 GB |

The 6-bit model's GPU copy spreads its weights out when it warms (resident 0.7 to 2.6 GB on that load), where the
shipped one's stays near 1.1 GB. Its vocals score 27.6-27.7 dB against the voice (the shipped model 28.0-28.1).
2026-10-06, a faster copy loading (`build/sing spatial`): everything passes. Held, 0.0 s of the budget is spent from
6 s to 24 s and the engine does not give up; the GPU's copy in at 24 s brings the vocals back; the load failed at 24 s,
the engine gives up at 32.0 s. The same harness against an engine without the hold gives up at 15.9 s.
The Neural Engine copy slowed to 2.2 s a window: the engine gives up at 15.9 s and the copy reads unfailed; the
failing one reads failed after a window on the CPU's, which the old rule (the last window on the faster copy) missed.

2026-10-06, one model (the 6-bit `separator-ane.mlmodelc` as the CPU copy and the Neural Engine copy; no GPU copy):
everything passes under `ane`, under `cpu` and with `spatial`. Under `ane` (load 4-5) the CPU copy loads and warms in
2.5 s and the Neural Engine copy beside it 0.5 s later (Core ML had it compiled from before); a window on it takes
168-202 ms, 173 ms on average; the vocals score 27.8 dB against the voice (the mix 6.9 dB), the engine plays the mix
less them at 27.6 dB, and the Neural Engine copy finds what the CPU copy does on the same window within 49.2 dB; the
whole process peaks at 1.08 GB resident and a 0.31 GB footprint. Under `cpu` a window takes 570-662 ms (631 ms on
average), the engine keeps up (27.5 dB), and the process peaks at 0.68 GB resident and a 0.28 GB footprint. Two `cpu`
runs earlier, with a simulator booting elsewhere (load average 130-490) and the Mac at thermal state fair, took
1.1-2.9 s a window and failed the two engine scores; `main`'s harness, run between them at load 8, passed on the same
model at 521 ms a window, and the last run here passed at load 4.5.

2026-10-06, the old model kept until its update is in: the loader drops the copies of one model when another is wanted
and loads it (the same files through a link stand in for the update); `ane` passes with it (load 9-10, 306 ms a window
on the Neural Engine). The old `separator.mlmodelc` as the CPU copy (`cpu`, what Karaoke runs until the update is in)
loads, warms and finds the vocals at 28.2 dB, every loader check passing, but took 1.8 s a window at load 10-15, so the
engine fell behind and its score failed: as on the iPhone (2-3.5 s a window), the old model on the CPU does not keep up.

### The Instruments model

The Karaoke page's Voice model offers three models, and Combined, which runs two of them (below). Best quality (`separator-ane.mlmodelc`, 210 MB, the default) and Light
(`separator-light.mlmodelc`, 31 MB) find the vocals alone. Instruments (`separator-stems.mlmodelc`, 22 MB) also finds the drums and the bass, so the page can show a
level for each of them and for the rest, which is what the song is without the three. The app downloads it from
huggingface.co/My-Name-Is-Jeff/vitrine-sing, as it does the others. It is SCNet's base model (starrytong/SCNet, MIT) with the MUSDB18-HQ
checkpoint of ZFTurbo/Music-Source-Separation-Training v1.0.6, exported in float16 by `export_stems.py`, which says how it
differs from the published network and why.

Measured 2026-12-22 on an M5 Pro, on the 50 test tracks of MUSDB18's 7 s previews in windows of 2 s, a new one every
1.5 s. Signal to error in dB, higher is better, median over the tracks, on the Neural Engine at 50 ms a window. On the CPU a
window takes about 62 ms:

| | drums | bass | rest | vocals |
|---|---|---|---|---|
| the part by itself | 9.06 | 7.49 | 5.45 | 9.15 |
| the song with the part taken out | 13.84 | 14.61 | 10.60 | 14.54 |

Best quality's vocals score 11.62 on the same tracks, 2.5 dB more, so it is the one for turning the vocals alone down.
The table comes from a Python copy of the app's processing; `build/sing stems` scores within 0.01 dB of it on the track
checked. Not measured on an iPhone, where a window must be done before the
next one starts, in 1.75 s.

### Combined

Combined runs Best quality on each window and gives Instruments the window less the vocals it found. The vocals are Best
quality's, the drums and the bass Instruments', and the rest is the song without the three, so the four add up to it.
Both models get the same 88200 samples at 44.1 kHz and return as many, so the parts line up sample for sample whatever
their STFTs; at 48 kHz the window is converted once before the first and each part once after the last. Vocals that only
Instruments hears stay in the rest.

`build/sing combined` checks this on two stand-in models, at 44.1 and 48 kHz: noise through either comes back in place,
each part alone is its own tone, the four add up to the song, none of the first model's vocals is left with them at 0,
and a window's time is both models'. `build/sing both` runs the real two on a song with known parts (`vocals.wav`,
`drums.wav`, `bass.wav`, `other.wav`). On one 6.8 s MUSDB18 preview on the CPU (2026-12-23), the song without the part,
in dB:

| | vocals | drums | bass | rest |
|---|---|---|---|---|
| Instruments | 15.58 | 10.94 | 8.27 | 9.29 |
| Combined | 17.09 | 11.06 | 8.38 | 9.42 |

Instruments runs only while something needs the drums and the bass apart: a level off 100%, something on the stage, or a page with
their controls on screen. Otherwise the voice model runs alone and the sound is the same, sample for sample. `switch`,
`switch48` and `switchslow` check that, and that Instruments coming in and going leaves nothing dry and no jump. What is held ahead is
separated again from about half a second and one and a half model times after what plays, crossfaded, so a slider does not wait
for the seconds held. `parts` checks the loader, `store-parts` and `kept-parts` the two files of a song, and `songs.m` when Sing.x wants what.

`build/sing page` opens the page on a real song, with both real models. On an M5 Pro with other work running (2026-12-25), the models'
files read before:

| | Instruments in | a slider heard | a window alone | footprint with it | and without |
|---|---|---|---|---|---|
| Neural Engine | 0.2 s | 1.2 s after the page opens | 142 ms | 0.31 GB | 0.20 GB |
| CPU | 0.2 s | 1.6 to 1.7 s | 407 to 494 ms | 0.12 GB | 0.11 GB |

The song at 100% with the page opened partway is 31 dB alike to the one without, as the windows begin elsewhere from there on, which a
seek does too; on the same windows the vocals are the same to the bit.

A first load of Instruments that took 1.1 s, on a Mac with much else to do, made it 2.2 s on the Neural Engine. Where a window takes so long
that separating again would not end before what is held plays, what is held plays as it is and the slider waits for its end.

Its speed and heat on an iPhone are not measured. With Combined the log has a line at most once a minute, `sing: Combined
over`, with the median and slowest time of each model, the memory and the thermal state.

### How often a window starts

The model takes 2 s of sound at a time, and a new window starts every 1.75 s (`kSGSingEngineHop`). The 0.25 s that two
windows share is crossfaded. A longer step runs the model less often, for less heat; a shorter one uses less of the ends
of a window, where the model hears less of what is around. 1.75 s was chosen as it loses too little to matter. Measured
2026-12-22 on an M5 Pro, on 3 s of each of the 50 test tracks, joined as the engine joins them at every place the
windows can fall on a 0.25 s grid. Signal to error in dB, higher is better, median over the tracks (Instruments at two
steps only):

| Step | Model runs a minute | Vocals, Best quality | Music, Best quality | Vocals, Instruments |
|---|---|---|---|---|
| 1 s | 60 | 11.92 | 16.85 | |
| 1.25 s | 48 | 11.89 | 16.83 | |
| 1.5 s | 40 | 11.87 | 16.80 | 9.60 |
| 1.75 s | 34 | 11.83 | 16.74 | 9.52 |

Track by track, 1.75 s is 0.04 dB worse than 1.5 s at the median and 0.33 dB at worst with Best quality, and 0.04 and
0.25 dB with Instruments. Taken a tenth of a second at a time, the 1% with the largest error is 0.1 dB worse. Light was
not measured, and nobody compared the steps by ear.

### How soon the vocals go

After a seek the engine lowers the vocals as soon as it expects the next window before the separated sound it holds runs
out (`startsAt` in `SGSingEngine.m`), so that they do not come back. `build/sing start` measures it with a stand-in that
takes a set time for each window. Spotify hands over sound as fast as it decodes it: at once, or slowly on a poor
connection. 2026-12-22:

| Time the model takes for a window | Spotify hands over sound | Vocals go after |
|---|---|---|
| 0.28 s | at once | 2.2 s |
| 0.33 s | at once | 2.2 s |
| 0.7 s | at once | 3.5 s |
| 1.2 s | at once | 6.4 s |
| 0.28 s | at 1.5 times playing speed | 5.2 s |

## What is kept of a song (`SGSingCache.m`, `SGSingMasks.m`)

A song sung before plays from what the model found in it, without the model. The checks `store`, `store-parts`, `kept`, `kept-parts`, `kept-seek`, `kept-break`,
`kept-next`, `kept-48`, `kept-quiet` and `kept-races` need no model; `settings.sh` runs `songs.m`, which checks when Sing.x wants one.

    build/sing store
    build/sing kept
    build/sing save <separator-ane.mlmodelc> <song> <dir> && build/sing again <song> <dir>

The last line is the voice model's own work through the app's code: the song sung from 0 to 16 s and from 12 to 34 s, kept,
and played in a new process without the model against what the model's two runs played. On seven previews of MUSDB18 in a row
(2026-12-23, Best quality): 27.3 dB from 4 to 31 s, 24.6 dB or more in every second but one, 20.6 dB in that one, where the kept part ended
and the model went on, and the vocals 0 frames out of place throughout.

What to keep was measured on 2026-12-23 on 50 songs' previews of 6.8 s and 2 whole songs of MUSDB18, with the Best quality
model on the Mac. The numbers are medians, the song without its vocals against the true one and against what the model
gave; the sizes are for four minutes.

| Kept | Size | Against the true one | Against the model |
| --- | --- | --- | --- |
| nothing, the model itself | | 15.45 dB | |
| how loud each band is, 256 bands | 1.45 MB | 13.94 dB | |
| loudness and phase, every bin, steps of 1/8 | 12.84 MB | 15.37 dB | 32.6 dB |
| the same, 512 bands asked for | 3.64 MB | 15.15 dB | 28.8 dB |
| the same, 256 bands | 1.82 MB | 14.81 dB | 25.0 dB |
| 592 bands, a byte each (the one used) | 2.52 MB | not measured | 30.2 dB |

Loudness alone loses 1.1 to 1.5 dB at any size, so the phase is kept. For the Instruments model's three parts 512 bands take
8.3 MB unpacked to a byte; about 5.5 MB is estimated for the layout used.

Out of place by 1 ms the result loses 0.02 dB, by 5 ms 0.16 dB, by 10 ms 0.5 dB and by 50 ms 4.4 dB. Spotify's position is not
that exact, so the place is found by the sound: over 2 s it was found within 2 samples for the same sound, 6 dB softer,
through 48 kHz and back, and through Vorbis at 96 and 320 kbit/s and AAC at 128. The same recording is at most 0.19 dB a group
from its print (0.66 through Vorbis at 96), another song at best 1.12; kFound and kSame stand between. The Light and Combined
models were not measured.

## Who sings when (`parts/`)

Karaoke (Sing in the code) lowers a song's vocals, or takes them out, so the user can sing them. A voice model splits
the vocals from the music, 2 s of sound (a window) at a time, ahead of what plays. Three settings on the Karaoke page,
all off at first, follow the song's timed lyrics: Your part (the user is the first or the second singer of a duet, in
the order they are heard), Keep backing vocals and Rest in long breaks. `tweak/Sources/Shared/Sing/SingParts.m` turns
the start and end times of the lyric lines into the times when each setting acts. Vocals that are left in play as loud
as in the song.

- The vocals are lowered, except where the rules below leave them in. In a song without timed lyrics they are always
  lowered, and Your part does nothing where the lyrics name fewer than two singers. A third singer counts with
  the first.
- With Your part chosen, the other singer is left in from 150 ms before each of their lines to 250 ms after it, and
  through gaps of up to 4 s between them. The user's own lines have the same margins and win where the two overlap. A
  line everyone sings is the user's.
- With Keep backing vocals on, the backing vocals of a line are left in from 250 ms after its main vocals end to 250 ms
  after their own end. The model cannot tell the two apart, so they are lowered while both are sung.
- The model rests (is not run), which saves heat and battery, where there is nothing to lower for 8 s or more. Your part
  makes it rest through the other singer's long parts. Rest in long breaks makes it rest where nobody sings. A rest
  begins 2 s into such a stretch and ends 1 s before it does, so that no word is missed. There is none in the first and
  last 12 s of a song, where Spotify may be fading into another song.
- What the model rested through is not kept, so a song kept but for its rests needs no model either: it rests there again.
  A replay's windows begin elsewhere, so what is not kept rests too from half a second before a rest until what is kept goes on. Showing the Karaoke
  page, where the settings are, loads the model at once, as does the stage switched on.

`parts/run.sh` checks these rules on the Mac, on made-up lines and on `harness/lyrics/fixtures/duet.ttml`. It prints a
line per check, then `all passed`, and needs no model. From the repo's root:

    harness/sing/parts/run.sh

### In Spotify, on the simulator

Spotify with the tweak in it logs when the vocals are left in and when they are lowered, so the times can be compared
with the rules above, with the sound muted. A stand-in that treats the whole song as vocals replaces the voice model,
which is too slow on the simulator.

This needs a decrypted Spotify IPA and a simulator with a Spotify account signed in (its UDID is in `xcrun simctl
list`). `SG_DRIVER=1` builds in what `scripts/phone.py` talks to, on a phone or a simulator. `SIM_PORT`, `PHONE_PORT`
and `SIMCTL_CHILD_PHONE_PORT` must be the same free port.

    SIM_PORT=8098 SG_DRIVER=1 scripts/sim-build.sh <Spotify.ipa> --device <UDID>   # a test build, installed and launched
    export PHONE_PORT=8098
    scripts/phone.py pref --key spotifyglass.sing.devStandIn --value 1     # the stand-in
    scripts/phone.py pref --key spotifyglass.sing.part --value 1           # Your part: 1 the first singer, 2 the second
    scripts/phone.py pref --key spotifyglass.sing.keepBacking --value 1    # Keep backing vocals
    scripts/phone.py pref --key spotifyglass.sing.restInBreaks --value 1   # Rest in long breaks
    xcrun simctl terminate <UDID> com.spotify.client                       # the stand-in is read at launch
    SIMCTL_CHILD_PHONE_PORT=8098 xcrun simctl launch <UDID> com.spotify.client
    scripts/phone.py gain 0                                                # mute, until the next launch
    scripts/phone.py sing 1                                                # Karaoke on

Play Flashing Lights by Kanye West in the app. Its lyrics must name the singers and time the backing vocals; another
lyrics source may give other times. Then, for each row of the table below, seek to a few seconds before its time, let it
play past, and read the log:

    scripts/phone.py seek 38                                               # in seconds; 100 and 185 for the other rows
    scripts/phone.py log

`sing: the vocals stay in: another part is sung (42.28 s into the song)` is logged as they are left in, and `sing: the
vocals go` as they are lowered, within 0.2 s of the time the rules give. Every 30 s a line gives the windows so far:
`sing: ..., 8 windows at 40 ms each and 4 passed in breaks and silence`, passed being those the model rested through. Note the
count before a break and after it.

Then put the settings back, and launch Spotify again:

    scripts/phone.py sing 0
    for k in devStandIn part keepBacking restInBreaks; do scripts/phone.py pref --key spotifyglass.sing.$k --remove 1; done

The table is from 2026-12-22, on a simulated iPhone 18 Pro Max with iOS 27 and Spotify 9.1.90, the user as the first
singer, when a window started every 1.5 s. The sound with a real model, and a real iPhone, were not checked.

| Checked | By the rules | In the app |
|---|---|---|
| The other singer's line at 42.42 s: left in | from 42.27 s | from 42.28 s |
| Backing vocals, main vocals ending at 104.00 s: left in | from 104.25 s | from 104.26 s |
| A break in the lyrics from 191.5 to 202.8 s | rest from 193.5 to 201.8 s, 4 or 5 windows (3 or 4 at 1.75 s) | 4 windows passed |

## Sing end to end in the simulator (`sim/main.m`)

The voice model downloaded from Hugging Face by `SGModelStore.m` and checked file by file, loaded by `Sing.x`, and
Spotify's audio chain rebuilt with real units (a converter fed by a render callback, a mixer, RemoteIO, wired with
MakeConnection) with `SpeedPitch.x` and `Sing.x` compiled in (logos, internal generator). The harness is the main
executable, so the rebound imports take as in Spotify and Sing's stage runs in Speed and pitch's chain. The
decoder hands over the voice over the chords; a mock SPTPlayerState computes -position the way Spotify's does
and a mock SPTEsperantoPlayer moves the decoder on seekTo:. A render notify on RemoteIO records what plays.
The mock player keeps one of three clocks, chosen with `-clock` at launch: `report` (the default) reports when playing
starts, on a seek and on a pause, and its last report runs on by the time; `restamp` hands the lyrics that report
stamped again at every read of the player's state, the same line of the clock; `decoded` reports again every half
second with what the decoder has handed over. The lyrics' position is read from the player's state as the lyrics
read it. The thermal state is the script's. The script turns Sing on at the vocals' 0, plays, taps the lyrics line
at 5 s at 20 s (the lyrics' seek, `SGKaraokeSeek(5000)`, with a lead held), rests at As sung at 27 s and separates
again at 29 s, goes to the thermal state Serious at 31 s and back to Fair at 32 s, stops Sing with a memory warning,
pauses and resumes, and turns it off; it checks the download, the model loading, the lead Sing reports against what
the decoder handed over less what was heard, the position the lyrics read against what is heard at each step (as the
lead fills after a report, a second after the tap, after the seek, resting, held, stopped, paused, resumed), the tap
sending Spotify to the line's 5 s and what is heard a second later being 5 s run on, the lead dropped by the seek,
the lead kept resting, at Serious and stopped, Spotify seeked back to what was heard at the pause with the lead let
go, the song resuming there with nothing skipped, and what played against the chords alone. A pass says Sing.x is
right for that mock's clock, not which clock the iPhone's Spotify keeps: the `sing: clock:` log line says that.

    THEOS=$HOME/theos VOICE=speech.aiff ./build-sim.sh
    xcrun simctl install <udid> build/sim/SingHarness.app
    xcrun simctl launch --console-pty <udid> com.vojta.singharness [-clock report|restamp|decoded]

2026-10-05, iPhone 17 Pro simulator, iOS 27: the four small files came in from Hugging Face and were checked and
kept; the weights reached 52% before the run was stopped, and were then put in the staging folder from a copy
checked on the Mac, so the move into place ran but the weights' own check in the app did not. The model loads in
1.6-2.1 s. The decoder is drained at 2x until 3.75 s ahead, then at 1x; the position Spotify shows is what is
heard to the hundredth (13.98 s against 13.98 s, with 19.98 s decoded); the seek hands back its result and drops
the 6 s held ahead; switched off, the decoder is drained at 0.5x until the lead is given back. The simulator runs
Core ML on the CPU, 15 s a window, so Sing reads Too slow there and the three vocals checks are skipped: the Mac
harness is where they pass.

2026-10-06, iPhone 17 Pro simulator, iOS 27, with the runtime and Shared/Player's music output: the model put in the
app's Application Support beforehand, the CPU copy loads in 4.9 s and warms in 7.2 s, Sing reads Ready 12.7 s after
the mic, and the GPU copy loads beside it (2.8 s, warmed in 14.7 s: the simulator runs Core ML on the CPU). Sing reads
the music's output through SGPlayerWatchMusicOutput (44100 Hz, 2 channels, takes it). The position, the seek and the
lead given back pass; the vocals checks are skipped as before (16 s a window).

2026-10-06, iPhone 17 Pro simulator, iOS 27, reports only on a change: everything passes. At 14 s the position shows
14.06 s against 14.05 s heard, where the lead taken off as it is now would have shown 9.81 s; Sing reads As sung,
Held, too hot and Stopped with the 4.25 s it held played on, the position matching what is heard within 0.01 s; at
Fair the model loads again in 10.3 s with the lead kept; paused, Spotify is seeked back from 32.61 s to 28.38 s (heard:
28.36 s) and the lead let go, and 2.07 s after resuming 30.45 s is heard. The vocals checks are skipped as before.

2026-10-06, the three clocks, iPhone 17 Pro simulator, iOS 27: everything passes under each (26 checks; the vocals
checks skipped as before). The tap at 20 s with 4.25 s held sends Spotify to 5.00 s and a second later 5.98 s is heard
and read. Under `report`, a run with the Mac's load average near 60 read the position 0.17 s off what was heard at
three steps, past the 0.15 s allowed, and passed again at a load of 30: the harness measures what is heard by the
decoder, whose converter pulls ahead by what the load lets it. A line let run on across Sing's own
flushes read the resume after the pause 4.25 s ahead of what was heard (the seek back runs on from the line before it),
so a report after one of Sing's seeks, skips or seeks back always starts a line.

## The download on the Mac (`download/`)

`SGSingModel.m` and `Shared/ModelDownload/SGModelStore.m` as the tweak compiles them, built for Mac Catalyst (Sing.h imports UIKit) with `download/shim` standing
in for the mod's core so its log goes to stderr, against Hugging Face. First what the old model's download left
(its staging folder, its resume data and its paused bytes, stood in by sparse files of their sizes) is deleted as a
launch deletes it (`SGSingRemoveOldModel`). Then the four small files of `separator-ane.mlmodelc` and a fifth of its
weights come in, the download is stopped (its resume data kept beside the staging folder, and left alone by the
cleanup), and the next download carries the weights on from there through the checks and the move into place, nothing
else left in `Sing/`. `CFFIXED_USER_HOME` keeps the 210 MB out of the Mac's own Application Support. `update` starts
from the old model (`separator.mlmodelc`, stood in by sparse files of its sizes) instead: kept at launch and the model
(Ready, the download its update) while the update downloads, deleted as soon as it is in, and deleted by a launch that
finds both. `dev` checks the FLEX build's dev folder. `light` chooses the light model with the full one and the old
one stood in: it reads missing (the full one does not stand in for it), downloads from `separator-light.mlmodelc`, is
left alone by the launch's cleanup, switches to the full model and back with no download, and the other model's
removal and its own each leave the other alone. Before that it sets the key directly, as a settings import would
(Light must read missing, not its folder unchecked), and stops Light's download mid-weights by switching to the full
model and removes Light at once (the stop's late resume data must not bring a file of it back); built on the code
before these fixes (a663fcf8), both fail. `drops` needs no network: a server
in the harness breaks the connection four times, which ends the download, and the next one must carry on from there.
Every mode starts on the full model: the defaults outlive the
`CFFIXED_USER_HOME` folder.

    download/build.sh && CFFIXED_USER_HOME="$(mktemp -d)" build/download 0.2
    download/build.sh && CFFIXED_USER_HOME="$(mktemp -d)" build/download update
    download/build.sh && CFFIXED_USER_HOME="$(mktemp -d)" build/download dev
    download/build.sh && CFFIXED_USER_HOME="$(mktemp -d)" build/download light
    download/build.sh && CFFIXED_USER_HOME="$(mktemp -d)" build/download drops

Those runs keep the requests in the process. In the tweak iOS runs them, so that a download goes on while Spotify is suspended
or iOS has closed it, and two more checks cover that, against a server of their own on this Mac (`download/background/server.py`, no network):

    download/background/check.sh
    THEOS=$HOME/theos download/background/sim.sh <udid of a booted simulator> [own]

`check.sh` runs a Mac app launch after launch: left partway and opened again (its progress goes on from what came in meanwhile,
and the file is asked for once), opened after the file is in, started for a session's events, paused after a relaunch and
carried on from there, closed between Combined's two models, and with another model chosen in between. `sim.sh` builds
`SGModelBackground.x` onto an app delegate with the name of Spotify's and lets iOS start the app: in the background once both
models are in, with iOS told after they are in place. Neither suspends an app the way an iPhone
does. A connection that breaks does not end such a download: iOS asks for the rest itself, a little later each time (measured on
macOS 27, five breaks in 36 s), so the four breaks of `drops` count only where the downloads are the app's own (LiveContainer).

2026-10-12, with the choice of model: every mode passes. `light`: Light's size reads 30.8 MB, the full model's 210.4
MB; the five files come in from Hugging Face and are checked against their pins.

The light model is built by `export_light.py` (`uv run harness/sing/export_light.py <out dir> [audio]`): HiDolen's
Mini-BS-RoFormer-18M at a pinned revision, its vocals' mask alone, every RMSNorm made safe for float16, exported for
iOS 18 and compiled. 2026-10-11: the rewrite matches the published model at 135 dB in float32, and the float16 Core ML
model on the CPU matches it at 52.7 dB. `build/sing <separator-light.mlmodelc> <voice> <out dir> cpu` passes every
check on it: 330-365 ms a window on an M4's CPU, the vocals it finds at 24.3 dB against the voice.

2026-10-06, one model, the old one kept until it is in: every mode passes. The size row reads 210.4 MB
(NSByteCountFormatter's decimal megabytes; 201 MiB), the old model 489.7 MB. Default: the old download's leftovers go
(670 KB of stand-ins), the stop is at 21%, the next download's first bytes read 22%, the server answers the resumed
weights 206 and the whole 209077208 bytes are handed over and checked. `update`: the launch logs that the old model is
kept, it is Ready throughout the update's download, and as the update is checked it is deleted (489.7 MB freed, logged).
`dev`: a dev copy with weights/weight.bin missing is not loaded, a whole one not outside a FLEX build, and on one it is
the model, Ready without a download.

2026-10-05, a MacBook with an M4, macOS 27: everything passes. The stop is at 20%, the next download's first bytes
read 21%, the server answers the resumed weights 206 and the whole 488986336 bytes are handed over and checked. An
earlier run lost the network for a few seconds and its three retries failed at once, which is why the session now
waits for connectivity. Not run: an expired resume (the server's signed address lasts a day), which starts the file
over.

`download/build.sh && CFFIXED_USER_HOME="$(mktemp -d)" build/download neural`: the Neural Engine's model beside a
first model stood in by sparse files of its sizes. 2026-10-06, before it is on Hugging Face: its download asks for
separator-ane.mlmodelc/metadata.json, gets 404 and ends, the first model Ready throughout, and is not tried again that
launch; a dev copy with weights/weight.bin missing is not loaded, a whole one not outside a FLEX build, and on one
(a FLEXManager class registered) it is the Neural Engine's model.

2026-10-06, iPhone 17 Pro simulator, iOS 27, with the Neural Engine's model in the code: everything passes. The
simulator has no Neural Engine, so Automatic loads the GPU's copy of the first model as before. The first launch
aborted in CoreAudio ("Start: RPC timeout. Apparently deadlocked") with the Mac's load average at 350; the next passed.

## The mic button (`button/`)

`SGRSingButton.m` on a field like the lyrics', in the state the launch line asks for, for screenshots.
`button/sing-stubs.m` answers Sing's calls; the lyrics harness links it too.

    button/build.sh && xcrun simctl install <udid> button/build/SingButtonHarness.app
    xcrun simctl launch <udid> com.vojta.singbuttonharness -state 7 -panel 1 -level 0.4
