local install = assert(loadfile("scripts/workspace-fallback.lua"))
local fallback = { name = "FALLBACK" }
local display = { name = "DP-1" }
local mirror = { name = "HDMI-A-1", is_mirror = true }
local monitors = { fallback }
hl = { get_monitors = function() return monitors end }

-- An older config without the monitor workspace module is left alone.
install()
o = { workspaces = { reconcile = function() return "original" end } }
install()
assert(o.workspaces.reconcile() == "original")

local identities = { FALLBACK = "FALLBACK" }
local calls = 0
o.workspaces = {
  identities = function() return identities end,
  reconcile = function(...)
    calls = calls + 1
    return ...
  end,
}
install()
local reconcile = o.workspaces.reconcile

-- Both the add event and the deferred removal can trigger a merge.
reconcile("FALLBACK")
monitors = { display, fallback, mirror }
reconcile(nil, "DP-1")
assert(calls == 0)

-- Reconnecting and unplugging one of two displays still use Omarchy.
assert(reconcile("DP-1") == "DP-1")
monitors = { display, { name = "DP-2" } }
local added, gone, extra = reconcile(nil, "DP-2", 7)
assert(added == nil and gone == "DP-2" and extra == 7)
monitors = {}
reconcile()
assert(calls == 3)

-- Once Omarchy filters FALLBACK itself, its offline handler must run.
monitors = { fallback }
identities = {}
assert(reconcile("FALLBACK") == "FALLBACK")
assert(calls == 4)
