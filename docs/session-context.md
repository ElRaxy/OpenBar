# How full a session's context is (#308)

An agent remembers only so much of a conversation, its context window. When the window fills up it compacts: it summarizes the conversation and carries on from the summary, and details get lost. Sessions shows how close each session is.

- **On the row:** a small ring beside the model. Gray while there is room, amber from 75 %, red from 90 %. Nothing is drawn when the agent tells no figure.
- **On the session's page:** `Context 142K / 200K · 71%`, and from 90 % a line saying the agent will compact the conversation soon. After a compaction it says when it last happened, and the ring drops back at once.
- **Settings › Sessions › Show context use** turns it off (on by default). No sound and no popup: it is a glance, not an alert.

## Where the figure comes from

| Agent | Tokens in the context | Window | Compaction |
|---|---|---|---|
| Claude Code (Mac, Windows and Linux) | What the last main-chain reply read in its transcript: `input_tokens + cache_creation_input_tokens + cache_read_input_tokens`, the formula Claude Code's own status line uses for its context figure. A subagent's or a sidechain's replies are another conversation's and never move it. A reply without usage says nothing. | `runtime.max_input_tokens` of the model in Claude Code's model list, `~/.claude/cache/model-catalog` in the config folder the session runs under. A model the list doesn't give a window for shows no ring: no limit is guessed. | A `compact_boundary` line says what was kept (`postTokens`, so the ring drops to it) and, for an automatic compaction, where it fired (`preTokens`). |
| Codex and the other agents | not yet | | |

The figure is measured against where the session **really** compacts when it has compacted by itself (`preTokens` of the last automatic compaction, never beyond the window), else against the window. A `/compact` the person typed fires nowhere in particular, so it teaches nothing about that point.

## Checked

On the Mac, a test copy of the app read a made-up Claude folder: four sessions at 50 % (gray), 80 % (amber), 94 % after an automatic compaction at 406K (red, with the warning and the time), and one whose model the list gives no window for (no ring). Lines added to the transcripts while it ran turned a row red and dropped another after a new compaction, and Show context use off hid every ring.

Run on Linux against a real Claude Code transcript: the three rows of the screenshot in #308's PR are slices of one real session (Sonnet 5.5, 1M window in the model list, three automatic compactions at 368 to 438K), and the page's `382K / 406K` is that session's last compaction point. Two rows had their last reply's cache count raised to show amber and red. Not checked: a side-by-side with Claude Code's `/context` on a long live session, and Claude Code settings that move the compaction point (`autoCompactWindow`, `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE`): the ring learns the point from the first automatic compaction instead of reading them.
