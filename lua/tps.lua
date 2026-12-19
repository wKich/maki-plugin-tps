local M = {}

local SEGMENT_ID = "tps"
local MIN_GENERATION_MS = 250

local EVENTS = {
  "TurnStart",
  "TurnComplete",
  "ToolStart",
  "ToolDone",
  "TurnEnd",
  "SessionEnd",
  "SessionReset",
}

local state = {}

local function now_ms()
  local sec, usec = maki.uv.gettimeofday()
  return sec * 1000 + math.floor(usec / 1000)
end

M.now_ms = now_ms

function M.active_duration(turn_start_ms, turn_end_ms, intervals)
  local wall_ms = math.max(0, turn_end_ms - turn_start_ms)
  local clamped = {}
  for _, interval in ipairs(intervals or {}) do
    local start_ms = math.max(interval[1], turn_start_ms)
    local end_ms = math.min(interval[2], turn_end_ms)
    if end_ms > start_ms then
      clamped[#clamped + 1] = { start_ms, end_ms }
    end
  end

  table.sort(clamped, function(a, b)
    if a[1] == b[1] then
      return a[2] < b[2]
    end
    return a[1] < b[1]
  end)

  local tool_ms = 0
  local current_start = nil
  local current_end = nil
  for _, interval in ipairs(clamped) do
    if current_start == nil then
      current_start, current_end = interval[1], interval[2]
    elseif interval[1] <= current_end then
      if interval[2] > current_end then
        current_end = interval[2]
      end
    else
      tool_ms = tool_ms + (current_end - current_start)
      current_start, current_end = interval[1], interval[2]
    end
  end
  if current_start ~= nil then
    tool_ms = tool_ms + (current_end - current_start)
  end

  return math.max(0, wall_ms - tool_ms)
end

function M.compute_tps(output_tokens, active_ms)
  if type(output_tokens) ~= "number" or output_tokens <= 0 then
    return nil
  end
  if type(active_ms) ~= "number" or active_ms <= 0 then
    return nil
  end
  return output_tokens / (active_ms / 1000)
end

function M.compute_generation_tps(output_tokens, generation_ms)
  if type(output_tokens) ~= "number" or output_tokens <= 0 then
    return nil
  end
  if type(generation_ms) ~= "number" or generation_ms < MIN_GENERATION_MS then
    return nil
  end
  return output_tokens / (generation_ms / 1000)
end

function M.format_tps(tps)
  return string.format("%.1f tps", tps)
end

local function publish(session_id, tps)
  maki.ui.status_segment({
    id = SEGMENT_ID,
    session = session_id,
    text = M.format_tps(tps),
  })
end

local function clear(session_id)
  maki.ui.status_segment({
    id = SEGMENT_ID,
    session = session_id,
    remove = true,
  })
end

local function on_turn_start(session_id, at_ms)
  state[session_id] = {
    started_ms = at_ms,
    open_tools = {},
    intervals = {},
    response_timing = false,
  }
end

local function on_turn_complete(session_id, data)
  local session = state[session_id]
  if not session or data.id ~= nil then
    return
  end
  if data.usage == nil and data.generation_ms == nil then
    return
  end
  session.response_timing = true
  local usage = data.usage
  local output_tokens = usage and usage.output_tokens
  local tps = M.compute_generation_tps(output_tokens, data.generation_ms)
  if tps then
    publish(session_id, tps)
  else
    clear(session_id)
  end
end

local function on_tool_start(session_id, tool_id, at_ms)
  local session = state[session_id]
  if not session or session.started_ms == nil or tool_id == nil then
    return
  end
  if session.open_tools[tool_id] ~= nil then
    return
  end
  session.open_tools[tool_id] = at_ms
end

local function on_tool_done(session_id, tool_id, at_ms)
  local session = state[session_id]
  if not session or session.started_ms == nil or tool_id == nil then
    return
  end
  local start_ms = session.open_tools[tool_id]
  if start_ms == nil then
    return
  end
  session.open_tools[tool_id] = nil
  session.intervals[#session.intervals + 1] = { start_ms, at_ms }
end

local function on_turn_end(session_id, data, at_ms)
  local session = state[session_id]
  if not session or session.started_ms == nil then
    return
  end
  if session.response_timing then
    state[session_id] = nil
    return
  end

  for _, start_ms in pairs(session.open_tools) do
    session.intervals[#session.intervals + 1] = { start_ms, at_ms }
  end
  session.open_tools = {}

  local active_ms = M.active_duration(session.started_ms, at_ms, session.intervals)
  local usage = data and data.usage
  local output_tokens = usage and usage.output_tokens
  local tps = M.compute_tps(output_tokens, active_ms)

  state[session_id] = nil

  if tps then
    publish(session_id, tps)
  else
    clear(session_id)
  end
end

local function clear_session(session_id)
  state[session_id] = nil
  clear(session_id)
end

function M.dispatch(event, data, at_ms)
  local session_id = data and data.session_id
  if not session_id then
    return
  end
  at_ms = at_ms or now_ms()

  if event == "TurnStart" then
    on_turn_start(session_id, at_ms)
  elseif event == "TurnComplete" then
    on_turn_complete(session_id, data)
  elseif event == "ToolStart" then
    on_tool_start(session_id, data.tool_id, at_ms)
  elseif event == "ToolDone" then
    on_tool_done(session_id, data.tool_id, at_ms)
  elseif event == "TurnEnd" then
    on_turn_end(session_id, data, at_ms)
  elseif event == "SessionEnd" or event == "SessionReset" then
    clear_session(session_id)
  end
end

function M.setup()
  return maki.api.create_autocmd(EVENTS, {
    callback = function(ev)
      M.dispatch(ev.event, ev.data)
    end,
  })
end

return M
