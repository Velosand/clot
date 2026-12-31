#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "$PWD/.build/install.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
(cd dist && shasum -a 256 -c SHA256SUMS &&
    shasum -a 256 clot clot-macos-arm64.tar.gz clot-macos-arm64.tar.gz.sha256 | cmp - SHA256SUMS)
export CLOT_INSTALL_DIR="$tmp/bin with space"
export CLOT_ARCHIVE="$PWD/dist/clot-macos-arm64.tar.gz"
export CLOT_SHA256=bad
if sh install.sh >/dev/null 2>&1; then echo 'Accepted a bad digest' >&2; exit 1; fi
test ! -e "$CLOT_INSTALL_DIR/clot"
CLOT_SHA256=$(cut -d' ' -f1 "$CLOT_ARCHIVE.sha256")
sh install.sh >/dev/null
cmp dist/clot "$CLOT_INSTALL_DIR/clot"
test "$("$CLOT_INSTALL_DIR/clot" --version)" = "clot 0.3.1"
mkdir "$tmp/links"
ln -s "$tmp/untouched" "$tmp/links/clot"
if CLOT_INSTALL_DIR="$tmp/links" sh install.sh >/dev/null 2>&1; then echo 'Replaced a symlink' >&2; exit 1; fi
test ! -e "$tmp/untouched"
python3 scripts/package.py dist/clot "$tmp/repacked.tar.gz"
cmp "$tmp/repacked.tar.gz" "$CLOT_ARCHIVE"
# Exercise the exact public URL selection without making a network request.
mkdir "$tmp/transport"
cat > "$tmp/transport/curl" <<'STUB'
#!/bin/sh
set -eu
while [ "$#" -gt 3 ]; do shift; done
test "$2" = "-o"
base=https://github.com/isthisben/clot/releases
name=clot-macos-arm64.tar.gz
case "$1" in
    "$base/$EXPECTED_ROUTE/$name") cp "$RELEASE" "$3" ;;
    "$base/$EXPECTED_ROUTE/$name.sha256") cp "$RELEASE.sha256" "$3" ;;
    *) exit 83 ;;
esac
STUB
chmod +x "$tmp/transport/curl"
export PATH="$tmp/transport:$PATH" RELEASE="$CLOT_ARCHIVE"
unset CLOT_ARCHIVE CLOT_SHA256 CLOT_VERSION
EXPECTED_ROUTE=latest/download sh install.sh >/dev/null
cmp dist/clot "$CLOT_INSTALL_DIR/clot"
CLOT_VERSION=v0.3.1 EXPECTED_ROUTE=download/v0.3.1 sh install.sh >/dev/null
cmp dist/clot "$CLOT_INSTALL_DIR/clot"
if CLOT_VERSION=../bad sh install.sh >/dev/null 2>&1; then echo 'Accepted a path as a tag' >&2; exit 1; fi
printf '%s\n' 'ok • reproducible package, local install, checksum and symlink refusal, simulated latest and tagged downloads'
