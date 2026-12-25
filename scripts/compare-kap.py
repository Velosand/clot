#!/usr/bin/env python3
"""Read only ZIP directory metadata. Do not extract, install or launch Kap."""
import base64
import hashlib
import json
from pathlib import Path
import stat
import sys
import zipfile

file = Path(sys.argv[1])
digest = base64.b64encode(hashlib.sha512(file.read_bytes()).digest()).decode()
# From https://github.com/wulkano/Kap/releases/download/v3.6.0/latest-mac.yml
if digest != "vPrLaWftNk9kH8znDUzldPshrQe8iydZ6bkYtTekEkJGsaHiCfAeZ/PFk/QzJM6sH6+Tv/X9+pqv3DJLUd7b/w==":
    sys.exit("This is not the pinned Kap 3.6.0 arm64 ZIP.")
with zipfile.ZipFile(file) as archive:
    entries = [item for item in archive.infolist() if item.filename.startswith("Kap.app/")
               and not item.is_dir() and not stat.S_ISLNK(item.external_attr >> 16)]
    print(json.dumps({
        "release": "https://github.com/wulkano/Kap/releases/tag/v3.6.0",
        "archive": "Kap-3.6.0-arm64-mac.zip",
        "zip_bytes": file.stat().st_size,
        "app_regular_files": len(entries),
        "app_bytes": sum(item.file_size for item in entries),
        "electron_framework_bytes": sum(item.file_size for item in entries
                                        if "/Electron Framework.framework/" in item.filename),
        "sha512_base64": digest,
    }, indent=2))
