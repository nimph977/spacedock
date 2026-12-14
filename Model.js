.pragma library

// Pure logic of the dock, shared by the QML and the tests: which workspaces
// get a section, what each section and the shelf show, and where an app is
// pinned. An app is pinned in one place only: on the shelf, or in the
// section of one workspace.
//
// pins:    { shelf: [key, ...], "3": [key, ...], ... }  (keys are desktop ids)
// windows: [{ key, ws, address, focused }]               (ws >= 1 only)

var SHELF = "shelf"

// Omarchy squares its whole UI when Hyprland's rounding is 0; round to at
// least `min` only when the user keeps rounded corners.
function corner(rounding, min) {
  return rounding > 0 ? Math.max(rounding, min) : 0
}

// The dock's own corners: Theme takes Hyprland's rounding, Rounded the
// radius set in the settings, Square none.
function dockRadius(config, rounding) {
  return config.corners === "square" ? 0 : config.corners === "rounded" ? config.radius : Math.max(0, rounding)
}

// A shape inset by `pad` inside one rounded by `outer`: concentric corners,
// so the gap between the two curves stays `pad` all the way round.
function innerRadius(outer, pad) {
  return Math.max(0, outer - pad)
}

function isSpaceId(id) {
  return /^[1-9][0-9]?$/.test(String(id))
}

// Config from disk: anything unexpected falls back to the default.
// How long an animation meant to take `ms` runs: "theme" follows Omarchy's
// animations toggle (`omarchy toggle animations`), "reduced" runs it in half
// the time whatever Omarchy says, "off" skips it.
function motionDuration(mode, ms, themeOff) {
  if (mode === "off" || (mode === "theme" && themeOff)) return 0
  return mode === "reduced" ? Math.round(ms / 2) : ms
}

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
  var folders = Array.isArray(c.folders) ? c.folders.filter(function(f) {
    return f && typeof f.path === "string" && f.path.length > 0
  }).map(function(f) {
    return Object.assign({
      path: f.path,
      name: typeof f.name === "string" && f.name ? f.name : f.path.replace(/\/+$/, "").split("/").pop(),
      icon: typeof f.icon === "string" && /^[a-z0-9-]+$/.test(f.icon) ? f.icon : "folder"
    }, folderOptions(f))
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
    corners: choice(c.corners, ["theme", "rounded", "square"]),
    radius: number(c.radius, 0, 32, 12),
    // Icons.
    iconSize: number(c.iconSize, 24, 64, 36),
    iconSet: typeof c.iconSet === "string" && /^[a-z0-9_][a-z0-9._+-]*$/.test(c.iconSet) ? c.iconSet : "",
    hover: choice(c.hover, ["scale", "lift", "glow", "none"]),
    attention: choice(c.attention, ["bounce", "pulse", "off"]),
    // Animations: "theme" follows Omarchy's toggle, "reduced" shortens them.
    motion: choice(c.motion, ["theme", "reduced", "off"]),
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
    // Coding agents: their state as a badge, their logo on the terminal.
    agentStatus: c.agentStatus !== false,
    agentIcons: c.agentIcons !== false,
    // Each workspace's layout (tiling, scrolling, floating) under its number.
    layoutIcons: c.layoutIcons === true,
    // The tailnet's machines, as a group at the dock's end.
    tailnet: c.tailnet !== false,
    tailnetFold: choice(c.tailnetFold, TAILNET_FOLDS),
    // Plugged-in drives, as folders after the folders; one set of folder
    // options for them all.
    drives: c.drives !== false,
    driveFolder: folderOptions(c.driveFolder),
    pins: pins,
    folders: folders
  }
}

// "<id> <mode>" lines, one per workspace, as
// omarchy-hyprland-workspace-layout-current prints each mode: { id: mode }.
function parseLayouts(text) {
  var out = {}
  String(text || "").split("\n").forEach(function(line) {
    var m = /^(\d+) (dwindle|scrolling|floating)$/.exec(line.trim())
    if (m) out[m[1]] = m[2]
  })
  return out
}

// The mark under a workspace's number, as Omarchy's bar marks a layout: a
// square tiles, a circle scrolls, a triangle floats. A solid SVG 24 units
// across; the stroke rounds the triangle's corners.
function layoutMark(mode, color) {
  var a = { fill: color, stroke: color, "stroke-width": 1.6, "stroke-linejoin": "round" }
  var shape = mode === "scrolling" ? svgEl("circle", Object.assign({ cx: 12, cy: 12, r: 10.6 }, a))
    : mode === "floating" ? svgEl("path", Object.assign({ d: "M12 1.6L23 21.4H1Z" }, a))
    : svgEl("rect", Object.assign({ x: 1.6, y: 1.6, width: 20.8, height: 20.8, rx: 4 }, a))
  return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\" width=\"24\" height=\"24\">" + shape + "</svg>"
}

// Each layout's colour from the theme's colors.toml (tiling blue, scrolling
// green, floating magenta), nudged to read 3:1 on bg as a mark; "" when the
// theme has no such colour.
function layoutColor(mode, colors, bg) {
  var name = mode === "scrolling" ? "green" : mode === "floating" ? "magenta" : "blue"
  var c = parseCss((colors || {})[name])
  return c ? toCss(readable(c, bg, 3)) : ""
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

// The labels keep their numbers. Moving the fourth section to the first
// slot rotates [4, 3, 2, 1]: 4 goes to 1, each other id to its predecessor.
// Only visible slots participate, within one Omarchy monitor's block of ten.
function workspacePath(ids, from, to) {
  if (from === to || from < 0 || to < 0 || from >= ids.length || to >= ids.length) return []
  var path = ids.slice(Math.min(from, to), Math.max(from, to) + 1)
  for (var i = 0; i < path.length; i++) {
    if (!isSpaceId(path[i]) || Math.floor((path[i] - 1) / 10) !== Math.floor((path[0] - 1) / 10)
        || (i && path[i] <= path[i - 1])) return []
  }
  return from > to ? path.reverse() : path
}

function rotateSlots(values, path) {
  var out = Object.assign({}, values)
  for (var i = 0; i < path.length; i++) {
    var from = path[i], to = path[(i + path.length - 1) % path.length]
    if (values[from] !== undefined) out[to] = values[from]
    else delete out[to]
  }
  return out
}

// Compare the handle's travel with the halfway point of each neighbour.
// Use resting widths, never the positions of icons sliding under the mouse.
function workspaceGap(widths, spacing, from, dx) {
  var step = dx < 0 ? -1 : 1
  var offset = 0, to = from
  for (var i = from + step; i >= 0 && i < widths.length; i += step) {
    var distance = widths[i] + spacing
    if (Math.abs(dx) < offset + distance / 2) break
    offset += distance
    to = i
  }
  return { to: to, offset: offset * step }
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
  var byWs = {}
  for (var i = 0; i < windows.length; i++) {
    var w = windows[i]
    if (w.ws < 1) continue
    var bucket = byWs[w.ws]
    if (!bucket) bucket = byWs[w.ws] = { list: [], byKey: {} }
    bucket.list.push(w)
    var kw = bucket.byKey[w.key]
    if (kw) kw.push(w)
    else bucket.byKey[w.key] = [w]
  }
  var ids = spaceIds(pins, windows, activeWs, base)
  var out = new Array(ids.length)
  for (var s = 0; s < ids.length; s++) {
    var id = ids[s]
    var bucket = byWs[id]
    var here = bucket ? bucket.list : []
    var byKey = bucket ? bucket.byKey : {}
    var pinned = pins[String(id)] || []
    var pinnedSet = {}
    var seen = {}
    var keys = []
    for (var p = 0; p < pinned.length; p++) {
      var pk = pinned[p]
      pinnedSet[pk] = true
      if (!seen[pk]) { seen[pk] = true; keys.push(pk) }
    }
    for (var h = 0; h < here.length; h++) {
      var hk = here[h].key
      if (!seen[hk]) { seen[hk] = true; keys.push(hk) }
    }
    var items = new Array(keys.length)
    for (var k = 0; k < keys.length; k++) {
      var key = keys[k]
      items[k] = { key: key, pinned: !!pinnedSet[key], windows: byKey[key] || [] }
    }
    out[s] = { id: id, active: id === activeWs, running: here.length > 0, items: items }
  }
  return out
}

// The shelf: its pins, each with its windows anywhere and on the active one.
function shelfItems(pins, windows, activeWs) {
  var list = pins[SHELF] || []
  if (!list.length) return []
  var byKey = {}
  for (var i = 0; i < windows.length; i++) {
    var w = windows[i]
    var arr = byKey[w.key]
    if (arr) arr.push(w)
    else byKey[w.key] = [w]
  }
  var out = new Array(list.length)
  for (var j = 0; j < list.length; j++) {
    var k = list[j]
    var all = byKey[k] || []
    var here = []
    for (var m = 0; m < all.length; m++) if (all[m].ws === activeWs) here.push(all[m])
    out[j] = { key: k, pinned: true, windows: all, here: here }
  }
  return out
}

// The window a click on an app brings forward: the one after the focused one,
// so repeated clicks cycle; null when there is none.
function nextWindow(list) {
  if (!list.length) return null
  for (var i = 0; i < list.length; i++) if (list[i].focused) return list[(i + 1) % list.length]
  return list[0]
}

// Names an app's icon may go by in an Omarchy icon set, best first: its own
// icon, then its id and the id's last part, lowercased, as the sets name
// apps ("com.t3tools.T3Code" is drawn as "t3code").
function iconNames(icon, key) {
  var out = []
  key = String(key || "")
  ;[icon, key, key.split(".").pop().toLowerCase(), key.toLowerCase()].forEach(function(n) {
    if (n && out.indexOf(n) < 0) out.push(n)
  })
  return out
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

// A folder's sort, view and display, each its default when unset or unknown.
function folderOptions(f) {
  f = f && typeof f === "object" ? f : {}
  return {
    sort: FOLDER_SORTS.indexOf(f.sort) >= 0 ? f.sort : FOLDER_SORTS[0],
    view: FOLDER_VIEWS.indexOf(f.view) >= 0 ? f.view : FOLDER_VIEWS[0],
    display: FOLDER_DISPLAYS.indexOf(f.display) >= 0 ? f.display : FOLDER_DISPLAYS[0]
  }
}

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

var NAME_COLLATOR = typeof Intl !== "undefined" && Intl.Collator
  ? new Intl.Collator(undefined, { numeric: true, sensitivity: "base" }) : null

function byName(a, b) {
  return NAME_COLLATOR ? NAME_COLLATOR.compare(a.name, b.name)
    : a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: "base" })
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

function makeMap(groups) {
  var map = {}
  for (var k in groups) {
    var list = groups[k]
    for (var i = 0; i < list.length; i++) map[list[i]] = k
  }
  return map
}

var THUMB_KINDS = makeMap({
  image: ["png", "jpg", "jpeg", "webp", "gif", "svg", "bmp", "heic", "heif", "avif", "jxl", "tif", "tiff", "raw", "cr2", "nef", "arw", "dng", "raf", "pdf"],
  video: ["mp4", "mkv", "webm", "mov", "avi"]
})

var FILE_KINDS = makeMap({
  image: ["png", "jpg", "jpeg", "webp", "gif", "svg", "bmp", "heic", "heif", "avif", "jxl", "tif", "tiff", "raw", "cr2", "nef", "arw", "dng", "raf"],
  video: ["mp4", "mkv", "webm", "mov", "avi"],
  audio: ["mp3", "flac", "ogg", "opus", "wav", "m4a"],
  pdf: ["pdf"],
  text: ["txt", "md", "log", "rrdata"],
  document: ["epub", "doc", "docx", "odt", "rtf"],
  code: ["sh", "bash", "zsh", "fish", "py", "js", "mjs", "ts", "rb", "pl", "lua", "qml", "html", "htm", "json", "css", "toml", "yaml", "yml"],
  font: ["ttf", "otf", "woff", "woff2"],
  archive: ["zip", "tar", "gz", "xz", "zst", "7z", "rar", "bz2"],
  package: ["deb", "rpm", "pkg"],
  executable: ["appimage", "exe", "msi", "bin"],
  disc: ["iso", "img", "dmg"],
  database: ["db", "sqlite", "sqlite3"],
  spreadsheet: ["xls", "xlsx", "ods", "csv"],
  presentation: ["ppt", "pptx", "odp"]
})

var KIND_COLORS = {
  pdf: "red", text: "blue", document: "blue", code: "cyan", image: "cyan", disc: "cyan", database: "cyan",
  audio: "magenta", font: "magenta", video: "orange", presentation: "orange",
  archive: "yellow", package: "yellow", spreadsheet: "green", executable: "green"
}

// How scripts/thumbs.sh makes a file's thumbnail: "image" (vips, which also
// reads PDFs), "video", or "" for none.
function thumbKind(entry) {
  if (entry.dir) return ""
  return THUMB_KINDS[entry.ext] || ""
}

// An entry's kind, in the words of Omarchy's Files.
function fileKind(entry) {
  if (entry.dir) return "folder"
  return FILE_KINDS[entry.ext] || "file"
}

// The theme colour (colors.toml) each kind is drawn in, as in Files.
function kindColorName(kind) {
  return KIND_COLORS[kind] || "muted"
}

// `key = "#hex"` lines of a theme's colors.toml.
function parseThemeColors(text) {
  var out = {}
  String(text || "").split("\n").forEach(function(line) {
    var m = line.match(/^\s*([a-z_]+)\s*=\s*"(#[0-9a-fA-F]{6})"/)
    if (m) out[m[1]] = m[2]
  })
  return out
}

// Line glyphs on a 24-unit grid; these and the art below follow Omarchy's
// Files (folio, MIT).
function glyphBox(x, y, w, h, r) {
  return "M" + (x + r) + " " + y + "H" + (x + w - r) + "Q" + (x + w) + " " + y + " " + (x + w) + " " + (y + r)
    + "V" + (y + h - r) + "Q" + (x + w) + " " + (y + h) + " " + (x + w - r) + " " + (y + h)
    + "H" + (x + r) + "Q" + x + " " + (y + h) + " " + x + " " + (y + h - r) + "V" + (y + r) + "Q" + x + " " + y + " " + (x + r) + " " + y + "Z"
}
function glyphCircle(x, y, r) {
  return "M" + (x - r) + " " + y + "a" + r + " " + r + " 0 1 0 " + 2 * r + " 0a" + r + " " + r + " 0 1 0 " + -2 * r + " 0"
}
var GLYPH_PAGE = "M8 3H14L18 7V19Q18 21 16 21H8Q6 21 6 19V5Q6 3 8 3ZM14 3v4h4"
function glyphPath(name) {
  switch (name) {
  case "documents": return GLYPH_PAGE + "M9 12h6M9 16h6"
  case "downloads": return "M12 4v11M7 10l5 5 5-5M4 20h16"
  case "pictures": return glyphBox(3, 5, 18, 14, 2) + "M3 16l5-5 4 4 3-3 6 6" + glyphCircle(16, 9, 1.5)
  case "music": return "M9 17V5l11-2v12" + glyphCircle(6.5, 17, 2.5) + glyphCircle(17.5, 15, 2.5)
  case "videos": return glyphBox(3, 5, 18, 14, 2) + "M10 9v6l5-3z"
  case "archive": return glyphBox(3, 4, 18, 16, 2) + "M3 9h18M12 9v8M9.5 12h2.5M12 15h2.5"
  case "spreadsheet": return glyphBox(3, 4, 18, 16, 2) + "M3 9.5h18M3 14.5h18M9 9.5v10.5M15 9.5v10.5"
  case "presentation": return glyphBox(3, 4, 18, 12, 2) + "M12 16v3M8 21l4-2 4 2M7.5 13v-2M12 13v-5M16.5 13v-3.5"
  case "font": return "M5.5 20L12 4l6.5 16M7.5 15h9M4 20h3.5M16.5 20h3.5"
  case "database": return "M4.5 6.5a7.5 2.5 0 1 0 15 0a7.5 2.5 0 1 0 -15 0M4.5 6.5v11M19.5 6.5v11M4.5 12a7.5 2.5 0 0 0 15 0M4.5 17.5a7.5 2.5 0 0 0 15 0"
  case "package": return "M12 3l8 4.5v9L12 21l-8-4.5v-9zM12 12l8-4.5M12 12v9M12 12L4 7.5"
  case "executable": return glyphBox(3, 4, 18, 16, 2) + "M7 10l3 2.5L7 15M12 15h5"
  case "play": return "M8 5v14l11-7z"
  case "usb": return "M12 3v15M9.5 5.5L12 3l2.5 2.5M12 15.5l-5-3V9.5M12 13l5-3V8" + glyphBox(5.5, 7, 3, 2.5, 0) + glyphCircle(17, 6.8, 1.3) + glyphCircle(12, 19.8, 1.8)
  default: return GLYPH_PAGE
  }
}

// SVG pieces; colours are "#rrggbb" or "rgb(…)", opacity separate.
function svgAttrs(a) {
  var out = ""
  for (var k in a) out += " " + k + "=\"" + a[k] + "\""
  return out
}
function svgEl(tag, a) { return "<" + tag + svgAttrs(a) + "/>" }
// A glyph `size` units across, centred on (cx, cy).
function svgGlyph(name, cx, cy, size, color, stroke) {
  var k = size / 24
  return "<g transform=\"translate(" + (cx - size / 2) + " " + (cy - size / 2) + ") scale(" + k + ")\">"
    + svgEl("path", { d: glyphPath(name), fill: "none", stroke: color, "stroke-width": stroke / k,
      "stroke-linecap": "round", "stroke-linejoin": "round" }) + "</g>"
}
// The extension on a strip of the kind's colour, its left edge or centre at x.
function svgBadge(ext, x, bottom, pal, color, centred) {
  var text = String(ext || "").toUpperCase().slice(0, 4)
  if (!text) return ""
  var w = text.length * 5.6 + 8, h = 12
  var left = centred ? x - w / 2 : x
  var bg = parseCss(color)
  var fg = parseCss(pal.background)
  var ink = bg && fg ? toCss(readable(fg, bg, 4.5)) : pal.background
  return svgEl("rect", { x: left, y: bottom - h, width: w, height: h, fill: color })
    + "<text x=\"" + (left + w / 2) + "\" y=\"" + (bottom - 3) + "\" text-anchor=\"middle\" font-family=\"" + pal.font
    + "\" font-size=\"9\" font-weight=\"bold\" fill=\"" + ink + "\">" + text + "</text>"
}
function svgArt(body) {
  return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 128 92\" width=\"128\" height=\"92\">" + body + "</svg>"
}

// A folder: a card with a tab on its top left edge, corners rounded by r.
function folderPath(r) {
  if (r <= 0) return "M4.5 88.5V0.5H46L50 6.5H123.5V88.5Z"
  var t = Math.min(r, 3)
  return "M4.5 " + (88.5 - r) + "V" + (0.5 + r) + "Q4.5 0.5 " + (4.5 + r) + " 0.5"
    + "H" + (46 - t) + "Q46 0.5 " + (46 + t * 0.6) + " " + (0.5 + t * 0.9) + "L" + (50 - t * 0.6) + " " + (6.5 - t * 0.9)
    + "Q50 6.5 " + (50 + t) + " 6.5H" + (123.5 - r) + "Q123.5 6.5 123.5 " + (6.5 + r)
    + "V" + (88.5 - r) + "Q123.5 88.5 " + (123.5 - r) + " 88.5H" + (4.5 + r) + "Q4.5 88.5 4.5 " + (88.5 - r) + "Z"
}

// A folder's picture on 128×92: a quiet card, as in Files, or `solid` in
// the accent, as a folder on the dock stands among app icons. Its place's
// glyph ("downloads") sits on it when it has one. pal: { background,
// lighter, dark, foreground, muted, accent, colors: colors.toml, radius, font }.
function folderArt(place, pal, solid) {
  return svgArt(svgEl("path", { d: folderPath(pal.radius), fill: solid ? pal.accent : pal.lighter })
    + (place ? svgGlyph(place, 64, 47.5, 36, solid ? pal.background : pal.accent, 2.6) : ""))
}

// A stand-in for a file with no thumbnail, on 128×92: a page with text
// lines, a card with its kind's glyph, a disc, a waveform or a reel, as
// Files draws them, with its extension on a badge.
function kindArt(kind, ext, name, pal) {
  if (kind === "folder") return folderArt("", pal)
  var color = (pal.colors || {})[kindColorName(kind)] || pal.muted
  var r = pal.radius
  var edge = { fill: pal.lighter, stroke: pal.foreground, "stroke-opacity": ".16", "stroke-width": 1, rx: r }
  if (kind === "audio") {
    var bars = ""
    for (var i = 0; i < 18; i++) {
      var h = 0
      for (var j = 0; j < name.length; j++) h = (h * 31 + name.charCodeAt(j) + i * 7) % 997
      var bh = 10 + h % 40
      bars += svgEl("rect", { x: 11.5 + i * 6, y: 46 - bh / 2, width: 3, height: bh, fill: color })
    }
    return svgArt(svgEl("rect", { width: 128, height: 92, fill: pal.lighter, rx: r }) + bars)
  }
  if (kind === "video")
    return svgArt(svgEl("rect", { width: 128, height: 92, fill: pal.dark, rx: r }) + svgGlyph("play", 64, 46, 22, color, 1.6))
  if (kind === "disc")
    return svgArt(svgEl("circle", { cx: 64, cy: 46, r: 44, fill: pal.lighter, stroke: color, "stroke-opacity": ".55", "stroke-width": 1.5 })
      + "<g transform=\"translate(20 2)\">" + svgEl("path", { d: "M17.1 41.6A27 27 0 0 1 32.6 19.5M70.6 39.3A27 27 0 0 1 63.1 63.1",
        fill: "none", stroke: color, "stroke-opacity": ".45", "stroke-width": 2, "stroke-linecap": "round" }) + "</g>"
      + svgEl("circle", { cx: 64, cy: 46, r: 16, fill: "none", stroke: color, "stroke-opacity": ".45", "stroke-width": 1 })
      + svgEl("circle", { cx: 64, cy: 46, r: 8, fill: pal.background, stroke: pal.foreground, "stroke-opacity": ".22", "stroke-width": 1.5 })
      + svgBadge(ext, 64, 83, pal, color, true))
  var symbol = { archive: "archive", spreadsheet: "spreadsheet", presentation: "presentation", font: "font",
    database: "database", package: "package", executable: "executable" }[kind]
  if (symbol)
    return svgArt(svgEl("rect", Object.assign({ x: 22.5, y: 0.5, width: 83, height: 91 }, edge))
      + svgGlyph(symbol, 64, ext ? 38 : 46, 40, color, 2.3) + svgBadge(ext, 22, 86, pal, color))
  var lines = [[21, 48], [29, 48], [37, 40], [45, 48], [53, 30]].map(function(l) {
    return svgEl("rect", { x: 40, y: l[0], width: l[1], height: 2, fill: pal.foreground, "fill-opacity": ".3" })
  }).join("")
  return svgArt(svgEl("rect", Object.assign({ x: 31.5, y: 0.5, width: 65, height: 91 }, edge))
    + svgEl("rect", { x: 40, y: 11, width: 34, height: 4, fill: color }) + lines + svgBadge(ext, 31, 86, pal, color))
}

// The glyph a folder's freedesktop icon name stands for ("folder-download"
// is "downloads"), "" for a plain folder.
var DRIVE_ICON = "drive-removable-media"
var PLACE_GLYPHS = { "folder-download": "downloads", "folder-documents": "documents", "folder-pictures": "pictures",
  "folder-music": "music", "folder-videos": "videos" }
function placeGlyph(icon) {
  return PLACE_GLYPHS[icon] || ""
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

// The coding agents Omarchy installs from its menu, by the command each runs
// as (omarchy-agent). Their launchers' icons are "omarchy-agent-<id>".
var AGENT_IDS = ["claude", "codex", "grok", "opencode", "agy", "copilot", "crush", "cursor-agent", "hermes",
  "muse", "omp", "ori", "pi", "kimi", "qwen", "dsh", "mcode", "freebuff", "kilo", "devin", "amp", "openclaw"]
var AGENT_SET = makeMap({ a: AGENT_IDS })
// A script's interpreter hides the command: node runs copilot as
// ["node", "/usr/bin/copilot"], so the script is the name then.
var INTERPRETERS = ["node", "bun", "deno", "python", "python3"]
var INTERPRETER_SET = makeMap({ i: INTERPRETERS })
// herdr's names for agents whose command is named otherwise.
var HERDR_AGENTS = { "antigravity-cli": "agy", cursor: "cursor-agent" }

function baseName(path) {
  var s = String(path || "")
  var slash = s.lastIndexOf("/")
  return slash >= 0 ? s.slice(slash + 1) : s
}

// The agent among a terminal's processes ([comm, argv0, argv1] each), or "".
function agentOfProcs(procs) {
  if (!procs) return ""
  for (var i = 0; i < procs.length; i++) {
    var p = procs[i]
    if (AGENT_SET[p[0]]) return p[0]
    var b1 = baseName(p[1])
    if (AGENT_SET[b1]) return b1
    if (INTERPRETER_SET[b1] || INTERPRETER_SET[p[0]]) {
      var b2 = baseName(p[2])
      if (AGENT_SET[b2]) return b2
    }
  }
  return ""
}

// herdr's agent_status as a badge: "blocked" waits on an answer, "done" has
// not been looked at yet, "idle" says nothing.
function herdrState(status) {
  return status === "working" ? "working" : status === "blocked" ? "waiting" : status === "done" ? "done" : ""
}

function clip(s, n) {
  s = String(s || "").replace(/\s+/g, " ").trim()
  return s.length > n ? s.slice(0, n - 1) + "…" : s
}

// scripts/agents.py's output: null when it does not parse.
function parseAgentScan(text) {
  var raw
  try { raw = JSON.parse(text) } catch (e) { return null }
  if (!raw || typeof raw !== "object") return null
  function obj(v) { return v && typeof v === "object" && !Array.isArray(v) ? v : {} }
  return {
    procs: obj(raw.procs),
    herdr: obj(raw.herdr),
    sessions: obj(raw.sessions),
    t3: Array.isArray(raw.t3) ? raw.t3 : null
  }
}

// A T3 Code thread as T3's own awareness reads it: a pending question or
// approval waits on you, a live run works, a finished or failed run you have
// not opened since is "done" or "waiting", and a settled thread is quiet.
var T3_LIVE = ["queued", "preparing", "starting", "running", "waiting"]
function t3ThreadState(t) {
  if (t.pending > 0 || t.run === "waiting") return "waiting"
  if (T3_LIVE.indexOf(t.run) >= 0) return "working"
  if (t.settledAt || !t.completedAt || (t.lastVisitedAt && t.lastVisitedAt >= t.completedAt)) return ""
  return t.run === "failed" ? "waiting" : t.run === "completed" ? "done" : ""
}

// { address: { agent, state, count, rows } } for windows with an agent in
// them. `reports` is agentWindows' { address: state } from the hooks; rows
// are what the window's menu lists (herdr's agents, T3 Code's threads). T3
// Code's windows (com.t3tools.T3Code, t3code) all show every thread.
var MENU_ROWS = 8
function agentInfo(scan, windows, reports) {
  var out = {}
  function put(address, agent, state) {
    var cur = out[address] || (out[address] = { agent: "", state: "", count: 0, rows: [] })
    if (agent && (!cur.agent || strongerAgentState(cur.state, state) !== cur.state)) cur.agent = agent
    cur.state = strongerAgentState(cur.state, state)
    return cur
  }
  for (var address in reports || {}) put(address, "", reports[address])
  if (!scan) return out
  var threads = (scan.t3 || []).map(function(t) {
    return { id: String(t.id || ""), text: clip(t.title, 48), state: t3ThreadState(t) }
  })
  windows.forEach(function(w) {
    var key = String(w.pid)
    var t3 = /t3code/i.test(w.key)
    // T3 Code runs its agents as its own children: they are its threads.
    var procs = t3 ? null : scan.procs[key]
    var agent = Array.isArray(procs) ? agentOfProcs(procs) : ""
    if (agent) put(w.address, agent, "")
    var session = scan.herdr[key]
    var list = typeof session === "string" && Array.isArray(scan.sessions[session]) ? scan.sessions[session] : []
    list.forEach(function(a) {
      if (!a || typeof a !== "object") return
      var id = String(a.agent || "")
      var cur = put(w.address, HERDR_AGENTS[id] || id, herdrState(a.agent_status))
      if (cur.rows.length < MENU_ROWS)
        cur.rows.push({ text: clip(a.terminal_title_stripped || baseName(a.cwd) || id, 48), state: herdrState(a.agent_status),
          session: session, pane: String(a.pane_id || ""), address: w.address })
    })
    if (t3 && scan.t3) {
      var cur = put(w.address, "", "")
      threads.forEach(function(t) {
        cur.state = strongerAgentState(cur.state, t.state)
        if (t.state === "working") cur.count++
      })
      cur.rows = threads.slice(0, MENU_ROWS).map(function(t) { return Object.assign({ address: w.address }, t) })
    }
  })
  return out
}

// What an icon standing for some windows shows: the strongest state, the
// agent of the window that has it, the count of T3 Code's working threads
// and the first window's menu rows.
var EMPTY_AGENT = { agent: "", state: "", count: 0, rows: [] }
function agentSummary(windows, info) {
  if (!windows || !windows.length || !info) return EMPTY_AGENT
  var out = null
  for (var j = 0; j < windows.length; j++) {
    var i = info[windows[j].address]
    if (!i) continue
    if (!out) out = { agent: "", state: "", count: 0, rows: [] }
    if (i.agent && (!out.agent || strongerAgentState(out.state, i.state) !== out.state)) out.agent = i.agent
    out.state = strongerAgentState(out.state, i.state)
    if (i.count > out.count) out.count = i.count
    if (!out.rows.length) out.rows = i.rows
  }
  return out || EMPTY_AGENT
}

// Strongest agent state across a list of section/shelf items without allocating.
function itemsAgentState(items, info) {
  if (!items || !items.length || !info) return ""
  var state = ""
  for (var i = 0; i < items.length; i++) {
    var ws = items[i].windows
    if (!ws) continue
    for (var j = 0; j < ws.length; j++) {
      var entry = info[ws[j].address]
      if (entry && entry.state) {
        state = strongerAgentState(state, entry.state)
        if (state === "waiting") return state
      }
    }
  }
  return state
}

// Whether any window in a list of section/shelf items is marked urgent.
function itemsUrgent(items, urgent) {
  if (!items || !items.length || !urgent) return false
  for (var i = 0; i < items.length; i++) {
    var ws = items[i].windows
    if (!ws) continue
    for (var j = 0; j < ws.length; j++) if (urgent[ws[j].address]) return true
  }
  return false
}

// A 135-degree spinner arc on 24x24, replacing a per-badge Canvas buffer.
function agentSpinnerSvg(color) {
  return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\" width=\"24\" height=\"24\">"
    + "<path d=\"M12 2.4A9.6 9.6 0 0 1 18.79 18.79\" fill=\"none\" stroke=\"" + color
    + "\" stroke-width=\"3.2\" stroke-linecap=\"round\"/></svg>"
}

// Omarchy's dock visibility modes that show it. Turning it back on restores
// the saved one; anything else read from the config falls back to Omarchy's default.
var omarchyDockModes = ["always", "first-app", "hidden"]

function omarchyDockMode(on, saved) {
  if (!on) return "off"
  return omarchyDockModes.indexOf(saved) >= 0 ? saved : "first-app"
}

// ---- contrast ---------------------------------------------------------------
// Colours are { r, g, b[, a] } in 0..1, as QML's color gives them.

// WCAG 2 relative luminance and contrast ratio (1..21).
function luminance(c) {
  function channel(v) { return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4) }
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
}
function contrast(a, b) {
  var x = luminance(a), y = luminance(b)
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05)
}

function mix(a, b, t) {
  return { r: a.r + (b.r - a.r) * t, g: a.g + (b.g - a.g) * t, b: a.b + (b.b - a.b) * t }
}

// What shows for a see-through fill laid over the colour under it.
function over(fill, under) {
  return mix(under, fill, fill.a === undefined ? 1 : fill.a)
}

// The colour itself when it reads on bg at the ratio given, else the least
// step of it toward white or black (whichever bg leaves more room for) that
// does, so a theme's hue survives wherever it can.
function readable(fg, bg, ratio) {
  if (contrast(fg, bg) >= ratio) return fg
  var white = { r: 1, g: 1, b: 1 }, black = { r: 0, g: 0, b: 0 }
  var to = contrast(white, bg) >= contrast(black, bg) ? white : black
  var lo = 0, hi = 1
  for (var i = 0; i < 16; i++) {
    var t = (lo + hi) / 2
    if (contrast(mix(fg, to, t), bg) >= ratio) hi = t
    else lo = t
  }
  return mix(fg, to, hi)
}

// "#rrggbb" or "rgb(r,g,b)" (0..255) to a colour, and back to "#rrggbb".
function parseCss(s) {
  s = String(s || "")
  var m = s.match(/^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i)
  if (m) return { r: parseInt(m[1], 16) / 255, g: parseInt(m[2], 16) / 255, b: parseInt(m[3], 16) / 255 }
  m = s.match(/^rgb\((\d+),\s*(\d+),\s*(\d+)\)$/)
  return m ? { r: m[1] / 255, g: m[2] / 255, b: m[3] / 255 } : null
}
function toCss(c) {
  return "#" + [c.r, c.g, c.b].map(function(v) {
    var h = Math.round(Math.max(0, Math.min(1, v)) * 255).toString(16)
    return h.length < 2 ? "0" + h : h
  }).join("")
}

// The art palette (folderArt, kindArt) fitted to the surface it lies on:
// the paper (lighter, dark) stands off it at 2:1, so a folder or a card
// keeps its shape, and the accent and kind colours drawn on the paper read
// there at 3:1.
function fitPalette(pal, surface) {
  function fit(css, bg, ratio) {
    var c = parseCss(css)
    return c ? toCss(readable(c, bg, ratio)) : css
  }
  var out = Object.assign({}, pal)
  out.lighter = fit(pal.lighter, surface, 2)
  out.dark = fit(pal.dark, surface, 2)
  var paper = parseCss(out.lighter) || surface
  out.accent = fit(pal.accent, paper, 3)
  out.muted = fit(pal.muted, paper, 3)
  out.colors = {}
  for (var k in pal.colors || {}) out.colors[k] = fit(pal.colors[k], paper, 3)
  return out
}

// Solid dock icons (folders, drives, tailnet machines) fill their shape in
// the accent directly over the dock's backdrop, with their glyph cut out in
// the background colour: fit the fill against the dock and the glyph against
// the fill, so a bright wallpaper does not flip a solid folder dark-on-dark.
function fitSolidPalette(pal, surface) {
  function fit(css, bg, ratio) {
    var c = parseCss(css)
    return c ? toCss(readable(c, bg, ratio)) : css
  }
  var out = Object.assign({}, pal)
  out.accent = fit(pal.accent, surface, 3)
  var fill = parseCss(out.accent) || surface
  out.background = fit(pal.background, fill, 3)
  return out
}

// Hyprland's ignore_alpha threshold for the dock's blur rule: high enough to
// keep anti-aliased rounded-corner pixels from catching blur fringe, yet
// always well below the dock fill's own alpha so the card itself blurs.
function blurIgnoreAlpha(fillAlpha) {
  var a = typeof fillAlpha === "number" && isFinite(fillAlpha) ? fillAlpha : 0
  return Math.round(Math.max(0.05, Math.min(0.45, a * 0.5)) * 100) / 100
}

// ---- tailnet ----------------------------------------------------------------

// "auto" folds the group once it holds more than TAILNET_FOLD_OVER machines.
var TAILNET_FOLDS = ["auto", "open", "folded"]
var TAILNET_FOLD_OVER = 3

function tailnetFolded(mode, count) {
  return mode === "folded" || (mode === "auto" && count > TAILNET_FOLD_OVER)
}

// The online machines of `tailscale status --json`, by name, and whether
// Taildrop is on for this tailnet; nothing when Tailscale is not running.
function parseTailnet(raw) {
  var none = { devices: [], fileSharing: false }
  var s
  try { s = JSON.parse(raw || "") } catch (e) { return none }
  if (!s || s.BackendState !== "Running") return none
  var self = s.Self || {}
  var cap = "https://tailscale.com/cap/file-sharing"
  var fileSharing = !!(self.CapMap && self.CapMap[cap] !== undefined) || (self.Capabilities || []).indexOf(cap) >= 0
  var devices = []
  for (var id in s.Peer || {}) {
    var p = s.Peer[id] || {}
    var dns = String(p.DNSName || "").replace(/\.$/, "")
    if (!p.Online || /\.mullvad\.ts\.net$/i.test(dns)) continue
    var ips = p.TailscaleIPs || []
    var host = String(p.HostName || "")
    // Tailscale grades each peer for Taildrop; older daemons say nothing, then same owner.
    var target = typeof p.TaildropTarget === "number" && p.TaildropTarget !== 0 ? p.TaildropTarget === 1
      : String(p.UserID || "") !== "" && String(p.UserID) === String(self.UserID || "")
    devices.push({
      id: id,
      name: host && host.toLowerCase() !== "localhost" ? host : dns.split(".")[0] || host,
      dns: dns,
      ipv4: ips.filter(function(ip) { return /^100\./.test(ip) })[0] || "",
      ipv6: ips.filter(function(ip) { return /^fd7a:115c:a1e0:/i.test(ip) })[0] || "",
      os: String(p.OS || "").toLowerCase(),
      canSend: fileSharing && target
    })
  }
  devices.sort(function(a, b) { return a.name.toLowerCase().localeCompare(b.name.toLowerCase()) })
  return { devices: devices, fileSharing: fileSharing }
}

// A machine's OS as a Nerd Font glyph, as Omarchy's Tailscale panel shows it.
function osGlyph(os) {
  if (os === "linux") return "󰌽"
  if (os === "macos" || os === "ios") return "󰀵"
  if (os === "windows") return "󰍲"
  if (os === "android") return "󰀲"
  return "󰟀"
}

// A drive on 128×92, as a folder on the dock is drawn: a USB stick in the
// accent, its plug paler, the USB mark cut into it in the background colour.
function driveArt(pal) {
  var r = pal.radius
  return svgArt(svgEl("rect", { x: 0.5, y: 14.5, width: 103, height: 63, rx: r, fill: pal.accent })
    + svgEl("rect", { x: 103.5, y: 28.5, width: 24, height: 35, rx: Math.min(r, 3), fill: pal.accent, "fill-opacity": ".6" })
    + svgGlyph("usb", 52, 46, 44, pal.background, 3))
}

// The mounted filesystems of hot-plugged disks (USB sticks and drives, SD
// cards), from `lsblk -J -l -p -o PATH,PKNAME,TYPE,LABEL,MOUNTPOINT,HOTPLUG`:
// { dev, disk, path, name }, disk the whole disk an eject powers off.
function parseDrives(raw) {
  var list
  try { list = JSON.parse(raw).blockdevices } catch (e) { return [] }
  if (!Array.isArray(list)) return []
  var byPath = {}
  list.forEach(function(b) { if (b && b.path) byPath[b.path] = b })
  function top(b) {
    for (var n = 0; b.pkname && byPath[b.pkname] && n < 8; n++) b = byPath[b.pkname]
    return b
  }
  return list.filter(function(b) {
    return b && typeof b.mountpoint === "string" && b.mountpoint.charAt(0) === "/" && top(b).hotplug === true
  }).map(function(b) {
    return { dev: b.path, disk: top(b).path, path: b.mountpoint, name: b.label || b.mountpoint.split("/").pop() || b.path }
  })
}

// A tailnet machine on 128×92, as a folder on the dock is drawn: a screen
// card in the accent on a stand, the machine's OS glyph cut into it in the
// background colour. pal as for folderArt, plus glyphFont (a Nerd Font).
function deviceArt(glyph, pal) {
  var r = pal.radius
  return svgArt(svgEl("rect", { x: 6.5, y: 0.5, width: 115, height: 70, rx: r, fill: pal.accent })
    + svgEl("rect", { x: 56, y: 70.5, width: 16, height: 13, fill: pal.accent, "fill-opacity": ".6" })
    + svgEl("rect", { x: 36.5, y: 83.5, width: 55, height: 8, rx: Math.min(r, 4), fill: pal.accent })
    + "<text x=\"64\" y=\"55\" text-anchor=\"middle\" font-family=\"" + pal.glyphFont
    + "\" font-size=\"56\" fill=\"" + pal.background + "\">" + glyph + "</text>")
}

if (typeof module !== "undefined") module.exports = {
  driveArt: driveArt, parseDrives: parseDrives, DRIVE_ICON: DRIVE_ICON,
  deviceArt: deviceArt, TAILNET_FOLDS: TAILNET_FOLDS, tailnetFolded: tailnetFolded, parseTailnet: parseTailnet, osGlyph: osGlyph,
  contrast: contrast, over: over, readable: readable, parseCss: parseCss, fitPalette: fitPalette, fitSolidPalette: fitSolidPalette, blurIgnoreAlpha: blurIgnoreAlpha,
  omarchyDockModes: omarchyDockModes, omarchyDockMode: omarchyDockMode,
  SHELF: SHELF, normalizeConfig: normalizeConfig, motionDuration: motionDuration, parseLayouts: parseLayouts, layoutMark: layoutMark, layoutColor: layoutColor, pinTarget: pinTarget, placePin: placePin,
  workspacePath: workspacePath, rotateSlots: rotateSlots, workspaceGap: workspaceGap,
  spaceIds: spaceIds, buildSections: buildSections, shelfItems: shelfItems, nextWindow: nextWindow,
  monitorArea: monitorArea, coversBottom: coversBottom,
  parseListing: parseListing, parseAppMimes: parseAppMimes, acceptsAll: acceptsAll,
  splitExec: splitExec, execWithFiles: execWithFiles, droppedPaths: droppedPaths, sortEntries: sortEntries, folderView: folderView, listCommand: listCommand, SHOWN_MAX: SHOWN_MAX, iconNames: iconNames, fileKind: fileKind, kindColorName: kindColorName, parseThemeColors: parseThemeColors, kindArt: kindArt, folderArt: folderArt, placeGlyph: placeGlyph, thumbKind: thumbKind, previewLayout: previewLayout, agentWindows: agentWindows,
  agentStateOf: agentStateOf, parseAgentReport: parseAgentReport, agentOfProcs: agentOfProcs, herdrState: herdrState,
  parseAgentScan: parseAgentScan, t3ThreadState: t3ThreadState, agentInfo: agentInfo, agentSummary: agentSummary,
  itemsAgentState: itemsAgentState, itemsUrgent: itemsUrgent, agentSpinnerSvg: agentSpinnerSvg,
  corner: corner, dockRadius: dockRadius, innerRadius: innerRadius
}
