#!/usr/bin/env python3
"""Native render driver. Run video/render.sh from any working directory."""
from argparse import ArgumentParser
from array import array
import hashlib
import json
from pathlib import Path
import shutil
from statistics import median
import subprocess as sp
import tempfile
import time
import wave

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
BUILD = ROOT/".build"
DIST = ROOT/"dist"
CONFIG = json.loads((HERE/"film.config.json").read_text())


def sha(path):
    with open(path, "rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest() if hasattr(hashlib, "file_digest") else hashlib.sha256(f.read()).hexdigest()


def save(path, data):
    path.write_text(json.dumps(data, indent=2)+"\n")


def run(*cmd, timeout=180, **opts):
    return sp.run([str(x) for x in cmd], check=True, timeout=timeout, **opts)


def prepare(work):
    run("python3", HERE/"brand.py", "--check", "--header", work/"brand.h")
    run("python3", HERE/"config.py", work/"timing.h")
    flags = ["xcrun", "clang", "-O3", "-Wall", "-Wextra", "-Werror", "-I", work, "-mmacosx-version-min=15.0"]
    run(*flags, HERE/"score.c", "-o", work/"score")
    frameworks = "Foundation CoreGraphics CoreText ImageIO AVFoundation VideoToolbox CoreVideo CoreMedia QuartzCore"
    run(*flags, "-fobjc-arc", "-Wno-deprecated-declarations", HERE/"art.m", HERE/"export.m",
        *[arg for name in frameworks.split() for arg in ("-framework", name)], "-o", work/"renderer")
    run(*flags, "-fobjc-arc", "-Wno-unused-parameter", HERE/"sheet.m", "-framework", "AppKit",
        "-framework", "Foundation", "-o", work/"sheet")
    run("make", "-C", ROOT, ".build/inspect", ".build/play", stdout=sp.DEVNULL)


def soundtrack(work, custom):
    wav = work/"score.wav"
    if custom:
        run("/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16@48000", "-c", "2", custom.resolve(), wav)
    else:
        run(work/"score", wav)
    with wave.open(str(wav), "rb") as source:
        if (source.getframerate(), source.getnchannels(), source.getsampwidth()) != (48000, 2, 2):
            raise SystemExit("Cannot convert this soundtrack to stereo 48 kHz PCM.")
        samples = array("h", source.readframes(CONFIG["duration"]*48000))
    length = CONFIG["duration"]*48000*2
    if not samples or not max(abs(v) for v in samples):
        raise SystemExit("The audio source is empty or silent.")
    if custom:
        # Trim long files. Give a short file a clean tail and silence, never repeat it.
        edge = min(4800*2, len(samples))
        gain = min(1., 27000/max(map(abs, samples)))
        for i in range(len(samples)):
            samples[i] = round(samples[i]*gain*min(1, (len(samples)-1-i)/edge))
        samples.extend([0]*(length-len(samples)))
    if len(samples) != length:
        raise SystemExit("Incorrect synthesized score length.")
    path = work/"audio.s16le"
    path.write_bytes(samples.tobytes())
    return path


def measurements(binary, file, allow_missing):
    stats = dict(bytes=binary.stat().st_size, measured=False)
    if not file.exists() and allow_missing:
        return stats
    if not file.exists():
        raise SystemExit("No live benchmark results. Run make benchmark and pass --measurements PATH.")
    data = json.loads(file.read_text())
    if data["binary_bytes"] != stats["bytes"]:
        raise SystemExit("Release size differs from the measured build. Run make benchmark again.")
    if data["sha256"] != sha(binary):
        raise SystemExit("Release hash differs from the measured binary. Pass its matching --measurements file.")
    runs = [r for r in data["runs"] if r["case"].startswith("external-")]
    if len(runs) < 3 or any(r["take"]["hardware"] is not True or r["take"]["frames"] != 900 or
                            r["take"]["backend"] != "ScreenCaptureKit" or r["take"]["codec"] != "h264" or
                            r["take"].get("warning") or r["take"]["capture_frames"] < 2 or
                            r["decode"]["decoded"] != 900 or r["decode"]["width"] != 1920 or
                            r["decode"]["height"] != 1080 or r["decode"]["fps"] != 60 or
                            not r["decode"]["reader_complete"] or not r["decode"]["playable"] or
                            r["decode"]["black"] or r["decode"]["bad_pts"] for r in runs):
        raise SystemExit("Incomplete 1080p60 benchmark evidence.")
    stats.update(measured=True, idle_mib=median(r["idle_median_kib"] for r in runs)/1024,
                 recording_mib=median(r["median_kib"] for r in runs)/1024,
                 latency_ms=median(r["take"]["mean_submit_to_mux_ms"] for r in runs),
                 encode_fps=median(r["take"]["encode_fps"] for r in runs))
    return stats


def verify_take(path, binary):
    receipt = path.with_suffix(".capture.json")
    if not receipt.is_file():
        raise SystemExit("The launch edit requires an unedited capture and its .capture.json. Run make demo.")
    proof = json.loads(receipt.read_text())
    take = proof["take"]
    if (proof["binary_sha256"] != sha(binary) or proof["demo_sha256"] != sha(path) or
            take["backend"] != "ScreenCaptureKit" or not take["hardware"] or
            take.get("warning") or take["clicks"] != 3 or take["capture_frames"] < 2 or
            take["frames"] != 600 or take["fps"] != 60):
        raise SystemExit("The take, capture evidence and current release do not match.")


def main():
    parser = ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    for flag, text in [("layout", "review stills with missing inputs clearly marked"),
                       ("timing", "review 32 seconds of motion and sound with marked data and footage slots"),
                       ("stills", "review finished frames and contact sheet"),
                       ("smoke", "five-second opening with actual H.264 and AAC"),
                       ("draft", "half-resolution 30 fps proof")]:
        modes.add_argument("--"+flag, action="store_true", help=text)
    parser.add_argument("--audio", type=Path, help="custom local track, converted by macOS, trimmed or padded to 32s")
    parser.add_argument("--demo", type=Path, default=DIST/"clot-real-demo.mp4")
    parser.add_argument("--measurements", type=Path, default=ROOT/"benchmarks/measurements.json")
    parser.add_argument("--out", type=Path, help="new .mp4 output path, defaults to dist/clot-launch.mp4 on final")
    args = parser.parse_args()
    mode = next((name for name in ("layout","timing","stills","smoke","draft") if getattr(args, name)), "final")
    started = time.monotonic()
    binary = DIST/"clot"
    if not binary.is_file():
        raise SystemExit("Build clot first with make release.")
    BUILD.mkdir(exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix="film-"+mode+"-", dir=BUILD))
    stills = mode in ("layout","stills")
    final = mode == "final"
    if args.out and (stills or mode == "timing"):
        parser.error("Layouts and timing proofs stay in the local build folder")
    output = args.out or (DIST/"clot-launch.mp4" if final else work/(mode+".mp4"))
    if output.suffix.lower() != ".mp4" or output.resolve() == args.demo.resolve():
        parser.error("Use a separate .mp4 output path")
    if args.out and output.exists():
        parser.error("--out must be a new file")
    proof = mode in ("timing", "smoke")
    stats = (dict(bytes=binary.stat().st_size, measured=False) if proof else
             measurements(binary, args.measurements, mode == "layout"))
    save(work/"stats.json", stats)
    demo = args.demo if args.demo.is_file() and not proof else "-"
    if demo == "-" and mode != "layout" and not proof:
        raise SystemExit("Missing real 10-second recording. Run make demo first.")
    if demo != "-":
        verify_take(demo, binary)
    prepare(work)
    if stills:
        run(work/"renderer", mode, work, work/"stats.json", demo, "-")
        run(work/"sheet", work, work/"contact-sheet.png")
        print(work/"contact-sheet.png")
        return
    pcm = soundtrack(work, args.audio)
    temp = work/"render.mp4"
    run(work/"renderer", mode, temp, work/"stats.json", demo, pcm, timeout=480)
    info = json.loads(run(BUILD/"inspect", temp, stdout=sp.PIPE).stdout)
    fps, frames = (30,960) if mode == "draft" else (60,300 if mode=="smoke" else 1920)
    if (info["decoded"], info["fps"], info["codec"], info["audio"].get("codec")) != (frames, fps, "avc1", "aac "):
        raise SystemExit(f"Unexpected output format: {info}")
    if info["audio"]["sample_peak_dbfs"] >= 0 or abs(info["audio"]["end_s"]-frames/fps) > .05:
        raise SystemExit(f"Audio headroom or duration check failed: {info['audio']}")
    if not output.parent.is_dir():
        raise SystemExit(f"Missing output directory: {output.parent}")
    if args.out:
        with output.open("xb") as target, temp.open("rb") as source:
            shutil.copyfileobj(source, target)
    else:
        temp.replace(output)
    receipt = dict(mode=mode, video_sha256=sha(output), binary_sha256=sha(binary),
                   demo_sha256=sha(demo) if demo!="-" else None, seconds_to_render_and_decode=round(time.monotonic()-started,3),
                   audio_source="custom" if args.audio else "original synth", pcm_sha256=sha(pcm),
                   measurements_sha256=sha(args.measurements) if stats["measured"] else None,
                   stats=stats, decode=info, seed=CONFIG["seed"], fps=fps, bpm=CONFIG["bpm"],
                   sources={p.name:sha(p) for p in sorted(HERE.iterdir()) if p.is_file()})
    receipt_path = DIST/"receipt.json" if final and not args.out else work/"receipt.json"
    save(receipt_path, receipt)
    print(output)
    print(receipt_path)


if __name__ == "__main__":
    main()
