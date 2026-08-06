# claude-statusline

A status line for [Claude Code](https://code.claude.com) that answers one question at a glance: **how much room is left before something stops.**

<img src="docs/statusline.svg" alt="Statusline showing directory, branch, model, effort, version and clock on the first line, then context, 5-hour and weekly usage gauges, then a token breakdown" width="760">

Three consumption gauges share one label column and one format — `label · N% used · bar · when it resets` — so they read down the page as a single scale. Everything comes from the JSON Claude Code already pipes to the status line; no external usage tracker is required.

Gauges change colour as they fill, at 75% and again at 90%. Below, normal and critical usage on a black terminal, then the same two on a white one:

<img src="docs/states.svg" alt="The statusline at normal and critical usage on a black terminal, then the same two on a white terminal" width="760">

The light panels are not a bug. The palette is tuned for a dark terminal, and on white the status colours drop below a 3:1 contrast ratio — see [Palette](#palette) for the swap that fixes it.

## Install

From a clone:

```sh
git clone https://github.com/chpark-ML/claude-statusline.git
cd claude-statusline && ./install.sh
```

Or standalone:

```sh
curl -fsSL https://raw.githubusercontent.com/chpark-ML/claude-statusline/main/install.sh | bash
```

Restart Claude Code afterwards. The installer merges one key into `~/.claude/settings.json` and backs the file up first — your existing `model`, `permissions`, and plugin settings are left alone.

To roll several servers at once:

```sh
./deploy.sh user@host1 user@host2
```

`deploy.sh` copies the script and the installer to each host and runs the same installer there, so remote hosts take the identical code path and need no network access of their own.

## Requirements

| | |
|---|---|
| **bash** | 3.2 or newer — no bash 4 syntax, so old servers and stock macOS both work |
| **jq** | required for the context and rate-limit gauges. Without it the line still renders, but those rows drop out |
| **git** | optional; the branch badge appears only inside a repository |
| **date** | GNU or BSD, detected at startup |

## What each row shows

| Row | Source | Notes |
|---|---|---|
| 💬 `context` | `context_window.current_usage` | Input + cache creation + cache read against the model's window |
| ⌛ `5-hour` | `rate_limits.five_hour` | Claude.ai Pro/Max only, and only after the session's first API response |
| 📅 `weekly` | `rate_limits.seven_day` | Same |
| 📊 `tokens` | `context_window.total_*` | A **current-context snapshot**, not session totals — `in` already includes cache reads, and `cached` shows how much of it came from cache |
| 🔥 effort | `effort.level` | Absent on models without a reasoning-effort parameter |
| 🕐 clock | render time | The rows above are a snapshot from the last refresh tick; this tells you how fresh it is |

Reset times show as a clock within 24 hours (`13:34`) and gain a date beyond that (`8/11 03:09`), each followed by the countdown.

If `rate_limits` is missing, the script falls back to [`ccusage`](https://www.npmjs.com/package/ccusage) for the 5-hour window when it happens to be installed. Installing it is not necessary on current Claude Code versions.

## Palette

Tuned for a **dark terminal**. Ratios shown are against black:

<img src="docs/palette.svg" alt="Seven palette swatches with hex codes, roles and contrast ratios against a black background" width="560">

On a white terminal the last three fall below 3:1 — `#00af5f` to 2.9, `#ffaf5f` to 1.8, `#ff8787` to 2.3 — and become hard to read. That is the deliberate trade: bright, desaturated status colours separate strongly on a dark ground at the cost of light-background legibility. Swap them at the top of `statusline.sh` for `#5f875f`, `#af5f00`, and `#d70000` if you need a palette that survives both.

`preview.html` renders the real escape sequences over several terminal themes and recomputes every ratio as you switch backgrounds. Open it locally to check a theme before committing to it.

## Customising

Everything worth changing sits in the first 40 lines of `statusline.sh`: the seven palette entries, and `gauge_color()`, which sets the 75% and 90% thresholds. Rows are emitted individually near the bottom of the file — delete a `printf` block to drop a row.

## Credits

Derived from [cc-statusline](https://github.com/chongdashu/cc-statusline) by Chong-U Lim, MIT licensed. This version replaces transcript-file parsing with Claude Code's native `context_window` payload, adds the effort badge and native rate-limit gauges, and reworks the palette and layout. Both copyright notices are retained in [LICENSE](LICENSE).
