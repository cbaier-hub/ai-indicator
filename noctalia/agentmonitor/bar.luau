--!nonstrict
-- Bar widget: one colored dot per session (a column on a vertical bar). Click toggles the panel.

local format = require("./lib/format.luau")

local DOT = 8
local state = noctalia.state.get("agentmonitor.state") or {}

local function render()
  local dots = {}
  for _, s in ipairs(state.sessions or {}) do
    table.insert(dots, ui.box({ key = s.session_id, width = DOT, height = DOT, radius = DOT / 2, fill = format.color(s.status) }))
  end
  -- No sessions: hide the widget. A backend error stays visible as one hollow red dot.
  barWidget.setVisible(#dots > 0 or state.error ~= nil)
  if #dots == 0 then
    table.insert(dots, ui.box({ width = DOT, height = DOT, radius = DOT / 2, borderWidth = 1, border = "error" }))
  end
  local container = barWidget.isVertical() and ui.column or ui.row
  barWidget.render(container({ gap = DOT / 2, align = "center", justify = "center" }, dots))
  barWidget.setTooltip(format.summary(state))
end

noctalia.state.watch("agentmonitor.state", function(value)
  state = value or {}
  render()
end)

function update()
  render()
end

function onClick()
  noctalia.togglePanel("cbaier/agentmonitor:panel")
end

render()
