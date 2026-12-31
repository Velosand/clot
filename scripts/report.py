"""Refresh release tables from recorded evidence, or check them with --check."""
from argparse import ArgumentParser
from evidence import film_stats, sha, usage_summary, validate_demo, validated_runs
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


def audio_report(binary, check):
    """Keep local audio evidence separate from the published film's receipts."""
    proof, rss = load("audio"), load("audio-rss")
    size, digest = binary.stat().st_size, sha(binary)
    assert 0 < size < 400_000
    for report in (proof, rss):
        assert report["binary_bytes"] == size and report["sha256"] == digest
    assert proof["os"] == rss["os"]
    checks = proof["checks"]
    for key in ("default", "system", "mic", "both"):
        media = checks[key]
        player = media["playback"]
        assert media["codec"] == "avc1" and media["reader_complete"] and media["playable"]
        assert media["bad_pts"] == media["black"] == player["stalls"] == 0 and player["ended"]
        assert media["decoded"] == 60 * media["video_duration_s"]
        if key == "default":
            assert media["tracks"] == 1 and not media["audio"]
            continue
        sound = media["audio"]
        assert media["tracks"] == 2 and (sound["codec"], sound["channels"], sound["rate_hz"]) == ("aac ", 2, 48000)
        assert abs(sound["start_s"]) < .002 and abs(sound["end_s"] - media["video_duration_s"]) < .025
        if key in ("system", "both"):
            assert media["stereo_signal_at_start_and_end"]
    results = []
    for mode in ("none", "system"):
        rows = [r for r in rss["runs"] if r["audio"] == mode]
        assert len(rows) == 3
        for row in rows:
            values = [value for _, value in row["rss_samples"]]
            assert len(values) >= 45 and min(values) > 0
            assert median(values) == row["median_kib"] and max(values) == row["peak_kib"]
            media = row["decode"]
            assert media["decoded"] == 360 and media["bad_pts"] == media["black"] == 0
            assert media["tracks"] == (1 if mode == "none" else 2)
        results.append((median(r["median_kib"] for r in rows) / 1024, max(r["peak_kib"] for r in rows) / 1024))
    (off, off_peak), (on, on_peak) = results
    summary = f"""The stripped, ad hoc signed arm64 executable is **{size:,} bytes**
({size - 350240:+,} bytes versus v0.1.0). On an {rss['chip']} running macOS {rss['os']},
three six-second 1080p60 runs per mode gave these recorder RSS values.

| Audio | Median RSS | Sampled peak |
| --- | ---: | ---: |
| Off (default) | {off:.2f} MiB | {off_peak:.2f} MiB |
| System, stereo AAC | {on:.2f} MiB | {on_peak:.2f} MiB |

System audio added **{on-off:.2f} MiB** at the median."""
    system = checks["system"]
    audio = system["audio"]
    delta = abs(audio["duration_s"] - system["video_duration_s"]) * 1000
    details = f"""{summary}

The live system test decoded {system['decoded']} H.264 frames and {audio['frames']:,}
stereo AAC frames at 48 kHz. The video and audio tracks differed by
**{delta:.3f} ms**. Default, system, mic and mixed takes all played to the end
with zero stalls and zero invalid video timestamps.

[Live decode and playback](benchmarks/audio.json) · [RSS samples](benchmarks/audio-rss.json)

SHA-256 of `dist/clot` is `{digest}`."""
    notes = ROOT / "BENCHMARKS.md"
    update(notes, sub(notes.read_text(), "audio", details), check)


def usage_report(binary, check):
    data = load("cpu-rss")
    repeat = load("cpu-rss-repeat")
    size, digest = binary.stat().st_size, sha(binary)
    assert 0 < size < 400_000 and data["binary_bytes"] == size and data["sha256"] == digest
    assert all(data[k] == repeat[k] for k in ("sha256", "binary_bytes", "chip", "os"))
    results = usage_summary(data)
    rerun = usage_summary(repeat)

    def cells(row):
        return (f"{row['median_cpu_pct']:.2f}% | {row['peak_cpu_pct']:.2f}% | "
                f"{row['median_kib']/1024:.2f} MiB | {row['peak_kib']/1024:.2f} MiB")

    version, = re.findall(r'(?m)^\s*version:\s*"([^"]+)"', (ROOT / "src/package.blood").read_text())
    summary = f"""The v{version} arm64 executable is **{size:,} bytes** after stripping and ad hoc
signing ({size - 384_864:+,} bytes versus [v0.3.0](https://github.com/isthisben/clot/blob/v0.3.0/BENCHMARKS.md)). On an {data['chip']} running macOS {data['os']},
three six-second 1080p60 H.264 captures per mode gave these results with blur off.

| Recorder | Median CPU | Peak CPU | Median RSS | Peak RSS |
| --- | ---: | ---: | ---: | ---: |
| Video only | {cells(results['none'])} |
| System audio | {cells(results['system'])} |

100% CPU means one logical core. Medians are the median of three run
medians. Peaks are the highest individual samples across the three runs.
CPU is averaged over each roughly 125 ms interval."""
    lines = [summary, "", "### Individual runs in capture order", "",
             "| Run | Audio | Median CPU | Peak CPU | Median RSS | Peak RSS | Fresh frames | Late frames |",
             "| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |"]
    for i, row in enumerate(data["runs"], 1):
        lines.append(f"| {i} | {row['audio']} | {cells(row)} | {row['fresh']}/360 | {row['late']} |")
    lines += ["", "All 2,160 video frames decoded with zero black frames or invalid timestamps.",
              "[Raw CPU, RSS and decode results](benchmarks/cpu-rss.json)", "",
              f"SHA-256 of `dist/clot` is `{digest}`.", "",
              "### Clean rebuild check", "",
              "A clean rebuild produced a byte-identical executable and archive.",
              "The table below shows a second set of six captures with that rebuild.",
              "The README reports the first validated series above.", "",
              "| Recorder | Median CPU | Peak CPU | Median RSS | Peak RSS |",
              "| --- | ---: | ---: | ---: | ---: |",
              f"| Video only | {cells(rerun['none'])} |",
              f"| System audio | {cells(rerun['system'])} |", "",
              "All 2,160 repeat frames decoded with valid timestamps.",
              f"The recorder ran more than one frame interval late on "
              f"{sum(r['late'] for r in repeat['runs'])} of 2,160 ticks.",
              "[Raw repeat measurements](benchmarks/cpu-rss-repeat.json)"]
    readme, notes = ROOT / "README.md", ROOT / "BENCHMARKS.md"
    intro = sub(readme.read_text(), "usage", summary)
    intro, n = re.subn(r"(?<=Binary )[0-9.]+(?= KB)|(?<=binary-)[0-9.]+(?=%20KB)", f"{size/1000:.3f}", intro)
    assert n == 2
    update(readme, intro, check)
    update(notes, sub(notes.read_text(), "usage", "\n".join(lines)), check)


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    binary, archive = DIST / "clot", DIST / "clot-macos-arm64.tar.gz"
    size, packed = binary.stat().st_size, archive.stat().st_size
    digest = sha(binary)
    if digest == load("audio")["sha256"]:
        audio_report(binary, args.check)
        return
    if digest != load("measurements")["sha256"]:
        usage_report(binary, args.check)
        return
    # The original launch film and its archived receipts use v0.1.0.
    assert 0 < size < 400_000
    idle, data, kap = load("idle"), load("measurements"), load("kap-arm64")
    assert idle["sha256"] == digest and len(idle["runs"]) == 5
    for phase in ("idle", "after_512_pings"):
        assert idle[f"{phase}_median_kib"] == median(median(r[phase+"_kib"]) for r in idle["runs"])
    plain, ping = idle["idle_median_kib"] / 1024, idle["after_512_pings_median_kib"] / 1024
    runs = validated_runs(data, binary)
    external = runs[:3]
    rate = median(r["take"]["capture_fps"] for r in external)
    encoded = median(r["take"]["encode_fps"] for r in external)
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
    detail = ROOT / "BENCHMARKS.md"
    full = sub(sub(sub(detail.read_text(), "footprint", footprint), "idle", baseline), "capture", "\n".join(tables))
    full = sub(full, "playback", playback_notes(binary, data))
    update(detail, full, args.check)


if __name__ == "__main__":
    main()
