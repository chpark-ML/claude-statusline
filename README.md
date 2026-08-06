# claude-statusline

A status line for [Claude Code](https://code.claude.com) that answers one question at a glance: **how much room is left before something stops.**

```
📁 ~/work/api-server  🌿 feat/parser  🤖 Opus 5 (1M context)  🎚️ high  📟 v2.1.223  🕐 11:34:07
🧠 context    13% used █░░░░░░░░░  132,410 / 1,000,000 tok
⌛ 5-hour     31% used ███░░░░░░░  resets 13:34 · 2h 0m
📅 weekly      2% used ░░░░░░░░░░  resets 8/11 03:09 · 4d 15h
📊 tokens    in 132,410 · out 1,219 · cached 128,410
```

Three consumption gauges share one label column and one format — `label · N% used · bar · when it resets` — so they read down the page as a single scale. Everything comes from the JSON Claude Code already pipes to the status line; no external usage tracker is required.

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
| 🧠 `context` | `context_window.current_usage` | Input + cache creation + cache read against the model's window |
| ⌛ `5-hour` | `rate_limits.five_hour` | Claude.ai Pro/Max only, and only after the session's first API response |
| 📅 `weekly` | `rate_limits.seven_day` | Same |
| 📊 `tokens` | `context_window.total_*` | A **current-context snapshot**, not session totals — `in` already includes cache reads, and `cached` shows how much of it came from cache |
| 🎚️ effort | `effort.level` | Absent on models without a reasoning-effort parameter |
| 🕐 clock | render time | The rows above are a snapshot from the last refresh tick; this tells you how fresh it is |

Reset times show as a clock within 24 hours (`13:34`) and gain a date beyond that (`8/11 03:09`), each followed by the countdown.

If `rate_limits` is missing, the script falls back to [`ccusage`](https://www.npmjs.com/package/ccusage) for the 5-hour window when it happens to be installed. Installing it is not necessary on current Claude Code versions.

## Palette

Tuned for a **dark terminal**. Contrast ratios are against white / black:

| Colour | Role | White | Black |
|---|---|---:|---:|
| `#0087d7` | directory, input tokens | 3.9 | 5.5 |
| `#875fd7` | model, output tokens | 4.5 | 4.7 |
| `#d700d7` | effort `max` / `xhigh` | 4.3 | 4.9 |
| `#808080` | labels, versions, chrome | 4.0 | 5.3 |
| `#00af5f` | git branch, low usage | 2.9 | 7.3 |
| `#ffaf5f` | warning, 75% and above | 1.8 | 11.6 |
| `#ff8787` | critical, 90% and above | 2.3 | 9.1 |

The bottom three are deliberately bright and desaturated: strong separation on a dark ground, bought at the cost of light-background legibility. **On a white terminal they fall below 3:1 and become hard to read.** Swap them at the top of `statusline.sh` for `#5f875f`, `#af5f00`, and `#d70000` if you need a palette that survives both backgrounds.

`preview.html` renders the real escape sequences over several terminal themes and recomputes every ratio as you switch backgrounds. Open it locally to check a theme before committing to it.

## Customising

Everything worth changing sits in the first 40 lines of `statusline.sh`: the seven palette entries, and `gauge_color()`, which sets the 75% and 90% thresholds. Rows are emitted individually near the bottom of the file — delete a `printf` block to drop a row.

## Credits

Derived from [cc-statusline](https://github.com/chongdashu/cc-statusline) by Chong-U Lim, MIT licensed. This version replaces transcript-file parsing with Claude Code's native `context_window` payload, adds the effort badge and native rate-limit gauges, and reworks the palette and layout. Both copyright notices are retained in [LICENSE](LICENSE).
