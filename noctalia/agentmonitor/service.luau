--!nonstrict
-- Polls the backend and publishes {sessions, usage, error} as "agentmonitor.state" for the widget and panel.

local busy = false  -- skip a tick while the previous call is still running

local function backend()
  return noctalia.expandPath(noctalia.getConfig("backend"))
end

local function poll()
  if busy then
    return
  end
  local cmd = backend()
  busy = noctalia.runAsync({ cmd, "status", "--json" }, function(res)
    busy = false
    local state = res.exitCode == 0 and noctalia.json.decode(res.stdout)
    if type(state) == "table" then
      noctalia.state.set("agentmonitor.state", { sessions = state.sessions or {}, usage = state.usage or {} })
    else
      local err = noctalia.string.trim(res.stderr or "")
      if err == "" then
        err = noctalia.tr("error.backend", { cmd = cmd })
      end
      local prev = noctalia.state.get("agentmonitor.state") or {}
      noctalia.state.set("agentmonitor.state", { sessions = {}, usage = prev.usage or {}, error = err })
    end
  end)
  if not busy then
    noctalia.state.set("agentmonitor.state", { sessions = {}, usage = {}, error = noctalia.tr("error.backend", { cmd = cmd }) })
  end
end

noctalia.setUpdateInterval(noctalia.getConfig("interval") * 1000)

function update()
  poll()
end

poll()
