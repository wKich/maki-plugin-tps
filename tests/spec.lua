package.path = "./lua/?.lua;" .. package.path

local clock_sec = 1000
local clock_usec = 0
local registered = {}
local segments = {}

local function set_clock(ms)
  clock_sec = math.floor(ms / 1000)
  clock_usec = (ms % 1000) * 1000
end

maki = {
  uv = {
    gettimeofday = function()
      return clock_sec, clock_usec
    end,
  },
  api = {
    create_autocmd = function(events, opts)
      registered[#registered + 1] = { events = events, opts = opts }
      return #registered
    end,
  },
  ui = {
    status_segment = function(opts)
      segments[#segments + 1] = opts
    end,
  },
}

local tps = require("tps")

local passed = 0
local failed = 0

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("ok - " .. name)
  else
    failed = failed + 1
    print("not ok - " .. name .. "\n  " .. tostring(err))
  end
end

local function assert_equal(actual, expected, message)
  if actual ~= expected then
    error((message or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
  end
end

local function assert_near(actual, expected, epsilon, message)
  if type(actual) ~= "number" or math.abs(actual - expected) > epsilon then
    error(
      (message or "value")
        .. ": expected "
        .. tostring(expected)
        .. " +/- "
        .. tostring(epsilon)
        .. ", got "
        .. tostring(actual),
      2
    )
  end
end

local function assert_true(value, message)
  if not value then
    error(message or "expected truthy value", 2)
  end
end

local function clear_segments()
  segments = {}
end

local function last_segment()
  return segments[#segments]
end

local function emit(session_id, event, at_ms, extra)
  local data = { session_id = session_id }
  if extra then
    for key, value in pairs(extra) do
      data[key] = value
    end
  end
  tps.dispatch(event, data, at_ms)
end

-- 1.1 Turn start and tool interval tracking

test("TurnStart clears tool state from the previous turn", function()
  clear_segments()
  local sid = "turn-start-reset"
  emit(sid, "TurnStart", 0)
  emit(sid, "ToolStart", 1000, { tool_id = "a" })
  emit(sid, "TurnStart", 10000)
  emit(sid, "TurnEnd", 12000, { usage = { output_tokens = 24 }, reason = "finished" })
  local seg = last_segment()
  assert_equal(seg.session, sid)
  assert_equal(seg.text, "12.0 tps")
end)

test("ToolStart and ToolDone record one tool interval", function()
  clear_segments()
  local sid = "tool-interval"
  emit(sid, "TurnStart", 0)
  emit(sid, "ToolStart", 2000, { tool_id = "a" })
  emit(sid, "ToolDone", 5000, { tool_id = "a" })
  emit(sid, "TurnEnd", 10000, { usage = { output_tokens = 30 }, reason = "finished" })
  assert_equal(last_segment().text, "4.3 tps")
end)

test("duplicate ToolStart is ignored", function()
  clear_segments()
  local sid = "duplicate-start"
  emit(sid, "TurnStart", 0)
  emit(sid, "ToolStart", 1000, { tool_id = "a" })
  emit(sid, "ToolStart", 3000, { tool_id = "a" })
  emit(sid, "ToolDone", 5000, { tool_id = "a" })
  emit(sid, "TurnEnd", 10000, { usage = { output_tokens = 30 }, reason = "finished" })
  assert_equal(last_segment().text, "5.0 tps")
end)

test("unmatched ToolDone is ignored", function()
  clear_segments()
  local sid = "unmatched-done"
  emit(sid, "TurnStart", 0)
  emit(sid, "ToolDone", 1000, { tool_id = "missing" })
  emit(sid, "TurnEnd", 5000, { usage = { output_tokens = 10 }, reason = "finished" })
  assert_equal(last_segment().text, "2.0 tps")
end)

test("TurnEnd closes still-open tool intervals at turn end", function()
  clear_segments()
  local sid = "open-at-end"
  emit(sid, "TurnStart", 0)
  emit(sid, "ToolStart", 1000, { tool_id = "a" })
  emit(sid, "TurnEnd", 5000, { usage = { output_tokens = 20 }, reason = "finished" })
  assert_equal(last_segment().text, "20.0 tps")
end)

-- 1.2 Active duration calculation

test("active_duration subtracts sequential tool intervals", function()
  local active = tps.active_duration(0, 20000, { { 1000, 4000 }, { 6000, 11000 } })
  assert_equal(active, 12000)
end)

test("active_duration counts overlapping intervals once", function()
  local active = tps.active_duration(0, 10000, { { 1000, 5000 }, { 3000, 7000 } })
  assert_equal(active, 4000)
end)

test("active_duration clamps intervals to the turn window", function()
  local active = tps.active_duration(1000, 5000, { { 0, 2000 }, { 4000, 9000 }, { 6000, 8000 } })
  assert_equal(active, 2000)
end)

test("active_duration is zero when tool intervals cover the turn", function()
  assert_equal(tps.active_duration(1000, 5000, { { 0, 9000 } }), 0)
  assert_equal(tps.active_duration(1000, 5000, { { 1000, 2000 }, { 2000, 5000 } }), 0)
  assert_equal(tps.active_duration(1000, 5000, { { 0, 9000 }, { 2000, 3000 } }), 0)
  assert_equal(tps.active_duration(5000, 4000, {}), 0)
end)

-- 1.3 TPS calculation and formatting

test("compute_tps divides output tokens by active seconds", function()
  assert_near(tps.compute_tps(100, 2000), 50, 1e-9)
  assert_equal(tps.compute_tps(0, 2000), nil)
  assert_equal(tps.compute_tps(100, 0), nil)
  assert_equal(tps.compute_tps(100, -5), nil)
  assert_equal(tps.compute_tps(nil, 2000), nil)
end)

test("format_tps uses one decimal place and tps suffix", function()
  assert_equal(tps.format_tps(50), "50.0 tps")
  assert_equal(tps.format_tps(100 / 3), "33.3 tps")
  assert_equal(tps.format_tps(12.34), "12.3 tps")
end)

test("TurnEnd computes TPS for a finished turn", function()
  clear_segments()
  local sid = "finished-turn"
  emit(sid, "TurnStart", 0)
  emit(sid, "TurnEnd", 3000, { usage = { output_tokens = 100 }, reason = "finished" })
  local seg = last_segment()
  assert_equal(seg.id, "tps")
  assert_equal(seg.session, sid)
  assert_equal(seg.text, "33.3 tps")
  assert_equal(seg.remove, nil)
end)

test("TurnEnd accepts any reason with reported usage", function()
  clear_segments()
  for i, reason in ipairs({ "finished", "max_tokens", "max_turns", "max_budget", "cancelled" }) do
    local sid = "reason-" .. i
    emit(sid, "TurnStart", 0)
    emit(sid, "TurnEnd", 2000, { usage = { output_tokens = 30 }, reason = reason })
    local seg = last_segment()
    assert_equal(seg.session, sid)
    assert_equal(seg.text, "15.0 tps", reason)
  end
end)

test("TurnEnd with zero output tokens clears the segment", function()
  clear_segments()
  local sid = "zero-tokens"
  emit(sid, "TurnStart", 0)
  emit(sid, "TurnEnd", 2000, { usage = { output_tokens = 0 }, reason = "finished" })
  local seg = last_segment()
  assert_equal(seg.id, "tps")
  assert_equal(seg.session, sid)
  assert_equal(seg.remove, true)
  assert_equal(seg.text, nil)
end)

test("TurnEnd with zero active duration clears the segment", function()
  clear_segments()
  local sid = "zero-duration"
  emit(sid, "TurnStart", 5000)
  emit(sid, "TurnEnd", 5000, { usage = { output_tokens = 10 }, reason = "finished" })
  local seg = last_segment()
  assert_equal(seg.session, sid)
  assert_equal(seg.remove, true)

  clear_segments()
  local sid2 = "zero-active"
  emit(sid2, "TurnStart", 0)
  emit(sid2, "ToolStart", 0, { tool_id = "a" })
  emit(sid2, "TurnEnd", 2000, { usage = { output_tokens = 10 }, reason = "finished" })
  assert_equal(last_segment().session, sid2)
  assert_equal(last_segment().remove, true)
end)

test("TurnEnd without TurnStart is skipped", function()
  clear_segments()
  local sid = "missing-start"
  emit(sid, "TurnEnd", 2000, { usage = { output_tokens = 10 }, reason = "finished" })
  assert_equal(#segments, 0)
end)

-- 1.4 Per-response TPS from TurnComplete

test("compute_generation_tps divides output tokens by generation seconds", function()
  assert_near(tps.compute_generation_tps(200, 2000), 100, 1e-9)
  assert_near(tps.compute_generation_tps(50, 250), 200, 1e-9)
  assert_equal(tps.compute_generation_tps(100, 249), nil)
  assert_equal(tps.compute_generation_tps(100, 0), nil)
  assert_equal(tps.compute_generation_tps(100, -5), nil)
  assert_equal(tps.compute_generation_tps(0, 2000), nil)
  assert_equal(tps.compute_generation_tps(nil, 2000), nil)
  assert_equal(tps.compute_generation_tps(100, nil), nil)
end)

test("TurnComplete publishes per-response TPS", function()
  clear_segments()
  local sid = "response-tps"
  emit(sid, "TurnStart", 0)
  emit(sid, "TurnComplete", 100, { usage = { output_tokens = 200 }, generation_ms = 2000 })
  local seg = last_segment()
  assert_equal(seg.id, "tps")
  assert_equal(seg.session, sid)
  assert_equal(seg.text, "100.0 tps")
  assert_equal(seg.remove, nil)
end)

test("TurnComplete counts thinking tokens through output_tokens", function()
  clear_segments()
  local sid = "thinking-tps"
  emit(sid, "TurnStart", 0)
  emit(sid, "TurnComplete", 100, {
    usage = { input_tokens = 50, output_tokens = 300 },
    generation_ms = 2000,
  })
  assert_equal(last_segment().text, "150.0 tps")
end)

test("TurnComplete includes tool-only responses", function()
  clear_segments()
  local sid = "tool-only-tps"
  emit(sid, "TurnStart", 0)
  emit(sid, "ToolStart", 100, { tool_id = "a" })
  emit(sid, "ToolDone", 500, { tool_id = "a" })
  emit(sid, "TurnComplete", 600, { usage = { output_tokens = 80 }, generation_ms = 1000 })
  assert_equal(last_segment().text, "80.0 tps")
end)

test("TurnComplete suppresses generation under 250 ms", function()
  clear_segments()
  local sid = "short-generation"
  emit(sid, "TurnStart", 0)
  emit(sid, "TurnComplete", 100, { usage = { output_tokens = 100 }, generation_ms = 249 })
  local seg = last_segment()
  assert_equal(seg.session, sid)
  assert_equal(seg.id, "tps")
  assert_equal(seg.remove, true)
end)

test("TurnComplete with zero tokens clears the segment", function()
  clear_segments()
  local sid = "zero-response-tokens"
  emit(sid, "TurnStart", 0)
  emit(sid, "TurnComplete", 100, { usage = { output_tokens = 0 }, generation_ms = 1000 })
  local seg = last_segment()
  assert_equal(seg.session, sid)
  assert_equal(seg.remove, true)
end)

test("TurnComplete with non-positive generation time clears the segment", function()
  clear_segments()
  local sid = "zero-generation"
  emit(sid, "TurnStart", 0)
  emit(sid, "TurnComplete", 100, { usage = { output_tokens = 100 }, generation_ms = 0 })
  local seg = last_segment()
  assert_equal(seg.session, sid)
  assert_equal(seg.remove, true)
end)

test("subagent TurnComplete is ignored", function()
  clear_segments()
  local sid = "subagent-tps"
  emit(sid, "TurnStart", 0)
  emit(sid, "TurnComplete", 100, { usage = { output_tokens = 100 }, generation_ms = 1000 })
  local before = #segments
  emit(sid, "TurnComplete", 200, {
    id = "toolu_sub",
    usage = { output_tokens = 20 },
    generation_ms = 500,
  })
  assert_equal(#segments, before)
  assert_equal(last_segment().text, "100.0 tps")
end)

test("TurnComplete outside an active turn is ignored", function()
  clear_segments()
  local sid = "standalone-compact"
  emit(sid, "TurnComplete", 100, { usage = { output_tokens = 200 }, generation_ms = 2000 })
  assert_equal(#segments, 0)

  emit(sid, "TurnStart", 0)
  emit(sid, "TurnEnd", 1000, { usage = { output_tokens = 10 }, reason = "finished" })
  local before = #segments
  emit(sid, "TurnComplete", 1200, { usage = { output_tokens = 200 }, generation_ms = 2000 })
  assert_equal(#segments, before)
end)

test("later per-response TurnComplete updates the session's value", function()
  clear_segments()
  local sid = "latest-response"
  emit(sid, "TurnStart", 0)
  emit(sid, "ToolStart", 100, { tool_id = "a" })
  emit(sid, "ToolDone", 200, { tool_id = "a" })
  emit(sid, "TurnComplete", 300, { usage = { output_tokens = 80 }, generation_ms = 1000 })
  assert_equal(last_segment().text, "80.0 tps")
  emit(sid, "TurnComplete", 4000, { usage = { output_tokens = 200 }, generation_ms = 2000 })
  local seg = last_segment()
  assert_equal(seg.session, sid)
  assert_equal(seg.id, "tps")
  assert_equal(seg.text, "100.0 tps")
end)

-- 1.5 Fallback compatibility

test("TurnEnd leaves a published per-response value in place", function()
  clear_segments()
  local sid = "response-kept"
  emit(sid, "TurnStart", 0)
  emit(sid, "TurnComplete", 100, { usage = { output_tokens = 200 }, generation_ms = 2000 })
  emit(sid, "TurnEnd", 10000, { usage = { output_tokens = 50 }, reason = "finished" })
  assert_equal(#segments, 1)
  assert_equal(last_segment().text, "100.0 tps")
  assert_equal(last_segment().remove, nil)
end)

test("old host TurnComplete without timing falls back on TurnEnd", function()
  clear_segments()
  local sid = "old-host"
  emit(sid, "TurnStart", 0)
  emit(sid, "TurnComplete", 100, { context_size = 1000 })
  assert_equal(#segments, 0)
  emit(sid, "TurnEnd", 3000, { usage = { output_tokens = 100 }, reason = "finished" })
  assert_equal(last_segment().text, "33.3 tps")
end)

test("TurnComplete with usage but no generation timing clears and does not fall back", function()
  clear_segments()
  local sid = "missing-generation"
  emit(sid, "TurnStart", 0)
  emit(sid, "TurnComplete", 100, { usage = { output_tokens = 100 } })
  local seg = last_segment()
  assert_equal(seg.session, sid)
  assert_equal(seg.remove, true)
  local count = #segments
  emit(sid, "TurnEnd", 3000, { usage = { output_tokens = 100 }, reason = "finished" })
  assert_equal(#segments, count)
  assert_equal(last_segment().remove, true)
end)

test("turns alternate between fallback and per-response TPS", function()
  clear_segments()
  local sid = "mixed-turn"

  emit(sid, "TurnStart", 0)
  emit(sid, "TurnComplete", 100, { context_size = 100 })
  emit(sid, "TurnEnd", 3000, { usage = { output_tokens = 100 }, reason = "finished" })
  assert_equal(last_segment().text, "33.3 tps")

  emit(sid, "TurnStart", 10000)
  emit(sid, "TurnComplete", 10100, { usage = { output_tokens = 200 }, generation_ms = 2000 })
  emit(sid, "TurnEnd", 15000, { usage = { output_tokens = 200 }, reason = "finished" })
  assert_equal(last_segment().text, "100.0 tps")

  emit(sid, "TurnStart", 20000)
  emit(sid, "TurnEnd", 25000, { usage = { output_tokens = 100 }, reason = "finished" })
  assert_equal(last_segment().text, "20.0 tps")
end)

-- 2.1 Status segment publishing and lifecycle

test("status segment is published per session and replaced on later turns", function()
  clear_segments()
  local sid = "replace-turn"
  emit(sid, "TurnStart", 0)
  emit(sid, "TurnEnd", 2000, { usage = { output_tokens = 50 }, reason = "finished" })
  assert_equal(last_segment().session, sid)
  assert_equal(last_segment().text, "25.0 tps")

  emit(sid, "TurnStart", 10000)
  emit(sid, "TurnEnd", 11000, { usage = { output_tokens = 90 }, reason = "finished" })
  local seg = last_segment()
  assert_equal(seg.session, sid)
  assert_equal(seg.id, "tps")
  assert_equal(seg.text, "90.0 tps")
end)

test("status segments are scoped per session", function()
  clear_segments()
  emit("session-a", "TurnStart", 0)
  emit("session-b", "TurnStart", 0)
  emit("session-a", "TurnEnd", 1000, { usage = { output_tokens = 10 }, reason = "finished" })
  emit("session-b", "TurnEnd", 2000, { usage = { output_tokens = 40 }, reason = "finished" })
  assert_equal(segments[1].session, "session-a")
  assert_equal(segments[1].text, "10.0 tps")
  assert_equal(segments[2].session, "session-b")
  assert_equal(segments[2].text, "20.0 tps")
end)

test("invalid turn removes the session's previous segment", function()
  clear_segments()
  local sid = "clear-on-invalid"
  emit(sid, "TurnStart", 0)
  emit(sid, "TurnEnd", 2000, { usage = { output_tokens = 20 }, reason = "finished" })
  assert_equal(last_segment().text, "10.0 tps")

  emit(sid, "TurnStart", 5000)
  emit(sid, "TurnEnd", 6000, { usage = { output_tokens = 0 }, reason = "cancelled" })
  local seg = last_segment()
  assert_equal(seg.session, sid)
  assert_equal(seg.id, "tps")
  assert_equal(seg.remove, true)
end)

test("SessionEnd and SessionReset remove segment and drop state", function()
  clear_segments()
  local sid_end = "session-end"
  emit(sid_end, "TurnStart", 0)
  emit(sid_end, "TurnEnd", 1000, { usage = { output_tokens = 10 }, reason = "finished" })
  emit(sid_end, "SessionEnd", 2000)
  local seg = last_segment()
  assert_equal(seg.id, "tps")
  assert_equal(seg.session, sid_end)
  assert_equal(seg.remove, true)

  clear_segments()
  local sid_reset = "session-reset"
  emit(sid_reset, "TurnStart", 0)
  emit(sid_reset, "ToolStart", 0, { tool_id = "a" })
  emit(sid_reset, "SessionReset", 500)
  local reset_seg = last_segment()
  assert_equal(reset_seg.session, sid_reset)
  assert_equal(reset_seg.remove, true)

  emit(sid_reset, "TurnEnd", 1000, { usage = { output_tokens = 10 }, reason = "finished" })
  assert_equal(#segments, 1)

  emit(sid_reset, "TurnComplete", 1500, { usage = { output_tokens = 10 }, generation_ms = 1000 })
  assert_equal(#segments, 1)
end)

-- 2.2 Autocmd wiring

test("setup registers autocmd handlers for lifecycle events", function()
  registered = {}
  local id = tps.setup()
  assert_equal(id, 1)
  assert_equal(#registered, 1)
  local entry = registered[1]
  assert_true(type(entry.opts.callback) == "function", "callback should be a function")
  local events = {}
  for _, event in ipairs(entry.events) do
    events[event] = true
  end
  for _, expected in ipairs({
    "TurnStart",
    "TurnComplete",
    "ToolStart",
    "ToolDone",
    "TurnEnd",
    "SessionEnd",
    "SessionReset",
  }) do
    assert_true(events[expected], "missing autocmd for " .. expected)
  end
end)

test("wired autocmd callback computes TPS using wall clock", function()
  clear_segments()
  local entry = registered[1]
  local sid = "wired-callback"
  set_clock(1000000)
  entry.opts.callback({ event = "TurnStart", data = { session_id = sid } })
  set_clock(1002500)
  entry.opts.callback({
    event = "TurnEnd",
    data = { session_id = sid, usage = { output_tokens = 50 }, reason = "finished" },
  })
  local seg = last_segment()
  assert_equal(seg.session, sid)
  assert_equal(seg.text, "20.0 tps")
end)

test("wired autocmd callback computes per-response TPS from TurnComplete", function()
  clear_segments()
  local entry = registered[1]
  local sid = "wired-turn-complete"
  set_clock(1000000)
  entry.opts.callback({ event = "TurnStart", data = { session_id = sid } })
  set_clock(1000500)
  entry.opts.callback({
    event = "TurnComplete",
    data = { session_id = sid, usage = { output_tokens = 200 }, generation_ms = 2000 },
  })
  set_clock(1002000)
  entry.opts.callback({
    event = "TurnEnd",
    data = { session_id = sid, usage = { output_tokens = 200 }, reason = "finished" },
  })
  local seg = last_segment()
  assert_equal(seg.session, sid)
  assert_equal(seg.text, "100.0 tps")
end)

test("plugin/tps.lua calls setup()", function()
  registered = {}
  dofile("plugin/tps.lua")
  assert_equal(#registered, 1)
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
  os.exit(1)
end
