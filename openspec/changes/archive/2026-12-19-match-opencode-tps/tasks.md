# Tasks

## 1. Core Timing Capture (maki repository)

- [x] 1.1 In `/Users/ki/Projects/others/maki/maki-agent/src/agent/streaming.rs`, record the `Instant` of the first generated `ProviderEvent` (`TextDelta`, `ThinkingDelta`, `ProgressUpdate`, or `ToolUseStart` when tools run; exclude `PromptProgress`) in `forward_provider_events`, compute first-token-to-stream-close elapsed milliseconds, and carry it through `Answered`; verify with a `cargo test -p maki-agent streaming` unit test covering text, thinking-first, tool-only, and no-generated-event cases
- [x] 1.2 Add `generation_ms: Option<u64>` to `TurnCompleteEvent` in `/Users/ki/Projects/others/maki/maki-agent/src/types.rs`, populate it from `Answered` in `run.rs`, and set it to `None` in compaction/other `TurnCompleteEvent` constructors; verify `cargo test -p maki-agent` passes and new tests assert some/none timing propagation

## 2. Core Lua Event Payload and Docs (maki repository)

- [x] 2.1 Expose `usage` and `generation_ms` on `HostEvent::TurnComplete` in `/Users/ki/Projects/others/maki/maki-lua/src/agent_autocmd.rs`, add both keys to its metadata classification list, and ensure `message` remains the only content key; verify the payload-key classification test and event payload tests with `cargo test -p maki-lua agent_autocmd`
- [x] 2.2 Update the Lua API documentation source for `TurnComplete` to document `usage` and `generation_ms`, run `just gen-docs` in the maki repository, and verify `/Users/ki/.local/state/maki/docs/lua-api.md` (and generated site/docs output) mention both fields and the metadata-only access rule

## 3. Plugin Per-Response TPS

- [x] 3.1 Update `lua/tps.lua` to subscribe to `TurnComplete`, track active turns per session, ignore subagent events (`data.id`) and `TurnComplete` outside an active turn, and compute per-response TPS from `data.usage.output_tokens / (data.generation_ms / 1000)` with the 250 ms floor and zero-token guard; verify with `luajit tests/spec.lua` cases for normal text/thinking tokens, tool-only response, sub-250 ms suppression, zero tokens, subagent, and no-active-turn responses
- [x] 3.2 Preserve fallback behavior: when `TurnComplete` lacks both `usage` and `generation_ms`, defer to `TurnEnd` turn-level active-time calculation after tool intervals; when `usage` is present but `generation_ms` is absent, clear the segment instead of falling back; when a per-response value was published, leave it in place on `TurnEnd`; verify with updated `tests/spec.lua` cases covering old-host events and mixed per-response/fallback turns
- [x] 3.3 Confirm status bar publishing updates the per-session `"tps"` segment with `"%.1f tps"`, clears on unusable responses, and removes segments on `SessionEnd`/`SessionReset`; verify `luajit tests/spec.lua` and `stylua --check plugin lua tests`

## 4. Integration Check

- [x] 4.1 Rebuild and install maki from the updated core checkout, run `/reload`, and confirm in a live session that a normal response's status segment matches the OpenCode formula (`output_tokens / generation_seconds`) and that the plugin loads with no permission warnings in `~/.local/logs/maki/maki.log`

## Workflow follow-up

- Archive the change after implementation and verification.
- Verify the archived `turn-tps` spec reflects per-response TPS and the fallback requirements.
