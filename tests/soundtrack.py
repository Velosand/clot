"""Check a real --audio substitution without changing the release movie."""
from array import array
import math
from pathlib import Path
import tempfile
import wave

from common import BUILD, ROOT, inspect, run


def main():
    directory = Path(tempfile.mkdtemp(prefix="test-audio-", dir=BUILD))
    video = ROOT / "video"
    score = directory / "score"
    run("python3", video / "config.py", directory / "timing.h")
    run("xcrun", "clang", "-O3", "-I", directory, video / "score.c", "-o", score)
    run(score, directory / "synth.wav")
    # Use a later section of our original score as a deliberately different intro.
    replacement = directory / "replacement.wav"
    with wave.open(str(directory / "synth.wav"), "rb") as source:
        source.setpos(11 * 48000)
        data = source.readframes(2 * 48000)
    with wave.open(str(replacement), "wb") as target:
        target.setparams((2, 2, 48000, 0, "NONE", "not compressed"))
        target.writeframes(data)

    path = directory / "alternate.mp4"
    run(video / "render.sh", "--smoke", "--audio", replacement, "--out", path, timeout=180)
    report = inspect(path)
    assert report["decoded"] == 300 and report["tracks"] == 2 and report["audio"]["frames"] == 240000
    pcm = directory / "decoded.wav"
    run("/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16@48000", "-c", 2, path, pcm)
    with wave.open(str(pcm), "rb") as audio:
        assert audio.getnframes() == 240000
        decoded = array("h", audio.readframes(audio.getnframes()))
    start, end = 4800, 170000
    x, y = array("h", data)[start:end:7], decoded[start:end:7]
    norm = math.sqrt(sum(a*a for a in x) * sum(b*b for b in y))
    correlation = sum(a*b for a, b in zip(x, y)) / norm
    assert correlation > .98 and max(map(abs, decoded[210000:])) <= 1, correlation
    existing = run(video / "render.sh", "--smoke", "--out", path, check=False)
    assert existing.returncode and b"--out must be a new file" in existing.stderr
    print(f"ok • alternate soundtrack correlation {correlation:.5f}, silent tail and no overwrite")


if __name__ == "__main__":
    main()
