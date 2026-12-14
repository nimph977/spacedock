-- Minimal Hyprland API for testing the same Lua chunk the dock runs.
local state = assert(os.getenv("SPACEDOCK_TEST_STATE"))
os.getenv = function(key) if key == "XDG_STATE_HOME" then return state end end
local reorder = assert(loadfile("scripts/reorder.lua"))
local workspaces, modes = {}, {}
local function create(id)
  local ws = { id = id, monitor = { name = "DP-1" } }
  workspaces[id] = ws
  return ws
end

local reject
hl = {
  get_workspace = function(id) return workspaces[id] end,
  get_config = function() return "dwindle" end,
  dsp = { workspace = { change_id = function(spec) return spec end } },
  dispatch = function(spec)
    local from, to = tonumber(spec.workspace), spec.id
    if reject == from then return end
    assert(not workspaces[to])
    local ws = assert(workspaces[from])
    ws.id = to
    workspaces[from], workspaces[to] = nil, ws
  end,
}
o = { workspace_mode = function(spec) modes[tonumber(spec.workspace)] = spec.mode end }
local dir = state .. "/omarchy/workspace-layouts/"
local function layout(id, value)
  local path = dir .. id .. ".lua"
  if value then
    local f = assert(io.open(path, "w"))
    f:write(value)
    f:close()
  end
  local f = io.open(path)
  if not f then return nil end
  local text = f:read("a")
  f:close()
  return text
end

local one, two, four, other = create(1), create(2), create(4), create(100)
local saved = layout(4, 'o.workspace_mode({ workspace = "4", mode = "scrolling" })\n')
assert(reorder({4,3,2,1}) == "spacedock-ok")
assert(four.id == 1 and one.id == 2 and two.id == 3 and not workspaces[4])
assert(other.id == 100 and not workspaces[101])
assert(modes[1] == "scrolling" and modes[4] == "dwindle")
assert(layout(1) == saved:gsub("4", "1") and not layout(4))
reorder({1,2,3,4})
assert(one.id == 1 and two.id == 2 and four.id == 4 and layout(4) == saved)

-- A pin-only section moves without creating a workspace.
reorder({3,2,1})
assert(not workspaces[1] and one.id == 2 and two.id == 3)
reorder({1,2,3})

-- Rejecting a single dispatcher rolls back all previous steps.
reject = 1
assert(not pcall(reorder, {4,3,2,1}))
assert(one.id == 1 and two.id == 2 and four.id == 4 and not workspaces[101])
assert(layout(4) == saved and not layout(1))
reject = nil

-- A layout write can fail after several workspace ids have changed.
local rename = os.rename
os.rename = function() return nil end
assert(not pcall(reorder, {4,3,2,1}))
os.rename = rename
assert(one.id == 1 and two.id == 2 and four.id == 4 and layout(4) == saved)
assert(not layout(1))

assert(not pcall(reorder, {1,11}))
two.monitor.name = "DP-2"
assert(not pcall(reorder, {1,2}))
local custom = layout(4, 'error("must not run")')
assert(not pcall(reorder, {4,3}))
assert(four.id == 4 and layout(4) == custom)
