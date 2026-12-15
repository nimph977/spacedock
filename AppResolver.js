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

// Skip only known run options. An option value or an argument of some
// other package must never be mistaken for the Steam package itself.
function flatpakSteamArgs(command) {
  if (!/(?:^|\/)flatpak$/.test(command[0]) || command[1] !== "run") return -1
  var i = 2
  while (i < command.length) {
    var option = command[i]
    if (/^--(?:branch|arch|command)$/.test(option)) {
      if (!command[i + 1] || command[i + 1].startsWith("-")) return -1
      i += 2
    } else if (/^--(?:branch|arch|command)=.+$/.test(option) || option === "--file-forwarding") i++
    else break
  }
  return command[i] === "com.valvesoftware.Steam" ? i + 1 : -1
}

function shortcutGame(entry, command) {
  var flatpakArgs = flatpakSteamArgs(command)
  for (var i = 1; i < command.length; i++) {
    var uri = /^steam:\/\/(?:rungameid|run)\/([0-9]+)(?:\/|$)/i.exec(command[i])
    if (uri) return uri[1]
    if (command[i] === "-applaunch" && /^[0-9]+$/.test(command[i + 1])
        && (/(?:^|\/)steam$/i.test(command[0]) || i === flatpakArgs)) return command[i + 1]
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
  var keys = new Map()
  var fallback = null
  var classes = Object.create(null)
  edits = edits || Object.create(null)
  var ids = Object.keys(edits)
  var changed = ids.map(function(id) { return edits[id] }).filter(function(entry) {
    return entry && !entry.noDisplay
  })
  function wmClass(entry) { return String(entry.startupClass || "").toLowerCase() }
  for (var i = 0; i < changed.length; i++)
    claim(classes, wmClass(changed[i]), changed[i].id)

  function resolve(id) {
    var entry = desktop.heuristicLookup(id)
    // An in-place edit may leave an old class in Quickshell's lookup table.
    if (id in edits) entry = edits[id]
    else if (entry && entry.id in edits) {
      var old = entry
      entry = edits[entry.id]
      if (entry && entry.id.toLowerCase() !== id.toLowerCase() && wmClass(entry) !== id.toLowerCase()
          && (wmClass(old) !== wmClass(entry) || old.name !== entry.name
            || JSON.stringify(old.command) !== JSON.stringify(entry.command))) entry = null
    }
    if (!entry && classes[id.toLowerCase()]) entry = edits[classes[id.toLowerCase()]]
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
    // Terminal classes and web paths can be unique to a single window.
    var cached = keys.get(id)
    if (cached !== undefined) return cached
    if (keys.size >= 256) keys.clear()
    var key = resolve(id) || id
    keys.set(id, key)
    return key
  }
}

if (typeof module !== "undefined") module.exports = { create: create }
