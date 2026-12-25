#!/bin/sh
# Optional host checks. Keep registration inside disposable profiles.
set -eu
cd "$(dirname "$0")/.."
codex=$(command -v codex) || { echo "Install the Codex CLI to run this optional test." >&2; exit 1; }
claude=$(command -v claude) || { echo "Install Claude Code to run this optional test." >&2; exit 1; }
tmp=$(mktemp -d "$PWD/.build/clients.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
export PATH="$PWD/dist:$PATH" HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/xdg"
export CODEX_HOME="$tmp/codex" CLAUDE_CONFIG_DIR="$tmp/claude"
export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 DISABLE_AUTOUPDATER=1
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$CODEX_HOME" "$CLAUDE_CONFIG_DIR" "$tmp/project"
cd "$tmp/project"
"$codex" --version
"$codex" mcp add clot -- clot mcp >/dev/null
"$codex" mcp get clot --json > "$tmp/server.json"
python3 - "$tmp/server.json" <<'PY'
import json
import sys
with open(sys.argv[1]) as f:
    s = json.load(f)
assert s["enabled"] and s["name"] == "clot"
t = s["transport"]
assert (t["type"], t["command"], t["args"]) == ("stdio", "clot", ["mcp"])
PY
"$claude" --version
"$claude" mcp add --transport stdio clot -- clot mcp >/dev/null
"$claude" mcp get clot | grep 'Connected'
echo "ok • isolated Codex registration and live Claude Code stdio connection"
