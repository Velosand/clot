"""Measure audio overhead with matched, fresh MCP processes on owned windows."""
from pathlib import Path
import json
from statistics import median
import tempfile
import time

from audio import verify
from common import BIN, BUILD, Client, Fixture, cli, evidence, run


def measure(root, mode):
    with Fixture() as window, Client("--allow-window", str(window.wid), "--output-dir", root) as c:
        args = dict(window_id=window.wid, duration=6)
        if mode != "none":
            args["audio"] = mode
        start = c.call("start_recording", args)
        samples = []
        t0 = time.monotonic()
        tick = 0
        while time.monotonic() - t0 < 5.9:
            t = time.monotonic() - t0
            if t >= len(samples) / 8:
                rss = int(run("/bin/ps", "-o", "rss=", "-p", c.p.pid).stdout)
                samples.append([round(t, 4), rss])
            pos = window.at(t)
            c.call("click_cue" if pos.pop("click") else "move_cursor", pos)
            tick += 1
            time.sleep(max(0, t0 + tick / 90 - time.monotonic()))
        time.sleep(max(0, t0 + 6.1 - time.monotonic()))
        take = c.call("stop_recording")
        assert take["recording_id"] == start["recording_id"]
    info = verify(take, mode, 360)
    assert len(samples) >= 45 and take["fresh_output_frames"] > .7 * 360
    values = [kib for _, kib in samples]
    return dict(audio=mode, median_kib=median(values), peak_kib=max(values), rss_samples=samples,
                fresh=take["fresh_output_frames"], late=take["late_by_frame"], decode=info)


def main():
    status = cli("doctor", check=False)
    assert status["unlocked"] and status["screen_recording"] and status["hardware_h264"]
    report = dict(sha256=evidence.sha(BIN), binary_bytes=BIN.stat().st_size, os=status["macos"],
                  chip=run("sysctl", "-n", "machdep.cpu.brand_string").stdout.decode().strip(), runs=[])
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        for mode in ("none", "system", "system", "none", "none", "system"):
            row = measure(Path(folder), mode)
            report["runs"].append(row)
            print(f"{mode} • median {row['median_kib']/1024:.2f} MiB • peak {row['peak_kib']/1024:.2f} MiB",
                  flush=True)
    for mode in ("none", "system"):
        values = [r["median_kib"] for r in report["runs"] if r["audio"] == mode]
        print(f"{mode} • median of three medians {median(values)/1024:.2f} MiB")
    (BUILD / "latest-audio-rss.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
