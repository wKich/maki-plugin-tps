# Design

## Context

See `proposal.md` for motivation. This repository is a standalone maki Lua package (`plugin/tps.lua` entry, `lua/tps.lua` module, `plugin.toml` manifest) targeting maki 0.7.4.

Verified API constraints that shape the approach:

- `TurnStart`, `ToolStart`, `ToolDone`, `TurnEnd`, `SessionEnd`, and `SessionReset` autocmd callbacks arrive asynchronously through the Lua thread and carry no timestamps.
- `TurnEnd.data.usage.output_tokens` is the main run's total output tokens for the turn (all model round-trips, thinking included). `TurnEnd.data.num_turns` and `reason` are also available.
- `maki.uv.gettimeofday()` returns `(seconds, microseconds)`, usable as a wall clock.
- `maki.ui.status_segment` needs no permissions and no-ops when no UI is attached.
- No streaming token/delta/usage events are exposed to Lua. `TurnComplete` carries no usage or duration, and `maki.session.read().usage` is cumulative and updates only when a model response completes (including subagent spend).

## Goals / Non-Goals

**Goals:**

- Compute a latest-turn average output TPS value per session on `TurnEnd`.
- Exclude tool execution time using merged tool intervals so overlapping parallel calls are not double-counted.
- Display the value in a per-session status bar segment.
- Keep state isolated per session, require zero plugin permissions, and separate pure calculation logic from host API wiring for tests.

**Non-Goals:**

- Rolling multi-turn windows, per-response TPS, live in-stream TPS, or TTFT/prefill exclusion.
- Subagent-level TPS or attributing subagent tokens.
- Persisting values across `/reload` or restarts, or backfilling stored sessions.

## Decisions

### Turn-level measurement on `TurnEnd`

Compute only when `TurnEnd` fires, using `data.usage.output_tokens` and timestamps recorded from `TurnStart` and tool events. Polling `session.read()` or diffing usage at `TurnComplete` was rejected: it adds timers, cumulative deltas include subagent spend, and token usage still only advances per completed model response, so it cannot provide live in-stream precision.

### Event-receipt timestamps

Record `now_ms = sec * 1000 + usec // 1000` from `maki.uv.gettimeofday()` when each event callback runs. `TurnStart` sets the turn start and resets per-turn tool tracking. `ToolStart` opens an interval keyed by `tool_id`; `ToolDone` closes it (a `ToolDone` without an open start is ignored, and a duplicate open `ToolStart` is ignored). Any tool still open at `TurnEnd` is closed at the turn end time.

### Tool-time union and active duration

Store closed intervals as `{start_ms, end_ms}`, clamp each to `[turn_start_ms, turn_end_ms]`, sort by start, and merge overlapping intervals. Then:

- `wall_ms = max(0, turn_end_ms - turn_start_ms)`
- `tool_ms = sum of merged clamped intervals`
- `active_ms = max(0, wall_ms - tool_ms)`

Summing `ToolDone.duration_ms` was rejected because parallel tools double-count and cancelled calls may have no duration.

### Formula and validity

- `tps = output_tokens / (active_ms / 1000)` when `output_tokens > 0` and `active_ms > 0`.
- Any `TurnEnd.reason` qualifies when those conditions hold (finished, max_tokens, cancelled, max_turns, max_budget).
- Otherwise the turn has no usable value: remove that session's status segment.
- A `TurnEnd` without a recorded `TurnStart` (for example after `/reload` mid-turn) has no baseline and is skipped.
- Format the displayed value as `string.format("%.1f tok/s", tps)`.

### UI publishing

- Status bar: `maki.ui.status_segment({ id = "tps", session = sid, text = formatted })`, per session so each tab shows its own latest value. On invalid turn, `SessionEnd`, or `SessionReset`, remove the segment.
- No transcript output: the plugin adds no `maki.ui.chat_item` rows, keeping the transcript free of TPS rows.
- Without a UI the status segment call is a no-op; the plugin performs no other UI work.

### State and module layout

Keep per-session state in a module-local table: `{ started_ms, open_tools, intervals }`. Reset the turn fields on `TurnStart`; delete session state on `SessionEnd`/`SessionReset`. Implement event wiring in `lua/tps.lua` and expose pure helpers (interval merging, active duration, TPS formatting) so `tests/spec.lua` can exercise them with a fake `maki` global table.

### No permissions

Leave `[permissions]` empty in `plugin.toml`. The plugin ignores conversation-content fields (`TurnStart.text`, `ToolDone.input`, `TurnComplete.message`), which are the only ones gated by `session_read`.

## Risks / Trade-offs

- **Prefill and non-tool gaps remain in active time** → Accepted; first-token timing is not exposed. Document TPS as end-to-end active-time throughput.
- **Event queue jitter** → Events arrive in order on one Lua thread; skew is milliseconds against multi-second turns.
- **Subagent tokens excluded** → `TurnEnd` reports the main run's ledger; keeping it makes the numerator match the main turn.
- **Partial usage on cancelled/error turns** → Include when `output_tokens > 0`; otherwise clear the display.
- **Manual `/compact` fires `TurnComplete` but not `TurnEnd`** → Ignored by design.
- **`/reload` loses in-flight timing** → A `TurnEnd` without `TurnStart` is skipped; host removes status segments on unload.

## Migration Plan

New package with no existing data or schema. To use locally: symlink this repo into `~/.local/share/maki/site/pack/local/start/maki-plugin-tps` (or install from Git), then run `/reload`. Rollback: remove the symlink or package declaration and run `/reload`.
