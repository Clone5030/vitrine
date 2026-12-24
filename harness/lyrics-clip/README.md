# Lyrics clip harness

This harness writes the lock screen's lyrics clips on the Mac with the tweak's own `SGLyricsClip.m`, and
checks every file. Run it from `harness/lyrics-clip/`:

    ./build.sh                # both halves: the clips, then `motion` below
    build/lyrics-clip [cover.jpg]

The video encoder does not run in a sandboxed shell, such as an agent's: every write then fails. Run the
commands here outside the sandbox.

Each check prints a line that starts with `ok` or `FAIL`. In a run that passes, the last line starts with
`all passed` and the exit status is 0. If any check fails, the last line starts with `FAILED` and the exit
status is 1.

It writes a short line, a long one, a CJK one, an Arabic one, a very long word, a break (a stretch with no
current line, so only the next one shows), the last line, a clip with no words and a track with no cover.
Each is written in every style (Still, Animated, Poster, Record, Chat), over a stand-in cover or the image
given. A backdrop is what a style puts behind the words, made once per track: the blurred cover, a flat
color, a record or a near-black field.

Every file is read back with AVFoundation and checked:

- An Animated clip lasts 4 s and holds 60 frames. A clip of any other style lasts 2 s and holds 1 frame.
- It has the 3:4 size and is H.264.
- With words, the middle band has pixels lighter than the backdrop. With a current line, the band also has
  near-white pixels: the line's letters, in Chat those inside the sent bubble.
- With no words, nothing in the band is lighter than the backdrop. In Chat the check is for no near-white
  pixels instead, because its three dim dots are drawn then.
- Nothing is drawn under the clock, under the controls or on the sides that the screen cuts off.
- The words are the same at the end as at the start.

It also checks that no style drops the end of the long line, that each style has its own artwork ID ending,
and that Poster's color is one the cover has (within 30 degrees of a hue of a two-color cover, gray for a
gray one). It prints how long each clip took to write, and each style's median backdrop and clip time. The
first frame of each clip is saved next to it as a PNG. The clips land in `build/clips/`.

`motion` renders Moving artwork with lyrics (`SGLyricsClipWriteOverMotion`, `motion.m`) over two stand-ins
it makes, a bright busy flag (720x1280, 30 fps, a Canvas's shape) and a dark field (904x1206, 24 fps, an
Apple Music cover's), and over any videos given: a line with the one before and after, a long line, a
stretch round the video's end, one longer than the video (written whole), a break and no words. Each is
read back and checked: length, the 3:4 cut's size, H.264, frames at up to 30 fps, words in the middle and
nothing white under the clock or the controls, the picture moving, and the preview the same as the first
frame. A video whose frames decode at another size than it states (non-square pixels, made with ffmpeg's
`setsar=4/3`) must not be written and give no preview, so the line falls back to the cover; so must a video
that is gone or cut short. It also checks the artwork ID's ending (`SGLyricsClipLook`): another style or
another video gives another one. It prints each clip's time a frame against the video cut alone (`SGMotionClipShape`) and the
Animated lyrics clip, the contrast of the words with the brightest of the picture behind them, and the
memory used.

    ./build.sh motion [video.mp4 ...]
    build/lyrics-clip motion one video.mp4    # one line's clip alone, for its memory peak
    build/lyrics-clip motion cut video.mp4    # the video cut alone, to compare

These land in `build/motion/`.
