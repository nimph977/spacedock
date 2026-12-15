-- Run in one hyprctl repl call. The compositor can't switch focus or create
-- another workspace between the moves. The first id is the one being dragged.
local ids, modes, default, token = ...
default = default or hl.get_config("general.layout")
if token == false then
  -- Another writer changed layouts. Synchronize only, never replay a move.
  for _, id in ipairs(ids) do
    o.workspace_mode({ workspace = tostring(id), mode = modes[id] or default })
  end
  return "spacedock-ok"
end

local slots = o and o.workspaces and o.workspaces.slots or 10
local targets = {}
local monitor
assert(#ids >= 2 and #ids <= slots and hl.dsp.workspace.change_id)
for i, id in ipairs(ids) do
  assert(math.type(id) == "integer" and id > 0 and id <= 99 and not targets[id])
  assert((id - 1) // slots == (ids[1] - 1) // slots)
  targets[id] = ids[i - 1] or ids[#ids]
  local ws = hl.get_workspace(id)
  if ws then
    assert(ws.id == id and not ws.special and ws.monitor)
    monitor = monitor or ws.monitor.name
    assert(ws.monitor.name == monitor, "Workspaces are on different monitors")
  end
end

-- Omarchy uses the original id to return minimized windows and guests from
-- disconnected monitors. The latter can arrive after Python staged the files.
for _, window in ipairs(hl.get_windows()) do
  if window.workspace and window.workspace.name == "special:minimized" then
    for _, tag in ipairs(window.tags or {}) do
      local from = tag:match("^omarchy%-minimized%-from%-(%d+)%*?$")
      assert(not targets[tonumber(from)], "Workspace has minimized windows")
    end
  end
end

local function checkGuests()
  local state = os.getenv("XDG_STATE_HOME")
  if not state or state == "" then state = os.getenv("HOME") .. "/.local/state" end
  local file, err, code = io.open(state .. "/omarchy/monitors/workspaces-merged", "r")
  if not file then
    assert(code == 2, err) -- ENOENT
    return
  end
  local data, problem = file:read(16385)
  file:close()
  assert(not problem and (not data or #data <= 16384), "Cannot read workspace guests")
  for line in (data or ""):gmatch("[^\n]+") do
    local id, origin = line:match("^(%d+)\t(%d+)\t.+$")
    assert(id and origin, "Invalid guest record")
    assert(not targets[tonumber(id)] and not targets[tonumber(origin)], "Workspace is borrowed")
  end
end

if next(modes) then assert(o and o.workspace_mode, "Omarchy workspace modes unavailable") end
assert(#token == 32 and token:match("^[0-9a-f]+$"))
local ticket = os.getenv("HOME") .. "/.config/omarchy/.spacedock-" .. token
local moves, applied = {}, {}
local function change(from, to, undo)
  local ws = hl.get_workspace(from)
  if not ws then return end -- A slot with only pins has no Hyprland object.
  assert(not hl.get_workspace(to))
  hl.dispatch(hl.dsp.workspace.change_id({ workspace = tostring(from), id = to }))
  assert(ws.id == to, "Could not renumber workspace " .. from)
  if not undo then table.insert(moves, { from, to }) end
end

local function reorder()
  local spare = 100
  while hl.get_workspace(spare) do
    spare = spare + 1
    assert(spare < 1024, "No spare workspace id")
  end
  checkGuests()
  change(ids[1], spare)
  for i = 2, #ids do change(ids[i], ids[i - 1]) end
  change(spare, ids[#ids])

  for _, from in ipairs(ids) do
    local to = targets[from]
    if (modes[from] or default) ~= (modes[to] or default) then
      table.insert(applied, to)
      o.workspace_mode({ workspace = tostring(to), mode = modes[from] or default })
    end
  end
  assert(os.rename(ticket .. ".running", ticket .. ".ok"))
end

-- The worker can revoke an unclaimed ticket on timeout. Once claimed,
-- only the compositor can finish it, even when the IPC reply is lost.
assert(os.rename(ticket .. ".ready", ticket .. ".running"))
local ok, err = pcall(reorder)
if not ok then
  local restored = true
  for i = #moves, 1, -1 do
    local step = moves[i]
    if not pcall(change, step[2], step[1], true) then restored = false end
  end
  for _, id in ipairs(applied) do
    pcall(o.workspace_mode, { workspace = tostring(id), mode = modes[id] or default })
  end
  if restored then os.remove(ticket .. ".running") end
  error(err)
end
return "spacedock-ok"
