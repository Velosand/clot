"""One acceptance policy for capture, benchmark tables, rendering and verification."""
import hashlib
import json
from statistics import median


def sha(path):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for buf in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(buf)
    return digest.hexdigest()


def require(value, message):
    if not value:
        raise ValueError(message)


def validate_take(result, media, seconds):
    count = 60 * seconds
    require(result["backend"] == "ScreenCaptureKit" and result["hardware"] is True,
            "The take needs live ScreenCaptureKit input and hardware encoding.")
    require((result["width"], result["height"], result["fps"], result["codec"]) == (1920, 1080, 60, "h264")
            and (media["width"], media["height"], media["fps"], media["codec"]) == (1920, 1080, 60, "avc1"),
            "Expected 1080p60 H.264 in both the recording and decode reports.")
    require(result["frames"] == media["decoded"] == count and result["duration_s"] == media["duration_s"] == seconds
            and result["bytes"] == media["bytes"] > 0 and not result.get("warning"), "Incomplete take.")
    require(media["reader_complete"] and media["playable"] and not media["black"] and not media["bad_pts"]
            and media["tracks"] == 1 and not media["audio"] and abs(media["first_pts"]) < .00001
            and abs(media["last_pts"] - (count-1)/60) < .00001
            and abs(media["max_step_s"] - 1/60) < .00001, "Bad video timeline or decode.")
    fresh = result["fresh_output_frames"]
    require(fresh + result["reused_frames"] == count and fresh <= result["capture_frames"] + 1
            and fresh <= count and media["fresh_fraction"] == fresh / count, "Inconsistent source counts.")
    require(fresh / count >= .70, f"Only {fresh}/{count} output frames received a fresh source image.")
    require(result["capture_span_s"] > 0 and result["encode_span_s"] > 0 and result["mean_submit_to_mux_ms"] > 0
            and abs((result["capture_frames"] - 1) / result["capture_span_s"] - result["capture_fps"]) < .0001
            and abs((count - 1) / result["encode_span_s"] - result["encode_fps"]) < .0001,
            "Inconsistent encoder or capture measurements.")
    v = media["visual_checks"]
    x = v["panel_initial_x"]
    require(result["clicks"] == 3 and 1150 < x < 1330 and 900 < v["panel_zoom_x"] < x - 110
            and abs(x - v["panel_reset_x"]) < 12 and v["max_zoom_step_px"] < 35
            and v["max_reverse_step_px"] <= 3, "Missing or discontinuous click zoom.")
    require(v["red_probes_before"] > 90 and v["white_probes_after"] > 65 and v["white_probes_end"] > 100
            and v["red_probes_end"] < v["red_probes_before"] * .25
            and v["distinct_sample_hashes_first_second"] >= 12, "Missing or frozen Forma artwork.")


def validate_demo(proof):
    require(proof["tool"] == "record_demo" and proof["take"]["input"] == "demo"
            and proof["take"]["pointer_frames"] == 600, "Expected the built-in MCP demo.")
    validate_take(proof["take"], proof["decode"], 10)
    require(proof["decode"]["fresh_fraction"] >= .95 and proof["take"]["largest_source_gap_ms"] < 100
            and proof["take"]["capture_span_s"] > 9.9,
            "Demo source stuttered. Keep this take for inspection and record a new one for the trailer.")


def capture(path, binary, proof=None):
    if proof is None:
        proof = json.loads(path.with_suffix(".capture.json").read_text())
    require(proof["binary_sha256"] == sha(binary) and proof["demo_sha256"] == sha(path)
            and proof["take"]["bytes"] == path.stat().st_size, "Capture, receipt and release do not match.")
    validate_demo(proof)
    return proof


def validated_runs(data, binary):
    require((data["binary_bytes"], data["sha256"]) == (binary.stat().st_size, sha(binary)),
            "Release differs from the measured binary. Run make benchmark again.")
    runs = data["runs"]
    require([r["case"] for r in runs] == ["external-1", "external-2", "external-3", "own-demo"],
            "Expected three independent window runs and one in-process demo.")
    for row in runs:
        result, media = row["take"], row["decode"]
        validate_take(result, media, 15)
        external = row["case"].startswith("external-")
        require(result["input"] == ("cues" if external else "demo")
                and (row["driver_updates"] > 0) == external, "Unexpected input mode.")
        require(media["met_95_percent_fresh_target"] == (media["fresh_fraction"] >= .95),
                "Inconsistent freshness target.")
        samples = [v for _, v in row["rss_samples"]]
        require(len(samples) >= 100 and min(samples) > 0 and max(samples) == row["peak_kib"]
                and median(samples) == row["median_kib"] and len(row["idle_kib"]) == 5
                and median(row["idle_kib"]) == row["idle_median_kib"] > 0, "Inconsistent memory report.")
    return runs


def film_stats(data, binary):
    external = validated_runs(data, binary)[:3]
    return dict(bytes=binary.stat().st_size, measured=True,
                idle_mib=median(r["idle_median_kib"] for r in external)/1024,
                recording_mib=median(r["median_kib"] for r in external)/1024,
                latency_ms=median(r["take"]["mean_submit_to_mux_ms"] for r in external),
                encode_fps=median(r["take"]["encode_fps"] for r in external))


def usage_stats(samples):
    """Samples are elapsed wall ns, elapsed recorder CPU ns, resident KiB."""
    require(len(samples) == 48 and samples[0][:2] == [0, 0], "Expected 48 paired samples starting at zero.")
    rss = [kib for _, _, kib in samples]
    require(min(rss) > 0, "Invalid resident size.")
    cpu = []
    for i, ((t0, c0, _), (t1, c1, _)) in enumerate(zip(samples, samples[1:]), 1):
        require(t1 > t0 and c1 >= c0 and abs(t1 - i * 125_000_000) < 50_000_000,
                "Invalid process counters or missed sample deadline.")
        cpu.append(100 * (c1 - c0) / (t1 - t0))
    require(median(cpu) > 0, "Missing CPU activity.")
    return dict(median_cpu_pct=median(cpu), peak_cpu_pct=max(cpu), median_kib=median(rss), peak_kib=max(rss))


def usage_summary(data):
    require(data["sample_columns"] == ["elapsed_ns", "recorder_cpu_ns", "rss_kib"], "Unexpected sample units.")
    runs = data["runs"]
    require([r["audio"] for r in runs] == ["none", "system", "system", "none", "none", "system"],
            "Expected three interleaved pairs of recorder runs.")
    for row in runs:
        stats = usage_stats(row["samples"])
        require(all(row[k] == v for k, v in stats.items()), "CPU or RSS does not match the raw samples.")
        d = row["decode"]
        require((d["width"], d["height"], d["fps"], d["codec"]) == (1920, 1080, 60, "avc1")
                and d["decoded"] == 360 and d["video_duration_s"] == 6 and d["reader_complete"]
                and d["playable"] and not d["black"] and not d["bad_pts"] and 252 < row["fresh"] <= 360,
                "Incomplete 1080p60 decode or insufficient live source frames.")
        v = d["opening"]
        require(row["clicks"] == 2 and row["driver_updates"] > 0 and 1150 < v["initial_x"] < 1330
                and 900 < v["zoom_x"] < v["initial_x"] - 110 and v["red_probes"] > 90
                and v["distinct_artwork_hashes"] >= 12, "Missing animation or click zoom in decoded capture.")
        if row["audio"] == "system":
            a = d["audio"]
            require(d["tracks"] == 2 and (a["codec"], a["rate_hz"], a["channels"]) == ("aac ", 48000, 2)
                    and abs(a["end_s"] - 6) < .025 and d["captured_frames"]["system"] > .85 * 288000
                    and d["captured_frames"]["mic"] == 0, "Invalid system audio evidence.")
        else:
            require(d["tracks"] == 1 and not d["audio"], "Expected video only.")
    summary = {}
    for mode in ("none", "system"):
        rows = [r for r in runs if r["audio"] == mode]
        summary[mode] = {key: aggregate(r[key] for r in rows) for key, aggregate in
                         (("median_cpu_pct", median), ("peak_cpu_pct", max),
                          ("median_kib", median), ("peak_kib", max))}
    return summary
