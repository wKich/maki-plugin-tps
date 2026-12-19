# turn-tps Specification

## Purpose

Shows, per maki session, the latest completed turn's average output tokens per second, excluding tool execution time from the turn duration.

## Requirements

### Requirement: Record per-session turn timing
The plugin SHALL record a turn start timestamp for each session when `TurnStart` fires, and SHALL track tool execution intervals per session from `ToolStart` and `ToolDone` events belonging to that turn.

#### Scenario: Turn starts
- **WHEN** `TurnStart` fires for a session
- **THEN** the plugin records the session's turn start time and clears any tool intervals from a previous turn

#### Scenario: Tool call runs during a turn
- **WHEN** `ToolStart` fires with a tool id for a session and `ToolDone` later fires with the same tool id
- **THEN** the plugin records one tool execution interval for that tool id between the two event receipt times

#### Scenario: Turn ends while a tool interval is open
- **WHEN** `TurnEnd` fires while a tracked tool has no matching `ToolDone`
- **THEN** the plugin closes that tool interval at the turn end time

### Requirement: Exclude tool execution from active time
The plugin SHALL compute a turn's active duration as the turn wall time minus the union of tool execution intervals within the turn, counting overlapping tool intervals once and clamping the result to zero or more.

#### Scenario: Sequential tool calls
- **WHEN** a turn contains two non-overlapping tool intervals of 3 s and 5 s and 20 s of wall time
- **THEN** the active duration is 12 s

#### Scenario: Overlapping tool calls
- **WHEN** two tool intervals overlap by half their duration
- **THEN** the overlapping part is subtracted only once

#### Scenario: Tool interval outside the turn window
- **WHEN** a tool interval partially or fully falls outside the turn start and end times
- **THEN** only the intersection with the turn window is subtracted and active duration is never negative

### Requirement: Compute latest-turn average output TPS
When a `TurnComplete` event does not provide per-response timing data, the plugin SHALL compute fallback average output TPS on `TurnEnd` as `data.usage.output_tokens` divided by active duration in seconds, and SHALL keep only the latest value per session.

#### Scenario: Finished turn with output tokens
- **WHEN** `TurnEnd` fires without per-response timing data, with `output_tokens` greater than zero and a positive active duration
- **THEN** the plugin computes TPS and stores it as that session's latest value, replacing any previous turn's value

#### Scenario: Cancelled or truncated turn with reported usage
- **WHEN** a fallback `TurnEnd` fires with any reason, `output_tokens` greater than zero, and a positive active duration
- **THEN** the plugin computes TPS from the reported usage and active duration

#### Scenario: No usable TPS value
- **WHEN** a fallback `TurnEnd` fires with zero `output_tokens` or a non-positive active duration
- **THEN** the plugin publishes no TPS value and clears that session's displayed TPS

#### Scenario: Turn follows per-response TPS
- **WHEN** `TurnEnd` fires for a turn where a `TurnComplete` already published a per-response TPS value
- **THEN** the plugin does not replace the per-response value with a turn-level fallback value

### Requirement: Show latest-turn TPS in the status bar
For each session with a computed TPS value, the plugin SHALL publish a per-session status bar segment showing the formatted value as `<one decimal> tps`, SHALL update it on each usable main-session response or fallback turn, and SHALL remove it when a usable value is absent or the session ends or resets.

#### Scenario: TPS computed for a session
- **WHEN** a response or fallback turn produces a TPS value for a session
- **THEN** the plugin sets a status bar segment scoped to that session with the formatted TPS

#### Scenario: Later turn completes
- **WHEN** a later turn or later main-session response in the same session produces a new TPS value
- **THEN** the segment for that session is updated to the new latest value

#### Scenario: No usable value for a response
- **WHEN** a main-session `TurnComplete` has zero tokens, generation time under 250 ms, or missing generation timing with usage present
- **THEN** the plugin removes that session's status bar segment

#### Scenario: Session ends or resets
- **WHEN** `SessionEnd` or `SessionReset` fires for a session
- **THEN** the plugin removes that session's status bar segment and drops its tracked turn state

#### Scenario: No UI attached
- **WHEN** the plugin runs without a UI, where status segments are unavailable
- **THEN** the plugin completes turn processing without error

### Requirement: Require no plugin permissions
The plugin SHALL compute and display TPS using only metadata fields and ungated Lua APIs; it SHALL NOT read conversation-content fields such as `TurnStart.text`, `ToolDone.input`, or `TurnComplete.message`. The plugin manifest grants `session_read = true` only so subscribing to turn events does not emit host content-warning logs.

#### Scenario: Plugin loads with no granted permissions
- **WHEN** the plugin loads with an empty `[permissions]` table in `plugin.toml`
- **THEN** it registers its event handlers and publishes TPS values without permission errors

#### Scenario: Host event without conversation content
- **WHEN** a turn event arrives with content fields removed
- **THEN** per-response and fallback TPS calculation still produces the same values because only usage, timing, and turn metadata are read

### Requirement: Compute per-response decode TPS
When a main-session `TurnComplete` event carries token usage and generation timing, the plugin SHALL compute TPS as `usage.output_tokens / (generation_ms / 1000)`, where generation time runs from the first generated token to response completion. Thinking and reasoning tokens SHALL count as output. The plugin SHALL publish the result as the session's latest value only when `output_tokens` is greater than zero and `generation_ms` is at least 250 ms.

#### Scenario: Response with text or thinking output
- **WHEN** a main-session `TurnComplete` arrives with `output_tokens` of 200 and `generation_ms` of 2000
- **THEN** the plugin computes 100.0 TPS and publishes `"100.0 tps"` for that session

#### Scenario: Thinking tokens are included
- **WHEN** a response's `usage.output_tokens` includes tokens from thinking blocks as well as text
- **THEN** the plugin uses the full `output_tokens` value in the TPS numerator

#### Scenario: Tool-call-only response
- **WHEN** a main-session response contains only tool calls and still reports output tokens and generation time
- **THEN** the plugin includes it and publishes its TPS value

#### Scenario: Generation time under 250 ms
- **WHEN** a main-session `TurnComplete` reports `generation_ms` less than 250
- **THEN** the plugin publishes no TPS value and clears that session's displayed TPS

#### Scenario: Zero tokens or non-positive generation time
- **WHEN** a main-session `TurnComplete` reports zero `output_tokens` or `generation_ms` of zero
- **THEN** the plugin publishes no TPS value and clears that session's displayed TPS

#### Scenario: Subagent response
- **WHEN** a `TurnComplete` arrives with a subagent `data.id`
- **THEN** the plugin ignores it and leaves the main session's displayed TPS unchanged

#### Scenario: Response outside an active turn
- **WHEN** a `TurnComplete` arrives while the session has no recorded active turn, such as a standalone compaction summary
- **THEN** the plugin ignores it and leaves the session's displayed TPS unchanged

### Requirement: Fall back when response timing is unavailable
When a `TurnComplete` event lacks both per-response usage and generation timing, the plugin SHALL defer to the turn-level calculation on `TurnEnd` for that turn. When a `TurnComplete` event carries usage but omits generation timing, the plugin SHALL treat the response as having no usable TPS value rather than falling back.

#### Scenario: Older host without timing fields
- **WHEN** `TurnComplete` carries neither `usage` nor `generation_ms` for a turn
- **THEN** the plugin computes TPS on `TurnEnd` using `TurnEnd.data.usage.output_tokens` and active turn duration as before

#### Scenario: Usage present but generation timing absent
- **WHEN** `TurnComplete` carries `usage` but has no `generation_ms`
- **THEN** the plugin clears that session's displayed TPS and does not compute a turn-level fallback for that response

#### Scenario: Per-response TPS already published
- **WHEN** a turn's `TurnEnd` fires after one or more `TurnComplete` events published per-response TPS values
- **THEN** the plugin leaves the latest per-response value displayed and does not recompute TPS from turn-level duration
