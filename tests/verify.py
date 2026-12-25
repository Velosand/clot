"""Verify the exact MP4s on disk. A successful transcode alone is insufficient."""
from argparse import ArgumentParser
from array import array
import hashlib
import json
import math
from pathlib import Path
import shutil
import tempfile
import wave
from common import BIN, BUILD, ROOT, inspect, play, run
from quality import measure

DIST = ROOT/"dist"
cfg = json.loads((ROOT/"video/film.config.json").read_text())


def sha(path):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for buf in iter(lambda: source.read(1024*1024), b""):
            digest.update(buf)
    return digest.hexdigest()


def verify_score(path, receipt, build):
    """Rebuild the original PCM and check that AAC priming hasn't shifted the edit."""
    header = build / "timing.h"
    run("python3", ROOT/"video/config.py", header)
    run("xcrun", "clang", "-O3", "-I", build, "-mmacosx-version-min=15.0",
        ROOT/"video/score.c", "-o", build/"score")
    run(build/"score", build/"original.wav")
    run("/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16@48000", "-c", 2, path, build/"decoded.wav")
    def samples(name):
        with wave.open(str(build/name), "rb") as stream:
            assert (stream.getnframes(), stream.getnchannels(), stream.getframerate()) == (1536000, 2, 48000)
            return array("h", stream.readframes(stream.getnframes()))
    source, decoded = samples("original.wav"), samples("decoded.wav")
    assert hashlib.sha256(source.tobytes()).hexdigest() == receipt["pcm_sha256"]
    def similarity(shift):
        x = source[4800:-4800:19]
        y = decoded[4800+shift:len(source)-4800+shift:19]
        return sum(a*b for a,b in zip(x,y)) / math.sqrt(sum(a*a for a in x) * sum(b*b for b in y))
    corr = dict(in_sync=similarity(0), frame_early=similarity(-1600), frame_late=similarity(1600))
    assert corr["in_sync"] > .98 and max(corr["frame_early"],corr["frame_late"]) < .8, corr
    print(f"score • {corr['in_sync']:.5f} correlation at zero offset • full 48 kHz stereo timeline")
    return corr


def check(path, kind, folder, sample):
    media = inspect(path, folder, sample)
    duration = 10 if kind=="demo" else 32
    fps = 30 if kind=="draft" else 60
    assert (media["width"], media["height"]) == ((960,540) if fps==30 else (1920,1080)), media
    assert media["codec"]=="avc1" and media["fps"]==fps and media["decoded"]==duration*fps, media
    assert abs(media["duration_s"]-duration)<.001 and abs(media["first_pts"])<.00001
    assert abs(media["last_pts"]-duration+1/fps)<.00001
    assert abs(media["max_step_s"]-1/fps)<.00001
    if kind=="demo":
        assert not media["audio"] and media["tracks"]==1
        media["motion"] = measure(json.loads((folder/"decode.json").read_text()))
    else:
        audio=media["audio"]
        assert media["tracks"]==2 and audio["codec"]=="aac " and audio["channels"]==2
        assert audio["rate_hz"]==48000 and abs(audio["start_s"])<.001 and abs(audio["end_s"]-duration)<.025
        assert -70<audio["rms_dbfs"]<0 and audio["sample_peak_dbfs"]<0, audio
        rows=json.loads((folder/"decode.json").read_text())
        start,end=cfg["scenes"][4]["cuts"]
        # The right-hand panel has to change throughout the recorded sequence.
        for n in range(start, end, 60):
            part = rows[n*fps//60:min(n+60,end)*fps//60]
            assert len({r[7] for r in part}) >= len(part)*.5, f"Static inset at {n/60:.1f} s"
    print(f"{kind} • decoded {media['decoded']} frames • normal-speed AVPlayer next",flush=True)
    playback=play(path)
    assert playback["frames_observed"] >= duration*fps*.97, playback
    assert playback["first_pts"]<=.05 and playback["last_pts"]>=duration-.06, playback
    assert abs(playback["elapsed_s"]-duration)<3, playback
    assert playback["largest_gap_s"] < .085, playback
    print(f"{kind} • {playback['frames_observed']} player observations • no stalls or black frames",flush=True)
    return dict(sha256=sha(path), decode=media, playback=playback)


def main():
    parser=ArgumentParser()
    parser.add_argument("--draft",type=Path)
    parser.add_argument("--demo-only",action="store_true")
    parser.add_argument("--measurements", type=Path, help="custom benchmark evidence used to render the film")
    args=parser.parse_args()
    build = Path(tempfile.mkdtemp(prefix="review-",dir=BUILD))
    sheet = build/"contact"
    run("xcrun","clang","-O2","-fobjc-arc",ROOT/"video/sheet.m","-framework","AppKit","-framework","Foundation","-o",sheet)
    proof = dict(binary_sha256=sha(BIN))
    if args.draft:
        proof["draft"]=check(args.draft,"draft",build/"draft",sorted(set(i//2 for i in cfg["stills"])))
        run(sheet,build/"draft",build/"draft.png")
    else:
        stills=[0,24,61,77,80,85,92,104,121,147,178,205,238,248,255,269,290,322,350,386,421,433,455,504,554,599]
        proof["demo"]=check(DIST/"clot-real-demo.mp4","demo",build/"demo",stills)
        capture = json.loads((DIST/"clot-real-demo.capture.json").read_text())
        assert capture["binary_sha256"] == proof["binary_sha256"]
        assert capture["demo_sha256"] == proof["demo"]["sha256"]
        assert capture["take"]["hardware"] and capture["take"]["backend"] == "ScreenCaptureKit"
        assert capture["take"]["clicks"] == 3 and capture["take"]["capture_frames"] > 0
        assert capture["take"]["frames"] == 600 and not capture["take"].get("warning")
        run(sheet,build/"demo",build/"demo.png")
        if not args.demo_only:
            receipt=json.loads((DIST/"receipt.json").read_text())
            assert receipt["binary_sha256"]==proof["binary_sha256"]
            assert receipt["demo_sha256"]==proof["demo"]["sha256"]
            candidates = ([args.measurements] if args.measurements else
                          [ROOT/"benchmarks/measurements.json", BUILD/"latest-measurements.json"])
            assert any(p.is_file() and receipt["measurements_sha256"] == sha(p) for p in candidates), \
                "Missing matching benchmark evidence. Pass --measurements PATH."
            proof["launch"]=check(DIST/"clot-launch.mp4","launch",build/"launch",cfg["stills"])
            assert receipt["video_sha256"]==proof["launch"]["sha256"]
            if receipt["audio_source"] == "original synth":
                proof["launch"]["audio_correlation"] = verify_score(DIST/"clot-launch.mp4", receipt, build)
            run(sheet,build/"launch",build/"launch.png")
            shutil.copyfile(build/"launch"/f"frame-{cfg['posterFrame']:04d}.png",DIST/"poster.png")
            shutil.copyfile(build/"demo.png",DIST/"demo-frames.png")
            shutil.copyfile(build/"launch.png",DIST/"launch-frames.png")
    dest = build if args.draft or args.demo_only else DIST
    (dest/"verification.json").write_text(json.dumps(proof,indent=2)+"\n")
    print(f"Review frames in {build}\nResults in {dest/'verification.json'}")


if __name__=="__main__":
    main()
