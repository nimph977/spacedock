.pragma library

// Pure logic of the dock, shared by the QML and the tests: which workspaces
// get a section, what each section and the shelf show, and where an app is
// pinned. An app is pinned in one place only: on the shelf, or in the
// section of one workspace.
//
// pins:    { shelf: [key, ...], "3": [key, ...], ... }  (keys are desktop ids)
// windows: [{ key, ws, address, focused }]               (ws >= 1 only)

var SHELF = "shelf"

function isSpaceId(id) {
  return /^[1-9][0-9]?$/.test(String(id))
}

// Config from disk: anything unexpected falls back to the default.
function normalizeConfig(raw) {
  var c = raw && typeof raw === "object" ? raw : {}
  var pins = {}
  var seen = {}
  var src = c.pins && typeof c.pins === "object" ? c.pins : {}
  // The shelf first: an app pinned twice stays where it is used everywhere.
  var targets = Object.keys(src).filter(isSpaceId)
  if (src[SHELF]) targets.unshift(SHELF)
  targets.forEach(function(t) {
    if (!Array.isArray(src[t])) return
    var list = src[t].filter(function(k) {
      var ok = typeof k === "string" && k.length > 0 && !seen[k]
      if (ok) seen[k] = true
      return ok
    })
    if (list.length) pins[t] = list
  })
  var labels = {}
  if (c.labels && typeof c.labels === "object") {
    Object.keys(c.labels).forEach(function(id) {
      if (isSpaceId(id) && typeof c.labels[id] === "string") labels[id] = c.labels[id].slice(0, 4)
    })
  }
  var folders = Array.isArray(c.folders) ? c.folders.filter(function(f) {
    return f && typeof f.path === "string" && f.path.length > 0
  }).map(function(f) {
    return {
      path: f.path,
      name: typeof f.name === "string" && f.name ? f.name : f.path.replace(/\/+$/, "").split("/").pop(),
      icon: typeof f.icon === "string" && /^[a-z0-9-]+$/.test(f.icon) ? f.icon : "folder"
    }
  }) : [{ path: "~/Downloads", name: "Downloads", icon: "folder-download" }]
  function choice(v, list) { return list.indexOf(v) >= 0 ? v : list[0] }
  function number(v, lo, hi, def) {
    return typeof v === "number" && isFinite(v) ? Math.max(lo, Math.min(hi, Math.round(v))) : def
  }
  return {
    // Appearance: the dock's background and corners.
    background: choice(c.background, ["theme", "bar", "black", "accent", "none"]),
    opacity: number(c.opacity, 0, 100, 100),
    blur: c.blur === true,
    border: c.border !== false,
    radius: number(c.radius, 0, 32, 12),
    // Icons.
    iconSize: number(c.iconSize, 24, 64, 36),
    iconSet: typeof c.iconSet === "string" && /^[a-z0-9_][a-z0-9._+-]*$/.test(c.iconSet) ? c.iconSet : "",
    hover: choice(c.hover, ["scale", "lift", "glow", "none"]),
    attention: choice(c.attention, ["bounce", "pulse", "off"]),
    // Behaviour: "smart" hides while a window reaches under the dock.
    autohide: choice(c.autohide, ["off", "smart", "always"]),
    shelf: c.shelf !== false,
    collapse: c.collapse !== false,
    previews: c.previews !== false,
    pins: pins,
    labels: labels,
    folders: folders
  }
}

// Where key is pinned: "shelf", a workspace id as a string, or "".
function pinTarget(pins, key) {
  for (var t in pins) if (pins[t].indexOf(key) >= 0) return t
  return ""
}

// Pins with key moved to the end of target ("" unpins it).
function placePin(pins, key, target) {
  var next = {}
  for (var t in pins) {
    var list = pins[t].filter(function(k) { return k !== key })
    if (list.length) next[t] = list
  }
  if (target) next[target] = (next[target] || []).concat([key])
  return next
}

// Workspaces that get a section: those with pins or windows, and the active
// one, in number order.
function spaceIds(pins, windows, activeWs) {
  var ids = {}
  for (var t in pins) if (t !== SHELF) ids[t] = true
  windows.forEach(function(w) { if (w.ws >= 1) ids[w.ws] = true })
  if (activeWs >= 1) ids[activeWs] = true
  return Object.keys(ids).map(Number).sort(function(a, b) { return a - b })
}

// A section: its pins first, in pin order, then apps running there unpinned,
// in window order. Each item carries its windows on that workspace.
function buildSections(pins, windows, activeWs) {
  return spaceIds(pins, windows, activeWs).map(function(id) {
    var here = windows.filter(function(w) { return w.ws === id })
    var keys = (pins[String(id)] || []).slice()
    here.forEach(function(w) { if (keys.indexOf(w.key) < 0) keys.push(w.key) })
    var pinned = pins[String(id)] || []
    return {
      id: id,
      active: id === activeWs,
      running: here.length > 0,
      items: keys.map(function(k) {
        return {
          key: k,
          pinned: pinned.indexOf(k) >= 0,
          windows: here.filter(function(w) { return w.key === k })
        }
      })
    }
  })
}

// The shelf: its pins, each with its windows anywhere and on the active one.
function shelfItems(pins, windows, activeWs) {
  return (pins[SHELF] || []).map(function(k) {
    var all = windows.filter(function(w) { return w.key === k })
    return {
      key: k,
      pinned: true,
      windows: all,
      here: all.filter(function(w) { return w.ws === activeWs })
    }
  })
}

// The window a click on an app brings forward: the one after the focused one,
// so repeated clicks cycle; null when there is none.
function nextWindow(list) {
  if (!list.length) return null
  for (var i = 0; i < list.length; i++) if (list[i].focused) return list[(i + 1) % list.length]
  return list[0]
}

// Whether a window covers the strip of height h along the bottom of area.
// windows: [{ at, size }] in layout coordinates.
function coversBottom(windows, area, h) {
  var top = area.y + area.height - h
  return windows.some(function(w) {
    if (!w.at || !w.size) return false
    return w.at[1] + w.size[1] > top && w.at[1] < area.y + area.height
      && w.at[0] + w.size[0] > area.x && w.at[0] < area.x + area.width
  })
}

// ---- previews ---------------------------------------------------------------

// The monitor's area in layout coordinates (logical pixels), turned with it.
function monitorArea(monitor) {
  var scale = monitor.scale > 0 ? monitor.scale : 1
  var turned = monitor.transform % 2 === 1
  var w = (turned ? monitor.height : monitor.width) / scale
  var h = (turned ? monitor.width : monitor.height) / scale
  return { x: monitor.x, y: monitor.y, width: w, height: h }
}

// Windows of a workspace placed in a box of boxW x boxH that stands for the
// monitor: [{ address, x, y, width, height, z }], the most recently focused
// on top. Windows without a known place are left out.
function previewLayout(windows, area, boxW, boxH) {
  var sx = boxW / area.width
  var sy = boxH / area.height
  return windows.filter(function(w) {
    return w.at && w.size && w.size[0] > 0 && w.size[1] > 0
  }).map(function(w) {
    return {
      address: w.address,
      x: Math.round((w.at[0] - area.x) * sx),
      y: Math.round((w.at[1] - area.y) * sy),
      width: Math.max(1, Math.round(w.size[0] * sx)),
      height: Math.max(1, Math.round(w.size[1] * sy)),
      z: -(w.focusHistory >= 0 ? w.focusHistory : 99)
    }
  })
}

// ---- agents -----------------------------------------------------------------

// Coding agents report "working", "waiting" or "done" with their process and
// its ancestors (nearest first). An agent belongs to the nearest ancestor
// that owns a window: the terminal it runs in.
var AGENT_RANK = { done: 1, working: 2, waiting: 3 }

function strongerAgentState(a, b) {
  return (AGENT_RANK[b] || 0) > (AGENT_RANK[a] || 0) ? b : a
}

// { address: state } for windows with an agent in them.
function agentWindows(agents, windows) {
  var byPid = {}
  windows.forEach(function(w) { if (w.pid > 0) byPid[w.pid] = w.address })
  var out = {}
  for (var session in agents) {
    var agent = agents[session]
    for (var i = 0; i < agent.pids.length; i++) {
      var address = byPid[agent.pids[i]]
      if (!address) continue
      out[address] = strongerAgentState(out[address] || "", agent.state)
      break
    }
  }
  return out
}

// The strongest state among some windows ("" for none).
function agentStateOf(windows, byWindow) {
  var state = ""
  windows.forEach(function(w) { state = strongerAgentState(state, byWindow[w.address] || "") })
  return state
}

// An agent report from the command line: null when it does not parse.
function parseAgentReport(session, state, pids) {
  session = String(session || "")
  state = String(state || "")
  if (!/^[A-Za-z0-9._:-]{1,128}$/.test(session)) return null
  if (["working", "waiting", "done", "end"].indexOf(state) < 0) return null
  var list = String(pids || "").split(",").map(Number).filter(function(p) { return p > 1 && p === Math.floor(p) })
  if (!list.length && state !== "end") return null
  return { session: session, state: state, pids: list.slice(0, 32) }
}

if (typeof module !== "undefined") module.exports = {
  SHELF: SHELF, normalizeConfig: normalizeConfig, pinTarget: pinTarget, placePin: placePin,
  spaceIds: spaceIds, buildSections: buildSections, shelfItems: shelfItems, nextWindow: nextWindow,
  monitorArea: monitorArea, coversBottom: coversBottom, previewLayout: previewLayout, agentWindows: agentWindows,
  agentStateOf: agentStateOf, parseAgentReport: parseAgentReport
}
