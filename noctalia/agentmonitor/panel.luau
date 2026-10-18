--!nonstrict
-- Panel: session list (click → agent-monitor focus) and rate-limit usage per agent.

local format = require("./lib/format.luau")

local state = noctalia.state.get("agentmonitor.state") or {}
local focusError = nil

local function heading(text)
  return ui.label({ text = text, fontSize = 14, fontWeight = "bold", color = "primary" })
end

local function muted(text, props)
  props = props or {}
  props.text = text
  props.fontSize = props.fontSize or 11
  props.color = "on_surface_variant"
  return ui.label(props)
end

local function focusSession(id)
  focusError = nil
  local ok = noctalia.runAsync({ noctalia.expandPath(noctalia.getConfig("backend")), "focus", id }, function(res)
    if res.exitCode == 0 then
      panel.close()
    else
      local err = noctalia.string.trim(res.stderr or "")
      focusError = err ~= "" and err or noctalia.tr("error.focus")
      render()
    end
  end)
  if not ok then
    focusError = noctalia.tr("error.focus")
    render()
  end
end

local function sessionRow(s, now)
  return ui.row({
    key = s.session_id,
    gap = 10,
    align = "center",
    paddingH = 8,
    paddingV = 6,
    radius = 8,
    fill = "surface_variant/0.5",
    tooltip = (s.cwd or "") .. "\n" .. noctalia.tr("session.started", { d = format.duration(now - (s.started_at or now)) }),
    onClick = function()
      focusSession(s.session_id)
    end,
  }, {
    ui.box({ width = 10, height = 10, radius = 5, fill = format.color(s.status) }),
    ui.column({ gap = 0, flexGrow = 1 }, {
      ui.label({ text = s.project or "?", fontWeight = "bold", maxLines = 1 }),
      muted(format.agentName(s.agent) .. " · " .. format.statusText(s, now), { maxLines = 1 }),
    }),
    muted(format.duration(now - (s.started_at or now))),
  })
end

local function usageBlock(agent, now)
  local u = (state.usage or {})[agent]
  local stamp
  if not u then
    stamp = noctalia.tr("usage.nodata")
  elseif u.updated_at then
    stamp = noctalia.tr("usage.asof", { d = format.duration(now - u.updated_at) })
  else
    stamp = ""
  end
  local rows = {
    ui.row({ align = "center" }, {
      ui.label({ text = format.agentName(agent), fontWeight = "bold", flexGrow = 1 }),
      muted(stamp),
    }),
  }
  for _, w in ipairs({ { "five_hour", noctalia.tr("usage.five_hour") }, { "seven_day", noctalia.tr("usage.week") } }) do
    local win = u and u[w[1]]
    if win then
      table.insert(rows, ui.row({ gap = 8, align = "center" }, {
        ui.label({ text = w[2], width = 48 }),
        ui.progress({ progress = math.clamp((win.used or 0) / 100, 0, 1), height = 6, radius = 3, flexGrow = 1 }),
        ui.label({ text = format.percent(win), width = 44, textAlign = "end" }),
        muted(win.resets_at and noctalia.tr("usage.resets", { d = format.duration(win.resets_at - now) }) or "", { width = 100 }),
      }))
    end
  end
  return ui.column({ gap = 4 }, rows)
end

-- Also renders while closed: the host lays out the last tree on open, so a stale one shows the old list height.
function render()
  local now = os.time()
  local sessions = state.sessions or {}
  local list = {}
  if #sessions == 0 and not state.error then
    table.insert(list, muted(noctalia.tr("sessions.none"), { fontSize = 13 }))
  end
  local err = state.error or focusError
  if err then
    table.insert(list, ui.label({ text = err, color = "error", maxLines = 4 }))
  end
  for _, s in ipairs(sessions) do
    table.insert(list, sessionRow(s, now))
  end

  panel.render(ui.column({ gap = 10, padding = 14, flexGrow = 1 }, { -- flexGrow bounds the column to the panel, so the list scrolls
    heading(noctalia.tr("sessions.title")),
    ui.scroll({ gap = 6, flexGrow = 1 }, list),
    ui.separator({}),
    heading(noctalia.tr("usage.title")),
    usageBlock("claude", now),
    usageBlock("codex", now),
  }))
end

noctalia.state.watch("agentmonitor.state", function(value)
  state = value or {}
  render()
end)

function onOpen()
  focusError = nil
  state = noctalia.state.get("agentmonitor.state") or {}
  render()
end
