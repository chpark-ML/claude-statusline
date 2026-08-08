# Prompt Preview Row Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a fifth status line row showing the current session's most recent prompt, read from the transcript Claude Code already points the payload at.

**Architecture:** The payload carries `transcript_path`; the transcript carries a `last-prompt` record whose value Claude Code has already folded to one line and cut at 200 characters. The script reads a fixed 128 KB tail of that file, filters for candidate lines, validates them, and prints the newest. Nothing is reshaped and nothing is truncated by us.

**Tech Stack:** bash 3.2, jq (with a grep/sed fallback), POSIX `tail`/`grep`/`sed`.

**Spec:** `docs/superpowers/specs/2026-08-08-prompt-preview-design.md`

## Global Constraints

- bash 3.2 — no bash 4 syntax (no associative arrays, no `${x^^}`, no `readarray`).
- BSD and GNU userland both. No `\+` in BRE, no GNU-only `sed -i`, no `grep -P`.
- jq is optional. Every field must have a grep/sed path or be documented as dropped.
- Match the surrounding comment style: comments explain *why*, in prose, above the block they describe.
- Colours come from the palette block at the top of `statusline.sh`. Do not introduce new colour constants — the prompt row uses the existing `CLR_GRAY` via `C_DIM`.
- Emit rows individually at the bottom of the file so deleting a block drops a row, as `README.md` promises under "Customising".
- The status line runs on every refresh. No per-field subshell loops; no unbounded file reads.
- Verification is build-and-inspect: run the command, read the output, compare against the stated expectation. There is no test framework in this repository and this plan does not add one.

---

## File Structure

| File | Responsibility | Change |
|---|---|---|
| `statusline.sh` | Renders the status line | Read `transcript_path`, extract the prompt, print row 5 |
| `install.sh` | Install/uninstall + smoke render | Give the smoke payload a fixture transcript so the new row appears in the install preview |
| `README.md` | User documentation | Row table, off switch beside the privacy note, installer's temp file |
| `preview.html` | Theme checker | The new row in all three sample blocks |
| `docs/statusline.svg` | README hero image | Regenerate at five rows |
| `docs/states.svg` | README states image | Regenerate at five rows across four panels |

---

### Task 1: Read the prompt and render row 5 (jq path)

**Files:**
- Modify: `statusline.sh:158-159` (constant), `statusline.sh:230-247` (jq field list), `statusline.sh:319` (derived value), `statusline.sh:376-378` (rendering)
- Modify: `README.md:86-94` (row table), `README.md:118-126` (privacy note)

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: shell variables `transcript_path` (string, may be empty), `PROMPT_TAIL` (integer byte count), `prompt_text` (string, empty when the row must be omitted). Task 2 fills the jq-less branch of the same `if`.

- [ ] **Step 1: Write the check and run it to establish the baseline**

```bash
cd "$(git rev-parse --show-toplevel)"
FX=$(mktemp)
printf '%s\n' '{"type":"last-prompt","lastPrompt":"why does the weekly gauge reset before the five-hour one","leafUuid":"u","sessionId":"s"}' > "$FX"
PAYLOAD='{"workspace":{"current_dir":"'"$HOME"'/work/api"},"model":{"display_name":"Opus 5"},"effort":{"level":"high"},"transcript_path":"'"$FX"'","context_window":{"context_window_size":1000000,"current_usage":{"input_tokens":4000,"cache_creation_input_tokens":12000,"cache_read_input_tokens":116410},"total_output_tokens":1219}}'
printf '%s' "$PAYLOAD" | NO_COLOR=1 bash statusline.sh
rm -f "$FX"
```

Expected right now — two rows, no prompt row. This is the failing state:

```
📁 ~/work/api  ⎇ main  🤖 Opus 5  🔥 high  👤 <you>
📊 tokens    in 4,000 · out 1,219 · cached 128,410 · context 13% of 1M
```

- [ ] **Step 2: Add the tail-window constant**

In `statusline.sh`, immediately after the `SPAN_7D=604800   # 7 days` line, add:

```bash
# How far back to read the transcript for the newest prompt. Those files reach
# tens of megabytes, while the record sits a few hundred bytes from the end —
# 25 KB at worst across the transcripts this was measured against. Reading a
# fixed window keeps the cost flat however large the session grows.
PROMPT_TAIL=131072
```

- [ ] **Step 3: Pull `transcript_path` out of the payload**

In the jq branch, the field list ends with the seven-day reset. Change only those two lines — leave the `join(...)` line alone, it contains a literal U+001F byte that must not be retyped:

Find:
```
        (.rate_limits.seven_day.resets_at // "")
      ] | map(tostring)
```
Replace with:
```
        (.rate_limits.seven_day.resets_at // ""),
        (.transcript_path // "")
      ] | map(tostring)
```

And add `transcript_path` to the end of the `read` variable list, so it becomes:

```bash
  IFS=$'\037' read -r current_dir model_name effort_level context_size \
      cu_in cu_out cu_cc cu_cr total_out rl5_used rl5_reset rl7_used rl7_reset \
      transcript_path <<< "$(
```

- [ ] **Step 4: Extract the prompt**

In `statusline.sh`, after the `account="${account%%@*}"` block that closes the account section, add:

```bash
# The prompt this session is working on. Claude Code appends a last-prompt
# record on every submission and normalises the value on the way in — newlines
# folded to spaces, trimmed, cut at 200 characters with an ellipsis — so the
# field is already a one-line preview and needs no reshaping here.
#
# jq parses each candidate line itself rather than trusting the grep, which is
# only a prefilter. `last-prompt` is ordinary text as far as a transcript is
# concerned, and a session that discusses this feature carries it in message
# content; raw mode also discards the half line tail leaves at the head of the
# window. Set STATUSLINE_NO_PROMPT to drop the row.
prompt_text=""
if [ -z "${STATUSLINE_NO_PROMPT:-}" ] && [ -r "${transcript_path:-}" ]; then
  if [ "$HAS_JQ" -eq 1 ]; then
    prompt_text=$(tail -c "$PROMPT_TAIL" "$transcript_path" | grep 'last-prompt' \
      | jq -Rr 'fromjson? | select(.type == "last-prompt") | .lastPrompt // empty' 2>/dev/null \
      | tail -1)
  fi
fi
```

- [ ] **Step 5: Render the row**

At the bottom of `statusline.sh`, between the tokens block's closing `fi` and the final `printf '\n'`, add:

```bash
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
```

- [ ] **Step 6: Run the check from Step 1 again**

Expected — three rows, the label aligned with `tokens`:

```
📁 ~/work/api  ⎇ main  🤖 Opus 5  🔥 high  👤 <you>
📊 tokens    in 4,000 · out 1,219 · cached 128,410 · context 13% of 1M
💬 prompt    why does the weekly gauge reset before the five-hour one
```

- [ ] **Step 7: Check every case that must omit the row**

Each of these must print two rows and exit 0.

```bash
cd "$(git rev-parse --show-toplevel)"
FX=$(mktemp)
printf '%s\n' '{"type":"last-prompt","lastPrompt":"visible","leafUuid":"u","sessionId":"s"}' > "$FX"
mk() { printf '{"workspace":{"current_dir":"/tmp"},"model":{"display_name":"Opus 5"}%s,"context_window":{"context_window_size":1000000,"current_usage":{"input_tokens":4000}}}' "$1"; }

for label in no-field missing-file empty-file no-record kill-switch; do
  case $label in
    no-field)     p=$(mk '') ; env= ;;
    missing-file) p=$(mk ',"transcript_path":"/nonexistent/x.jsonl"') ; env= ;;
    empty-file)   : > "$FX.empty"; p=$(mk ',"transcript_path":"'"$FX.empty"'"') ; env= ;;
    no-record)    printf '%s\n' '{"type":"assistant"}' > "$FX.norec"; p=$(mk ',"transcript_path":"'"$FX.norec"'"') ; env= ;;
    kill-switch)  p=$(mk ',"transcript_path":"'"$FX"'"') ; env=STATUSLINE_NO_PROMPT=1 ;;
  esac
  n=$(printf '%s' "$p" | env $env NO_COLOR=1 bash statusline.sh; echo "rc=$?")
  printf '%-13s rows=%s %s\n' "$label" "$(printf '%s' "$n" | grep -c '^[📁📊💬]')" "$(printf '%s' "$n" | tail -1)"
done
rm -f "$FX" "$FX.empty" "$FX.norec"
```

Expected — every line reads `rows=2` and `rc=0`:

```
no-field      rows=2 rc=0
missing-file  rows=2 rc=0
empty-file    rows=2 rc=0
no-record     rows=2 rc=0
kill-switch   rows=2 rc=0
```

- [ ] **Step 8: Check that a decoy line in message content cannot win**

```bash
cd "$(git rev-parse --show-toplevel)"
FX=$(mktemp)
{
  printf '%s\n' '{"type":"last-prompt","lastPrompt":"an older prompt","leafUuid":"u","sessionId":"s"}'
  printf '%s\n' '{"parentUuid":"x","type":"assistant","message":{"content":[{"type":"text","text":"grep {\"type\":\"last-prompt\" here"}]}}'
  printf '%s\n' '{"type":"last-prompt","lastPrompt":"say \"hello\" and a backslash \\ then done","leafUuid":"u","sessionId":"s"}'
} > "$FX"
printf '{"workspace":{"current_dir":"/tmp"},"model":{"display_name":"Opus 5"},"transcript_path":"%s","context_window":{"context_window_size":1000000,"current_usage":{"input_tokens":4000}}}' "$FX" \
  | NO_COLOR=1 bash statusline.sh | tail -1
rm -f "$FX"
```

Expected exactly — the decoy skipped, the escapes resolved:

```
💬 prompt    say "hello" and a backslash \ then done
```

- [ ] **Step 9: Confirm the cost against a real transcript**

```bash
cd "$(git rev-parse --show-toplevel)"
BIG=$(ls -S ~/.claude/projects/*/*.jsonl 2>/dev/null | head -1); ls -lh "$BIG"
time ( for i in $(seq 20); do
  tail -c 131072 "$BIG" | grep 'last-prompt' \
    | jq -Rr 'fromjson? | select(.type == "last-prompt") | .lastPrompt // empty' 2>/dev/null | tail -1 >/dev/null
done )
```

Expected: total under 0.4s for 20 runs — roughly 8 ms each — regardless of the file's size. If it is materially slower, stop and report rather than raising `PROMPT_TAIL`.

- [ ] **Step 10: Document the row**

In `README.md`, add a row to the table under "What each row shows", after the `📊 tokens` line:

```markdown
| 💬 `prompt` | `transcript_path` | The session's most recent prompt. Claude Code stores it already folded to one line and cut at 200 characters, so the row is a read rather than a reformat — about 8 ms per refresh whatever the transcript's size |
```

Then extend the "The account badge" section with the off switch. After the existing `account="${account%%@*}"` snippet, add:

```markdown
The same reasoning applies harder to the prompt row, which puts whatever you last
typed into every screenshot and screen share. It is on by default because that is
what makes it useful, but one variable turns it off:

```sh
STATUSLINE_NO_PROMPT=1
```

Set it wherever Claude Code picks up your environment, or delete the `💬 prompt`
block at the bottom of `statusline.sh`.
```

- [ ] **Step 11: Commit**

```bash
git add statusline.sh README.md
git commit -m "Show the session's most recent prompt on a fifth row"
```

---

### Task 2: Extract the prompt without jq

**Files:**
- Modify: `statusline.sh` — the `if [ "$HAS_JQ" -eq 1 ]` added in Task 1 Step 4, and the fallback field block ending at `rl7_reset=$(grep_num "$rl7_obj" "resets_at")`

**Interfaces:**
- Consumes: `transcript_path`, `PROMPT_TAIL`, `prompt_text` from Task 1.
- Produces: nothing new. Fills the `else` branch so `prompt_text` is populated on machines without jq.

- [ ] **Step 1: Write the check and run it to establish the baseline**

Hiding jq needs care. Emptying `PATH` takes `date`, `sed`, `git` and `tail` with
it and the script fails for unrelated reasons, and trimming to `/usr/bin:/bin` is
not enough either — jq is `/usr/bin/jq` on a stock macOS with a package-manager
install. Build a directory holding every tool the script needs except jq:

```bash
cd "$(git rev-parse --show-toplevel)"
NOJQ=$(mktemp -d)
for c in date sed grep git tail head awk cat tr; do p=$(command -v "$c") && ln -sf "$p" "$NOJQ/$c"; done
PATH=$NOJQ command -v jq && echo "STOP: jq still reachable" || echo "jq hidden"

FX=$(mktemp)
printf '%s\n' '{"type":"last-prompt","lastPrompt":"say \"hello\" and a backslash \\ then done","leafUuid":"u","sessionId":"s"}' > "$FX"
P='{"workspace":{"current_dir":"/tmp"},"model":{"display_name":"Opus 5"},"transcript_path":"'"$FX"'","context_window":{"context_window_size":1000000,"current_usage":{"input_tokens":4000}}}'
echo "with jq: $(printf '%s' "$P" | NO_COLOR=1 bash statusline.sh | tail -1)"
echo "no jq :  $(printf '%s' "$P" | PATH=$NOJQ NO_COLOR=1 bash statusline.sh | tail -1)"
rm -rf "$NOJQ" "$FX"
```

Expected right now — `jq hidden`, then the two lines disagree, which is the
failing state. `with jq` prints the prompt row; `no jq` prints the tokens row
instead, because the fallback is empty. Keep `$NOJQ` handy for Step 4 and Step 5.

If the `no jq` line is missing the `👤` badge or the gauges entirely, a tool is
absent from the shim — add it to the `for` list rather than working around it.

- [ ] **Step 2: Read `transcript_path` in the jq-less field block**

After the line that reads the seven-day reset percentages:

```bash
  rl7_used=$(grep_num "$rl7_obj" "used_percentage"); rl7_reset=$(grep_num "$rl7_obj" "resets_at")
```

add:

```bash
  transcript_path=$(grep_str "$input" "transcript_path")
```

- [ ] **Step 3: Add the fallback extraction**

Give the `if [ "$HAS_JQ" -eq 1 ]` inside the prompt block an `else`:

```bash
  else
    # Only two escapes occur in practice — \" and \\ — because Claude Code has
    # already folded the newlines out and does not escape non-ASCII. The record
    # is matched at the start of the line: without jq to validate a candidate,
    # anchoring is what keeps a transcript that quotes this string in message
    # content from winning.
    prompt_text=$(tail -c "$PROMPT_TAIL" "$transcript_path" \
      | grep '^{"type":"last-prompt"' | tail -1 \
      | grep -oE '"lastPrompt":"([^"\\]|\\.)*"' \
      | sed 's/^"lastPrompt":"//; s/"$//; s/\\"/"/g; s/\\\\/\\/g')
  fi
```

- [ ] **Step 4: Run the check from Step 1 again**

Expected — both lines identical:

```
with jq:
💬 prompt    say "hello" and a backslash \ then done
no jq:  
💬 prompt    say "hello" and a backslash \ then done
```

- [ ] **Step 5: Re-run Task 1's omission checks without jq**

Re-run the Task 1 Step 7 block with the shim from Step 1 in place — change its
`env $env NO_COLOR=1 bash statusline.sh` to `env $env PATH=$NOJQ NO_COLOR=1 bash statusline.sh`.

Expected: `rows=2` and `rc=0` on all five lines, exactly as with jq.

- [ ] **Step 6: Commit**

```bash
git add statusline.sh
git commit -m "Read the prompt without jq too"
```

---

### Task 3: Show the row in the installer's preview

**Files:**
- Modify: `install.sh:139-152` (smoke test)
- Modify: `README.md:46` (what install touches)

**Interfaces:**
- Consumes: the `transcript_path` payload field and `STATUSLINE_NO_PROMPT` behaviour from Tasks 1–2.
- Produces: nothing consumed by later tasks.

- [ ] **Step 1: Run the installer's preview and see the gap**

```bash
cd "$(git rev-parse --show-toplevel)"
sed -n '/^say "preview"/,/^fi$/p' install.sh
```

The payload built there has no `transcript_path`, so the preview shows four rows and the new one is invisible in exactly the place meant to catch a broken install.

- [ ] **Step 2: Give the smoke test a fixture transcript**

In `install.sh`, replace the smoke-test block. The existing block runs from the `now=$(date +%s)` line through the closing `fi` of the `if [ -n "$out" ]` check. Replace it with:

```bash
now=$(date +%s)
# The payload carries no transcript of its own, so the prompt row would be
# missing from the one preview meant to catch a broken install. A one-line
# fixture stands in for it and is removed again immediately; this is the only
# thing either direction writes outside ~/.claude.
fixture=$(mktemp)
printf '%s\n' '{"type":"last-prompt","lastPrompt":"why does the weekly gauge reset before the five-hour one","leafUuid":"u","sessionId":"s"}' > "$fixture"
out=$(printf '%s' '{"version":"0","workspace":{"current_dir":"'"$HOME"'"},"model":{"display_name":"Opus 5 (1M context)"},"effort":{"level":"high"},"transcript_path":"'"$fixture"'","context_window":{"context_window_size":1000000,"current_usage":{"input_tokens":4000,"cache_creation_input_tokens":12000,"cache_read_input_tokens":116410},"total_input_tokens":132410,"total_output_tokens":1219},"rate_limits":{"five_hour":{"used_percentage":31,"resets_at":'$(( now + 6480 ))'},"seven_day":{"used_percentage":2,"resets_at":'$(( now + 401400 ))'}}}' \
  | bash "$DEST" 2>&1)
rm -f "$fixture"
if [ -n "$out" ]; then
  printf '%s\n' "$out" | sed 's/^/  /'
else
  warn "smoke test produced no output"
fi
```

Keep the comment above `now=$(date +%s)` that explains why reset times are relative.

- [ ] **Step 3: Run the installer and read the preview**

```bash
cd "$(git rev-parse --show-toplevel)"
./install.sh
```

Expected: the preview block shows five indented rows, the last one `💬 prompt   why does the weekly gauge reset before the five-hour one`.

- [ ] **Step 4: Confirm no fixture is left behind**

```bash
ls -t "${TMPDIR:-/tmp}" | head -20
```

Expected: no new `tmp.*` file from the run above. If one is there, the `rm -f "$fixture"` is misplaced.

- [ ] **Step 5: Note the temporary file in the README**

`README.md` currently opens the "What install and uninstall touch" section with:

```markdown
Everything happens inside `~/.claude`. Nothing is written elsewhere, nothing needs `sudo`, and no shell profile or `PATH` is modified.
```

Replace it with:

```markdown
Everything happens inside `~/.claude`, with one exception noted below. Nothing needs `sudo`, and no shell profile or `PATH` is modified.
```

Then extend the numbered step 5 under `./install.sh`, which currently ends "renders one line from a synthetic payload so a broken install shows up here rather than in the UI", by appending:

```markdown
   That payload needs a transcript for the prompt row, so a one-line fixture is written with `mktemp` and deleted as soon as the preview has rendered. It is the only thing either direction writes outside `~/.claude`.
```

- [ ] **Step 6: Commit**

```bash
git add install.sh README.md
git commit -m "Render the prompt row in the install preview"
```

---

### Task 4: Redraw the documentation images

**Files:**
- Modify: `preview.html:131-134`, `preview.html:140-143`, `preview.html:149-152`
- Modify: `docs/statusline.svg`
- Modify: `docs/states.svg`
- Modify: `README.md:5` and `README.md:13` (image alt text)

**Interfaces:**
- Consumes: the rendered row's exact shape from Task 1 — `💬 ` then `prompt` padded to nine columns, then one space, then the text; label and text both `#808080`.
- Produces: nothing consumed by later tasks.

The sample prompt for all three files, chosen to sit within the ~70-column width the existing rows use:

```
why does the weekly gauge reset before the five-hour one…
```

- [ ] **Step 1: Add the row to `preview.html`**

Three sample blocks end with a `📊 tokens` div at lines 134, 143 and 152. After each, add:

```html
        <div class="tl">💬 <span style="color:#808080">prompt   </span> <span style="color:#808080">why does the weekly gauge reset before the five-hour one…</span></div>
```

- [ ] **Step 2: Open `preview.html` and check it against a real render**

```bash
cd "$(git rev-parse --show-toplevel)"
open preview.html   # or: python3 -m http.server, then browse to it
```

Switch through the terminal themes. Expected: the prompt row's grey matches the `5-hour` / `weekly` / `tokens` labels exactly, and the row reads on the dark themes.

- [ ] **Step 3: Grow `docs/statusline.svg` by one row**

The geometry is regular: 23 px per row, first baseline 23.7 px below the panel's top edge.

- `<svg ... height="154" viewBox="0 0 760 154"` → `height="177" viewBox="0 0 760 177"`
- `<rect x="20" y="20" width="720" height="114"` → `height="137"`
- After the `y="112.7"` text element, add a new one at `y="135.7"`:

```xml
<text x="34" y="135.7" font-family="ui-monospace,SFMono-Regular,SF Mono,Menlo,DejaVu Sans Mono,Consolas,monospace" font-size="13.5" xml:space="preserve"><tspan fill="#d0d0d0">💬 </tspan><tspan fill="#808080">prompt   </tspan><tspan fill="#d0d0d0"> </tspan><tspan fill="#808080">why does the weekly gauge reset before the five-hour one…</tspan></text>
```

- [ ] **Step 4: Grow `docs/states.svg` by one row per panel**

Four panels, each gaining 23 px, so every panel below shifts. Final geometry:

| Panel | Label `y` | Rect `y` | Row baselines |
|---|---|---|---|
| normal · dark | 31 | 42 | 65.7 · 88.7 · 111.7 · 134.7 · **157.7** |
| heavy · dark | 187 → **210** | 198 → **221** | 244.7 · 267.7 · 290.7 · 313.7 · **336.7** |
| normal · light | 343 → **389** | 354 → **400** | 423.7 · 446.7 · 469.7 · 492.7 · **515.7** |
| heavy · light | 499 → **568** | 510 → **579** | 602.7 · 625.7 · 648.7 · 671.7 · **694.7** |

- Every `<rect ... height="114"` → `height="137"`
- `<svg ... height="644" viewBox="0 0 760 644"` → `height="736" viewBox="0 0 760 736"`
- The two dark panels get this element, each at its own baseline (`157.7`, `336.7`):

```xml
<text x="34" y="157.7" font-family="ui-monospace,SFMono-Regular,SF Mono,Menlo,DejaVu Sans Mono,Consolas,monospace" font-size="13.5" xml:space="preserve"><tspan fill="#d0d0d0">💬 </tspan><tspan fill="#808080">prompt   </tspan><tspan fill="#d0d0d0"> </tspan><tspan fill="#808080">why does the weekly gauge reset before the five-hour one…</tspan></text>
```

- The two light panels use `#24292f` where the dark ones use `#d0d0d0`; `#808080` is unchanged, because these panels exist to show the dark-tuned palette failing on white. Baselines `515.7` and `694.7`:

```xml
<text x="34" y="515.7" font-family="ui-monospace,SFMono-Regular,SF Mono,Menlo,DejaVu Sans Mono,Consolas,monospace" font-size="13.5" xml:space="preserve"><tspan fill="#24292f">💬 </tspan><tspan fill="#808080">prompt   </tspan><tspan fill="#24292f"> </tspan><tspan fill="#808080">why does the weekly gauge reset before the five-hour one…</tspan></text>
```

- [ ] **Step 5: Inspect both images**

```bash
cd "$(git rev-parse --show-toplevel)"
open docs/statusline.svg docs/states.svg
```

Expected: five evenly spaced rows in every panel, no row clipped by a panel edge, no panel overlapping the label beneath it, and even top and bottom padding inside each panel.

- [ ] **Step 6: Update the alt text**

`README.md:5` currently ends "…then a token breakdown". Append ", then the session's most recent prompt".

`README.md:13` describes the states image; leave its wording, it describes panels rather than rows.

- [ ] **Step 7: Commit**

```bash
git add preview.html docs/statusline.svg docs/states.svg README.md
git commit -m "Redraw the documentation images with the prompt row"
```

---

## Done when

All four tasks are committed and this holds:

```bash
cd "$(git rev-parse --show-toplevel)"
./install.sh
```

prints a five-row preview whose last row is the prompt, and `git status` is clean.
