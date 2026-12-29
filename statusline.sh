#!/bin/bash
# claude-statusline — https://github.com/chpark-ML/claude-statusline
# Derived from cc-statusline v1.4.0 by Chong-U Lim (MIT). See LICENSE.
#
# Reads Claude Code's status line JSON on stdin and prints five lines:
#
#   📁 dir  ⎇ branch  🤖 model  🔥 effort  👤 account
#   ⌛ 5-hour   N% used ▰▰▱▱▱▱▱▱▱▱   Nh Nm left ▰▰▰▰▱▱▱▱▱▱   resets HH:MM
#   📅 weekly   N% used ▰▱▱▱▱▱▱▱▱▱   Nd Nh left ▰▰▱▱▱▱▱▱▱▱   resets M/D HH:MM
#   📊 tokens   in N · out N · cached N · context N% of 1M · $N.NN
#   💬 prompt   the session's most recent prompt
#
# This runs on every status line refresh, so the whole payload is parsed in a
# single jq call rather than one per field. Without jq it still renders, using
# grep/sed fallbacks that cover the fields those tools can reach safely.
#
# version: 2.1.0

input=$(cat)

# ---------------------------------------------------------------- capabilities

HAS_JQ=0
command -v jq >/dev/null 2>&1 && HAS_JQ=1

# Which date(1) is this? Probing with `date -d @0` is safe on both: GNU accepts
# it, BSD rejects -d. The reverse probe (`date -r 0`) is unreliable because GNU
# reads -r as a reference *file*, which silently succeeds if a file named 0
# happens to exist in the working directory.
DATE_GNU=0
date -d @0 +%s >/dev/null 2>&1 && DATE_GNU=1

use_color=1
[ -n "${NO_COLOR:-}" ] && use_color=0

# Sampled once so every row measures its countdown against the same instant.
now_epoch=$(date +%s)

# --------------------------------------------------------------------- palette
# 256-colour, tuned for a dark terminal. Contrast against black in brackets.

# Identity — what and where.
CLR_BLUE=32      # #0087d7  [ 5.5]  directory
CLR_PURPLE=98    # #875fd7  [ 4.7]  model
CLR_GREEN=35     # #00af5f  [ 7.3]  git branch, effort at high
CLR_ORANGE=215   # #ffaf5f  [11.6]  effort at medium
CLR_MAGENTA=164  # #d700d7  [ 4.9]  effort at max / xhigh
CLR_GRAY=244     # #808080  [ 5.3]  labels, account, percentages, detail

# Token breakdown. Five figures share one row, so they are separated by hue
# rather than brightness — every pair sits at least 40 degrees apart on the
# wheel, which brightness alone could not achieve at readable contrast.
CLR_TOK_IN=32    # #0087d7  hue 202  fresh input, cache excluded
CLR_TOK_OUT=98   # #875fd7  hue 261  output
CLR_TOK_CACHE=29 # #00875f  hue 162  cache reads and writes
CLR_TOK_CTX=136  # #af8700  hue  46  share of the context window

# Cost sits in the one gap the other four leave — 70 degrees clear of the
# nearest of them, the widest opening on the wheel. Picked over the brighter
# #d75f87 at the same hue, which is one step from the gauge's 90% red #d75f5f
# and would read as a warning rather than a figure.
CLR_TOK_COST=132 # #af5f87  hue 330  [4.8 black / 4.4 white]  session cost

# Gauge fill: a muted green-amber-red ramp, the most balanced pastels in the
# 256-cube. Each clears 2.7:1 on white and 5.6:1 on black — a brighter ramp buys
# contrast on a dark terminal but vanishes on a light one, which is what a
# pure-white fill did.
CLR_TRACK=240    # #585858  white 7.1 / black 3.0  unfilled track
CLR_FILL_LOW=71  # #5faf5f  white 2.7 / black 7.8  below 75%
CLR_FILL_MID=173 # #d7875f  white 2.8 / black 7.5  75% and above
CLR_FILL_TOP=167 # #d75f5f  white 3.7 / black 5.7  90% and above

# The clock bar sits outside that ramp: a nearly-elapsed window is good news, not
# a warning, so it holds one hue at every level and lets the quota bar be the only
# thing on the row that changes colour. Weight matches the ramp rather than
# receding from it — the two bars are meant to be read against each other. Chosen
# over the closer #5f87af, which is dimmer against the track (1.9 vs 2.0).
CLR_FILL_TIME=68 # #5f87d7  white 3.5 / black 5.9  elapsed share of the window

# Escape sequences are built once into plain variables. This script runs on
# every refresh, and calling a colour function inside $(...) forks a subshell
# per use — around thirty of them per render before this change.
if [ "$use_color" -eq 1 ]; then
  esc() { printf '\033[38;5;%sm' "$1"; }
  RST=$'\033[0m'
else
  esc() { :; }
  RST=""
fi
C_DIR=$(esc "$CLR_BLUE");       C_MODEL=$(esc "$CLR_PURPLE")
C_BRANCH=$(esc "$CLR_GREEN");   C_DIM=$(esc "$CLR_GRAY")
C_TRACK=$(esc "$CLR_TRACK")
C_IN=$(esc "$CLR_TOK_IN");      C_OUT=$(esc "$CLR_TOK_OUT")
C_CACHE=$(esc "$CLR_TOK_CACHE");C_CTX=$(esc "$CLR_TOK_CTX")
C_COST=$(esc "$CLR_TOK_COST")
C_LOW=$(esc "$CLR_FILL_LOW");   C_MID=$(esc "$CLR_FILL_MID")
C_TOP=$(esc "$CLR_FILL_TOP");   C_TIME=$(esc "$CLR_FILL_TIME")
C_EFF_MAX=$(esc "$CLR_MAGENTA");C_EFF_HIGH=$(esc "$CLR_GREEN")
C_EFF_MED=$(esc "$CLR_ORANGE")

# Both set a global rather than echoing, so callers need no subshell.
gauge_color() {
  if   [ "$1" -ge 90 ]; then GC="$C_TOP"
  elif [ "$1" -ge 75 ]; then GC="$C_MID"
  else                       GC="$C_LOW"
  fi
}

# Effort intensity reads at a glance: grey -> orange -> green -> magenta.
effort_color() {
  case "$1" in
    max|xhigh) EC="$C_EFF_MAX" ;;
    high)      EC="$C_EFF_HIGH" ;;
    medium)    EC="$C_EFF_MED" ;;
    *)         EC="$C_DIM" ;;
  esac
}

# ---------------------------------------------------------------- formatting

# Clock within a day, date and clock beyond it.
fmt_reset() {
  epoch="$1"
  if [ $(( epoch - now_epoch )) -lt 86400 ]; then fmt="%H:%M"; else fmt="%-m/%-d %H:%M"; fi
  if [ "$DATE_GNU" -eq 1 ]; then date -d "@$epoch" +"$fmt"; else date -r "$epoch" +"$fmt"; fi
}

# Countdown: 4d 9h / 2h 30m / 45m
fmt_remaining() {
  secs="$1"; (( secs < 0 )) && secs=0
  d=$(( secs / 86400 )); h=$(( (secs % 86400) / 3600 )); m=$(( (secs % 3600) / 60 ))
  if   (( d > 0 )); then printf '%dd %dh' "$d" "$h"
  elif (( h > 0 )); then printf '%dh %dm' "$h" "$m"
  else                   printf '%dm' "$m"
  fi
}

# 203000 -> 203,000
fmt_num() { echo "$1" | sed -e :a -e 's/\(.*[0-9]\)\([0-9]\{3\}\)/\1,\2/;ta'; }

# 1000000 -> 1M, 200000 -> 200K
fmt_compact() {
  n="${1:-0}"
  if   [ "$n" -ge 1000000 ] 2>/dev/null; then printf '%sM' "$(( n / 1000000 ))"
  elif [ "$n" -ge 1000 ] 2>/dev/null; then    printf '%sK' "$(( n / 1000 ))"
  else                                        printf '%s' "$n"
  fi
}

is_num() { [[ "${1:-}" =~ ^[0-9]+$ ]]; }

# Bar glyphs are U+25B0/U+25B1. Two properties rule out the usual full/light
# block pair:
#   - Both are East Asian Width "Neutral", so the bar is 10 columns in every
#     locale. U+2588 is "Ambiguous" while U+2591 is "Neutral", so that pair
#     grows from 10 to 20 columns as it fills on a CJK-configured terminal.
#   - Neither paints the full cell height, so bars on adjacent rows keep a gap
#     instead of fusing into one vertical block.
BAR_FILL='▰'
BAR_TRACK='▱'
BAR_W=10

# How long each rate-limit window runs. Claude Code reports when a window resets
# but never when it opened, so the start is derived: reset time minus the span.
# Only used to place the clock bar; the countdown itself needs no span.
SPAN_5H=18000    # 5 hours
SPAN_7D=604800   # 7 days

# How far back to read the transcript for the newest prompt. Those files reach
# tens of megabytes, while the record sits a few hundred bytes from the end —
# 25 KB at worst across the transcripts this was measured against. Reading a
# fixed window keeps the cost flat however large the session grows.
PROMPT_TAIL=131072

# Both prompt parsers read that same window and take the newest match. Naming it
# leaves the two pipelines differing only in the part that genuinely differs —
# how a candidate line is judged to be a real record — and it lives here, beside
# the byte count, so the bound and its only use are read together.
prompt_window() { tail -c "$PROMPT_TAIL" "$1"; }

# Filled run and unfilled track are emitted separately so each carries its own
# colour: the track recedes and the fill is what the eye follows.
bar_of() {
  pct="$1"; width="$2"; fill_color="$3"
  filled=$(( pct * width / 100 )); empty=$(( width - filled ))
  BAR="$fill_color"
  for ((i=0;i<filled;i++)); do BAR="$BAR$BAR_FILL"; done
  BAR="$BAR$C_TRACK"
  for ((i=0;i<empty;i++)); do BAR="$BAR$BAR_TRACK"; done
  BAR="$BAR$RST"
}

# Everything one gauge row needs from a resets_at timestamp: REM is the
# countdown, ELAPSED the share of the window already gone, WHEN the reset clock.
# All three come back blank when resets_at did not parse, which drops the whole
# right-hand half of the row rather than showing a bogus full bar.
window_clock() {
  reset_at="$1"; span="$2"
  REM=""; ELAPSED=""; WHEN=""
  is_num "$reset_at" || return
  left=$(( reset_at - now_epoch ))
  (( left < 0 )) && left=0        # window already lapsed; the payload lags a little
  (( left > span )) && left=$span # clock skew, or a window longer than we assume
  REM="$(fmt_remaining "$left") left"
  ELAPSED=$(( (span - left) * 100 / span ))
  WHEN="resets $(fmt_reset "$reset_at")"
}

# One aligned gauge row:
#
#   ⌛ 5-hour    42% used ▰▰▰▰▱▱▱▱▱▱   2h 30m left ▰▰▰▰▰▱▱▱▱▱   resets 14:30
#              └──── quota ─────────┘ └──── clock ───────────┘ └── when ──┘
#
# Two bars of equal width, so they can be read against each other: quota ahead of
# clock means the window is being spent faster than it refills. The percentage
# stays grey whatever the level, and the clock bar holds one colour, so the quota
# bar is the only thing on the row that moves.
#
# rem_w right-aligns the countdown to the widest one across both rows, which is
# what puts every reset time in the same column.
gauge_row() {
  icon="$1"; label="$2"; used="$3"; rem="$4"; elapsed="$5"; when="$6"; rem_w="$7"
  gauge_color "$used"
  bar_of "$used" "$BAR_W" "$GC"
  printf '\n%s %s%-9s%s %s%3d%% used%s %s' \
    "$icon" "$C_DIM" "$label" "$RST" \
    "$C_DIM" "$used" "$RST" "$BAR"
  [ -n "$rem" ] || return
  bar_of "$elapsed" "$BAR_W" "$C_TIME"
  printf "   %s%${rem_w}s%s %s   %s%s%s" \
    "$C_DIM" "$rem" "$RST" "$BAR" \
    "$C_DIM" "$when" "$RST"
}

# -------------------------------------------------------------- payload fields

# Pull "key": <number> out of a JSON fragment. BSD sed has no \+ in BRE, so
# repetition is spelled out as x[x]*.
grep_num() {
  echo "$1" | grep -o "\"$2\"[[:space:]]*:[[:space:]]*[0-9][0-9.]*" | head -1 | sed 's/.*:[[:space:]]*//'
}
grep_str() {
  echo "$1" | grep -o "\"$2\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" | head -1 | sed 's/.*:[[:space:]]*"\([^"]*\)".*/\1/'
}

if [ "$HAS_JQ" -eq 1 ]; then
  # One jq pass for the whole payload. Fields are joined on U+001F rather than a
  # tab because bash collapses runs of whitespace separators, which would shift
  # every field after an empty one.
  IFS=$'\037' read -r current_dir model_name effort_level context_size \
      cu_in cu_out cu_cc cu_cr total_out rl5_used rl5_reset rl7_used rl7_reset \
      transcript_path session_cost <<< "$(
    echo "$input" | jq -r '
      [ (.workspace.current_dir // .cwd // "unknown"),
        (.model.display_name // "Claude"),
        (.effort.level // ""),
        (.context_window.context_window_size // 200000),
        (.context_window.current_usage.input_tokens // ""),
        (.context_window.current_usage.output_tokens // ""),
        (.context_window.current_usage.cache_creation_input_tokens // ""),
        (.context_window.current_usage.cache_read_input_tokens // ""),
        (.context_window.total_output_tokens // ""),
        (.rate_limits.five_hour.used_percentage // ""),
        (.rate_limits.five_hour.resets_at // ""),
        (.rate_limits.seven_day.used_percentage // ""),
        (.rate_limits.seven_day.resets_at // ""),
        (.transcript_path // ""),
        (.cost.total_cost_usd // "")
      ] | map(tostring) | join("")' 2>/dev/null
  )"
else
  # Without jq, reach only for fields a regex can find unambiguously.
  current_dir=$(echo "$input" | grep -o '"current_dir"[[:space:]]*:[[:space:]]*"[^"]*"' \
    | head -1 | sed 's/.*:[[:space:]]*"\([^"]*\)".*/\1/; s/\\\\/\//g')
  [ -n "$current_dir" ] || current_dir=$(grep_str "$input" "cwd")
  model_name=$(echo "$input" | grep -o '"model"[[:space:]]*:[[:space:]]*{[^}]*"display_name"[[:space:]]*:[[:space:]]*"[^"]*"' \
    | sed 's/.*"display_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
  effort_level=$(echo "$input" | grep -o '"effort"[[:space:]]*:[[:space:]]*{[^}]*"level"[[:space:]]*:[[:space:]]*"[^"]*"' \
    | sed 's/.*"level"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
  context_size=$(grep_num "$input" "context_window_size")
  # current_usage cannot be isolated by regex, so fall back to the totals. `in`
  # then includes cache, which is why `cached` is left blank rather than shown
  # as a figure that would double-count against it.
  cu_in=$(grep_num "$input" "total_input_tokens"); cu_out=""; cu_cc=""; cu_cr=""
  total_out=$(grep_num "$input" "total_output_tokens")
  rl5_obj=$(echo "$input" | grep -o '"five_hour"[[:space:]]*:[[:space:]]*{[^}]*}')
  rl7_obj=$(echo "$input" | grep -o '"seven_day"[[:space:]]*:[[:space:]]*{[^}]*}')
  rl5_used=$(grep_num "$rl5_obj" "used_percentage"); rl5_reset=$(grep_num "$rl5_obj" "resets_at")
  rl7_used=$(grep_num "$rl7_obj" "used_percentage"); rl7_reset=$(grep_num "$rl7_obj" "resets_at")
  transcript_path=$(grep_str "$input" "transcript_path")
  session_cost=$(grep_num "$input" "total_cost_usd")
fi

[ -n "${current_dir:-}" ] || current_dir="unknown"
current_dir=${current_dir/#$HOME/\~}
[ -n "${model_name:-}" ] || model_name="Claude"
is_num "${context_size:-}" || context_size=200000

# ------------------------------------------------------------- derived values

# Tokens. current_usage is null before the first API call and again after
# /compact, in which case only the output total survives.
in_tokens="${cu_in:-}"
out_tokens="${cu_out:-}"
[ -n "$out_tokens" ] || out_tokens="${total_out:-}"
cached_tokens=""
if is_num "${cu_cc:-}" || is_num "${cu_cr:-}"; then
  cached_tokens=$(( ${cu_cc:-0} + ${cu_cr:-0} ))
fi

# Context share of the window: fresh input plus everything served from cache.
context_used=""
if is_num "$in_tokens"; then
  context_tokens=$(( in_tokens + ${cu_cc:-0} + ${cu_cr:-0} ))
  if [ "$context_tokens" -gt 0 ]; then
    context_used=$(( context_tokens * 100 / context_size ))
    (( context_used > 100 )) && context_used=100
  fi
fi

# Rate limits. used_percentage is a float; round it, and only trust values that
# actually parsed — a failed extraction must hide the gauge, not show a bogus 0%.
#
# Every awk here runs under LC_ALL=C, which is load-bearing rather than tidy. The
# payload always writes a decimal point, but awk parses numbers with the locale's
# radix: in a decimal-comma locale BSD awk does not see "31.7" as a number at
# all, so `r > 100` compares strings, "31.7" sorts above "100", and every gauge
# clamps to a red, full 100% at 2% real usage.
rl5_pct=""; rl7_pct=""
[[ "${rl5_used:-}" =~ ^[0-9.]+$ ]] && rl5_pct=$(echo "$rl5_used" | LC_ALL=C awk '{r=$1; if(r<0)r=0; if(r>100)r=100; printf "%.0f", r}')
[[ "${rl7_used:-}" =~ ^[0-9.]+$ ]] && rl7_pct=$(echo "$rl7_used" | LC_ALL=C awk '{r=$1; if(r<0)r=0; if(r>100)r=100; printf "%.0f", r}')

# What this session has cost so far. Claude Code totals it and puts it in the
# payload, so there is nothing to compute here and nothing to read off disk —
# unlike a session token total, which lives only in the transcript and would
# mean summing the whole file on every refresh. Absent on plans that do not
# report cost, in which case the figure drops and the rest of the row stands.
#
# Grouped like the token figures beside it, so the row keeps one idiom for large
# numbers; fmt_num only handles integers, so it takes the part before the point.
cost_usd=""
if [[ "${session_cost:-}" =~ ^[0-9.]+$ ]]; then
  cost_usd=$(echo "$session_cost" | LC_ALL=C awk '{printf "%.2f", $1}')
  cost_usd="$(fmt_num "${cost_usd%.*}").${cost_usd#*.}"
fi

git_branch=""
if git rev-parse --git-dir >/dev/null 2>&1; then
  git_branch=$(git branch --show-current 2>/dev/null || git rev-parse --short HEAD 2>/dev/null)
fi

# The account is not in the payload; Claude Code keeps it in ~/.claude.json, or
# in $CLAUDE_CONFIG_DIR/.claude.json when that is set. There is no fallback from
# the second to the first: it would name an account this session is not using.
# Only the local part is shown — the badge exists to tell accounts apart, which
# the name already does, and the full address would otherwise sit in every
# screenshot and screen share. Drop the trim below to show the whole address.
account=""
account_file="${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json"
if [ -f "$account_file" ]; then
  if [ "$HAS_JQ" -eq 1 ]; then
    account=$(jq -r '.oauthAccount.emailAddress // empty' "$account_file" 2>/dev/null)
  else
    account=$(grep_str "$(cat "$account_file")" "emailAddress")
  fi
  account="${account%%@*}"
fi

# The prompt this session is working on. Claude Code appends a last-prompt
# record on every submission and normalises the value on the way in — newlines
# folded to spaces, trimmed, cut at 200 characters with an ellipsis — so the
# field is already a one-line preview and needs no reshaping here. Set
# STATUSLINE_NO_PROMPT to drop the row.
prompt_text=""
if [ -z "${STATUSLINE_NO_PROMPT:-}" ] && [ -r "${transcript_path:-}" ]; then
  if [ "$HAS_JQ" -eq 1 ]; then
    # jq parses each candidate itself rather than trusting the grep, which is
    # only a prefilter: `last-prompt` is ordinary text as far as a transcript is
    # concerned, and a session that discusses this feature carries it in message
    # content. Raw mode also discards the half line tail leaves at the head of
    # the window.
    prompt_text=$(prompt_window "$transcript_path" | grep 'last-prompt' \
      | jq -Rr 'fromjson? | select(.type == "last-prompt") | .lastPrompt // empty' 2>/dev/null \
      | tail -1)
  else
    # With nothing to validate a candidate, the record is matched at the start
    # of the line instead — that anchor is what keeps a transcript quoting the
    # string in message content from winning. Only two escapes occur in
    # practice, \" and \\, because Claude Code has already folded the newlines
    # out and does not escape non-ASCII.
    #
    # The newest record is picked after the extraction rather than before it,
    # which is what makes this branch agree with the jq one. Claude Code writes
    # last-prompt records carrying no lastPrompt key at all — around 1% of them
    # — and selecting the line first would hand the extraction an empty record
    # and drop the row, where jq skips it and falls back to the last real prompt.
    prompt_text=$(prompt_window "$transcript_path" \
      | grep '^{"type":"last-prompt"' \
      | grep -oE '"lastPrompt":"([^"\\]|\\.)*"' | tail -1 \
      | sed 's/^"lastPrompt":"//; s/"$//; s/\\"/"/g; s/\\\\/\\/g')
  fi
fi

# ----------------------------------------------------------------- rendering

# Line 1: identity
printf '📁 %s%s%s' "$C_DIR" "$current_dir" "$RST"
[ -n "$git_branch" ] && \
  printf '  %s⎇%s %s%s%s' "$C_DIM" "$RST" "$C_BRANCH" "$git_branch" "$RST"
printf '  🤖 %s%s%s' "$C_MODEL" "$model_name" "$RST"
if [ -n "$effort_level" ]; then
  effort_color "$effort_level"
  printf '  🔥 %s%s%s' "$EC" "$effort_level" "$RST"
fi
[ -n "$account" ] && printf '  👤 %s%s%s' "$C_DIM" "$account" "$RST"

# Lines 2-3: the two rate-limit gauges, shortest window first. Bars earn their
# space here because both windows refill on a clock.
#
# Both rows are worked out before either is printed: the reset column can only be
# lined up once the widest countdown across the two of them is known.
rl5_rem=""; rl5_elapsed=""; rl5_when=""
rl7_rem=""; rl7_elapsed=""; rl7_when=""
if is_num "$rl5_pct"; then
  window_clock "${rl5_reset:-}" "$SPAN_5H"
  rl5_rem="$REM"; rl5_elapsed="$ELAPSED"; rl5_when="$WHEN"
fi
if is_num "$rl7_pct"; then
  window_clock "${rl7_reset:-}" "$SPAN_7D"
  rl7_rem="$REM"; rl7_elapsed="$ELAPSED"; rl7_when="$WHEN"
fi
rem_w=${#rl5_rem}
(( ${#rl7_rem} > rem_w )) && rem_w=${#rl7_rem}

is_num "$rl5_pct" && \
  gauge_row '⌛' '5-hour' "$rl5_pct" "$rl5_rem" "$rl5_elapsed" "$rl5_when" "$rem_w"
is_num "$rl7_pct" && \
  gauge_row '📅' 'weekly' "$rl7_pct" "$rl7_rem" "$rl7_elapsed" "$rl7_when" "$rem_w"

# Line 4: token breakdown, sharing the label column with the gauges. Context
# lives here rather than in a gauge of its own — it is the same family of
# number as the other three and does not refill.
if is_num "$in_tokens" || is_num "$out_tokens" || [ -n "$context_used" ] || [ -n "$cost_usd" ]; then
  line=$(printf '📊 %s%-9s%s' "$C_DIM" 'tokens' "$RST")
  sep=""
  # Braces are required around C_DIM: bash 3.2 swallows the leading byte of a
  # following multibyte character into the variable name, which would eat the
  # first half of the separator and emit a broken byte.
  add() { line="$line$sep $1"; sep=" ${C_DIM}·${RST}"; }

  is_num "$in_tokens"  && add "${C_IN}in $(fmt_num "$in_tokens")$RST"
  is_num "$out_tokens" && add "${C_OUT}out $(fmt_num "$out_tokens")$RST"
  is_num "$cached_tokens" && [ "$cached_tokens" -gt 0 ] && \
    add "${C_CACHE}cached $(fmt_num "$cached_tokens")$RST"
  [ -n "$context_used" ] && \
    add "${C_CTX}context ${context_used}% of $(fmt_compact "$context_size")$RST"
  # Suppressed at zero for the same reason cached is: a fresh session has nothing
  # to report there yet, and the row is short of space before it is short of ink.
  [ -n "$cost_usd" ] && [ "$cost_usd" != "0.00" ] && add "${C_COST}\$$cost_usd$RST"

  printf '\n%s' "$line"
fi

# Line 5: the prompt this session is working on, so the question survives
# scrolling out of view. Grey like the account badge — context to recall rather
# than a figure to watch, which leaves the quota bar as the only thing on the
# status line that changes colour. Nothing is truncated here: Claude Code renders
# every row with wrap="truncate", cutting at the terminal width and appending the
# ellipsis itself, and that width is neither in the payload nor reachable without
# a tty. The text is a printf argument, never the format, so a % in a prompt is
# printed rather than interpreted.
[ -n "$prompt_text" ] && \
  printf '\n💬 %s%-9s%s %s%s%s' "$C_DIM" 'prompt' "$RST" "$C_DIM" "$prompt_text" "$RST"

printf '\n'
