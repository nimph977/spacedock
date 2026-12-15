-- Minimal Hyprland API for testing the same Lua chunk the dock runs.
local run = assert(loadfile("scripts/reorder.lua"))
local token = string.rep("a", 32)
local prefix = "/fixture/.config/omarchy/.spacedock-" .. token
local status, guests, windows = nil, nil, {}
local files = {}
os.getenv = function(key) return key == "HOME" and "/fixture" or "" end
io.open = function(path)
  local data = files[path]
  if path == "/fixture/.local/state/omarchy/monitors/workspaces-merged" then data = guests end
  if not data then return nil, "missing", 2 end
  return { read = function(_, limit) return data:sub(1, limit) end, close = function() end }
end
os.rename = function(from, to)
  if from ~= prefix .. status then return nil, "revoked" end
  status = to:sub(#prefix + 1)
  return true
end
os.remove = function(path)
  assert(path == prefix .. status)
  status = ".rejected"
end
local function reorder(ids, modes)
  status = ".ready"
  local result = run(ids, modes, nil, token)
  assert(status == ".ok")
  return result
end
local workspaces, modes = {}, {}
local function create(id)
  local ws = { id = id, monitor = { name = "DP-1" } }
  workspaces[id] = ws
  return ws
end

local reject
hl = {
  get_windows = function() return windows end,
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

local one, two, four, other = create(1), create(2), create(4), create(100)
local old = { [4] = "scrolling" }
local moved = { [1] = "scrolling" }
assert(reorder({4,3,2,1}, old) == "spacedock-ok")
assert(four.id == 1 and one.id == 2 and two.id == 3 and not workspaces[4])
assert(other.id == 100 and not workspaces[101])
assert(modes[1] == "scrolling" and modes[4] == "dwindle")
reorder({1,2,3,4}, moved)
assert(one.id == 1 and two.id == 2 and four.id == 4)

-- A pin-only section moves without creating a workspace.
reorder({3,2,1}, {})
assert(not workspaces[1] and one.id == 2 and two.id == 3)
reorder({1,2,3}, {})

-- A failed dispatcher or mode change restores the previous numbering.
reject = 1
assert(not pcall(reorder, {4,3,2,1}, old))
assert(one.id == 1 and two.id == 2 and four.id == 4 and not workspaces[101])
reject = nil

local apply = o.workspace_mode
o.workspace_mode = function(spec)
  if spec.workspace == "4" and spec.mode == "dwindle" then error("rejected") end
  apply(spec)
end
assert(not pcall(reorder, {4,3,2,1}, old))
assert(one.id == 1 and two.id == 2 and four.id == 4)
assert(modes[1] == "dwindle" and modes[4] == "scrolling")
assert(status == ".rejected")

-- A failed rollback is distinct from a clean rejection. Try every restore
-- even if the first one throws or explicitly returns false.
for _, throws in ipairs({true, false}) do
  local attempts = {}
  o.workspace_mode = function(spec)
    table.insert(attempts, spec.workspace .. " " .. spec.mode)
    if #attempts == 2 then return false end
    if #attempts == 3 then
      if throws then error("restore rejected") end
      return false
    end
    apply(spec)
  end
  assert(not pcall(reorder, {4,3,2,1}, old))
  assert(status == ".repair" and one.id == 1 and two.id == 2 and four.id == 4)
  assert(table.concat(attempts, ",") == "1 scrolling,4 dwindle,1 dwindle,4 scrolling")
end
o.workspace_mode = apply

-- A failed renumbering undo remains unresolved, never just a mode repair.
reject = 101
assert(not pcall(reorder, {4,3,2,1}, old))
assert(status == ".running" and four.id == 101)
reject = nil
hl.dispatch({ workspace = "101", id = 4 })
assert(not pcall(reorder, {1,11}, {}))
two.monitor.name = "DP-2"
assert(not pcall(reorder, {1,2}, {}))
two.monitor.name = "DP-1"

-- A late or duplicated IPC request no longer owns the ticket.
status = ".ok"
assert(not pcall(run, {1,2}, {}, nil, token))
assert(one.id == 1 and two.id == 2)

-- Reject both the guest and its origin, including an empty slot with pins.
for _, data in ipairs({ "2\t11\tMonitor\n", "11\t2\tMonitor\n", "3\t12\tMonitor\n",
                        "12\t3\tMonitor\n", "bad record", string.rep("x", 16385) }) do
  guests = data
  assert(not pcall(reorder, {1,2,3}, {}))
  assert(status == ".rejected" and one.id == 1 and two.id == 2 and not workspaces[3])
end
guests = "7\t19\tOther\n"
windows = { { workspace = { name = "special:minimized" }, tags = { "other", "omarchy-minimized-from-2" } } }
assert(not pcall(reorder, {1,2}, {}))
assert(one.id == 1 and two.id == 2)
windows[1].tags[2] = "omarchy-minimized-from-21"
reorder({1,2}, {})
assert(one.id == 2 and two.id == 1)

-- No ticketless refresh, and a delayed request must not touch any modes.
local function sync()
  return run({1,2}, { [1] = "floating" }, "scrolling", token, true)
end
local layouts = "/fixture/.local/state/omarchy/workspace-layouts/"
local layout = 'o.workspace_mode({ workspace = "1", mode = "floating" })\n'
local default = 'o.workspace_mode({ default = "scrolling" })\n'
files[layouts .. "1.lua"] = layout
files[layouts .. "default.lua"] = default
files[prefix .. ".sync.running"] = #layout .. "\n" .. layout .. "-1\n" .. #default .. "\n" .. default
modes = {}
assert(not pcall(run, {1,2}, {}, "scrolling", false))
assert(not pcall(sync) and not next(modes))
status = ".sync.ready"
files[layouts .. "default.lua"] = default:gsub("scrolling", "dwindle")
assert(not pcall(sync) and status == ".rejected" and not next(modes))
files[layouts .. "default.lua"] = default
status = ".sync.ready"
assert(sync() == "spacedock-ok" and status == ".sync.ok")
assert(one.id == 2 and two.id == 1 and modes[1] == "floating" and modes[2] == "scrolling")
assert(not pcall(sync) and status == ".sync.ok")
