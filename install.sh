#!/bin/sh
# Install one prebuilt executable. No sudo, compiler, package manager or profile edits.
set -eu

install_clot() {
    fail() { printf 'clot: %s\n' "$*" >&2; exit 1; }
    fetch() { curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 "$1" -o "$2"; }
    [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || fail "An Apple Silicon Mac is required."
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || fail "macOS 15 or newer is required."
    bin=${CLOT_INSTALL_DIR:-"$HOME/.local/bin"}
    case "$bin" in /*) ;; *) fail "CLOT_INSTALL_DIR must be an absolute path." ;; esac
    tag=${CLOT_VERSION:-latest}
    case "$tag" in ''|*[!0-9A-Za-z._-]*) fail "Invalid release tag." ;; esac
    url=https://github.com/isthisben/clot/releases
    if [ "$tag" = latest ]; then url="$url/latest/download"; else url="$url/download/$tag"; fi
    name=clot-macos-arm64.tar.gz
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/clot-install.XXXXXX")
    stage=
    trap 'rm -rf "$tmp"; if [ -n "$stage" ]; then rm -f "$stage"; fi' EXIT
    expected=${CLOT_SHA256:-}
    if [ -n "${CLOT_ARCHIVE:-}" ]; then
        [ -n "$expected" ] || fail "Set CLOT_SHA256 when using a local archive."
        cp "$CLOT_ARCHIVE" "$tmp/$name"
    else
        fetch "$url/$name" "$tmp/$name" || fail "No downloadable release found for $tag."
        if [ -z "$expected" ]; then
            fetch "$url/$name.sha256" "$tmp/checksum" || fail "Missing release checksum."
            expected=$(awk 'NR == 1 {print $1}' "$tmp/checksum")
        fi
    fi
    actual=$(shasum -a 256 "$tmp/$name" | cut -d' ' -f1)
    [ "$expected" = "$actual" ] || fail "Release checksum mismatch. No changes made."
    # Stream exactly one member. Never extract archive paths into the install directory.
    tar -xOzf "$tmp/$name" clot > "$tmp/clot" || fail "Invalid release archive."
    codesign --verify --strict "$tmp/clot" || fail "Invalid executable signature."
    mkdir -p "$bin"
    [ ! -d "$bin/clot" ] && [ ! -L "$bin/clot" ] || fail "Refusing to replace a directory or symlink."
    stage=$(mktemp "$bin/.clot.XXXXXX")
    install -m 755 "$tmp/clot" "$stage"
    mv -f "$stage" "$bin/clot"
    stage=
    printf 'Installed %s/clot\n' "$bin"
    case ":$PATH:" in *":$bin:"*) ;; *) printf 'Add it to PATH with  export PATH="%s:$PATH"\n' "$bin" ;; esac
    printf 'Run clot doctor to check this Mac.\n'
}

install_clot
