"""Generated surface smoke tests. Deliberately separate from live capture."""
from pathlib import Path
import tempfile
from common import BUILD, inspect, play, run

root = Path(tempfile.mkdtemp(prefix="media-", dir=BUILD))
result = run(BUILD / "render-test", root, check=False)
assert result.returncode == 0, result.stderr.decode()
print(result.stdout.decode(), end="")
recovered, = root.glob("clot-recovered-*.mp4")
assert inspect(recovered)["decoded"] == 1 and recovered.stat().st_mode & 0o777 == 0o600
assert (root/"contested.mp4").read_bytes() == b"another writer"
cases = [(1920, 60, "avc1", 20), (3840, 30, "avc1", 20), (1920, 24, "hvc1", 20),
         (1920, 59, "avc1", 20), (1920, 1, "avc1", 1)]
for i, (w, fps, codec, count) in enumerate(cases):
    path = root / f"patch-{i}.mp4"
    report = inspect(path)
    assert (report["width"], report["fps"], report["codec"], report["decoded"]) == (w, fps, codec, count), report
    assert abs(report["duration_s"] - count/fps) < .00004, report
    playback = play(path)
    assert playback["frames_observed"] >= min(count, 15), playback
assert not list(root.glob(".clot.*")), "staging directory leaked"
print(f"ok • full decode, timestamps, normal-speed AVPlayer and staging cleanup ({root.name})")
