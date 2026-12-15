.pragma library

// A Chromium app window encodes the host and path as chrome-<host>__<path>.
// Compare the whole host, never a substring of the URL or the browser's name.
function webHost(id) {
  // Three underscores can denote an encoded scheme (chrome-https___...).
  var match = /^chrome-([a-z0-9.-]+)__(?!_)/i.exec(id)
  if (match && !match[1].split(".").every(function(label) {
    return /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/i.test(label)
  })) return ""
  return match ? match[1].toLowerCase() : ""
}

function steamGame(id) {
  var match = /^steam_(?:app|icon)_([0-9]+)(?:\.desktop)?$/i.exec(id)
  return match ? match[1] : ""
}

function steamClient(id) {
  return /^(?:steam|com\.valvesoftware\.steam)(?:\.desktop)?$/i.test(id)
}

function shortcutGame(entry, command) {
  var flatpakSteam = /(?:^|\/)flatpak$/.test(command[0]) && command[1] === "run"
    && command[2] === "com.valvesoftware.Steam"
  for (var i = 1; i < command.length; i++) {
    var uri = /^steam:\/\/(?:rungameid|run)\/([0-9]+)(?:\/|$)/i.exec(command[i])
    if (uri) return uri[1]
    if (command[i] === "-applaunch" && /^[0-9]+$/.test(command[i + 1])
        && (/(?:^|\/)steam$/i.test(command[0]) || (flatpakSteam && i === 3))) return command[i + 1]
  }
  var icon = String(entry.icon || "").split("/").pop().replace(/\.(png|svg|ico)$/i, "")
  return steamGame(entry.id) || steamGame(entry.startupClass) || steamGame(icon)
}

// Keep only unambiguous claims. A second launcher for the same host, TUI
// or game makes the window keep its own id, regardless of iteration order.
function claim(map, key, id) {
  if (key) map[key] = key in map && map[key] !== id ? "" : id
}

function indexEntries(entries) {
  var flags = Object.create(null)
  var terminals = Object.create(null)
  var hosts = Object.create(null)
  var games = Object.create(null)
  for (var i = 0; i < entries.length; i++) {
    var entry = entries[i]
    if (!entry || !entry.id || steamClient(entry.id)) continue
    var command = entry.command || []
    var game = shortcutGame(entry, command)
    if (game) {
      claim(games, game, entry.id)
      continue
    }
    claim(hosts, webHost(entry.startupClass), entry.id)
    // Both Quickshell and the metadata reader supply individual arguments.
    for (var j = 1; j < command.length; j++) {
      var word = command[j]
      if (word.indexOf("--app-id=") === 0) claim(flags, word.slice("--app-id=".length), entry.id)
      else if (word === "--app-id") claim(flags, command[j + 1], entry.id)
    }
    if (entry.runInTerminal && command[0]) {
      var program = command[0].split("/").pop()
      if (program) claim(terminals, "org.omarchy." + program, entry.id)
    }
  }
  return { games: games, flags: flags, terminals: terminals, hosts: hosts }
}

// One resolver per DesktopEntries revision. Cache both hits and misses by
// app id and build the fallback index only on the first unresolved window.
// Retain desktop ids only, as the underlying QObjects may be replaced.
function create(desktop, edits) {
  var keys = Object.create(null)
  var fallback = null
  var classes = Object.create(null)
  edits = edits || Object.create(null)
  var ids = Object.keys(edits)
  var changed = ids.map(function(id) { return edits[id] }).filter(function(entry) {
    return entry && !entry.noDisplay
  })
  for (var i = 0; i < changed.length; i++)
    claim(classes, changed[i].startupClass, changed[i].id)

  function resolve(id) {
    var entry = desktop.heuristicLookup(id)
    // An in-place edit may leave an old class in Quickshell's lookup table.
    if (id in edits) entry = edits[id]
    else if (entry && entry.id in edits) {
      var old = entry
      entry = edits[entry.id]
      if (entry && entry.id.toLowerCase() !== id.toLowerCase() && entry.startupClass !== id
          && (old.startupClass !== entry.startupClass || old.name !== entry.name
            || JSON.stringify(old.command) !== JSON.stringify(entry.command))) entry = null
    }
    if (!entry && classes[id]) entry = edits[classes[id]]
    // Respect Quickshell's match unless it mixes the client and a game
    // or contradicts a specific Steam game number.
    if (steamClient(id)) return entry && !shortcutGame(entry, entry.command || []) ? entry.id : id
    var game = steamGame(id)
    if (entry && !game) return entry.id
    if (entry && !steamClient(entry.id)) {
      var claimed = shortcutGame(entry, entry.command || [])
      if (!claimed || claimed === game) return entry.id
    }
    if (!fallback) {
      var entries = desktop.applications.values
      if (ids.length)
        entries = entries.filter(function(e) { return e && !(e.id in edits) }).concat(changed)
      fallback = indexEntries(entries)
    }
    if (game) return fallback.games[game]
    if (id in fallback.flags) return fallback.flags[id]
    return fallback.terminals[id] || fallback.hosts[webHost(id)]
  }

  return function(appId) {
    var id = String(appId || "")
    if (!(id in keys)) keys[id] = resolve(id) || id
    return keys[id]
  }
}

if (typeof module !== "undefined") module.exports = { create: create }
