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
  return {
    shelf: c.shelf !== false,
    collapse: c.collapse !== false,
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

if (typeof module !== "undefined") module.exports = {
  SHELF: SHELF, normalizeConfig: normalizeConfig, pinTarget: pinTarget, placePin: placePin,
  spaceIds: spaceIds, buildSections: buildSections, shelfItems: shelfItems, nextWindow: nextWindow
}
