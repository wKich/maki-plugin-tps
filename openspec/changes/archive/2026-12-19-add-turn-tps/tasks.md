# Tasks

## 1. Core Timing and Calculation

- [x] 1.1 Track per-session turn start and tool intervals: reset state on `TurnStart`, open an interval on `ToolStart`, close it on `ToolDone`, close still-open intervals on `TurnEnd`, ignore duplicate starts and unmatched dones; verify with `tests/spec.lua` cases run via `luajit tests/spec.lua`
- [x] 1.2 Implement clamped, merged tool-interval subtraction and active-duration calculation; verify sequential, overlapping, out-of-window, fully-clamped, and open-at-TurnEnd cases in `tests/spec.lua`
- [x] 1.3 Implement latest-turn TPS calculation and formatting on `TurnEnd` (`output_tokens / active_seconds`, skip/clear when tokens or active time are non-positive, skip when `TurnStart` was not seen, accept any `TurnEnd.reason` with usage); verify with `tests/spec.lua` cases for finished, cancelled, zero-token, zero-duration, missing-start, and `%.1f tok/s` formatting

## 2. UI Publishing and Lifecycle

- [x] 2.1 Publish a per-session status segment on valid turns, replace it on later turns, and remove it on invalid turns, `SessionEnd`, and `SessionReset`; verify via `tests/spec.lua` assertions on rendered segment calls
- [x] 2.2 Wire autocmd handlers in `setup()` and load them from `plugin/tps.lua`; verify `tests/spec.lua` uses a fake `maki` table to confirm handlers register and `luajit tests/spec.lua` passes
- [x] 2.3 Run `stylua --check plugin lua tests` and confirm formatting passes with `plugin.toml` requesting no permissions

## 3. Integration Check

- [x] 3.1 Symlink the repo into `~/.local/share/maki/site/pack/local/start/maki-plugin-tps` and confirm after `/reload` and one prompt that the session status bar shows the TPS segment
