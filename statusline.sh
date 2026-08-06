#!/bin/bash
# claude-statusline — https://github.com/chpark-ML/claude-statusline
# Derived from cc-statusline v1.4.0 by Chong-U Lim (MIT). See LICENSE.
STATUSLINE_VERSION="1.4.0+local"

input=$(cat)

# ---- check jq availability ----
HAS_JQ=0
if command -v jq >/dev/null 2>&1; then
  HAS_JQ=1
fi

# ---- color helpers ----
use_color=1
[ -n "$NO_COLOR" ] && use_color=0

# 256-color palette for a dark terminal. Contrast against black in brackets.
#
# Identity — what and where. These carry hue.
CLR_BLUE=32      # #0087d7  [ 5.5]  directory, input tokens
CLR_PURPLE=98    # #875fd7  [ 4.7]  model, output tokens
CLR_GREEN=35     # #00af5f  [ 7.3]  git branch, effort at high
CLR_ORANGE=215   # #ffaf5f  [11.6]  effort at medium
CLR_MAGENTA=164  # #d700d7  [ 4.9]  effort at max / xhigh
CLR_GRAY=244     # #808080  [ 5.3]  labels, version, clock, trailing detail

# Gauge fill: a muted green-amber-red ramp. Only the bar carries this — the
# percentage text stays grey at every level, so the row reads the same and the
# colour change is confined to one element.
#
# These are the most balanced pastels in the 256-cube: each clears 2.7:1 on
# white and 5.6:1 on black. A brighter ramp buys contrast on a dark terminal but
# vanishes on a light one, which is exactly what a pure-white fill did.
CLR_TRACK=240    # #585858  white 7.1 / black 3.0  unfilled track
CLR_FILL_LOW=71  # #5faf5f  white 2.7 / black 7.8  below 75%
CLR_FILL_MID=173 # #d7875f  white 2.8 / black 7.5  75% and above
CLR_FILL_TOP=167 # #d75f5f  white 3.7 / black 5.7  90% and above

c() { if [ "$use_color" -eq 1 ]; then printf '\033[38;5;%sm' "$1"; fi; }
rst() { if [ "$use_color" -eq 1 ]; then printf '\033[0m'; fi; }
dim() { if [ "$use_color" -eq 1 ]; then printf '\033[38;5;%sm' "$CLR_GRAY"; fi; }

# Colour of the filled part of a gauge.
gauge_color() {
  if   [ "$1" -ge 90 ]; then c "$CLR_FILL_TOP"
  elif [ "$1" -ge 75 ]; then c "$CLR_FILL_MID"
  else                       c "$CLR_FILL_LOW"
  fi
}

# ---- time helpers ----
# Detect the date(1) flavour once. Probing with `date -d @0` is safe on both:
# GNU accepts it, BSD rejects -d. The reverse probe (`date -r 0`) is unreliable
# because GNU reads -r as a reference *file*, which silently succeeds if a file
# named 0 happens to exist in the working directory.
DATE_GNU=0
date -d @0 +%s >/dev/null 2>&1 && DATE_GNU=1

to_epoch() {
  ts="$1"
  if [ "$DATE_GNU" -eq 1 ]; then date -d "$ts" +%s 2>/dev/null && return; fi
  if command -v gdate >/dev/null 2>&1; then gdate -d "$ts" +%s 2>/dev/null && return; fi
  date -u -j -f "%Y-%m-%dT%H:%M:%S%z" "${ts/Z/+0000}" +%s 2>/dev/null && return
  python3 - "$ts" <<'PY' 2>/dev/null
import sys, datetime
s=sys.argv[1].replace('Z','+00:00')
print(int(datetime.datetime.fromisoformat(s).timestamp()))
PY
}

fmt_time_hm() {
  epoch="$1"
  if [ "$DATE_GNU" -eq 1 ]; then date -d "@$epoch" +"%H:%M"; else date -r "$epoch" +"%H:%M"; fi
}

# Absolute reset time: clock only if it lands within a day, otherwise date + clock.
fmt_reset() {
  epoch="$1"; now=$(date +%s)
  if [ $(( epoch - now )) -lt 86400 ]; then
    fmt_time_hm "$epoch"
  elif [ "$DATE_GNU" -eq 1 ]; then
    date -d "@$epoch" +"%-m/%-d %H:%M"
  else
    date -r "$epoch" +"%-m/%-d %H:%M"
  fi
}

# Relative countdown: 4d 9h / 2h 30m / 45m
fmt_remaining() {
  secs="$1"; (( secs < 0 )) && secs=0
  d=$(( secs / 86400 )); h=$(( (secs % 86400) / 3600 )); m=$(( (secs % 3600) / 60 ))
  if   (( d > 0 )); then printf '%dd %dh' "$d" "$h"
  elif (( h > 0 )); then printf '%dh %dm' "$h" "$m"
  else                   printf '%dm' "$m"
  fi
}

# ---- formatting helpers ----
# Bar glyphs are U+25B0/U+25B1. Two properties matter and rule out the usual
# full/light block pair:
#   - Both are East Asian Width "Neutral", so the bar is 10 columns in every
#     locale. U+2588 is "Ambiguous" while U+2591 is "Neutral", so that pair
#     grows from 10 to 20 columns as it fills on a CJK-configured terminal.
#   - Neither paints the full cell height, so bars on adjacent rows keep a gap
#     instead of fusing into one vertical block.
BAR_FILL='▰'
BAR_TRACK='▱'

# Emits the filled run and the unfilled track separately so each can carry its
# own colour: the track stays dim and the fill is what the eye follows.
progress_bar() {
  pct="${1:-0}"; width="${2:-10}"; fill_color="${3:-}"
  [[ "$pct" =~ ^[0-9]+$ ]] || pct=0; ((pct<0))&&pct=0; ((pct>100))&&pct=100
  filled=$(( pct * width / 100 )); empty=$(( width - filled ))
  printf '%s' "$fill_color"
  for ((i=0;i<filled;i++)); do printf '%s' "$BAR_FILL"; done
  printf '%s' "$(c "$CLR_TRACK")"
  for ((i=0;i<empty;i++)); do printf '%s' "$BAR_TRACK"; done
  printf '%s' "$(rst)"
}

# thousands separators: 203000 -> 203,000
fmt_num() { echo "$1" | sed -e :a -e 's/\(.*[0-9]\)\([0-9]\{3\}\)/\1,\2/;ta'; }

# One aligned gauge row: icon, padded label, used %, bar, trailing detail.
# The percentage stays grey whatever the level — the bar is the only thing that
# changes colour, so nothing outside it moves as usage climbs.
gauge_row() {
  icon="$1"; label="$2"; used="$3"; detail="$4"
  printf '%s %s%-9s%s %s%3d%% used%s %s  %s%s%s' \
    "$icon" "$(dim)" "$label" "$(rst)" \
    "$(dim)" "$used" "$(rst)" "$(progress_bar "$used" 10 "$(gauge_color "$used")")" \
    "$(dim)" "$detail" "$(rst)"
}

# ---- JSON extraction utilities ----
# Pure bash JSON value extractor (fallback when jq not available)
extract_json_string() {
  local json="$1"
  local key="$2"
  local default="${3:-}"

  # For nested keys like workspace.current_dir, get the last part
  local field="${key##*.}"
  field="${field%% *}"  # Remove any jq operators

  # Try to extract string value (quoted)
  local value=$(echo "$json" | grep -o "\"\${field}\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" | head -1 | sed 's/.*:[[:space:]]*"\([^"]*\)".*/\1/')

  # Convert escaped backslashes to forward slashes for Windows paths
  if [ -n "$value" ]; then
    value=$(echo "$value" | sed 's/\\\\/\//g')
  fi

  # If no string value found, try to extract number value (unquoted).
  # Note: BSD sed has no \+ in BRE, so spell repetition out as x[x]*.
  if [ -z "$value" ] || [ "$value" = "null" ]; then
    value=$(echo "$json" | grep -o "\"\${field}\"[[:space:]]*:[[:space:]]*[0-9][0-9.]*" | head -1 | sed 's/.*:[[:space:]]*//')
  fi

  # Return value or default
  if [ -n "$value" ] && [ "$value" != "null" ]; then
    echo "$value"
  else
    echo "$default"
  fi
}

# Pull "key": <number> out of a single JSON object fragment.
extract_num_from() {
  echo "$1" | grep -o "\"$2\"[[:space:]]*:[[:space:]]*[0-9][0-9.]*" | head -1 | sed 's/.*:[[:space:]]*//'
}

# ---- basics ----
if [ "$HAS_JQ" -eq 1 ]; then
  current_dir=$(echo "$input" | jq -r '.workspace.current_dir // .cwd // "unknown"' 2>/dev/null | sed "s|^$HOME|~|g")
  model_name=$(echo "$input" | jq -r '.model.display_name // "Claude"' 2>/dev/null)
  session_id=$(echo "$input" | jq -r '.session_id // ""' 2>/dev/null)
  cc_version=$(echo "$input" | jq -r '.version // ""' 2>/dev/null)
  effort_level=$(echo "$input" | jq -r '.effort.level // ""' 2>/dev/null)
else
  # Bash fallback for JSON extraction
  current_dir=$(echo "$input" | grep -o '"workspace"[[:space:]]*:[[:space:]]*{[^}]*"current_dir"[[:space:]]*:[[:space:]]*"[^"]*"' | sed 's/.*"current_dir"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/' | sed 's/\\\\/\//g')

  # Fall back to cwd if workspace extraction failed
  if [ -z "$current_dir" ] || [ "$current_dir" = "null" ]; then
    current_dir=$(echo "$input" | grep -o '"cwd"[[:space:]]*:[[:space:]]*"[^"]*"' | sed 's/.*"cwd"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/' | sed 's/\\\\/\//g')
  fi

  [ -z "$current_dir" ] && current_dir="unknown"
  current_dir=$(echo "$current_dir" | sed "s|^$HOME|~|g")

  model_name=$(echo "$input" | grep -o '"model"[[:space:]]*:[[:space:]]*{[^}]*"display_name"[[:space:]]*:[[:space:]]*"[^"]*"' | sed 's/.*"display_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
  [ -z "$model_name" ] && model_name="Claude"
  session_id=$(extract_json_string "$input" "session_id" "")
  cc_version=$(echo "$input" | grep -o '"version"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
  effort_level=$(echo "$input" | grep -o '"effort"[[:space:]]*:[[:space:]]*{[^}]*"level"[[:space:]]*:[[:space:]]*"[^"]*"' | sed 's/.*"level"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
fi

# Effort intensity reads at a glance: gray -> orange -> green -> magenta
effort_color() {
  case "$effort_level" in
    max|xhigh) c "$CLR_MAGENTA" ;;
    high)      c "$CLR_GREEN" ;;
    medium)    c "$CLR_ORANGE" ;;
    *)         c "$CLR_GRAY" ;;
  esac
}

# ---- git ----
git_branch=""
if git rev-parse --git-dir >/dev/null 2>&1; then
  git_branch=$(git branch --show-current 2>/dev/null || git rev-parse --short HEAD 2>/dev/null)
fi

# ---- context window (native) ----
context_used=""; context_detail=""

if [ "$HAS_JQ" -eq 1 ]; then
  CONTEXT_SIZE=$(echo "$input" | jq -r '.context_window.context_window_size // 200000' 2>/dev/null)
  USAGE=$(echo "$input" | jq '.context_window.current_usage' 2>/dev/null)

  if [ "$USAGE" != "null" ] && [ -n "$USAGE" ]; then
    # Live context = input + cache creation + cache read from the last API call
    CURRENT_TOKENS=$(echo "$USAGE" | jq '(.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0)' 2>/dev/null)

    if [ -n "$CURRENT_TOKENS" ] && [ "$CURRENT_TOKENS" -gt 0 ] 2>/dev/null; then
      context_used=$(( CURRENT_TOKENS * 100 / CONTEXT_SIZE ))
      (( context_used < 0 )) && context_used=0
      (( context_used > 100 )) && context_used=100
      context_detail="$(fmt_num "$CURRENT_TOKENS") / $(fmt_num "$CONTEXT_SIZE") tok"
    fi
  fi
fi

# ---- rate limits (native; Claude.ai Pro/Max, after first API response) ----
rl5_pct=""; rl5_reset=""; rl7_pct=""; rl7_reset=""

if [ "$HAS_JQ" -eq 1 ]; then
  rl5_used=$(echo "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty' 2>/dev/null)
  rl5_reset=$(echo "$input" | jq -r '.rate_limits.five_hour.resets_at // empty' 2>/dev/null)
  rl7_used=$(echo "$input" | jq -r '.rate_limits.seven_day.used_percentage // empty' 2>/dev/null)
  rl7_reset=$(echo "$input" | jq -r '.rate_limits.seven_day.resets_at // empty' 2>/dev/null)
else
  rl5_obj=$(echo "$input" | grep -o '"five_hour"[[:space:]]*:[[:space:]]*{[^}]*}')
  rl7_obj=$(echo "$input" | grep -o '"seven_day"[[:space:]]*:[[:space:]]*{[^}]*}')
  rl5_used=$(extract_num_from "$rl5_obj" "used_percentage")
  rl5_reset=$(extract_num_from "$rl5_obj" "resets_at")
  rl7_used=$(extract_num_from "$rl7_obj" "used_percentage")
  rl7_reset=$(extract_num_from "$rl7_obj" "resets_at")
fi

# used_percentage is a float (e.g. 23.5); round to a whole number for display.
# Only trust values that actually parsed as numbers — a failed extraction must
# hide the gauge, not render a bogus 0%.
[[ "$rl5_used" =~ ^[0-9.]+$ ]] && rl5_pct=$(echo "$rl5_used" | awk '{r=$1; if(r<0)r=0; if(r>100)r=100; printf "%.0f", r}')
[[ "$rl7_used" =~ ^[0-9.]+$ ]] && rl7_pct=$(echo "$rl7_used" | awk '{r=$1; if(r<0)r=0; if(r>100)r=100; printf "%.0f", r}')
[[ "$rl5_reset" =~ ^[0-9]+$ ]] || rl5_reset=""
[[ "$rl7_reset" =~ ^[0-9]+$ ]] || rl7_reset=""

# ---- token breakdown ----
# These are a current-context snapshot as of v2.1.132, not session totals: `in`
# already includes cache reads and writes, so it tracks the context gauge above
# while `cached` shows how much of it came from cache rather than fresh input.
in_tokens=""; out_tokens=""; cached_tokens=""

if [ "$HAS_JQ" -eq 1 ]; then
  in_tokens=$(echo "$input" | jq -r '.context_window.total_input_tokens // empty' 2>/dev/null)
  out_tokens=$(echo "$input" | jq -r '.context_window.total_output_tokens // empty' 2>/dev/null)
  if [ "$USAGE" != "null" ] && [ -n "$USAGE" ]; then
    cached_tokens=$(echo "$USAGE" | jq '(.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0)' 2>/dev/null)
  fi
else
  in_tokens=$(extract_num_from "$input" "total_input_tokens")
  out_tokens=$(extract_num_from "$input" "total_output_tokens")
fi

# ---- ccusage fallback (only when native rate_limits is unavailable) ----
session_txt=""; session_pct=0
if [ -z "$rl5_pct" ] && command -v ccusage >/dev/null 2>&1 && [ "$HAS_JQ" -eq 1 ]; then
  blocks_output=""
  if command -v timeout >/dev/null 2>&1; then
    blocks_output=$(timeout 5s ccusage blocks --json 2>/dev/null)
  elif command -v gtimeout >/dev/null 2>&1; then
    blocks_output=$(gtimeout 5s ccusage blocks --json 2>/dev/null)
  else
    blocks_output=$(ccusage blocks --json 2>/dev/null)
  fi

  if [ -n "$blocks_output" ]; then
    active_block=$(echo "$blocks_output" | jq -c '.blocks[] | select(.isActive == true)' 2>/dev/null | head -n1)
    if [ -n "$active_block" ]; then
      reset_time_str=$(echo "$active_block" | jq -r '.usageLimitResetTime // .endTime // empty')
      start_time_str=$(echo "$active_block" | jq -r '.startTime // empty')

      if [ -n "$reset_time_str" ] && [ -n "$start_time_str" ]; then
        start_sec=$(to_epoch "$start_time_str"); end_sec=$(to_epoch "$reset_time_str"); now_sec=$(date +%s)
        total=$(( end_sec - start_sec )); (( total<1 )) && total=1
        elapsed=$(( now_sec - start_sec )); (( elapsed<0 ))&&elapsed=0; (( elapsed>total ))&&elapsed=$total
        session_pct=$(( elapsed * 100 / total ))
        session_txt="resets $(fmt_time_hm "$end_sec") · $(fmt_remaining $(( end_sec - now_sec )))"
      fi
    fi
  fi
fi

# ---- render ----
# Line 1: identity — where, what model, how hard it is thinking
printf '📁 %s%s%s' "$(c "$CLR_BLUE")" "$current_dir" "$(rst)"
if [ -n "$git_branch" ]; then
  # U+2387 is the branch mark shell prompt themes have settled on. It is a plain
  # symbol rather than an emoji, so it takes the branch colour like the text.
  printf '  %s⎇%s %s%s%s' "$(dim)" "$(rst)" "$(c "$CLR_GREEN")" "$git_branch" "$(rst)"
fi
printf '  🤖 %s%s%s' "$(c "$CLR_PURPLE")" "$model_name" "$(rst)"
if [ -n "$effort_level" ] && [ "$effort_level" != "null" ]; then
  printf '  🔥 %s%s%s' "$(effort_color)" "$effort_level" "$(rst)"
fi
if [ -n "$cc_version" ] && [ "$cc_version" != "null" ]; then
  printf '  📟 %sv%s%s' "$(dim)" "$cc_version" "$(rst)"
fi
# Render timestamp — the whole line is a snapshot from the last refresh tick, so
# seconds matter for spotting a stale readout.
printf '  🕐 %s%s%s' "$(dim)" "$(date +'%H:%M:%S')" "$(rst)"

# Lines 2-4: three aligned consumption gauges, shortest window first
if [ -n "$context_used" ]; then
  printf '\n%s' "$(gauge_row '💬' 'context' "$context_used" "$context_detail")"
else
  printf '\n💬 %s%-9s%s %sTBD%s' "$(dim)" 'context' "$(rst)" "$(dim)" "$(rst)"
fi

if [ -n "$rl5_pct" ]; then
  detail=""
  if [ -n "$rl5_reset" ]; then
    detail="resets $(fmt_reset "$rl5_reset") · $(fmt_remaining $(( rl5_reset - $(date +%s) )))"
  fi
  printf '\n%s' "$(gauge_row '⌛' '5-hour' "$rl5_pct" "$detail")"
elif [ -n "$session_txt" ]; then
  printf '\n%s' "$(gauge_row '⌛' '5-hour' "$session_pct" "$session_txt")"
fi

if [ -n "$rl7_pct" ]; then
  detail=""
  if [ -n "$rl7_reset" ]; then
    detail="resets $(fmt_reset "$rl7_reset") · $(fmt_remaining $(( rl7_reset - $(date +%s) )))"
  fi
  printf '\n%s' "$(gauge_row '📅' 'weekly' "$rl7_pct" "$detail")"
fi

# Line 5: token breakdown, sharing the label column with the gauges above
if [[ "$in_tokens" =~ ^[0-9]+$ ]] || [[ "$out_tokens" =~ ^[0-9]+$ ]]; then
  line_tok=$(printf '📊 %s%-9s%s' "$(dim)" 'tokens' "$(rst)")
  [[ "$in_tokens" =~ ^[0-9]+$ ]]  && line_tok="$line_tok $(c "$CLR_BLUE")in $(fmt_num "$in_tokens")$(rst)"
  [[ "$out_tokens" =~ ^[0-9]+$ ]] && line_tok="$line_tok $(dim)·$(rst) $(c "$CLR_PURPLE")out $(fmt_num "$out_tokens")$(rst)"
  [[ "$cached_tokens" =~ ^[0-9]+$ ]] && [ "$cached_tokens" -gt 0 ] && \
    line_tok="$line_tok $(dim)· cached $(fmt_num "$cached_tokens")$(rst)"
  printf '\n%s' "$line_tok"
fi

printf '\n'
