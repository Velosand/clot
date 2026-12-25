"""Generated surface smoke tests. Deliberately separate from live capture."""
from pathlib import Path
import tempfile
from common import BUILD, inspect, play, run

root = Path(tempfile.mkdtemp(prefix="media-", dir=BUILD))
print(run(BUILD / "render-test", root).stdout.decode(), end="")
for i, (w, fps, codec) in enumerate([(1920, 60, "avc1"), (3840, 30, "avc1"), (1920, 24, "hvc1")]):
    path = root / f"patch-{i}.mp4"
    report = inspect(path)
    assert (report["width"], report["fps"], report["codec"], report["decoded"]) == (w, fps, codec, 20)
    playback = play(path)
    assert playback["frames_observed"] >= 15, playback
assert not list(root.glob(".clot.*")), "staging directory leaked"
print(f"ok • full decode, timestamps, normal-speed AVPlayer and staging cleanup ({root.name})")
