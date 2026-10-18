--!nonstrict
-- Shared text helpers for the widget tooltip and the panel (same wording as the plasmoid).

local M = {}

M.agentNames = { claude = "Claude", codex = "Codex" }

function M.agentName(agent)
  return M.agentNames[agent] or agent or "?"
end

function M.color(status)
  if status == "waiting" then
    return noctalia.getConfig("color_waiting")
  elseif status == "working" then
    return noctalia.getConfig("color_working")
  end
  return noctalia.getConfig("color_idle")
end

function M.duration(sec)
  sec = math.max(0, math.floor((sec or 0) + 0.5))
  if sec < 60 then
    return noctalia.tr("time.s", { n = sec })
  end
  local m = sec // 60
  if m < 60 then
    return noctalia.tr("time.min", { n = m })
  end
  local h = m // 60
  if h < 24 then
    return noctalia.tr("time.h", { h = h, m = m % 60 })
  end
  return noctalia.tr("time.d", { d = h // 24, h = h % 24 })
end

function M.statusText(s, now)
  local d = M.duration(now - (s.status_since or now))
  if s.status == "working" or s.status == "waiting" or s.status == "done" then
    return noctalia.tr("status." .. s.status, { d = d })
  end
  return noctalia.tr("status.idle", { d = d })
end

function M.percent(w)
  return (w.estimated and "≈" or "") .. tostring(math.floor((w.used or 0) + 0.5)) .. " %"
end

-- Bar tooltip rows: session counts, then one row per agent with usage.
function M.summary(state)
  if state.error then
    return state.error
  end
  local sessions = state.sessions or {}
  local waiting, working = 0, 0
  for _, s in ipairs(sessions) do
    if s.status == "waiting" then
      waiting += 1
    elseif s.status == "working" then
      working += 1
    end
  end
  local head
  if #sessions == 0 then
    head = noctalia.tr("summary.none")
  else
    local parts = { noctalia.trp("summary.sessions", #sessions) }
    if waiting > 0 then
      table.insert(parts, noctalia.tr("summary.waiting", { n = waiting }))
    end
    if working > 0 then
      table.insert(parts, noctalia.tr("summary.working", { n = working }))
    end
    head = table.concat(parts, " · ")
  end
  local rows = { { key = noctalia.tr("title"), value = head } }
  for _, agent in ipairs({ "claude", "codex" }) do
    local u = (state.usage or {})[agent]
    if u and u.five_hour and u.seven_day then
      table.insert(rows, {
        key = M.agentName(agent),
        value = noctalia.tr("summary.usage", { five = M.percent(u.five_hour), week = M.percent(u.seven_day) }),
      })
    end
  end
  return rows
end

return M
