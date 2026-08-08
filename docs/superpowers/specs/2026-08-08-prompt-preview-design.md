# Prompt preview row

A fifth status line row showing the most recent prompt of the current session, so
the question being worked on stays visible after it has scrolled away.

```
📁 ~/projects/claude-statusline  ⎇ main  🤖 Opus 5 (1M context)  🔥 high  👤 changhyun.park
⌛ 5-hour   31% used ▰▰▰▱▱▱▱▱▱▱   1h 48m left ▰▰▰▰▰▰▱▱▱▱   resets 17:36
📅 weekly    2% used ▰▱▱▱▱▱▱▱▱▱   4d 15h left ▰▰▰▱▱▱▱▱▱▱   resets 8/13 07:18
📊 tokens   in 4,000 · out 1,219 · cached 128,410 · context 13% of 1M
💬 prompt   내가 가장 최근에 전달했던 프롬프트를 statusline 가장 아래에 preview로…
```

## Why this is cheap

Claude Code already stores the prompt in the shape a preview wants. Every prompt
appends a record to the session transcript:

```json
{"type":"last-prompt","lastPrompt":"…","leafUuid":"…","sessionId":"…"}
```

and the value passes through `normalizeLastPrompt` on the way in (Claude Code
2.1.226):

```js
normalizeLastPrompt(e) {
  let t = e.replaceAll("\n", " ").trim();
  return t.length > 200 ? ms(t, 200).trim() + "…" : t;
}
```

Newlines are already folded, the string is already trimmed, and it is already cut
at 200 characters with an ellipsis. Across 5,859 real prompts in this machine's
transcripts: zero newlines, zero tabs, zero control characters, maximum length
exactly 201. The row is a read, not a transformation.

## Reading the value

`transcript_path` is in the status line payload but the script does not currently
read it. It arrives from the shared hook-field object that Claude Code spreads
into the payload:

```js
return { session_id: n, transcript_path: uL(n), cwd: Vt(), prompt_id: …, … }
```

It joins the existing single-pass `jq` field list; the jq-less branch reads it with
the `grep_str` helper already in the script, which is safe here because a POSIX
path carries none of the characters that helper cannot handle.

The extraction:

```sh
tail -c 131072 "$transcript_path" \
  | grep '"type":"last-prompt"' \
  | jq -Rr 'fromjson? | select(.type=="last-prompt") | .lastPrompt // empty' \
  | tail -1
```

**Why a 128 KB tail rather than the whole file.** Transcripts reach 40 MB. Across
301 transcripts the last `last-prompt` record sits a median of 283 bytes from the
end, 14 KB at p99, 25 KB at worst — 128 KB is five times the worst case observed.
Bounding the read keeps the cost flat: 8 ms against a 38 MB transcript, the same
order as the 7 ms the account badge already spends on `~/.claude.json`. Reading
the whole file instead costs 25 ms on that transcript and grows with it.

**Why `jq -Rr 'fromjson?'` rather than `jq -r` on the last grep hit.** The literal
string `"type":"last-prompt"` can appear inside message content — a session that
discusses this feature contains it. Raw mode parses each candidate line and drops
whatever is not a real record, which also disposes of the partial line `tail -c`
leaves at the head of the window. The pre-filtering grep keeps jq's input to a
handful of lines, so this costs nothing over the naive form.

**Without jq.** The only escapes that occur in practice are `\"` (1,615 of 5,859)
and `\\` (19); `\n` and `\uXXXX` never appear, because normalization already
removed the first and Claude Code does not escape non-ASCII. So the fallback is
`grep -oE '"lastPrompt":"([^"\\]|\\.)*"'` followed by a two-substitution `sed`.
Unlike `cached`, this row is the entire feature — dropping it without jq would
mean the feature does not exist on the machines least likely to have jq.

## Rendering

- Fifth row, sharing the nine-column label field with `5-hour`, `weekly` and
  `tokens`.
- Label and body both `CLR_GRAY` (244), the same grey as the account badge. The
  row is recall context rather than a measurement, so it stays out of the way and
  leaves the quota bar as the only thing on the status line that changes colour.
- No truncation of our own. Claude Code renders each row with Ink's
  `wrap="truncate"`, which cuts at the terminal width and appends `…`, so the row
  uses whatever width is available and can never wrap. Terminal width is not in
  the payload and the process has no tty, so any width we picked ourselves would
  be a guess that wastes space on wide terminals and gets cut again on narrow
  ones.

## When the row disappears

Following the existing rule that a row is omitted rather than guessed at:

- `STATUSLINE_NO_PROMPT` is set to a non-empty value
- `transcript_path` is absent from the payload, or names a file that cannot be read
- no `last-prompt` record is found in the tail window

The row is on by default. It is more revealing than the account badge, which the
README already trims to its local part on the grounds that it appears in every
screenshot and screen share, so the off switch is documented next to that note.

## Installer

`install.sh` renders one line from a synthetic payload so a broken install shows
up there rather than in the UI. That payload has no `transcript_path`, so the new
row would silently be missing from the very preview meant to catch it. The smoke
test writes a one-line fixture transcript with `mktemp`, points `transcript_path`
at it, and removes it after rendering.

This is the first thing the installer writes outside `~/.claude`, and the README
currently states that nothing is written elsewhere. That sentence gains a clause
for the temporary fixture.

## Verification

No unit tests exist in this repository, so each item below is build-and-inspect:
run it, look at the output, compare against the expected result.

1. Synthetic payload plus a fixture transcript renders the row with the fixture's
   prompt text.
2. A fixture whose prompt contains `\"` and `\\` produces identical output on the
   jq path and the jq-less path (`PATH` stripped of jq).
3. Payload without `transcript_path`, payload pointing at a missing file, and a
   fixture with no `last-prompt` record each omit the row and exit 0.
4. `STATUSLINE_NO_PROMPT=1` omits the row.
5. A 38 MB real transcript renders in roughly 8 ms, measured over 20 runs.
6. A fixture whose `last-prompt` record is preceded by message content containing
   the literal string `"type":"last-prompt"` returns the real record.
7. `./install.sh` prints all five rows in its preview and leaves no fixture behind.

## Documentation

- README: the new row in the row table, the off switch beside the account badge
  privacy note, and the installer's temporary fixture in the section describing
  what install touches.
- `preview.html`: the new row, so themes can be checked against it.
- `docs/statusline.svg` and `docs/states.svg`: regenerated at five rows.
