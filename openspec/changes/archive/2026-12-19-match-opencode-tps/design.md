# Design

## Context

See `proposal.md` for motivation. The current plugin computes TPS on `TurnEnd` from turn wall time minus tool intervals (`lua/tps.lua`). OpenCode's implementation records the first streamed token per assistant response and computes `generated_tokens / ((completed - firstToken) / 1000)`, where generated tokens are output plus reasoning tokens, tool-call responses are included, and responses under 250 ms are suppressed.

Verified constraints in the current `maki` core checkout (`/Users/ki/Projects/others/maki`):

- `maki-agent/src/agent/streaming.rs::forward_provider_events` consumes `ProviderEvent`s (`TextDelta`, `ThinkingDelta`, `ProgressUpdate`, `ToolUseStart`, `PromptProgress`) but does not record when the first generated event arrives.
- `TurnCompleteEvent` (`maki-agent/src/types.rs`) already carries per-response `usage: TokenUsage` and `message`, but `HostEvent::TurnComplete` in `maki-lua/src/agent_autocmd.rs` exposes only `message`, `context_size`, `context_window`, and `id` to Lua; usage and timing are not exposed.
- `TokenUsage.output` already counts reasoning/thinking tokens (providers fold them into output; maki has no separate reasoning field).
- `TurnComplete` fires for subagent responses (with `data.id`) and for compaction summaries. Compaction is not a turn and fires no `TurnStart`/`TurnEnd`; standalone compaction summaries arrive without an active turn.
- `maki-lua` classifies each host-event payload key as conversation content or metadata. `TurnComplete`'s content key is `message`; new usage/timing fields must be added to the metadata list so they remain available without reading message content.

## Goals / Non-Goals

**Goals:**

- Match OpenCode's TPS definition: per main-session response, generated tokens (including thinking) divided by first-token-to-completion time, with a 250 ms floor.
- Keep the plugin working against older maki versions that do not expose the new event fields.
- Keep the plugin's status segment per session and update it from each usable response.

**Non-Goals:**

- Exact parity for subagent responses or a separate subagent TPS UI.
- Reconstructing first-token timing in the plugin from event receipt times or provider logs.
- Changing the status bar display beyond the `<one decimal> tps` format.

## Decisions

### Capture generation timing in the streaming forwarder

In `maki-agent/src/agent/streaming.rs`, record an `Instant` when the first generated `ProviderEvent` arrives in `forward_provider_events` (`TextDelta`, `ThinkingDelta`, `ProgressUpdate`, or `ToolUseStart` when tools are enabled). Exclude `PromptProgress`, which reports prefill rather than generated output. When the provider event stream closes, compute the elapsed time from that first token to completion. Return this timing alongside the existing streamed-text result and carry it through `Answered`.

Attach `generation_ms: Option<u64>` to `TurnCompleteEvent`. It is `None` when an attempt produced no generated event or for responses that were not streamed (for example compaction summaries). Retries naturally use the successful attempt because each attempt has its own forwarder.

Alternatives rejected:

- Computing first-token timing in Lua from `TurnComplete` receipt timestamps: the first token timestamp is still unavailable and receipt time includes stream delivery and scheduling delays.
- Deriving it from `maki.log` or provider logs: fragile, requires file access permissions, and still lacks first-token markers.
- Estimating prefill time from prompt size: heuristic, not OpenCode parity.

### Expose per-response usage and timing on the Lua TurnComplete event

In `maki-lua/src/agent_autocmd.rs`, add `usage: &TokenUsage` and `generation_ms: Option<u64>` to `HostEvent::TurnComplete`, serialized as `usage` and `generation_ms` (omitted when nil) alongside the existing fields. Add both keys to the metadata side of `HostEventKind::fields` so they are delivered with or without `session_read`; `message` remains the only content key. Update the generated Lua API reference (`/Users/ki/.local/state/maki/docs/lua-api.md` and its source in the maki repo) to document the new `TurnComplete` payload fields.

`usage` is already on `TurnCompleteEvent`; only the host-event projection is missing. No provider changes are needed.

### Compute per-response TPS in the plugin

In `lua/tps.lua`:

- Subscribe to `TurnComplete` in addition to the existing events.
- Ignore `TurnComplete` events with `data.id` (subagent responses).
- Ignore `TurnComplete` events when no `TurnStart` is active for that session (standalone compaction summaries), leaving any displayed value unchanged.
- For a main-session response with `data.usage` present:
  - Set a per-turn flag that per-response timing data was observed so `TurnEnd` will not recompute a fallback value.
  - If `output_tokens > 0` and `generation_ms >= 250`, compute `output_tokens / (generation_ms / 1000)` and publish `format_tps(tps)` as `"%.1f tps"` for the session.
  - Otherwise (zero tokens, nil generation time, or generation time under 250 ms), clear the session's status segment.
- On `TurnEnd`, only compute the existing turn-level fallback (`output_tokens / active_seconds`, after tool-interval subtraction) when no `TurnComplete` for that turn supplied per-response fields. If a `TurnComplete` already supplied fields, keep the latest per-response value and clear turn state.
- Keep per-session state, status segment id `"tps"`, UI publishing, and `SessionEnd`/`SessionReset` cleanup as they are.

Rationale: the plugin cannot know whether a host emits the new fields until a `TurnComplete` arrives, so the per-turn flag distinguishes "older host" from "response had unusable timing". A response with `usage` but no `generation_ms` is a non-streamed or missing-first-token response and must suppress the value, not fall back to turn-level wall time.

### Formatting and permissions

Keep `format_tps` returning `"%.1f tps"` (already applied in the working tree). The plugin manifest already grants `session_read = true`, which prevents the host warning for subscribing to `TurnStart`/`ToolDone` content fields; TPS calculation itself uses only metadata fields (`usage`, `generation_ms`, event timing, tool ids). Keep `min_maki_version = "0.7.4"` because the fallback preserves compatibility with older hosts.

## Risks / Trade-offs

- **Core change is required for true parity** → Plugin ships the fallback and a `min_maki_version` that still loads; full behavior lands once maki adds the event fields and the binary is rebuilt. Core fields are additive, so old plugins ignore them.
- **Compaction summary during an active turn is indistinguishable** → Standalone compaction (no active turn) is skipped. If a compaction summary fires `TurnComplete` while a `TurnStart` is active, it could be counted as a response; mitigate during implementation by checking whether maki emits `AutoCompacting` around it and treating the next `TurnComplete` as a summary if the host exposes a usable signal, otherwise document the limitation.
- **Providers that buffer a whole response** → First token and completion arrive together, making `generation_ms` near zero; the 250 ms floor suppresses the misleading value, matching OpenCode.
- **Provider `output_tokens` semantics** → Maki folds reasoning tokens into `usage.output`, so the numerator matches OpenCode's `output + reasoning`. If a provider reports reasoning separately outside `output`, it would be missing; verify provider codecs during implementation.
- **Event delivery latency** → Timing is measured in core at stream first-token/completion, not at Lua receipt, so Lua scheduling does not affect the ratio.

## Migration Plan

1. Update the `maki` core checkout: add first-token timing capture, `TurnCompleteEvent.generation_ms`, Lua `TurnComplete` payload fields, metadata classification, and tests; update Lua API docs.
2. Rebuild and install maki.
3. Update the plugin to consume the new fields with the turn-level fallback, update `tests/spec.lua`, and run `luajit tests/spec.lua` plus `stylua --check`.
4. Verify with `/reload` in a live maki session that the status segment matches OpenCode-style per-response TPS.

Rollback: revert the plugin to the turn-level calculation; the additive core event fields are harmless to older plugins. If only core is reverted, the plugin falls back automatically.
