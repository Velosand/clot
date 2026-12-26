"""Paired CPU and RSS on fresh recorder processes, recording only owned windows."""
from ctypes import CDLL, POINTER, byref, c_int, c_uint64
import json
from pathlib import Path
import tempfile
import time

from audio import verify
from common import BIN, BUILD, Client, Fixture, cli, evidence, run
from quality import opening

sample_usage = CDLL(str(BUILD / "usage.dylib")).sample_usage
sample_usage.argtypes = [c_int, POINTER(c_uint64), POINTER(c_uint64)]
sample_usage.restype = c_int


def counters(pid):
    cpu, rss = c_uint64(), c_uint64()
    before = time.monotonic_ns()
    if sample_usage(pid, byref(cpu), byref(rss)):
        raise RuntimeError("Unable to read macOS recorder CPU time and RSS")
    return (before + time.monotonic_ns()) // 2, cpu.value, rss.value


def measure(root, mode):
    with Fixture("--benchmark") as window, Client("--allow-window", str(window.wid), "--output-dir", root) as c:
        args = dict(window_id=window.wid, duration=6, res="1080p", fps=60, codec="h264")
        if mode != "none":
            args["audio"] = mode
        start = c.call("start_recording", args)
        # Match the original 8 Hz RSS schedule. The first reading is the CPU
        # baseline. Stop sampling before automatic finalization at six seconds.
        wall0, cpu0, rss = counters(c.p.pid)
        samples = [[0, 0, rss]]
        t0 = wall0 / 1e9
        tick = 0
        while time.monotonic() - t0 < 5.9:
            t = time.monotonic() - t0
            if t >= len(samples) / 8:
                wall, cpu, rss = counters(c.p.pid)
                samples.append([wall - wall0, cpu - cpu0, rss])
            pos = window.at(t)
            c.call("click_cue" if pos.pop("click") else "move_cursor", pos)
            tick += 1
            time.sleep(max(0, t0 + tick / 90 - time.monotonic()))
        time.sleep(max(0, t0 + 6.1 - time.monotonic()))
        take = c.call("stop_recording")
        assert take["recording_id"] == start["recording_id"]
    info = verify(take, mode, 360, folder=root)
    info["opening"] = opening(json.loads((root / "decode.json").read_text()))
    assert take["clicks"] == 2 and take["input"] == "cues"
    return dict(audio=mode, **evidence.usage_stats(samples), samples=samples,
                fresh=take["fresh_output_frames"], late=take["late_by_frame"],
                source_fps=take["capture_fps"], encode_fps=take["encode_fps"],
                driver_updates=tick, clicks=take["clicks"], decode=info)


def describe(stats):
    return (f"CPU {stats['median_cpu_pct']:.2f}% median, {stats['peak_cpu_pct']:.2f}% peak • "
            f"RSS {stats['median_kib']/1024:.2f} MiB median, {stats['peak_kib']/1024:.2f} MiB peak")


def main():
    status = cli("doctor", check=False)
    assert status["unlocked"] and status["screen_recording"] and status["hardware_h264"]
    report = dict(sha256=evidence.sha(BIN), binary_bytes=BIN.stat().st_size, os=status["macos"],
                  chip=run("sysctl", "-n", "machdep.cpu.brand_string").stdout.decode().strip(),
                  sample_columns=["elapsed_ns", "recorder_cpu_ns", "rss_kib"], runs=[])
    # Preserve diagnostic counters from interrupted/low-freshness series.
    # Only a complete validated series can replace the latest report.
    with tempfile.NamedTemporaryFile(prefix="cpu-rss-", suffix=".json", dir=BUILD, delete=False) as out:
        receipt = Path(out.name)
    print(f"Raw samples in {receipt}", flush=True)
    for mode in ("none", "system", "system", "none", "none", "system"):
        with tempfile.TemporaryDirectory(dir=BUILD) as folder:
            row = measure(Path(folder), mode)
        report["runs"].append(row)
        receipt.write_text(json.dumps(report, indent=2) + "\n")
        print(f"{mode} • {row['fresh']}/360 fresh • {describe(row)}", flush=True)
    for mode, stats in evidence.usage_summary(report).items():
        print(f"{mode} • three runs • {describe(stats)}")
    assert report["sha256"] == evidence.sha(BIN), "Recorder changed during the benchmark."
    receipt.replace(BUILD / "latest-cpu-rss.json")


if __name__ == "__main__":
    main()
