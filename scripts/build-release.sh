#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
[ "$(uname -s)-$(uname -m)" = Darwin-arm64 ] || { echo 'Build on an Apple Silicon Mac.' >&2; exit 1; }
. ./scripts/env.sh
mkdir -p dist
stage=$(mktemp -d "$ROOT/.build/release.XXXXXX")
trap 'rm -rf "$stage"' EXIT
"$BLOOD" --version
(cd src && "$BLOOD" check && "$BLOOD" build --release --opt=z --lto=full -o "$stage/clot")
codesign --remove-signature "$stage/clot"
strip "$stage/clot"
codesign --force --sign - --identifier com.isthisben.clot "$stage/clot"
codesign --verify --strict "$stage/clot"
test "$(lipo -archs "$stage/clot")" = arm64
xcrun vtool -show-build "$stage/clot" | grep -Eq 'minos 15\.0$'
size=$(stat -f %z "$stage/clot")
[ "$size" -lt 400000 ] || { echo "Release exceeds budget ($size bytes)." >&2; exit 1; }
if otool -L "$stage/clot" | tail -n +2 | grep -Ev '^[[:space:]]+/(usr/lib|System/Library)/'; then
    echo 'Found a non-system dynamic dependency.' >&2
    exit 1
fi
"$stage/clot" --version
archive=clot-macos-arm64.tar.gz
python3 scripts/package.py "$stage/clot" "$stage/$archive"
(cd "$stage" && shasum -a 256 "$archive" > "$archive.sha256")
(cd "$stage" && shasum -a 256 clot "$archive" "$archive.sha256" > SHA256SUMS)
for file in clot "$archive" "$archive.sha256" SHA256SUMS; do mv -f "$stage/$file" dist/; done
printf 'dist/clot  %s bytes  ·  arm64  ·  macOS 15.0+\n' "$size"
(cd dist && shasum -a 256 -c "$archive.sha256" && shasum -a 256 -c SHA256SUMS && shasum -a 256 clot)
