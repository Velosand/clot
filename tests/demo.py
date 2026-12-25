"""Capture the raw launch take over the real stdio MCP interface."""
from argparse import ArgumentParser
import json
from pathlib import Path
import tempfile

from common import BIN, BUILD, Client, checked_take, evidence
from quality import measure


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=BIN.parent / "clot-real-demo.mp4")
    out = parser.parse_args().out.absolute()
    receipt = out.with_suffix(".capture.json")
    if out.exists() or receipt.exists():
        parser.error("Choose a new --out path or move the existing MP4 and capture receipt aside.")
    folder = Path(tempfile.mkdtemp(prefix="demo-", dir=BUILD))
    with Client("--output-dir", str(out.parent)) as client:
        take = client.call("record_demo", {"out": out.name}, timeout=30)
    assert Path(take["path"]).samefile(out)
    # Omit private paths and ephemeral identifiers from the shareable evidence.
    safe = {k: v for k, v in take.items() if k not in ("path", "window_id", "recording_id")}
    print(out, json.dumps(safe, indent=2), sep="\n", flush=True)
    assert not take.get("warning"), take["warning"]
    assert take["clicks"] == 3 and take["input"] == "demo"
    assert take["capture_frames"] > 0 and take["pointer_frames"] == 600
    info = checked_take(take, expected=600, folder=folder, frames=[21, 100, 220, 283, 422, 567])
    assert info["width"] == 1920 and info["fps"] == 60 and info["duration_s"] == 10
    motion = measure(json.loads((folder/"decode.json").read_text()))
    info["visual_checks"] = motion
    info["fresh_fraction"] = take["fresh_output_frames"] / take["frames"]
    proof = dict(binary_sha256=evidence.sha(BIN), demo_sha256=evidence.sha(out),
                 tool="record_demo", take=safe, decode=info)
    evidence.capture(out, BIN, proof)
    with receipt.open("x") as f:
        json.dump(proof, f, indent=2)
        f.write("\n")
    print("Verified capture receipt in", receipt)
    print("ok • 600 frames, three clicks, zoom and color change", motion)
    print("Decoded frames in", folder)


if __name__ == "__main__":
    main()
