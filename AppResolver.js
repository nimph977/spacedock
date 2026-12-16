.pragma library

// A Chromium app window encodes the host and path as chrome-<host>__<path>.
// Compare the whole host, never a substring of the URL or the browser's name.
function webHost(id) {
  if (!id || id.length < 10) return ""
  if ((id.charCodeAt(0) | 32) !== 99) return ""
  if (id.slice(0, 7).toLowerCase() !== "chrome-") return ""
  var sep = id.indexOf("__", 7)
  if (sep <= 7 || id.charCodeAt(sep + 2) === 95) return ""
  var start = 7
  for (var i = 7; i <= sep; i++) {
    var ch = i < sep ? id.charCodeAt(i) : 46
    if (ch === 46) {
      var len = i - start
      if (len < 1 || len > 63 || id.charCodeAt(start) === 45 || id.charCodeAt(i - 1) === 45) return ""
      start = i + 1
    } else if (!((ch >= 97 && ch <= 122) || (ch >= 65 && ch <= 90) || (ch >= 48 && ch <= 57) || ch === 45)) {
      return ""
    }
  }
  return id.slice(7, sep).toLowerCase()
}

function steamGame(id) {
  if (!id || id.length < 11) return ""
  if ((id.charCodeAt(0) | 32) !== 115) return ""
  var p = id.slice(0, 10).toLowerCase()
  var start = p === "steam_app_" ? 10 : (p === "steam_icon" && id.charCodeAt(10) === 95 ? 11 : -1)
  if (start < 0) return ""
  var end = id.length
  if (end > start + 8 && id.slice(end - 8).toLowerCase() === ".desktop") end -= 8
  if (end <= start) return ""
  for (var i = start; i < end; i++) {
    var ch = id.charCodeAt(i)
    if (ch < 48 || ch > 57) return ""
  }
  return id.slice(start, end)
}

function steamClient(id) {
  if (!id) return false
  var len = id.length
  if (len !== 5 && len !== 13 && len !== 23 && len !== 31) return false
  var c0 = id.charCodeAt(0) | 32
  if (c0 !== 115 && c0 !== 99) return false
  var low = id.toLowerCase()
  return low === "steam" || low === "steam.desktop"
    || low === "com.valvesoftware.steam" || low === "com.valvesoftware.steam.desktop"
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
  if (!key) return false
  map[key] = key in map && map[key] !== id ? "" : id
  return true
}

function indexEntries(entries) {
  var flags = Object.create(null)
  var terminals = Object.create(null)
  var hosts = Object.create(null)
  var games = Object.create(null)
  var hasFlags = false, hasTerminals = false, hasHosts = false, hasGames = false
  for (var i = 0; i < entries.length; i++) {
    var entry = entries[i]
    if (!entry || !entry.id || steamClient(entry.id)) continue
    var command = entry.command || []
    var game = shortcutGame(entry, command)
    if (game) {
      hasGames = claim(games, game, entry.id) || hasGames
      continue
    }
    hasHosts = claim(hosts, webHost(entry.startupClass), entry.id) || hasHosts
    // Both Quickshell and the metadata reader supply individual arguments.
    for (var j = 1; j < command.length; j++) {
      var word = command[j]
      if (word.indexOf("--app-id=") === 0) hasFlags = claim(flags, word.slice(9), entry.id) || hasFlags
      else if (word === "--app-id") hasFlags = claim(flags, command[j + 1], entry.id) || hasFlags
    }
    if (entry.runInTerminal && command[0]) {
      var program = command[0].split("/").pop()
      if (program) hasTerminals = claim(terminals, "org.omarchy." + program, entry.id) || hasTerminals
    }
  }
  return {
    games: games, flags: flags, terminals: terminals, hosts: hosts,
    hasGames: hasGames, hasFlags: hasFlags, hasTerminals: hasTerminals, hasHosts: hasHosts,
    any: hasGames || hasFlags || hasTerminals || hasHosts
  }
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
  var hasEdits = ids.length > 0
  var hasClasses = false
  var changed = []
  function wmClass(entry) { return String(entry.startupClass || "").toLowerCase() }
  if (hasEdits) {
    for (var i = 0; i < ids.length; i++) {
      var e = edits[ids[i]]
      if (e && !e.noDisplay) {
        changed.push(e)
        hasClasses = claim(classes, wmClass(e), e.id) || hasClasses
      }
    }
  }

  function resolve(id) {
    var entry = desktop.heuristicLookup(id)
    // An in-place edit may leave an old class in Quickshell's lookup table.
    if (hasEdits) {
      if (id in edits) entry = edits[id]
      else if (entry && entry.id in edits) {
        var old = entry
        entry = edits[entry.id]
        if (entry) {
          var low = id.toLowerCase()
          if (entry.id.toLowerCase() !== low && wmClass(entry) !== low
              && (wmClass(old) !== wmClass(entry) || old.name !== entry.name
                || JSON.stringify(old.command) !== JSON.stringify(entry.command))) entry = null
        }
      }
      if (!entry && hasClasses) {
        var cid = classes[id.toLowerCase()]
        if (cid) entry = edits[cid]
      }
    }
    if (!entry && fallback && !fallback.any) return ""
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
      if (hasEdits)
        entries = entries.filter(function(item) { return item && !(item.id in edits) }).concat(changed)
      fallback = indexEntries(entries)
    }
    if (!fallback.any) return ""
    if (game) return fallback.hasGames ? fallback.games[game] : ""
    if (fallback.hasFlags && id in fallback.flags) return fallback.flags[id]
    if (fallback.hasTerminals) {
      var term = fallback.terminals[id]
      if (term) return term
    }
    return fallback.hasHosts ? fallback.hosts[webHost(id)] : ""
  }

  return function(appId) {
    var id = typeof appId === "string" ? appId : String(appId || "")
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
