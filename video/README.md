# Render the launch film

The renderer draws 1,920 frames with Core Graphics and Core Text. AVFoundation
decodes the unedited demo, VideoToolbox compresses the film as H.264, and
AVAssetWriter interleaves it with 48 kHz stereo AAC. Everything runs locally
on Apple Silicon. The output is 32 seconds at 1920 × 1080 and 60 fps.

## Reproduce

Use the project root on an unlocked Mac. Build tools are Xcode 26, Python
3.9+ and the pinned Blood compiler. Impact and Menlo must be available to
Core Text. The delivered executable needs neither Xcode nor Python.

```sh
make bootstrap release
make demo
make benchmark
video/render.sh --measurements .build/latest-measurements.json --stills
video/render.sh --measurements .build/latest-measurements.json --draft
video/render.sh --measurements .build/latest-measurements.json
make verify
```

With the published benchmark evidence and its matching binary, use
`video/render.sh` without flags. A fresh capture can vary in source timing.
The cut sheet, procedural graphics and synthesized score are deterministic.
`make demo` calls the release binary's real `record_demo` tool over stdio. It
saves a capture receipt with SHA-256 digests alongside the unedited MP4.
For the animated launch take, at least 95% of output frames must use a
fresh source image. Complete deliveries must span more than 9.9 seconds,
with no gap of 100 ms or more.
A failed take stays on disk for review. These checks are specific to the
trailer. Static windows remain valid recording subjects.
For another take, move both files aside or use
`python3 tests/demo.py --out dist/another.mp4` and pass `--demo dist/another.mp4`
to the renderer and to `python3 tests/verify.py`.

| Command | Result |
| --- | --- |
| `video/render.sh --layout` | Contact sheet. Missing live inputs are labeled. |
| `video/render.sh --timing` | 32-second timing proof in `.build/` with labeled data and footage slots |
| `video/render.sh --smoke` | First five seconds at final quality, including sound |
| `video/render.sh --stills` | Full-size review frames plus a phone-scale contact sheet |
| `video/render.sh --draft` | 960 × 540 at 30 fps with the full soundtrack |
| `video/render.sh --audio my-track.wav --out alternate.mp4` | Use a local soundtrack and a new filename |
| `make verify` | Full decode, timestamp, audio, motion and real-time playback checks for both standard outputs |

The default output is `dist/clot-launch.mp4`. Its render receipt contains the
hashes of the binary, original demo, measurements, PCM, source files and final
MP4. Custom audio replaces the entire mix, including the hits. Long files are
trimmed with a short tail. Short tracks get silence at the end. Use audio you
have rights to. No music service or network is involved.

## Edit

- [brief.md](brief.md) describes the edit and the provenance of each claim.
- [film.config.json](film.config.json) sets the cut frames, stills, seed and tempo.
- [art.m](art.m) draws the camera, shards, title treatments, charts and terminal.
- [brand.py](brand.py) owns the droplet and wordmark geometry. Regenerate the
  logo with `python3 video/brand.py --svg assets/clot-logo.svg`.
- [score.c](score.c) synthesizes the drums, bass, chords, arpeggios and cues.
- [export.m](export.m) decodes the demo and writes the video and audio tracks.
- [render.py](render.py) checks measurements, compiles the renderer and saves receipts.

The opening price is a scripted hook. The depicted terminal conversation is
illustrative. The right-hand image is a real-time excerpt of the raw recording,
scaled and mapped to three inks. The separate raw recording is untouched.
