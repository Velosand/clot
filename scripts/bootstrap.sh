#!/bin/sh
# Install a pinned compiler into this checkout, never into the user's PATH.
set -eu
cd "$(dirname "$0")/.."
[ "$(uname -s)-$(uname -m)" = Darwin-arm64 ] || { echo "Blood build requires an Apple Silicon Mac." >&2; exit 1; }
home=.tools/blood-0.0.19
if [ -x "$home/blood" ]; then "$home/blood" --version; exit; fi
mkdir -p .build .tools
tmp=$(mktemp -d .build/blood.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
hash=7cbb55dae59d7224e2d1fb1c6a204a4d360105c258f7a8a0e463637ced922128
archive=${BLOOD_ARCHIVE:-"$tmp/blood.tar.gz"}
if [ -z "${BLOOD_ARCHIVE:-}" ]; then
    curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 \
        https://github.com/anomalyco/blood/releases/download/v0.0.19/blood-0.0.19-macos-arm64.tar.gz -o "$archive"
fi
[ "$(shasum -a 256 "$archive" | cut -d' ' -f1)" = "$hash" ] || { echo "Blood checksum mismatch." >&2; exit 1; }
mkdir "$tmp/verified"
tar -xzf "$archive" -C "$tmp/verified"
"$tmp/verified/blood" --version
mv "$tmp/verified" "$home"
