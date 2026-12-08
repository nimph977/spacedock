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
      icon: typeof f.icon === "string" && /^[a-z0-9-]+$/.test(f.icon) ? f.icon : "folder",
      sort: FOLDER_SORTS.indexOf(f.sort) >= 0 ? f.sort : FOLDER_SORTS[0],
      view: FOLDER_VIEWS.indexOf(f.view) >= 0 ? f.view : FOLDER_VIEWS[0],
      display: FOLDER_DISPLAYS.indexOf(f.display) >= 0 ? f.display : FOLDER_DISPLAYS[0]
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
    // The button at the dock's start: "menu" (Omarchy menu), "grid"
    // (Omarchy's app launcher) or "hidden".
    menuButton: choice(c.menuButton, ["menu", "grid", "hidden"]),
    shelf: c.shelf !== false,
    shelfCollapse: c.shelfCollapse !== false,
    collapse: c.collapse !== false,
    // Workspaces 1-5 (as on Omarchy's bar) get a section even when empty.
    defaultSpaces: c.defaultSpaces !== false,
    // A section with one app folds too; off, that app shows full size.
    collapseSingle: c.collapseSingle === true,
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

// Pins with key moved into target ("" unpins it): before the pin at index
// `at` of target as it is now, or at the end when at is missing or -1.
function placePin(pins, key, target, at) {
  var before = pins[target] || []
  var to = at >= 0 && at < before.length ? at : before.length
  if (before.indexOf(key) >= 0 && before.indexOf(key) < to) to--
  var next = {}
  for (var t in pins) {
    var list = pins[t].filter(function(k) { return k !== key })
    if (list.length) next[t] = list
  }
  if (target) {
    var list = (next[target] || []).slice()
    list.splice(to, 0, key)
    next[target] = list
  }
  return next
}

// Workspaces that get a section: those with pins or windows, the active one
// and the first `base` (Omarchy's default ones), in number order.
function spaceIds(pins, windows, activeWs, base) {
  var ids = {}
  for (var i = 1; i <= (base || 0); i++) ids[i] = true
  for (var t in pins) if (t !== SHELF) ids[t] = true
  windows.forEach(function(w) { if (w.ws >= 1) ids[w.ws] = true })
  if (activeWs >= 1) ids[activeWs] = true
  return Object.keys(ids).map(Number).sort(function(a, b) { return a - b })
}

// A section: its pins first, in pin order, then apps running there unpinned,
// in window order. Each item carries its windows on that workspace.
function buildSections(pins, windows, activeWs, base) {
  return spaceIds(pins, windows, activeWs, base).map(function(id) {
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

// ---- folders ----------------------------------------------------------------

// The first of each is the default.
var FOLDER_SORTS = ["added", "modified", "created", "name", "kind"]
var FOLDER_VIEWS = ["auto", "fan", "grid", "list"]
var FOLDER_DISPLAYS = ["folder", "stack"]
// The fan shows at most this many; "auto" fans a folder that fits.
var FAN_MAX = 10
// The most entries a folder popup shows; the rest are in the file manager.
var SHOWN_MAX = 120

// Lists a folder's entries for parseListing, symlinks followed, hidden ones left out.
function listCommand(dir) {
  return ["find", "-L", dir, "-mindepth", "1", "-maxdepth", "1", "-not", "-name", ".*",
    "-printf", "%y\t%T@\t%C@\t%B@\t%s\t%f\n"]
}

// A folder's entries from listCommand's output.
// The change time stands for "added": moving a file in sets it.
// shortcut: a name with a newline in it is cut in two; list with \0 if that matters.
function parseListing(text, dir) {
  var base = String(dir).replace(/\/+$/, "")
  return String(text || "").split("\n").map(function(line) {
    var f = line.split("\t")
    if (f.length < 6) return null
    var name = f.slice(5).join("\t")
    if (!name) return null
    var modified = Number(f[1]) || 0
    var created = Number(f[3]) > 0 ? Number(f[3]) : modified
    var dot = name.lastIndexOf(".")
    return {
      name: name,
      path: base + "/" + name,
      dir: f[0] === "d",
      modified: modified,
      added: Number(f[2]) || modified,
      created: created,
      size: Number(f[4]) || 0,
      ext: f[0] !== "d" && dot > 0 ? name.slice(dot + 1).toLowerCase() : ""
    }
  }).filter(function(e) { return e !== null })
}

function byName(a, b) {
  return a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: "base" })
}

// Dates newest first; kind puts folders first, then by extension.
function sortEntries(list, sort) {
  var out = list.slice()
  if (sort === "name") return out.sort(byName)
  if (sort === "kind") return out.sort(function(a, b) {
    if (a.dir !== b.dir) return a.dir ? -1 : 1
    return a.ext < b.ext ? -1 : a.ext > b.ext ? 1 : byName(a, b)
  })
  var key = FOLDER_SORTS.indexOf(sort) >= 0 ? sort : "added"
  return out.sort(function(a, b) { return b[key] - a[key] || byName(a, b) })
}

// Inside a subfolder a fan has no room for the way back: it shows as a grid.
function folderView(view, count, nested) {
  if (nested && view !== "list") return "grid"
  if (view !== "auto") return view
  return count <= FAN_MAX ? "fan" : "grid"
}

var PICTURES = ["png", "jpg", "jpeg", "webp", "gif", "svg", "bmp"]
var RAW_PICTURES = ["heic", "heif", "avif", "jxl", "tif", "tiff", "raw", "cr2", "nef", "arw", "dng", "raf"]
var VIDEOS = ["mp4", "mkv", "webm", "mov", "avi"]

// How scripts/thumbs.sh makes a file's thumbnail: "image" (vips, which also
// reads PDFs), "video", or "" for none.
function thumbKind(entry) {
  if (entry.dir) return ""
  if (PICTURES.indexOf(entry.ext) >= 0 || RAW_PICTURES.indexOf(entry.ext) >= 0 || entry.ext === "pdf") return "image"
  if (VIDEOS.indexOf(entry.ext) >= 0) return "video"
  return ""
}

// A freedesktop icon name for an entry.
function fileIcon(entry) {
  if (entry.dir) return "folder"
  var e = entry.ext
  if (PICTURES.indexOf(e) >= 0 || RAW_PICTURES.indexOf(e) >= 0) return "image-x-generic"
  if (VIDEOS.indexOf(e) >= 0) return "video-x-generic"
  if (["mp3", "flac", "ogg", "opus", "wav", "m4a"].indexOf(e) >= 0) return "audio-x-generic"
  if (["pdf", "epub"].indexOf(e) >= 0) return "x-office-document"
  if (["sh", "bash", "zsh", "fish", "py", "js", "mjs", "ts", "rb", "pl", "lua", "qml"].indexOf(e) >= 0) return "text-x-script"
  if (["ttf", "otf", "woff", "woff2"].indexOf(e) >= 0) return "font-x-generic"
  if (["zip", "tar", "gz", "xz", "zst", "7z", "rar", "bz2"].indexOf(e) >= 0) return "package-x-generic"
  if (["deb", "rpm", "appimage", "exe", "msi"].indexOf(e) >= 0) return "application-x-executable"
  if (["html", "htm"].indexOf(e) >= 0) return "text-html"
  if (["doc", "docx", "odt", "rtf"].indexOf(e) >= 0) return "x-office-document"
  if (["xls", "xlsx", "ods", "csv"].indexOf(e) >= 0) return "x-office-spreadsheet"
  if (["ppt", "pptx", "odp"].indexOf(e) >= 0) return "x-office-presentation"
  return "text-x-generic"
}

// ---- dropping files ----------------------------------------------------------

// { id: [mime, ...] } from scripts/app-mimes.sh.
function parseAppMimes(text) {
  var out = {}
  String(text || "").split("\n").forEach(function(line) {
    var tab = line.indexOf("\t")
    if (tab <= 0) return
    var list = line.slice(tab + 1).split(";").map(function(m) { return m.trim().toLowerCase() }).filter(function(m) { return m.length > 0 })
    if (list.length) out[line.slice(0, tab)] = list
  })
  return out
}

// Whether an app that opens appMimes takes every one of fileMimes.
// shortcut: no MIME subclassing (text/x-python is not taken as text/plain); read shared-mime-info if that matters.
function acceptsAll(appMimes, fileMimes) {
  if (!appMimes || !appMimes.length || !fileMimes.length) return false
  return fileMimes.every(function(m) {
    m = String(m).toLowerCase()
    var group = m.split("/")[0] + "/*"
    return appMimes.indexOf(m) >= 0 || appMimes.indexOf(group) >= 0
  })
}

// A desktop entry's Exec split into arguments, per the spec's quoting.
function splitExec(exec) {
  var args = []
  var cur = ""
  var quoted = false
  var any = false
  exec = String(exec || "")
  for (var i = 0; i < exec.length; i++) {
    var c = exec[i]
    if (quoted && c === "\\" && i + 1 < exec.length) { cur += exec[++i]; continue }
    if (c === "\"") { quoted = !quoted; any = true; continue }
    if (!quoted && (c === " " || c === "\t")) {
      if (cur.length || any) args.push(cur)
      cur = ""
      any = false
      continue
    }
    cur += c
  }
  if (cur.length || any) args.push(cur)
  return args
}

// The commands that open files with an app: one with all of them for
// %F / %U, one per file for %f / %u, files appended when Exec names none.
function execWithFiles(exec, files) {
  var args = splitExec(exec)
  var many = args.some(function(a) { return a === "%F" || a === "%U" })
  var one = !many && args.some(function(a) { return /%[fu]/.test(a) })
  function build(list) {
    var out = []
    args.forEach(function(a) {
      if (a === "%F" || a === "%U") { out = out.concat(list); return }
      if (a === "%i" || a === "%c" || a === "%k") return
      if (/%[fu]/.test(a)) a = a.replace(/%[fu]/g, list[0] || "")
      a = a.replace(/%[dDnNvm]/g, "").replace(/%%/g, "%")
      out.push(a)
    })
    if (!many && !one) out = out.concat(list)
    return out
  }
  if (one) return files.map(function(f) { return build([f]) })
  return [build(files)]
}

// Local paths from dropped URLs; anything not a file: URL is left out.
function droppedPaths(urls) {
  var out = []
  ;(urls || []).forEach(function(u) {
    u = String(u)
    if (u.indexOf("file://") !== 0) return
    out.push(decodeURIComponent(u.slice(7).replace(/^[^/]*/, "")))
  })
  return out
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
// Each tile gives up `inset` on every side: scaled down, the gaps between
// windows are under a pixel and the tiles would run together.
function previewLayout(windows, area, boxW, boxH, inset) {
  var sx = boxW / area.width
  var sy = boxH / area.height
  var g = inset || 0
  return windows.filter(function(w) {
    return w.at && w.size && w.size[0] > 0 && w.size[1] > 0
  }).map(function(w) {
    return {
      address: w.address,
      x: Math.round((w.at[0] - area.x) * sx) + g,
      y: Math.round((w.at[1] - area.y) * sy) + g,
      width: Math.max(1, Math.round(w.size[0] * sx) - g * 2),
      height: Math.max(1, Math.round(w.size[1] * sy) - g * 2),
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

// Omarchy's dock visibility modes that show it. Turning it back on restores
// the saved one; anything else read from the config falls back to Omarchy's default.
var omarchyDockModes = ["always", "first-app", "hidden"]

function omarchyDockMode(on, saved) {
  if (!on) return "off"
  return omarchyDockModes.indexOf(saved) >= 0 ? saved : "first-app"
}

if (typeof module !== "undefined") module.exports = {
  omarchyDockModes: omarchyDockModes, omarchyDockMode: omarchyDockMode,
  SHELF: SHELF, normalizeConfig: normalizeConfig, pinTarget: pinTarget, placePin: placePin,
  spaceIds: spaceIds, buildSections: buildSections, shelfItems: shelfItems, nextWindow: nextWindow,
  monitorArea: monitorArea, coversBottom: coversBottom,
  parseListing: parseListing, parseAppMimes: parseAppMimes, acceptsAll: acceptsAll,
  splitExec: splitExec, execWithFiles: execWithFiles, droppedPaths: droppedPaths, sortEntries: sortEntries, folderView: folderView, listCommand: listCommand, SHOWN_MAX: SHOWN_MAX, fileIcon: fileIcon, thumbKind: thumbKind, previewLayout: previewLayout, agentWindows: agentWindows,
  agentStateOf: agentStateOf, parseAgentReport: parseAgentReport
}
