"""Create a reproducible ustar release with no workstation or account metadata."""
import gzip
from io import BytesIO
from pathlib import Path
import sys
import tarfile


def package(executable, archive):
    root = Path(__file__).resolve().parents[1]
    files = [("clot", executable), ("LICENSE", root / "LICENSE")]
    files += [(f"licenses/{p.name}", p) for p in sorted((root / "licenses").glob("*.txt"))]
    with archive.open("xb") as destination, gzip.GzipFile(
        fileobj=destination, mode="wb", filename="", mtime=0, compresslevel=9
    ) as compressed, tarfile.open(
        fileobj=compressed, mode="w|", format=tarfile.USTAR_FORMAT
    ) as tar:
        for name, file in files:
            data = file.read_bytes()
            info = tarfile.TarInfo(name)
            info.size = len(data)
            info.uname, info.gname = "root", "wheel"
            info.mode = 0o755 if name == "clot" else 0o644
            tar.addfile(info, BytesIO(data))


if __name__ == "__main__":
    package(Path(sys.argv[1]), Path(sys.argv[2]))
