# claude-statusline

A status line for [Claude Code](https://code.claude.com) that answers one question at a glance: **how much room is left before something stops.**

<img src="docs/statusline.svg" alt="Statusline showing directory, branch, model, effort, version and clock on the first line, then context, 5-hour and weekly usage gauges, then a token breakdown" width="760">

Three consumption gauges share one label column and one format — `label · N% used · bar · when it resets` — so they read down the page as a single scale. Everything comes from the JSON Claude Code already pipes to the status line; no external usage tracker is required.

The bar shifts from green to amber at 75% and to red at 90%. Below, normal and critical usage on a black terminal, then the same two on a white one:

<img src="docs/states.svg" alt="The statusline at normal and critical usage on a black terminal, then the same two on a white terminal" width="760">

The light panels are not a bug. The palette is tuned for a dark terminal — see [Palette](#palette) for the change that fixes it.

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

The standalone form is also how you set up a server: run that one line over ssh and you are done. On a host with no outbound network access, copy `statusline.sh` and `install.sh` across yourself — the installer prefers the copy next to it and skips the download.

## Requirements

| | |
|---|---|
| **bash** | 3.2 or newer — no bash 4 syntax, so old servers and stock macOS both work |
| **jq** | required for the context and rate-limit gauges. Without it the line still renders, but those rows drop out |
| **git** | optional; the branch badge appears only inside a repository |
| **date** | GNU or BSD, detected at startup |
| **font** | the bar uses U+25B0/U+25B1 and the branch mark is U+2387, all in widely shipped Unicode blocks — no Nerd Font needed |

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

Identity keeps its colours. The gauge bar has its own, deliberately muted ramp.

<img src="docs/palette.svg" alt="Palette swatches in two groups — identity colours and gauge bar shades — with contrast ratios against white and black" width="600">

Only the bar changes colour as usage climbs; the percentage next to it stays grey at every level, so nothing outside the bar moves. The three fill shades are the most balanced pastels in the 256-colour cube, each clearing 2.7:1 on white and 5.6:1 on black. A brighter ramp reads better on a dark terminal but disappears on a light one — a pure-white fill at 90% scored 1.0:1 on white, which is to say it was invisible.

Splitting fill from track matters as much as the colour: the unfilled part sits at `#585858` and recedes, where a single-colour bar reads as one solid block and the level is hard to judge.

The identity colours are still dark-terminal-first — `#0087d7` and `#875fd7` sit near 4:1 on white, legible but not comfortable. Swapping those two for `#005f87` and `#5f00af` is the change that makes the whole line work on a light background.

`preview.html` renders the real escape sequences over several terminal themes and recomputes every ratio as you switch backgrounds. Open it locally to check a theme before committing to it.

## Customising

Everything worth changing sits in the first 40 lines of `statusline.sh`: the palette, `gauge_color()` for the 75% and 90% thresholds, and `BAR_FILL` / `BAR_TRACK` for the bar glyphs. Rows are emitted individually near the bottom of the file — delete a `printf` block to drop a row.

## Credits

Derived from [cc-statusline](https://github.com/chongdashu/cc-statusline) by Chong-U Lim, MIT licensed. This version replaces transcript-file parsing with Claude Code's native `context_window` payload, adds the effort badge and native rate-limit gauges, and reworks the palette and layout. Both copyright notices are retained in [LICENSE](LICENSE).
