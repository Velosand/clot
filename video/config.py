"""Verify the cut sheet and generate a shared C/Objective-C timing header."""
from pathlib import Path
import json
import re
import sys

root = Path(__file__).resolve().parents[1]
config = json.loads((root / "video/film.config.json").read_text())
scenes = config["scenes"]
edges = [0]
fields = {"FilmW":"width", "FilmH":"height", "Rate":"fps", "FilmSeconds":"duration", "BPM":"bpm",
          "Seed":"seed", "ReferenceBytes":"referenceBytes", "DemoOffset":"demoStartFrame"}
header = ["// Generated from film.config.json. Frame indices refer to the 60 Hz master.",
          "enum { " + ", ".join(f"{name}={config[key]}" for name, key in fields.items()) + " };"]
cuts = []
for scene in scenes:
    name = scene["id"]
    assert re.fullmatch("[a-z]+", name)
    assert edges[-1] == scene["start"] and scene["end"] > scene["start"]
    assert scene["cuts"] == sorted(set(scene["cuts"]))
    assert scene["cuts"][0] == scene["start"] and scene["cuts"][-1] < scene["end"]
    edges.append(scene["end"])
    header.append(f"static const int {name.title()}Cuts[]={{" + ",".join(map(str, scene["cuts"])) + "};")
    cuts.extend(scene["cuts"])
assert edges[-1] == config["duration"]*config["fps"]
assert config["duration"] == 32 and config["fps"] == 60 and config["bpm"] == 128
header.append("static const int CutFrames[]={" + ",".join(map(str, cuts)) + "};")
header.append("static const int StillFrames[]={" + ",".join(map(str, config["stills"])) + "};")
Path(sys.argv[1]).write_text("\n".join(header)+"\n")
