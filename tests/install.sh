#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "$PWD/.build/install.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
export CLOT_INSTALL_DIR="$tmp/bin with space"
export CLOT_ARCHIVE="$PWD/dist/clot-macos-arm64.tar.gz"
export CLOT_SHA256=bad
if sh install.sh >/dev/null 2>&1; then echo 'Accepted a bad digest' >&2; exit 1; fi
test ! -e "$CLOT_INSTALL_DIR/clot"
CLOT_SHA256=$(cut -d' ' -f1 "$CLOT_ARCHIVE.sha256")
sh install.sh >/dev/null
cmp dist/clot "$CLOT_INSTALL_DIR/clot"
test "$("$CLOT_INSTALL_DIR/clot" --version)" = "clot 0.1.0"
mkdir "$tmp/links"
ln -s "$tmp/untouched" "$tmp/links/clot"
if CLOT_INSTALL_DIR="$tmp/links" sh install.sh >/dev/null 2>&1; then echo 'Replaced a symlink' >&2; exit 1; fi
test ! -e "$tmp/untouched"
printf '%s\n' 'ok • offline release install, checksum refusal, exact binary, symlink refusal'
