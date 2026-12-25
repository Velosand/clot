# Source from the project root. Keep compiler caches local to this checkout.
ROOT="$PWD"
BLOOD="${BLOOD:-$ROOT/.tools/blood-0.0.19/blood}"
if [ ! -x "$BLOOD" ]; then BLOOD="$(command -v blood || true)"; fi
if [ -z "$BLOOD" ] || ! "$BLOOD" --version | grep -q '^blood 0\.0\.19 '; then
  echo 'clot needs Blood 0.0.19 to build. Run make bootstrap or set BLOOD.' >&2
  exit 1
fi
BLOOD="$(cd "$(dirname "$BLOOD")" && pwd)/$(basename "$BLOOD")"
mkdir -p .build/home .build/tmp .build/cache
export HOME="$ROOT/.build/home" TMPDIR="$ROOT/.build/tmp/" CLANG_MODULE_CACHE_PATH="$ROOT/.build/cache/modules" XDG_CACHE_HOME="$ROOT/.build/cache"
export MACOSX_DEPLOYMENT_TARGET=15.0 BLOOD_CPU=generic
