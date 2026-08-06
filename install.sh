#!/usr/bin/env bash
# Install or remove the statusline for the current user.
#
#   ./install.sh                      # from a clone
#   curl -fsSL <raw-url>/install.sh | bash    # standalone
#   ./install.sh --uninstall          # put things back
#
# Copies statusline.sh into ~/.claude and merges the statusLine key into
# ~/.claude/settings.json. The settings file is never replaced wholesale, so
# model/permissions/plugin settings already there survive; a timestamped backup
# is written before any rewrite.
set -uo pipefail

RAW_BASE="${STATUSLINE_RAW_BASE:-https://raw.githubusercontent.com/chpark-ML/claude-statusline/main}"
DEST_DIR="${HOME}/.claude"
DEST="${DEST_DIR}/statusline.sh"
SETTINGS="${DEST_DIR}/settings.json"

say() { printf '%s\n' "$*"; }
warn() { printf '!  %s\n' "$*" >&2; }

# Rewrite settings.json through jq or python3, keeping every other key. Takes a
# jq filter and an equivalent python snippet operating on a dict named `d`.
edit_settings() {
  local jq_filter="$1" py_body="$2"
  [ -f "$SETTINGS" ] || printf '{}\n' > "$SETTINGS"
  cp "$SETTINGS" "$SETTINGS.bak-$(date +%Y%m%d-%H%M%S)"

  if command -v jq >/dev/null 2>&1; then
    local tmp; tmp=$(mktemp)
    if jq "$jq_filter" "$SETTINGS" > "$tmp" 2>/dev/null && [ -s "$tmp" ]; then
      mv "$tmp" "$SETTINGS"; return 0
    fi
    rm -f "$tmp"
  elif command -v python3 >/dev/null 2>&1; then
    python3 - "$SETTINGS" "$py_body" <<'PY' && return 0
import json, sys
p, body = sys.argv[1], sys.argv[2]
try:
    d = json.load(open(p))
except Exception:
    d = {}
exec(body)
json.dump(d, open(p, "w"), indent=2)
PY
  fi
  return 1
}

# ---- uninstall --------------------------------------------------------------
if [ "${1:-}" = "--uninstall" ]; then
  if edit_settings 'del(.statusLine)' 'd.pop("statusLine", None)'; then
    say "removed statusLine from $SETTINGS"
  else
    warn "could not edit $SETTINGS automatically — delete the statusLine key by hand"
  fi

  if [ -f "$DEST" ]; then
    rm -f "$DEST" && say "removed     $DEST"
  else
    say "not present $DEST"
  fi

  latest=$(ls -1t "$SETTINGS".bak-* 2>/dev/null | head -1)
  [ -n "$latest" ] && say "" && say "settings backups are kept; the most recent is $latest"
  say ""
  say "done — restart Claude Code to drop the status line"
  exit 0
fi

mkdir -p "$DEST_DIR"

# ---- 1. place the script ----------------------------------------------------
# Prefer the copy sitting next to this installer; fall back to a download so the
# curl-pipe form works too.
#
# BASH_SOURCE only names a real file when this script was run from disk. Piped
# through bash it is empty (or "bash"), and dirname would resolve to the current
# working directory — which would silently install whatever statusline.sh
# happens to be sitting there instead of the released one.
SELF_DIR=""
SRC_FILE="${BASH_SOURCE[0]:-}"
if [ -n "$SRC_FILE" ] && [ -f "$SRC_FILE" ]; then
  SELF_DIR=$(cd "$(dirname "$SRC_FILE")" && pwd)
fi

if [ -n "$SELF_DIR" ] && [ -f "$SELF_DIR/statusline.sh" ]; then
  cp "$SELF_DIR/statusline.sh" "$DEST"
  say "installed  $DEST  (from local clone)"
elif command -v curl >/dev/null 2>&1; then
  if curl -fsSL "$RAW_BASE/statusline.sh" -o "$DEST.tmp" && [ -s "$DEST.tmp" ]; then
    mv "$DEST.tmp" "$DEST"
    say "installed  $DEST  (downloaded)"
  else
    rm -f "$DEST.tmp"
    warn "download failed from $RAW_BASE/statusline.sh"
    exit 1
  fi
else
  warn "statusline.sh not found next to the installer, and curl is unavailable"
  exit 1
fi
chmod +x "$DEST"

# ---- 2. merge the settings key ----------------------------------------------
if edit_settings \
    '.statusLine = {"type":"command","command":"~/.claude/statusline.sh","padding":0}' \
    'd["statusLine"] = {"type":"command","command":"~/.claude/statusline.sh","padding":0}'; then
  say "configured $SETTINGS"
else
  warn "could not edit $SETTINGS automatically (needs jq or python3). Add by hand:"
  warn '  "statusLine": {"type":"command","command":"~/.claude/statusline.sh","padding":0}'
fi

# ---- 3. report the environment the statusline will run in -------------------
say ""
say "environment"
say "  bash    $(bash --version 2>/dev/null | head -1 | sed 's/.*version //; s/ .*//' || echo '?')"
if command -v jq >/dev/null 2>&1; then
  say "  jq      $(jq --version)"
else
  warn "  jq      MISSING — the context and rate-limit gauges will not render."
  warn "          install: brew install jq | apt-get install jq | dnf install jq | apk add jq"
fi
if date -d @0 +%s >/dev/null 2>&1; then say "  date    GNU"; else say "  date    BSD"; fi

# ---- 4. smoke test ----------------------------------------------------------
say ""
say "preview"
out=$(printf '%s' '{"version":"0","workspace":{"current_dir":"'"$HOME"'"},"model":{"display_name":"Opus 5 (1M context)"},"effort":{"level":"high"},"context_window":{"context_window_size":1000000,"current_usage":{"input_tokens":4000,"cache_creation_input_tokens":12000,"cache_read_input_tokens":116410},"total_input_tokens":132410,"total_output_tokens":1219},"rate_limits":{"five_hour":{"used_percentage":31,"resets_at":4102444800},"seven_day":{"used_percentage":2,"resets_at":4102444800}}}' \
  | bash "$DEST" 2>&1)
if [ -n "$out" ]; then
  printf '%s\n' "$out" | sed 's/^/  /'
else
  warn "smoke test produced no output"
fi

say ""
say "done — restart Claude Code to pick up the statusline"
