# claude-statusline

A status line for [Claude Code](https://code.claude.com) that answers one question at a glance: **how much room is left before something stops.**

<img src="docs/statusline.svg" alt="Statusline showing directory, branch, model, effort and account on the first line, then 5-hour and weekly rows each carrying a quota bar, a countdown, a clock bar and a reset time, then a token breakdown, then the session's most recent prompt" width="760">

The two rate-limit gauges share one label column and one format — `label · N% used · bar · time left · bar · when it resets` — so they read down the page as a single scale. Bars earn their space for those two rows because they refill on a clock; context does not, so it sits with the other token figures instead. Everything comes from the JSON Claude Code already pipes to the status line; no external usage tracker is required.

Each of those rows carries **two bars of equal width**: how much of the quota is gone, and how much of the window is. Reading one against the other is the point — a quota bar ahead of its clock bar means the window is being spent faster than it refills, and one behind means there is slack. The reset time is last on the row, in the same column on both, so the two are easy to compare or ignore together.

Only the quota bar takes the warning ramp: green to amber at 75%, red at 90%. The clock bar holds one muted blue at every level, because a nearly-elapsed window is good news rather than something to warn about. Below, normal and heavy usage on a black terminal, then the same two on a white one:

<img src="docs/states.svg" alt="The statusline at normal and heavy usage on a black terminal, then the same two on a white terminal" width="760">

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

Restart Claude Code afterwards.

The standalone form is also how you set up a server: run that one line over ssh and you are done. On a host with no outbound network access, copy `statusline.sh` and `install.sh` across yourself — the installer prefers the copy next to it and skips the download.

To put things back:

```sh
./install.sh --uninstall
```

Both directions are described in detail under [What install and uninstall touch](#what-install-and-uninstall-touch).

## What install and uninstall touch

Everything happens inside `~/.claude`, apart from the short-lived temporary files noted below. If `CLAUDE_CONFIG_DIR` is set, that directory is used instead wherever `~/.claude` appears here, and the command is written as `"$CLAUDE_CONFIG_DIR"/statusline.sh`; run the installer once per config directory. Nothing needs `sudo`, and no shell profile or `PATH` is modified.

**`./install.sh`**

1. Creates `~/.claude` if it is missing.
2. Writes `~/.claude/statusline.sh` and makes it executable. The copy comes from the file next to the installer when run from a clone, and from a download otherwise. If the download fails the script stops here with exit 1, before `settings.json` is touched at all.
3. Snapshots `~/.claude/settings.json` to `settings.json.bak-YYYYMMDD-HHMMSS`. A counter is appended if that name is taken, so a second run in the same second cannot overwrite the first snapshot. An absent `settings.json` is created as `{}` first.
4. Sets one key in that file, through `jq` or `python3`:

   ```json
   "statusLine": { "type": "command", "command": "~/.claude/statusline.sh", "padding": 0 }
   ```

   The file is parsed and re-serialised, never replaced. With `jq` the rewrite goes through a `mktemp` file before replacing the original; the `python3` path rewrites the file in place, which is what the snapshot in step 3 is for. Every other key — `model`, `permissions`, `env`, plugins, anything Claude Code itself put there — is carried across untouched. If neither tool is available the file is left alone and the key is printed for you to paste.
5. Prints the bash, `jq` and `date` it found, then renders one line from a synthetic payload so a broken install shows up here rather than in the UI.
   That payload needs a transcript for the prompt row, so a one-line fixture is written with `mktemp` and deleted as soon as the preview has rendered.

**`./install.sh --uninstall`**

1. Snapshots `settings.json` the same way.
2. Deletes the `statusLine` key, and only that key.
3. Deletes `~/.claude/statusline.sh`.

It does not roll the file back. Anything Claude Code changed while the status line was installed — model, effort level, theme, added permissions — stays exactly as it is. Running it twice is harmless.

**Not touched by either**

`~/.claude.json` (`$CLAUDE_CONFIG_DIR/.claude.json` when that is set) is only ever read, at render time, for the account address; the installer never opens it. Snapshots are never pruned, so repeated installs accumulate `settings.json.bak-*` files that you can delete whenever you like.

Set `STATUSLINE_RAW_BASE` to install from a fork or a pinned commit instead of `main`.

## Requirements

| | |
|---|---|
| **bash** | 3.2 or newer — no bash 4 syntax, so old servers and stock macOS both work |
| **jq** | recommended. The whole payload is parsed in one jq call; without it the line still renders from grep/sed fallbacks, but `cached` drops out and `in` then includes cache |
| **git** | optional; the branch badge appears only inside a repository |
| **date** | GNU or BSD, detected at startup |
| **font** | the bar uses U+25B0/U+25B1 and the branch mark is U+2387, all in widely shipped Unicode blocks — no Nerd Font needed |

## What each row shows

| Row | Source | Notes |
|---|---|---|
| ⌛ `5-hour` | `rate_limits.five_hour` | Claude.ai Pro/Max only, and only after the session's first API response |
| 📅 `weekly` | `rate_limits.seven_day` | Same |
| 📊 `tokens` | `context_window.current_usage`, `cost.total_cost_usd` | `in` is fresh input with cache excluded, so `in + cached` is the whole context input and neither figure restates the other. `context` is that total as a share of the window. The trailing `$` is what the session has cost so far — Claude Code totals it and puts it in the payload, so it is free to show; a session *token* total is not in the payload and would mean summing the whole transcript on every refresh |
| 💬 `prompt` | `transcript_path` | The session's most recent prompt. Claude Code stores it already folded to one line and cut at 200 characters, so the row is a read rather than a reformat — about 8 ms per refresh whatever the transcript's size |
| 🔥 effort | `effort.level` | Absent on models without a reasoning-effort parameter |
| 👤 account | `~/.claude.json`, or `$CLAUDE_CONFIG_DIR/.claude.json` when set | The signed-in account, local part only. Not in the status line payload, so it is read from `oauthAccount.emailAddress` — about 7 ms per refresh |

Reset times show as a clock within 24 hours (`13:34`) and gain a date beyond that (`8/11 03:09`).

The clock bar is derived, not reported. The payload says when a window resets but never when it opened, so the start is taken as the reset time minus the window's fixed length — 5 hours and 7 days, the `SPAN_5H` and `SPAN_7D` constants. If `resets_at` is missing or unparseable, the countdown, the clock bar and the reset time all drop together and the row ends after the quota bar; nothing is guessed.

## Palette

Identity and the token figures carry hue; the gauge bars have their own shades.

<img src="docs/palette.svg" alt="Palette swatches in three groups — identity colours, tokens row colours, and gauge bar shades — with contrast ratios against white and black" width="600">

The five token figures sit on one row, so they are separated by **hue** rather than brightness — every pair is at least 40° apart on the wheel, which brightness alone cannot manage at readable contrast. The cost figure took the one gap the other four leave, at `#af5f87`, 70° clear of its nearest neighbour. The brighter `#d75f87` at that same hue was rejected for sitting one step from the gauge's 90% red `#d75f5f`, where it would read as a warning rather than a figure.

Only the quota bar changes colour as usage climbs; the percentage beside it stays grey at every level, so nothing outside that bar moves. The three fill shades are the most balanced pastels in the 256-colour cube, each clearing 2.7:1 on white and 5.6:1 on black. A brighter ramp reads better on a dark terminal but disappears on a light one — a pure-white fill at 90% scored 1.0:1 on white, which is to say it was invisible.

The clock bar sits outside that ramp at `#5f87d7`, one colour at every level, and matches the ramp for weight rather than receding from it — the two bars only tell you anything when read together. It was picked over the nearer `#5f87af`, which is dimmer against the unfilled track (1.9:1 against 2.0:1).

Splitting fill from track matters as much as the colour: the unfilled part sits at `#585858` and recedes, where a single-colour bar reads as one solid block and the level is hard to judge.

This is a dark-terminal palette. `#0087d7` and `#875fd7` sit near 4:1 on white — legible but not comfortable; swapping them for `#005f87` and `#5f00af` is the change that makes the whole line work on a light background.

`preview.html` renders the real escape sequences over several terminal themes and recomputes every ratio as you switch backgrounds. Open it locally to check a theme before committing to it.

## The account badge

Only the local part of the address is shown — `jane.doe`, not `jane.doe@example.com`. The badge exists to tell accounts apart, which the name already does, and the full address would otherwise sit in every screenshot and screen share.

To show the whole address, delete this line from `statusline.sh`:

```sh
account="${account%%@*}"
```

The same reasoning applies harder to the prompt row, which puts whatever you last
typed into every screenshot and screen share. It is on by default because that is
what makes it useful, but one variable turns it off:

```sh
STATUSLINE_NO_PROMPT=1
```

Set it wherever Claude Code picks up your environment, or delete the `💬 prompt`
block at the bottom of `statusline.sh`.

## Customising

Everything worth changing sits in the palette block near the top of `statusline.sh`, plus `gauge_color()` for the 75% and 90% thresholds, `BAR_FILL` / `BAR_TRACK` for the bar glyphs, and `BAR_W` for their width — both bars share it, which is what makes them comparable. Rows are emitted individually at the bottom of the file — delete a block to drop a row.

To go back to one bar per row, delete the second half of `gauge_row()`, from `[ -n "$rem" ] || return` down.

## Credits

Derived from [cc-statusline](https://github.com/chongdashu/cc-statusline) by Chong-U Lim, MIT licensed. This version replaces transcript-file parsing with Claude Code's native `context_window` payload, adds the effort badge and native rate-limit gauges, and reworks the palette and layout. Both copyright notices are retained in [LICENSE](LICENSE).
