"""Baseline for an initialized MCP server with no window access or open encoder."""
from hashlib import sha256
import json
from statistics import median
import tempfile
import time
from pathlib import Path

from common import BIN, BUILD, Client, run


def rss(client):
    return int(run("/bin/ps", "-o", "rss=", "-p", client.p.pid).stdout)


def sample(client):
    values = []
    for _ in range(5):
        time.sleep(.10)
        values.append(rss(client))
    return values


def main():
    report = dict(sha256=sha256(BIN.read_bytes()).hexdigest(), binary_bytes=BIN.stat().st_size,
                  os=run("sw_vers", "-productVersion").stdout.decode().strip(),
                  chip=run("sysctl", "-n", "machdep.cpu.brand_string").stdout.decode().strip(),
                  runs=[])
    for _ in range(5):
        with Client() as client:
            start = sample(client)
            for i in range(512):
                assert client.rpc("ping")["result"] == {}
            end = sample(client)
        report["runs"].append(dict(idle_kib=start, after_512_pings_kib=end))
    for label in ("idle", "after_512_pings"):
        value = median(median(r[label+"_kib"]) for r in report["runs"])
        report[label+"_median_kib"] = value
        print(f"{label} • {value} KiB ({value/1024:.2f} MiB)")
    with tempfile.NamedTemporaryFile(dir=BUILD, mode="w", delete=False) as f:
        json.dump(report, f, indent=2)
        f.write("\n")
    Path(f.name).replace(BUILD/"latest-idle.json")
    print("Measurements in .build/latest-idle.json")


if __name__ == "__main__":
    main()
