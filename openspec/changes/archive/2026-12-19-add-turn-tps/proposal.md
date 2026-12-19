# Proposal

## Why

Maki shows cumulative token usage but not how fast a turn generated output. After a user's prompt finishes, there is no plugin-visible average tokens-per-second figure, so comparing model or prompt throughput requires manual math from usage counts and timestamps.

## What Changes

- Add a maki Lua plugin package that observes `TurnStart`, `ToolStart`, `ToolDone`, and `TurnEnd` autocmds per session.
- On `TurnEnd`, compute the latest turn's average output TPS as `usage.output_tokens` divided by turn wall time minus merged tool-execution intervals.
- Publish the result as a per-session status bar segment after each completed turn.
- Keep and clean up per-session state on session lifecycle events (`SessionEnd`, `SessionReset`).
- Require no plugin permissions; only UI-visible output is shown when a UI is attached.

## Capabilities

### New Capabilities

- `turn-tps`: computes and displays the latest completed turn's average output tokens per second per session.

### Modified Capabilities

## Impact

- New plugin code under `plugin/` and `lua/`, manifest `plugin.toml`, and Lua tests.
- Depends only on existing maki 0.7.4 Lua APIs (`maki.api.create_autocmd`, `maki.uv.gettimeofday`, `maki.ui.status_segment`); no maki core changes.
- Does not cover live in-stream TPS or exclusion of prompt-processing/TTFT time, which the current plugin API does not expose.
