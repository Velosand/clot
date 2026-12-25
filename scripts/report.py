"""Refresh release tables from recorded evidence, or check them with --check."""
from argparse import ArgumentParser
from evidence import film_stats, sha, validate_demo, validated_runs
import json
from pathlib import Path
import re
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
DIST = ROOT / "dist"


def load(name):
    return json.loads((ROOT / "benchmarks" / (name + ".json")).read_text())


def sub(text, group, block):
    start, end = f"<!-- {group}:start -->", f"<!-- {group}:end -->"
    assert text.count(start) == text.count(end) == 1
    return text.split(start)[0] + start + "\n" + block.strip() + "\n" + end + text.split(end)[1]


def update(file, value, check):
    if file.read_text() == value:
        print(file.name + " matches the evidence.")
    elif check:
        raise SystemExit(file.name + " is stale. Run python3 scripts/report.py.")
    else:
        file.write_text(value)
        print("Updated", file.name)


def playback_notes(binary, data):
    """Keep film claims bound to the exact build, edit and measured takes."""
    demo, render, report, live = (load(k) for k in ("demo", "render", "playback", "live"))
    digest = sha(binary)
    assert all(r["binary_sha256"] == digest for r in (demo, render, report, live))
    assert render["mode"] == "final" and render["stats"] == film_stats(data, binary)
    assert render["measurements_sha256"] == sha(ROOT / "benchmarks/measurements.json")
    assert all(sha(ROOT / "video" / name) == h for name, h in render["sources"].items())
    assert demo["demo_sha256"] == render["demo_sha256"] == report["demo"]["sha256"]
    assert render["video_sha256"] == report["launch"]["sha256"]
    take, visual = demo["take"], demo["decode"]["visual_checks"]
    validate_demo(demo)
    assert visual == report["demo"]["decode"]["motion"]
    rows = []
    for kind, file, seconds in (("demo", "clot-real-demo.mp4", 10), ("launch", "clot-launch.mp4", 32)):
        media, player = report[kind]["decode"], report[kind]["playback"]
        assert media["decoded"] == 60 * seconds and media["fps"] == 60 and media["duration_s"] == seconds
        assert media["reader_complete"] and not media["black"] and not media["bad_pts"]
        assert (media["width"], media["height"]) == (1920, 1080) and player["ended"] and not player["stalls"]
        assert player["frames_observed"] >= .97 * media["decoded"]
        if (DIST / file).exists():
            assert sha(DIST / file) == report[kind]["sha256"], f"Different footage at {file}"
        rows.append(f"| `{file}` | {media['bytes']:,} | {seconds} s | {media['decoded']:,} | "
                    f"{player['frames_observed']:,} | {player['stalls']} | {media['black']} |")
    largest = max(report[k]["playback"]["largest_gap_s"] for k in ("demo", "launch"))
    audio = report["launch"]["decode"]["audio"]
    correlation = report["launch"]["audio_correlation"]["in_sync"]
    assert render["audio_source"] == "original synth" and correlation > .98
    assert (audio["frames"], audio["rate_hz"], audio["channels"]) == (1_536_000, 48_000, 2)
    return f"""The [MCP capture receipt](benchmarks/demo.json) covers the exact ten-second
MP4. ScreenCaptureKit supplied {take['capture_frames']} complete images during recording. The
compositor used a fresh image on {take['fresh_output_frames']} of 600 ticks and reused one on
{take['reused_frames']} ticks. The largest source gap was {take['largest_source_gap_ms']:.2f} ms.
All 600 H.264 frames decoded. The three clicks came from local
AppKit events in the demo window. On the first click the right panel moved
from x = {visual['panel_initial_x']:g} to {visual['panel_zoom_x']:g} and returned to {visual['panel_reset_x']:g}. Its largest step was
{visual['max_zoom_step_px']:g} pixels. The largest reverse step during the zoom was {visual['max_reverse_step_px']:g} pixels.
The [README still](assets/forma.png) is decoded frame 220.

### Playback and coverage

| Delivered MP4 | Bytes | Length | Decoded | AVPlayer observed | Stalls | Black frames |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
{rows[0]}
{rows[1]}

Both files are 1920 × 1080 at 60 fps. AVAssetReader decoded every frame,
with zero invalid timestamps. An offscreen, muted AVPlayer ran both files
at normal speed and reached the end of each. The largest observed gap was
{largest*1000:.3f} ms. The raw take is silent. The trailer's AAC track decoded to
{audio['frames']:,} stereo frames at 48 kHz and correlated at {correlation:.5f} with the
original synthesized PCM at zero offset. The decoded peak was {audio['sample_peak_dbfs']:.2f} dBFS.
[Playback results](benchmarks/playback.json) · [Render receipt](benchmarks/render.json)"""


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    binary, archive = DIST / "clot", DIST / "clot-macos-arm64.tar.gz"
    size, packed = binary.stat().st_size, archive.stat().st_size
    digest = sha(binary)
    assert 0 < size < 500_000
    idle, data, kap = load("idle"), load("measurements"), load("kap-arm64")
    assert idle["sha256"] == digest and len(idle["runs"]) == 5
    for phase in ("idle", "after_512_pings"):
        assert idle[f"{phase}_median_kib"] == median(median(r[phase+"_kib"]) for r in idle["runs"])
    plain, ping = idle["idle_median_kib"] / 1024, idle["after_512_pings_median_kib"] / 1024
    runs = validated_runs(data, binary)
    external = runs[:3]
    rate = median(r["take"]["capture_fps"] for r in external)
    encoded = median(r["take"]["encode_fps"] for r in external)
    latency = median(r["take"]["mean_submit_to_mux_ms"] for r in external)
    scoped = median(r["idle_median_kib"] for r in external) / 1024
    recording = median(r["median_kib"] for r in external) / 1024
    peak = max(r["peak_kib"] for r in external) / 1024
    fresh = median(r["decode"]["fresh_fraction"] for r in external)
    ratio = 200_000_000 / size
    footprint = f"""| Item | Bytes |
| --- | ---: |
| clot arm64 executable | {size:,} |
| clot release tarball, including notices | {packed:,} |
| Kap 3.6.0 arm64 ZIP | {kap['zip_bytes']:,} |
| Kap.app regular files in that ZIP | {kap['app_bytes']:,} |
| Electron framework inside Kap.app | {kap['electron_framework_bytes']:,} |

The executable is **{size/1000:.3f} KB** ({size/1024:.3f} KiB). The film uses the brief's
**200 MB reference**. Dividing 200,000,000 bytes by {size:,} gives
**{ratio:.2f}×** to two decimal places. That reference is illustrative.

SHA-256 of `dist/clot`
`{digest}`."""
    baseline = f"""Five fresh `clot mcp` processes with no configured window scope used
**{plain:.2f} MiB** median idle RSS after initialization and **{ping:.2f} MiB** after
512 pings each. Each number is the median of five per-process medians,
with five samples 100 ms apart per process and phase.
[Idle measurements](benchmarks/idle.json)"""
    tables = [
        f"Three 15-second takes of a separate app produced **{encoded:.3f} fps** median",
        f"hardware H.264 encode and mux throughput. ScreenCaptureKit delivered **{rate:.3f} fps**",
        f"at the median. **{fresh:.1%}** of output frames used a fresh source image at the median.",
        "",
        "| Run | Idle RSS | Recording RSS | Peak RSS | SCK fps | Mux fps | Fresh frames |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for row in runs:
        t = row["take"]
        tables.append(f"| {row['case']} | {row['idle_median_kib']/1024:.2f} MiB | {row['median_kib']/1024:.2f} MiB "
                      f"| {row['peak_kib']/1024:.2f} MiB | {t['capture_fps']:.3f} | {t['encode_fps']:.3f} "
                      f"| {t['fresh_output_frames']}/900 |")
    tables += [
        "",
        "| Run | Mean submit → mux | Slowest submit → mux | Longest source gap | Finalize | Total wall |",
        "| --- | ---: | ---: | ---: | ---: | ---: |",
    ]
    for row in runs:
        t = row["take"]
        tables.append(f"| {row['case']} | {t['mean_submit_to_mux_ms']:.3f} ms | {t['max_submit_to_mux_ms']:.3f} ms "
                      f"| {t['largest_source_gap_ms']:.2f} ms | {t['finalize_s']*1000:.2f} ms | {t['wall_s']:.3f} s |")
    met = sum(r["decode"]["met_95_percent_fresh_target"] for r in external)
    tables += [
        "",
        f"All four files decoded to 900 frames each with zero black frames or invalid",
        f"timestamps. {met} of 3 external takes met the 95% fresh-frame target. The",
        f"trailer uses the medians of the three external runs, including their mean",
        f"submission-to-mux latencies. The in-process demo is reported separately.",
        "[Full measurements and samples](benchmarks/measurements.json)",
    ]
    summary = f"""Measured on an {data['chip']} running macOS {data['os']}. Recording values are
medians across three 15-second captures of a separate, animated AppKit window.

| Measurement | Result |
| --- | ---: |
| Stripped and signed executable | **{size:,} bytes** |
| Idle MCP server, no window selected | {plain:.2f} MiB RSS |
| Window-scoped server, idle → recording | {scoped:.2f} → {recording:.2f} MiB RSS |
| Highest observed recording RSS | {peak:.2f} MiB |
| ScreenCaptureKit deliveries | {rate:.3f} fps |
| Outputs with a fresh source delivery | {fresh:.1%} |
| Hardware H.264 encode and mux | **{encoded:.3f} fps** |
| Mean submission to mux append | {latency:.3f} ms |
| Fully decoded output per take | 900 frames at 1080p60 |"""
    detail, readme = ROOT / "BENCHMARKS.md", ROOT / "README.md"
    full = sub(sub(sub(detail.read_text(), "footprint", footprint), "idle", baseline), "capture", "\n".join(tables))
    full = sub(full, "playback", playback_notes(binary, data))
    intro = sub(readme.read_text(), "measured", summary)
    intro, n = re.subn(r"(?<=Binary )[0-9.]+(?= KB)|(?<=binary-)[0-9.]+(?=%20KB)", f"{size/1000:.3f}", intro)
    assert n == 2
    update(detail, full, args.check)
    update(readme, intro, args.check)


if __name__ == "__main__":
    main()
