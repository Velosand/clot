"""An incidental locked-session regression check. Never lock or unlock a Mac."""
from pathlib import Path
import tempfile

from common import BUILD, Client, cli

status = cli("doctor", check=False)
if status["unlocked"]:
    raise SystemExit("This optional check only applies when the session is already locked.")
with tempfile.TemporaryDirectory(dir=BUILD) as folder:
    path = Path(folder) / "locked.mp4"
    denial = cli("demo", "--duration", ".2", "--out", path, check=False)
    assert "unlock" in denial["error"].lower()
    with Client("--output-dir", folder) as c:
        denial = c.call("record_demo", {"out": path.name, "duration": .2}, fail=True)
        assert "unlock" in denial["error"].lower()
        assert c.call("stop_recording", fail=True)["error"]
        assert c.rpc("ping")["result"] == {}
    assert not list(Path(folder).iterdir())
print("ok • locked-session CLI and MCP refusal, responsive stdio, no partial files")
