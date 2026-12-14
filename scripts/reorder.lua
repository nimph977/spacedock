-- Run in one hyprctl repl call. The compositor can't switch focus or create
-- another workspace between the moves. The first id is the one being dragged.
local ids = ...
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

local state = os.getenv("XDG_STATE_HOME")
if not state or state == "" then state = os.getenv("HOME") .. "/.local/state" end
local dir = state .. "/omarchy/workspace-layouts/"
local function read(path)
  local file, err, code = io.open(path, "r")
  if not file and code == 2 then return nil end
  assert(file, err)
  local text = file:read(16385) or ""
  file:close()
  assert(#text <= 16384, "Unexpected workspace state file size")
  return text
end

-- Omarchy remembers where a disconnected monitor's guests must return.
-- Its private in-memory index can't follow an external renumber.
local guests = read(state .. "/omarchy/monitors/workspaces-merged") or ""
for id in guests:gmatch("(%d+)\t%d+\t[^\n]*") do
  assert(not targets[tonumber(id)], "Workspace belongs to a disconnected monitor")
end

-- Only touch Omarchy's own saved modes. Never execute a layout file.
local function mode(text, id)
  if not text then return nil end
  local field = id and 'workspace%s*=%s*"' .. id .. '"%s*,%s*mode' or "default"
  local value = text:match('^%s*o%.workspace_mode%(%{%s*' .. field .. '%s*=%s*"(%a+)"%s*%}%)%s*$')
  assert(value == "dwindle" or value == "scrolling" or value == "floating", "Unknown workspace layout")
  return value
end

local saved, modes = {}, {}
local default = mode(read(dir .. "default.lua")) or hl.get_config("general.layout")
for _, id in ipairs(ids) do
  saved[id] = read(dir .. id .. ".lua")
  modes[id] = mode(saved[id], id)
  if modes[id] then assert(o and o.workspace_mode, "Omarchy workspace modes unavailable") end
end

local function save(id, text)
  local path = dir .. id .. ".lua"
  if not text then
    assert(os.remove(path))
    return
  end
  local tmp = path .. ".spacedock"
  assert(not read(tmp), "Layout temp file already exists")
  local file = assert(io.open(tmp, "w"))
  local written = file:write(text)
  local closed = file:close()
  if not (written and closed and os.rename(tmp, path)) then
    os.remove(tmp)
    error("Could not save layout for " .. id)
  end
end

local moves, files, applied = {}, {}, {}
local function change(from, to, undo)
  local ws = hl.get_workspace(from)
  if not ws then return end -- A slot with only pins has no Hyprland object.
  assert(not hl.get_workspace(to))
  hl.dispatch(hl.dsp.workspace.change_id({ workspace = tostring(from), id = to }))
  assert(ws.id == to, "Could not renumber workspace " .. from)
  if not undo then table.insert(moves, { from, to }) end
end

local function reorder()
  -- Avoid even a temporary id when the dragged slot is empty.
  local spare = 100
  while hl.get_workspace(spare) do spare = spare + 1 end
  change(ids[1], spare)
  for i = 2, #ids do change(ids[i], ids[i - 1]) end
  change(spare, ids[#ids])

  for _, from in ipairs(ids) do
    local to = targets[from]
    if modes[from] ~= modes[to] then
      local text = modes[from] and string.format('o.workspace_mode({ workspace = "%d", mode = "%s" })\n', to, modes[from])
      save(to, text)
      table.insert(files, to)
      if (modes[from] or default) ~= (modes[to] or default) then
        table.insert(applied, to)
        o.workspace_mode({ workspace = tostring(to), mode = modes[from] or default })
      end
    end
  end
end

local ok, err = pcall(reorder)
if not ok then
  for i = #moves, 1, -1 do
    local step = moves[i]
    pcall(change, step[2], step[1], true)
  end
  for _, id in ipairs(files) do pcall(save, id, saved[id]) end
  for _, id in ipairs(applied) do
    pcall(o.workspace_mode, { workspace = tostring(id), mode = modes[id] or default })
  end
  error(err)
end
return "spacedock-ok"
