"""Real, local ScreenCaptureKit takes. Only --microphone opens the mic."""
from argparse import ArgumentParser
from array import array
import json
import math
from pathlib import Path
import tempfile
import time
import wave

from common import BIN, BUILD, Client, Fixture, cli, evidence, inspect, play, run


def signal(path):
    # Very quiet, distinct L/R tones from the app that owns the test window.
    # This also catches channel swaps and a muxer that only emits silence.
    with wave.open(str(path), "wb") as w:
        w.setparams((2, 2, 48000, 0, "NONE", ""))
        w.writeframes(array("h", (round(40 * math.sin(2 * math.pi * f * i / 48000))
                                  for i in range(48000) for f in (997, 1499))).tobytes())


def check_signal(path, folder, mixed=False):
    pcm = folder / (Path(path).stem + "-decoded.wav")
    run("/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16@48000", "-c", 2, path, pcm)
    with wave.open(str(pcm)) as w:
        samples = array("h", w.readframes(w.getnframes()))
    for part in (samples[:19200], samples[-19200:]):
        for ch, freq in enumerate((997, 1499)):
            def level(x):
                phase = 2 * math.pi * freq / 48000
                return 2 * math.hypot(*(sum(v * fn(phase * i) for i, v in enumerate(x))
                                        for fn in (math.cos, math.sin))) / len(x)
            left, right = part[ch::2], part[1-ch::2]
            if mixed:
                # The default mono mic is centered. Check for the stereo
                # fixture in the difference signal, even over room noise.
                assert level([x-y for x, y in zip(left, right)]) > 5, (ch, freq)
            else:
                assert level(left) > 10 and level(right) < level(left) / 3, (ch, freq)


def verify(take, mode, frames=None, playback=False, folder=None):
    assert "warning" not in take and take["hardware"] and take["backend"] == "ScreenCaptureKit", take
    assert take.get("audio", "none") == mode
    info = inspect(take["path"], folder=folder)
    assert info["codec"] == "avc1" and info["decoded"] == take["frames"] and info["first_pts"] == 0
    assert not frames or info["decoded"] == frames, info
    for step in ("min_step_s", "max_step_s") if info["decoded"] > 1 else ():
        assert abs(info[step] - 1 / take["fps"]) < .00004, info
    assert abs(info["video_duration_s"] - take["duration_s"]) < .00004
    audio = info["audio"]
    if mode == "none":
        assert info["tracks"] == 1 and not audio and "audio_frames" not in take
    else:
        assert info["tracks"] == 2 and audio["codec"] == "aac " and audio["channels"] == 2
        assert audio["rate_hz"] == 48000 and abs(audio["start_s"]) < .002
        for end in (audio["duration_s"], audio["end_s"], audio["frames"] / 48000):
            assert abs(end - info["video_duration_s"]) < .025, info
        for source in ("system", "mic"):
            count = take["audio_frames"][source]
            if mode in (source, "both"):
                assert count > .85 * 48000 * take["duration_s"], (source, count, take)
            else:
                assert count == 0, take
        info["captured_frames"] = take["audio_frames"]
    if playback:
        player = play(take["path"])
        assert player["frames_observed"] >= .95 * info["decoded"] and player["largest_gap_s"] < .085, player
        info["playback"] = player
    print(f"ok • {mode} • {info['decoded']} video frames • {audio.get('frames', 0)} stereo AAC frames", flush=True)
    return info


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--microphone", action="store_true", help="Also make and discard two brief mic takes")
    args = parser.parse_args()
    doctor = cli("doctor", check=False)
    assert doctor["unlocked"] and doctor["screen_recording"] and doctor["hardware_h264"], doctor
    assert doctor["microphone"] in ("authorized", "denied", "restricted", "not_determined")
    checks = {}
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        root = Path(folder)
        silent = cli("demo", "--duration", 3, "--out", root / "silent.mp4")
        checks["default"] = verify(silent, "none", 180, True)
        tone = root / "tone.wav"
        signal(tone)
        with Fixture(tone) as window:
            system = cli("record", "--window", window.wid, "--no-pointer", "--audio=system",
                         "--duration", 3, "--out", root / "system.mp4")
        checks["system"] = verify(system, "system", 180, True)
        check_signal(system["path"], root)
        checks["system"]["stereo_signal_at_start_and_end"] = True
        with Client("--output-dir", root) as c:
            start = c.call("start_recording", dict(demo=True, audio="system", out="manual.mp4"))
            assert c.rpc("ping")["result"] == {}
            time.sleep(.65)
            stop = c.call("stop_recording")
            assert start["recording_id"] == stop["recording_id"] and c.call("stop_recording") == stop
            checks["start_stop"] = verify(stop, "system")
            timed = c.call("record_demo", dict(audio="system", fps=59, duration=1.35, out="timed.mp4"))
            checks["one_shot"] = verify(timed, "system", 80)
            slow = c.call("record_demo", dict(audio="system", fps=1, duration=1, out="slow.mp4"))
            checks["one_fps"] = verify(slow, "system", 1)
            off = c.call("record_demo", dict(audio="none", duration=.5, out="off.mp4"))
            checks["explicit_none"] = verify(off, "none", 30)
            if doctor["microphone"] != "authorized":
                for mode in ("both", "mic"):
                    failure = c.call("record_demo", dict(audio=mode, duration=.1), fail=True)
                    assert "Microphone" in failure["error"] and c.rpc("ping")["result"] == {}
        if args.microphone:
            mic = cli("demo", "--mic", "--duration", 1.5, "--out", root / "mic.mp4", timeout=45)
            checks["mic"] = verify(mic, "mic", 90, True)
            with Fixture(tone) as window, Client("--output-dir", root, "--allow-window", str(window.wid)) as c:
                both = c.call("record_demo", dict(window_id=window.wid, audio="both", duration=1.5, out="both.mp4"))
            checks["both"] = verify(both, "both", 90, True)
            check_signal(both["path"], root, mixed=True)
            checks["both"]["stereo_signal_at_start_and_end"] = True
            assert checks["both"]["audio"]["sample_peak_dbfs"] < 0
    report = dict(sha256=evidence.sha(BIN), binary_bytes=BIN.stat().st_size, os=doctor["macos"], checks=checks)
    (BUILD / "latest-audio.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
