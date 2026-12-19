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
When `TurnEnd` fires, the plugin SHALL compute average output TPS as `data.usage.output_tokens` divided by active duration in seconds, and SHALL keep only the latest value per session.

#### Scenario: Finished turn with output tokens
- **WHEN** `TurnEnd` fires with `output_tokens` greater than zero and a positive active duration
- **THEN** the plugin computes TPS and stores it as that session's latest value, replacing any previous turn's value

#### Scenario: Cancelled or truncated turn with reported usage
- **WHEN** `TurnEnd` fires with any reason, `output_tokens` greater than zero, and a positive active duration
- **THEN** the plugin computes TPS from the reported usage and active duration

#### Scenario: No usable TPS value
- **WHEN** `TurnEnd` fires with zero `output_tokens` or a non-positive active duration
- **THEN** the plugin publishes no TPS value and clears that session's displayed TPS

### Requirement: Show latest-turn TPS in the status bar
For each session with a computed TPS value, the plugin SHALL publish a per-session status bar segment showing the formatted value and SHALL remove it when the session ends or resets.

#### Scenario: TPS computed for a session
- **WHEN** a turn produces a TPS value for a session
- **THEN** the plugin sets a status bar segment scoped to that session with the formatted TPS

#### Scenario: Later turn completes
- **WHEN** a later turn in the same session produces a new TPS value
- **THEN** the segment for that session is updated to the new latest value

#### Scenario: Session ends or resets
- **WHEN** `SessionEnd` or `SessionReset` fires for a session
- **THEN** the plugin removes that session's status bar segment and drops its tracked turn state

#### Scenario: No UI attached
- **WHEN** the plugin runs without a UI, where status segments are unavailable
- **THEN** the plugin completes turn processing without error

### Requirement: Require no plugin permissions
The plugin SHALL compute and display TPS using only ungated Lua APIs, so an empty `plugin.toml` permissions table is sufficient to load and use it.

#### Scenario: Plugin loads with no granted permissions
- **WHEN** the plugin loads with an empty `[permissions]` table in `plugin.toml`
- **THEN** it registers its event handlers and publishes TPS values without permission errors
