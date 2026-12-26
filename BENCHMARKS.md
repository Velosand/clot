# clot on Apple Silicon

All clot measurements use the stripped, ad hoc signed `dist/clot` executable.
The build targets macOS 15.0. The machine here runs macOS 26.5.2 (25F84),
an Apple M5 Pro with 48 GiB of unified memory. The toolchain was Blood 0.0.19
(#54f5e63e), Apple clang 21.0.0 and the macOS 26.5 SDK. No macOS 15 runtime,
Intel machine or fresh user account was tested.

## v0.3.0 recorder CPU and memory

<!-- usage:start -->
The v0.3.0 arm64 executable is **384,864 bytes** after stripping and ad hoc
signing (+16,592 bytes versus v0.2.0). On an Apple M5 Pro running macOS 26.5.2,
three six-second 1080p60 H.264 captures per mode gave these results with blur off.

| Recorder | Median CPU | Peak CPU | Median RSS | Peak RSS |
| --- | ---: | ---: | ---: | ---: |
| Video only | 13.85% | 26.11% | 56.06 MiB | 56.75 MiB |
| System audio | 17.70% | 25.86% | 61.10 MiB | 61.86 MiB |

100% CPU means one logical core. Medians are the median of three run
medians. Peaks are the highest individual samples across the three runs.
CPU is averaged over each roughly 125 ms interval.

### Individual runs in capture order

| Run | Audio | Median CPU | Peak CPU | Median RSS | Peak RSS | Fresh frames | Late frames |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | none | 13.93% | 20.20% | 56.06 MiB | 56.70 MiB | 355/360 | 0 |
| 2 | system | 14.54% | 22.04% | 61.10 MiB | 61.66 MiB | 355/360 | 0 |
| 3 | system | 17.70% | 22.23% | 61.04 MiB | 61.70 MiB | 355/360 | 0 |
| 4 | none | 13.36% | 26.11% | 56.24 MiB | 56.75 MiB | 355/360 | 0 |
| 5 | none | 13.85% | 21.78% | 55.83 MiB | 56.34 MiB | 354/360 | 0 |
| 6 | system | 18.35% | 25.86% | 61.23 MiB | 61.86 MiB | 355/360 | 0 |

All 2,160 video frames decoded with zero black frames or invalid timestamps.
[Raw CPU, RSS and decode results](benchmarks/cpu-rss.json)

SHA-256 of `dist/clot` is `c800bcc8c9ace4c9218d0c9e6fad82aee3aa5b5a3d56694c1ab63324391b1195`.

### Clean rebuild check

A clean rebuild produced a byte-identical executable and archive.
Repeating the six captures with a separate decode folder per take gave
higher CPU medians in both modes. The README reports the first validated
series above. These repeat measurements are separate.

| Recorder | Median CPU | Peak CPU | Median RSS | Peak RSS |
| --- | ---: | ---: | ---: | ---: |
| Video only | 17.11% | 26.96% | 56.16 MiB | 56.78 MiB |
| System audio | 21.18% | 28.17% | 61.25 MiB | 62.17 MiB |

All 2,160 repeat frames decoded with valid timestamps.
The recorder ran more than one frame interval late on 1 of 2,160 ticks.
[Raw repeat measurements](benchmarks/cpu-rss-repeat.json)
<!-- usage:end -->

### Method

Each run recorded six seconds of a separate, animated AppKit window at
1920 × 1080, 60 fps, with hardware H.264. The same driver sent pointer
positions and two clicks to a fresh `clot mcp` process. Blur was off.
The fixture was quiet. System audio runs received ScreenCaptureKit PCM
and encoded a stereo 48 kHz AAC track. No run opened the microphone.

An initial series with the test window fully covered missed the original
70% fresh-frame threshold, despite decoding all 360 frames per run. In a
diagnostic repeat, one take used just 63 fresh images. For the published
series, the test app left a 4 × 4 point corner on screen without taking
focus. ScreenCaptureKit still captured the full 1120 × 670 point window.
The decoder checked for the animated artwork and the first click zoom
in each file. Every run had to pass the same freshness threshold.

The [driver](tests/benchmark_audio.py) takes 48 paired readings of the
recorder PID at 125 ms intervals, starting just after the first frame and
ending before finalization. The [test-only sampler](tests/usage.c) reads
resident bytes and cumulative user plus system CPU time in one
`proc_pid_rusage` call. It converts Mach ticks to nanoseconds using the
host timebase. For each of the 47 intervals, CPU is 100 × the change in
CPU time divided by the actual elapsed monotonic time. One fully occupied
logical core is 100%. A short spike within an interval can exceed the
reported peak. RSS includes shared mappings. The driver, fixture,
WindowServer and system-wide GPU allocations are outside these figures.

Run `make benchmark-cpu` on an unlocked Mac with Screen Recording access.
The verified result goes to `.build/latest-cpu-rss.json`. Each raw row
contains elapsed nanoseconds, cumulative recorder CPU nanoseconds since
the first sample, and RSS in KiB. Use `python3 scripts/report.py --check`
against the matching release to verify the published tables.

## v0.2.0 audio

<!-- audio:start -->
The stripped, ad hoc signed arm64 executable is **368,272 bytes**
(+18,032 bytes versus v0.1.0). On an Apple M5 Pro running macOS 26.5.2,
three six-second 1080p60 runs per mode gave these recorder RSS values.

| Audio | Median RSS | Sampled peak |
| --- | ---: | ---: |
| Off (default) | 56.44 MiB | 57.08 MiB |
| System, stereo AAC | 61.79 MiB | 62.52 MiB |

System audio added **5.35 MiB** at the median.

The live system test decoded 180 H.264 frames and 144,000
stereo AAC frames at 48 kHz. The video and audio tracks differed by
**0.000 ms**. Default, system, mic and mixed takes all played to the end
with zero stalls and zero invalid video timestamps.

[Live decode and playback](benchmarks/audio.json) · [RSS samples](benchmarks/audio-rss.json)

SHA-256 of `dist/clot` is `155a00b769dafbbde413780e8ad2f7d1b8453ec3ad1199c7b1f892bb6efa7c74`.
<!-- audio:end -->

For each six-second run, a fresh `clot mcp` process recorded an animated
window in a separate test app at 1080p60 H.264. The driver sent the same
pointer and click sequence in both modes. The app made no sound for the
RSS comparison. System runs still received real ScreenCaptureKit PCM and
encoded stereo AAC. The driver sampled just the recorder with
`/bin/ps -o rss= -p PID` every 125 ms. Each reported median is the median
of three per-run medians. Peaks are the highest individual samples.
The sample excludes the fixture, WindowServer and system-wide GPU memory.

For a separate signal test, the fixture played distinct low-level tones in
the left and right channels. The test decoded the start and end of the AAC
track and checked both frequencies. Playback used a muted offscreen AVPlayer
at normal speed. Mic checks used the default input and temporary files.
The offline mixer test used full-scale 48 kHz stereo and 44.1 kHz mono
signals with known timing, duplicates and gaps.

On the v0.2.0 tag, use `make test-audio` and `make benchmark-audio`. Run
`make test-mic` to include microphone checks. These write measurements to
`.build/latest-audio.json` and `.build/latest-audio-rss.json`. Use
`clot record --window 612 --audio=system` for a CLI take or pass
`{"window_id":612,"audio":"both"}` to MCP `start_recording` or `record_demo`.
Substitute an approved window ID. The microphone requires existing macOS
permission for MCP. The default remains video only.

## v0.1.0 launch measurements

The following tables and film receipts describe the original release.
They remain tied to its binary and SHA-256.

### Footprint

<!-- footprint:start -->
| Item | Bytes |
| --- | ---: |
| clot arm64 executable | 350,240 |
| clot release tarball, including notices | 167,339 |
| Kap 3.6.0 arm64 ZIP | 119,687,412 |
| Kap.app regular files in that ZIP | 339,300,119 |
| Electron framework inside Kap.app | 194,564,120 |

The executable is **350.240 KB** (342.031 KiB). The film uses the brief's
**200 MB reference**. Dividing 200,000,000 bytes by 350,240 gives
**571.04×** to two decimal places. That reference is illustrative.

SHA-256 of `dist/clot`
`a3b5e6fd5d51cb090d3c758ee0eeeaacae42563dc98f5db624c757083b37670a`.
<!-- footprint:end -->

For a concrete Electron comparison, I used the [Kap 3.6.0 arm64 archive](https://github.com/wulkano/Kap/releases/tag/v3.6.0).
The [comparison script](scripts/compare-kap.py) checks its SHA-512 against the
[release manifest](https://github.com/wulkano/Kap/releases/download/v3.6.0/latest-mac.yml)
and sums the logical uncompressed sizes of the 142 regular files under
`Kap.app/`. Directories, symlinks, filesystem overhead and disk compression
are excluded. The framework is a subset of the app. Kap was never launched.
It ships a full GUI with a different feature set. Only artifact size is
compared. One release cannot establish a typical Electron footprint.
[ZIP inspection results](benchmarks/kap-arm64.json)

### Memory and recording

<!-- idle:start -->
Five fresh `clot mcp` processes with no configured window scope used
**9.27 MiB** median idle RSS after initialization and **9.31 MiB** after
512 pings each. Each number is the median of five per-process medians,
with five samples 100 ms apart per process and phase.
[Idle measurements](benchmarks/idle.json)
<!-- idle:end -->

<!-- capture:start -->
Three 15-second takes of a separate app produced **60.045 fps** median
hardware H.264 encode and mux throughput. ScreenCaptureKit delivered **78.984 fps**
at the median. **98.7%** of output frames used a fresh source image at the median.

| Run | Idle RSS | Recording RSS | Peak RSS | SCK fps | Mux fps | Fresh frames |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| external-1 | 13.42 MiB | 55.83 MiB | 56.16 MiB | 76.553 | 60.045 | 885/900 |
| external-2 | 13.44 MiB | 55.72 MiB | 56.22 MiB | 78.984 | 60.044 | 889/900 |
| external-3 | 13.39 MiB | 55.73 MiB | 56.17 MiB | 79.575 | 60.074 | 888/900 |
| own-demo | 9.27 MiB | 70.67 MiB | 85.91 MiB | 86.509 | 60.136 | 898/900 |

| Run | Mean submit → mux | Slowest submit → mux | Longest source gap | Finalize | Total wall |
| --- | ---: | ---: | ---: | ---: | ---: |
| external-1 | 7.866 ms | 23.008 ms | 34.71 ms | 99.51 ms | 15.348 s |
| external-2 | 7.796 ms | 22.924 ms | 32.36 ms | 100.32 ms | 15.341 s |
| external-3 | 6.411 ms | 25.419 ms | 34.95 ms | 94.27 ms | 15.326 s |
| own-demo | 6.062 ms | 22.803 ms | 33.50 ms | 85.35 ms | 15.473 s |

All four files decoded to 900 frames each with zero black frames or invalid
timestamps. 3 of 3 external takes met the 95% fresh-frame target. The
trailer uses the medians of the three external runs, including their mean
submission-to-mux latencies. The in-process demo is reported separately.
[Full measurements and samples](benchmarks/measurements.json)
<!-- capture:end -->

### Variation across runs

On the earlier build at `f54c0e4`, the [first series](benchmarks/first-run.json)
missed the fresh-frame target.
The three external runs delivered 52.45, 14.42 and 33.46 source frames/s,
with 563, 194 and 390 fresh images in their respective 900-frame files.
The in-process run had 536 fresh images. All four still encoded at 60.05
to 60.08 fps and passed the full decode. A regular presentation timeline
can mask repeated source content.

The [repeat on that build](benchmarks/repeat-before-recovery.json) produced
809, 885 and 871 fresh images in the external files. The test window's
opening animation was disabled after observing transient dimensions during
discovery. That change alone does not establish a cause for the variation.
An [intermediate recording test](benchmarks/before-pacing.json) after the
recovery and Forma changes delivered 787, 856 and 795 fresh images.

In a [later series with the test window covered](benchmarks/occluded.json),
the second external run used only 627 fresh images and the internal run
used 560. Both missed the 70% minimum for publishing a new benchmark table.
The recorder now shows the elapsed frame clock beside its menu-bar stop
button for every take. It stays outside a single-window capture.

The release in the table gives an active source up to 6 ms to complete a
pending delivery before reusing an image. The built-in demo also draws
on its own clock at a target of 90 updates/s for 60 fps output. The tests
ran at different times under different desktop loads, so the numbers cannot
isolate the effect of those changes. Each series identifies its binary by
SHA-256. The compositor intentionally holds the last image when
no new sample arrives. Expect fewer deliveries for static windows and
potentially for occluded or throttled apps. There is no guarantee of 60
distinct source images per second.

### The unedited launch take

The animated launch take must have at least 95% fresh images, complete
deliveries spanning more than 9.9 seconds and gaps below 100 ms. Several
earlier takes failed these criteria despite passing decode. The same
requirements would be misleading for a still editor or a paused presentation.

<!-- playback:start -->
The [MCP capture receipt](benchmarks/demo.json) covers the exact ten-second
MP4. ScreenCaptureKit supplied 829 complete images during recording. The
compositor used a fresh image on 597 of 600 ticks and reused one on
3 ticks. The largest source gap was 33.56 ms.
All 600 H.264 frames decoded. The three clicks came from local
AppKit events in the demo window. On the first click the right panel moved
from x = 1250 to 1033 and returned to 1250. Its largest step was
14 pixels. The largest reverse step during the zoom was 0 pixels.
The [README still](assets/forma.png) is decoded frame 220.

### Playback and coverage

| Delivered MP4 | Bytes | Length | Decoded | AVPlayer observed | Stalls | Black frames |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `clot-real-demo.mp4` | 23,595,773 | 10 s | 600 | 600 | 0 | 0 |
| `clot-launch.mp4` | 60,791,892 | 32 s | 1,920 | 1,920 | 0 | 0 |

Both files are 1920 × 1080 at 60 fps. AVAssetReader decoded every frame,
with zero invalid timestamps. An offscreen, muted AVPlayer ran both files
at normal speed and reached the end of each. The largest observed gap was
16.667 ms. The raw take is silent. The trailer's AAC track decoded to
1,536,000 stereo frames at 48 kHz and correlated at 0.99947 with the
original synthesized PCM at zero offset. The decoded peak was -1.63 dBFS.
[Playback results](benchmarks/playback.json) · [Render receipt](benchmarks/render.json)
<!-- playback:end -->

The [live test run](benchmarks/live.json) covers exact-title and ID selection,
4K60 HEVC, Ctrl-C, moving a window, local app and ID scopes, clicks with
explicit cues, silent pointer suppression, concurrent requests, partial
input, timeout, cancellation, disconnect, retries and window closure.
It also verifies recovery when another writer claims a filename or the
destination loses write access during a take.
Separate disposable profiles verified the registration command in Codex CLI
0.179.0 and an actual stdio connection from Claude Code 2.1.296. Locked-session
refusal was also checked for the CLI and MCP without changing privacy settings.

The physical mouse observer was installed in the human recording test.
No person was asked to click during it. Manual click alignment, the interactive
picker, whole-display capture and permission prompts on a new account remain
outside the automated coverage. The installer used the real local archive
with simulated GitHub download routes. No public release was used.

### How to read the numbers

- **Workload.** The driver starts a separate AppKit design window for each
  external measurement and scopes one fresh `clot mcp` process to that
  window ID. It requests 15 seconds of 1920 × 1080 H.264 at 60 fps, animates
  the artwork, and relays normalized pointer positions and three click cues.
  The driver aims for 90 updates/s so the source can change between output
  ticks. A fourth run hosts the same UI inside clot. That case includes the
  drawing work in the process being measured.
- **Memory.** `/bin/ps -o rss= -p PID` samples the recorder in KiB five times
  before the first capture and at 125 ms intervals for about 14.85 seconds
  after start. Each peak is the highest sample observed. RSS includes shared
  mappings. WindowServer, the separate driver and fixture, and system-wide
  GPU allocations are outside this metric. macOS Activity Monitor's memory
  footprint can differ. The window-scoped idle sample follows window discovery.
- **Source rate.** Count complete ScreenCaptureKit deliveries during the
  active take. Divide the number of intervals by the monotonic time from
  first to last callback. The first output uses an already received frame.
  Later outputs are fresh when at least one new image arrived since the
  preceding tick. A fresh delivery can still contain identical pixels.
  A still window may produce no new frames. Camera animation and encoding
  continue on the presentation clock.
- **Encoder.** VideoToolbox is configured to require hardware. Each session
  checks `UsingHardwareAcceleratedVideoEncoder` after preparation. The paced
  rate is (samples − 1) divided by time from first to last append to
  AVAssetWriter. This measures a real-time run, with no attempt to saturate
  the encoder. Latency runs from immediately before submission through
  hardware compression and mux append. It excludes screen delivery, Metal
  composition and final file closure. Pipelined operations may overlap.
- **Validation.** Every finished benchmark file is decoded to pixel buffers.
  Check every presentation timestamp, sample for black frames and measure
  zoom, return, animated artwork and the red-to-white change inside Forma.
  The measurement file preserves per-run values, RSS samples, late output
  ticks and the 95% fresh-frame target separately from output frame counts.

## Reproduce the silent benchmark

```sh
make bootstrap release
make test test-media
make test-live
make benchmark
python3 scripts/compare-kap.py /path/to/Kap-3.6.0-arm64-mac.zip
```

Run the capture tests in an unlocked desktop session with Screen Recording
access. Only the two test apps' own windows are selected. No global pointer
movement or simulated desktop input is sent. `make benchmark-idle` also works
without screen access. Local results are written under `.build/`, with verified
copies at `.build/latest-idle.json` and `.build/latest-measurements.json`. A
failed run cannot replace the last complete report. A local build can differ
from this one. Match SHA-256 before comparing measurements or rendering them
into the launch film.

The [report script](scripts/report.py) regenerates the measured tables from
the checked-in evidence. Run `python3 scripts/report.py --check` with the
matching release to detect stale figures. The [film guide](video/README.md)
shows how to render a new take with its own local measurements.
