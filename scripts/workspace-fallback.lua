-- Optional Hyprland config for Omarchy 4.6.1. Load after default.hypr.omarchy.
-- Hyprland parks windows on FALLBACK when the last display disconnects.
-- Merging them into its block can shift every workspace by one on wake.
local workspaces = o and o.workspaces
if not workspaces or type(workspaces.reconcile) ~= "function" or type(workspaces.identities) ~= "function" then
  return
end

local function fallbackOnly(gone)
  local fallback = false
  for _, monitor in ipairs(hl.get_monitors()) do
    if not monitor.is_mirror and monitor.name ~= gone then
      if monitor.name ~= "FALLBACK" then return false end
      fallback = true
    end
  end
  return fallback
end

local reconcile = workspaces.reconcile
function workspaces.reconcile(added, gone, ...)
  -- Omarchy versions that exclude FALLBACK still need to record which
  -- displays went offline. Leave that bookkeeping to them.
  if fallbackOnly(gone) and workspaces.identities().FALLBACK then return end
  return reconcile(added, gone, ...)
end
