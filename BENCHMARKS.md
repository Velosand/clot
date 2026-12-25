# clot on Apple Silicon

All clot measurements use the stripped, ad hoc signed `dist/clot` executable.
The build targets macOS 15.0. The machine here runs macOS 26.5.2 (25F84),
an Apple M5 Pro with 48 GiB of unified memory. The toolchain was Blood 0.0.19
(#54f5e63e), Apple clang 21.0.0 and the macOS 26.5 SDK. No macOS 15 runtime,
Intel machine or fresh user account was tested.

## Footprint

<!-- footprint:start -->
| Item | Bytes |
| --- | ---: |
| clot arm64 executable | 350,192 |
| clot release tarball, including notices | 166,442 |
| Kap 3.6.0 arm64 ZIP | 119,687,412 |
| Kap.app regular files in that ZIP | 339,300,119 |
| Electron framework inside Kap.app | 194,564,120 |

The executable is **350.192 KB** (341.984 KiB). The film uses the brief's
**200 MB reference**. Dividing 200,000,000 bytes by 350,192 gives
**571.12×** to two decimal places. That reference is illustrative.

SHA-256 of `dist/clot`
`f317a5e60c0668355b58c7340811bac445f3e62dea07e68f2f904178d7e781e9`.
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

## Memory and recording

<!-- idle:start -->
Five fresh `clot mcp` processes with no configured window scope used
**9.27 MiB** median idle RSS after initialization and **9.31 MiB** after
512 pings each. Each number is the median of five per-process medians,
with five samples 100 ms apart per process and phase.
[Idle measurements](benchmarks/idle.json)
<!-- idle:end -->

<!-- capture:start -->
Three 15-second takes of a separate app produced **60.060 fps** median
hardware H.264 encode and mux throughput. ScreenCaptureKit delivered **84.790 fps**
at the median. **96.8%** of output frames used a fresh source image at the median.

| Run | Idle RSS | Recording RSS | Peak RSS | SCK fps | Mux fps | Fresh frames |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| external-1 | 13.39 MiB | 55.11 MiB | 55.55 MiB | 78.939 | 60.055 | 809/900 |
| external-2 | 13.33 MiB | 55.19 MiB | 55.69 MiB | 87.037 | 60.074 | 885/900 |
| external-3 | 13.33 MiB | 54.97 MiB | 55.30 MiB | 84.790 | 60.060 | 871/900 |
| own-demo | 9.27 MiB | 66.34 MiB | 71.66 MiB | 60.484 | 60.051 | 898/900 |

| Run | Mean submit → mux | Slowest submit → mux | Longest source gap | Finalize | Total wall |
| --- | ---: | ---: | ---: | ---: | ---: |
| external-1 | 7.746 ms | 22.943 ms | 111.57 ms | 95.29 ms | 15.324 s |
| external-2 | 7.477 ms | 22.972 ms | 26.23 ms | 82.19 ms | 15.328 s |
| external-3 | 7.224 ms | 22.583 ms | 108.70 ms | 93.42 ms | 15.354 s |
| own-demo | 8.091 ms | 22.583 ms | 31.77 ms | 99.64 ms | 15.455 s |

All four files decoded to 900 frames each with zero black frames or invalid
timestamps. 2 of 3 external takes met the 95% fresh-frame target. The
trailer uses the medians of the three external runs, including their mean
submission-to-mux latencies. The in-process demo is reported separately.
[Full measurements and samples](benchmarks/measurements.json)
<!-- capture:end -->

### Variation across runs

The [first series](benchmarks/first-run.json) missed the fresh-frame target.
The three external runs delivered 52.45, 14.42 and 33.46 source frames/s,
with 563, 194 and 390 fresh images in their respective 900-frame files.
The in-process run had 536 fresh images. All four still encoded at 60.05
to 60.08 fps and passed the full decode. A regular presentation timeline
can mask repeated source content.

The table above is the next complete series on the same release executable.
The test window's opening animation was disabled after observing transient
dimensions during discovery. That change alone does not establish a cause
for the variation. The compositor intentionally holds the last image when
no new sample arrives. Expect fewer deliveries for static windows and
potentially for occluded or throttled apps. There is no guarantee of 60
distinct source images per second.

### The unedited launch take

The separate [MCP capture receipt](benchmarks/demo.json) covers the exact
ten-second MP4. ScreenCaptureKit supplied 605 complete images. The compositor
used a fresh image on 592 of 600 ticks and reused one on eight ticks. All
600 H.264 frames decoded. The three clicks came from local AppKit events
in the demo window. On the first click the right panel moved from x = 1250
to 1034 and returned to 1250. Its largest step was 14 pixels with no reverse
step during the zoom. The [README still](assets/forma.png) is decoded frame 220.

### Playback and coverage

| Delivered MP4 | Bytes | Length | Decoded | AVPlayer observed | Stalls | Black frames |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `clot-real-demo.mp4` | 22,934,772 | 10 s | 600 | 600 | 0 | 0 |
| `clot-launch.mp4` | 60,072,502 | 32 s | 1,920 | 1,920 | 0 | 0 |

Both files are 1920 × 1080 at 60 fps. AVAssetReader decoded every frame,
with zero invalid timestamps. An offscreen, muted AVPlayer ran both files
at normal speed and reached the end of each. The largest observed gap was
16.667 ms. The raw take is silent. The trailer's AAC track decoded to
1,536,000 stereo frames at 48 kHz and correlated at 0.99947 with the
original synthesized PCM at zero offset. The decoded peak was −1.63 dBFS.
[Playback results](benchmarks/playback.json) · [Render receipt](benchmarks/render.json)

The [live test run](benchmarks/live.json) covers exact-title and ID selection,
4K60 HEVC, Ctrl-C, moving a window, local app and ID scopes, clicks with
explicit cues, silent pointer suppression, concurrent requests, partial
input, timeout, cancellation, disconnect, retries, and window closure.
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

## Reproduce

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
