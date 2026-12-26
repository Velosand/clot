"""Regression checks against real stored captures. Never synthesize release numbers."""
from copy import deepcopy
import json

from common import BIN, ROOT, evidence


def read(name):
    return json.loads((ROOT / "benchmarks" / (name + ".json")).read_text())


def reject(operation):
    try:
        operation()
    except (ValueError, KeyError):
        return
    raise AssertionError("Invalid evidence was accepted")


baseline = read("demo")
evidence.validate_demo(baseline)
stutter = deepcopy(baseline)
stutter["take"]["largest_source_gap_ms"] = 450
reject(lambda: evidence.validate_demo(stutter))
stutter["take"]["largest_source_gap_ms"] = baseline["take"]["largest_source_gap_ms"]
stutter["take"].update(fresh_output_frames=540, reused_frames=60)
stutter["decode"]["fresh_fraction"] = .9
reject(lambda: evidence.validate_demo(stutter))
short_span = deepcopy(baseline)
short_span["take"]["capture_span_s"] = 9.75
short_span["take"]["capture_fps"] = (short_span["take"]["capture_frames"] - 1) / 9.75
reject(lambda: evidence.validate_demo(short_span))
missing = deepcopy(baseline)
missing["decode"]["visual_checks"]["panel_zoom_x"] = -1
reject(lambda: evidence.validate_take(missing["take"], missing["decode"], 10))
for section, key in [("take", "hardware"), ("take", "capture_fps"),
                     ("decode", "visual_checks"), ("decode", "reader_complete")]:
    broken = deepcopy(baseline)
    del broken[section][key]
    reject(lambda: evidence.validate_take(broken["take"], broken["decode"], 10))

# The original weak run decoded successfully, but included long stretches
# of repeated source images. It must not be trusted as release evidence.
failed = read("first-run")
for case in failed["runs"]:
    reject(lambda: evidence.validate_take(case["take"], case["decode"], 15))

measured = read("measurements")
for case in measured["runs"]:
    evidence.validate_take(case["take"], case["decode"], 15)
if measured["sha256"] == evidence.sha(BIN):
    evidence.film_stats(measured, BIN)
    incomplete = deepcopy(measured)
    incomplete["runs"].pop()
    reject(lambda: evidence.film_stats(incomplete, BIN))
    if failed["sha256"] == measured["sha256"]:
        reject(lambda: evidence.film_stats(failed, BIN))
print("ok • capture receipts, measured runs, missing data and low freshness rejected")

# Recompute the published CPU and RSS statistics from cumulative counters.
usage = read("cpu-rss")
summary = evidence.usage_summary(usage)
assert set(summary) == {"none", "system"}
repeat = read("cpu-rss-repeat")
assert usage["sha256"] == repeat["sha256"] and usage["runs"] != repeat["runs"]
evidence.usage_summary(repeat)
for key in ("median_cpu_pct", "peak_cpu_pct", "median_kib", "peak_kib"):
    broken = deepcopy(usage)
    broken["runs"][0][key] += 1
    reject(lambda: evidence.usage_summary(broken))
for key, value in (("fresh", 100), ("audio", "mic")):
    broken = deepcopy(usage)
    broken["runs"][0][key] = value
    reject(lambda: evidence.usage_summary(broken))
broken = deepcopy(usage)
broken["runs"][0]["samples"][2][0] = 0
reject(lambda: evidence.usage_summary(broken))
broken = deepcopy(usage)
broken["runs"][1]["decode"]["captured_frames"]["mic"] = 1
reject(lambda: evidence.usage_summary(broken))
print("ok • paired recorder CPU/RSS samples, coverage, timing and audio separation")
