# Proposal

## Why

The current TPS value is measured from `TurnStart` to `TurnEnd` minus tool intervals, so it includes time-to-first-token, prefill, queueing, and inter-response gaps. OpenCode reports decode speed instead: generated tokens divided by the time from the first streamed token to response completion, which makes the same model look faster in OpenCode and makes the two tools' numbers incomparable.

## What Changes

- Extend maki's host `TurnComplete` plugin event (in the `maki` core repository) to carry the completed model response's token usage and its generation timing: the time from the first generated token to response completion.
- Stop deriving TPS from turn wall time. Compute TPS per main-session model response on `TurnComplete` as `usage.output_tokens / (generation_ms / 1000)`, matching OpenCode's `generatedTokens / ((completed - firstToken) / 1000)`.
- Count thinking/reasoning tokens as output, matching OpenCode; maki's `output_tokens` already includes them.
- Apply OpenCode's guards: ignore subagent responses, skip responses without output tokens or with generation time under 250 ms, and keep the latest value per session. Responses that only call tools are included.
- Keep a fallback to the current turn-level formula when `TurnComplete` lacks the new timing/usage fields, so the plugin still works on older maki versions.
- Publish the displayed value as `<n> tps` in the per-session status bar segment.

## Capabilities

### New Capabilities

### Modified Capabilities

- `turn-tps`: TPS is calculated per main-session model response from first-token-to-completion generation time instead of per-turn active wall time.

## Impact

- Plugin code in `lua/tps.lua`, tests in `tests/spec.lua`, and the plugin manifest minimum version.
- Requires corresponding additive changes in the separate `maki` core repository (`maki-agent` timing capture, `maki-agent`/`maki-lua` `TurnComplete` event payload and docs) and a rebuilt `maki` binary for full behavior; without it the plugin falls back to the existing turn-level calculation.
- `TurnComplete` remains usable without `session_read`; usage and timing are metadata fields.
- `TurnComplete` is still emitted for compaction summaries with no marker, so standalone compaction responses outside an active turn are skipped by tracking turn state.
