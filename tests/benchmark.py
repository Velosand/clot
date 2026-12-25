"""Measure the shipped process, never an instrumented replacement. No personal windows."""
from pathlib import Path
import hashlib
import json
import statistics
import tempfile
import time
from common import BIN, BUILD, Client, Fixture, checked_take, cli, run
from quality import measure as visual_metrics

root = Path(tempfile.mkdtemp(prefix="bench-", dir=BUILD))
doctor = cli("doctor", check=False)
assert doctor["screen_recording"] and doctor["unlocked"] and doctor["hardware_h264"], doctor


def read(*args):
    return run(*args).stdout.decode().strip()


def rss(pid):
    # macOS ps reports RSS in KiB. No child, WindowServer or separate test app is included.
    return int(read("/bin/ps", "-o", "rss=", "-p", pid))


def measure(c, name, args, window=None):
    before = [rss(c.p.pid) for _ in range(5)]
    start = c.call("start_recording", {**args, "out": name+".mp4", "duration": 15})
    samples = []
    t0 = time.monotonic()
    next_sample = 0
    sent = 0
    while time.monotonic()-t0 < 14.85:
        t = time.monotonic()-t0
        if t >= next_sample:
            samples.append([round(t, 4), rss(c.p.pid)])
            next_sample += .125
        if window:
            pos = window.at(t)
            op = "click_cue" if pos.pop("click") else "move_cursor"
            c.call(op, pos)
            sent += 1
            time.sleep(max(0, t0 + sent/90 - time.monotonic()))
        else:
            time.sleep(.008)
    time.sleep(max(0, t0+15.2-time.monotonic()))
    result = c.call("stop_recording")
    assert result["recording_id"] == start["recording_id"]
    info = checked_take(result, expected=900, folder=root/name)
    info["visual_checks"] = visual_metrics(json.loads((root/name/"decode.json").read_text()))
    assert not result.get("warning"), result["warning"]
    info["fresh_fraction"] = result["fresh_output_frames"] / result["frames"]
    info["met_95_percent_fresh_target"] = info["fresh_fraction"] >= .95
    for key in ("path", "recording_id", "window_id"):
        result.pop(key)
    values = [x[1] for x in samples]
    d = dict(case=name, idle_kib=before, idle_median_kib=statistics.median(before),
             median_kib=statistics.median(values), peak_kib=max(values), rss_samples=samples,
             driver_updates=sent, take=result, decode=info)
    print(f"{name} • {result['capture_fps']:.3f} source fps, {result['encode_fps']:.3f} mux fps, "
          f"{result['fresh_output_frames']}/900 fresh • median {d['median_kib']/1024:.2f} MiB", flush=True)
    return d


evidence = dict(os=read("sw_vers", "-productVersion"), build=read("sw_vers", "-buildVersion"),
                chip=read("sysctl", "-n", "machdep.cpu.brand_string"),
                ram_bytes=int(read("sysctl", "-n", "hw.memsize")), binary_bytes=BIN.stat().st_size,
                sha256=hashlib.sha256(BIN.read_bytes()).hexdigest(), runs=[])
for i in range(3):
    with Fixture() as window, Client("--allow-window", str(window.wid), "--output-dir", root) as c:
        time.sleep(.25)
        evidence["runs"].append(measure(c, f"external-{i+1}", {"window_id":window.wid}, window))
    (root/"measurements.json").write_text(json.dumps(evidence, indent=2)+"\n")
with Client("--output-dir", root) as c:
    time.sleep(.25)
    evidence["runs"].append(measure(c, "own-demo", {"demo":True}))
(root/"measurements.json").write_text(json.dumps(evidence, indent=2)+"\n")
print("Measured data in", root / "measurements.json")
for sample in evidence["runs"]:
    ratio = sample["decode"]["fresh_fraction"]
    assert ratio >= .70, f"{sample['case']} live-source coverage {ratio:.1%} is below the 70% floor"
latest = root / "latest-measurements.json"
latest.write_bytes((root/"measurements.json").read_bytes())
latest.replace(BUILD/"latest-measurements.json")
print("Verified local copy in .build/latest-measurements.json")
