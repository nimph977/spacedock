import QtQuick
import Quickshell
import Quickshell.Io
import "AppResolver.js" as AppResolver

// Quickshell sees directory changes, but a write to an existing .desktop
// file need not change its directory. Re-read only the affected desktop ids
// through GIO, so an override in a higher-priority XDG directory still wins.
Item {
  id: catalog

  readonly property var directories: {
    var data = Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share"
    var dirs = (Quickshell.env("XDG_DATA_DIRS") || "/usr/local/share:/usr/share").split(":")
    return [data].concat(dirs).filter(function(dir) { return dir.startsWith("/") })
      .map(function(dir) { return dir.replace(/\/+$/, "") + "/applications" })
  }
  // inotify follows the old inode after a rename. Keep the parent watched
  // even when an applications directory temporarily does not exist.
  readonly property var watchDirectories: directories.concat(directories.map(function(dir) {
    return dir.slice(0, dir.lastIndexOf("/")) || "/"
  }))
  property int revision: 0
  property var edits: Object.create(null)
  property var pending: Object.create(null)
  property var reading: []
  property var missing: Object.create(null)
  property var replaced: Object.create(null)
  signal entriesUpdated()
  signal watchInvalidated()
  Connections {
    target: DesktopEntries
    function onApplicationsChanged() {
      catalog.revision++
      catalog.recheck()
    }
  }
  readonly property var windowKey: {
    var revision = catalog.revision
    return AppResolver.create(DesktopEntries, catalog.edits)
  }
  function entry(key) {
    var revision = catalog.revision
    return key in edits ? edits[key] : DesktopEntries.byId(key)
  }
  function entryRevision(key) {
    var app = entry(key)
    return app ? app.revision || 0 : -1
  }

  function queue(id) {
    if (!id) return
    pending[id] = true
    if (!flush.running) flush.start()
  }

  // A previously missing executable may now exist. Revisit negative
  // results too, including a read that began before the catalog changed.
  function recheck() {
    Object.keys(edits).forEach(queue)
    reading.forEach(queue)
  }

  // Installing a program need not touch an applications directory. Back
  // off while it is missing, and stop entirely for removed or hidden files.
  Timer {
    id: retry
    interval: 2000
    repeat: true
    onTriggered: {
      interval = Math.min(30000, interval * 2)
      for (const id in catalog.missing)
        if (!catalog.reading.includes(id)) catalog.queue(id)
    }
  }

  function checkedEntry(id, row) {
    // Keep an existing login-shell command across argument or icon edits.
    // A different program still has to become available first.
    if (row?.terminal) {
      const original = DesktopEntries.byId(id)
      if (original?.runInTerminal && original.command[0] === row.terminal.command[0]) row = row.terminal
    }
    if (!row?.missing) {
      delete missing[id]
      return row
    }
    if (!missing[id]) {
      missing[id] = true
      retry.interval = 2000
      retry.start()
    }
    return null
  }

  function changed(path) {
    var dir = path.replace(/\/+$/, "")
    if (directories.indexOf(dir) >= 0) {
      replaced[dir] = true
      watchInvalidated()
      return
    }
    if (!path.endsWith(".desktop")) return
    var slash = path.lastIndexOf("/")
    if (directories.indexOf(path.slice(0, slash)) < 0) return
    queue(path.slice(slash + 1, -8))
  }

  // Files may have arrived between the directory swap and reattaching
  // the watch. Reconcile only the replaced directories and prior edits.
  function watchReady() {
    var dirs = Object.keys(replaced)
    if (!dirs.length) return
    replaced = Object.create(null)
    recheck()
    listing.submit(["timeout", "6", "bash", "-c",
      "shopt -s nullglob dotglob; for dir; do "
      + "for file in \"$dir\"/*.desktop; do printf '%s\\0' \"$file\"; done; done",
      "bash"].concat(dirs), "applications")
  }
  LatestProcess {
    id: listing
    stdout: SplitParser {
      splitMarker: "\u0000"
      onRead: function(path) { catalog.changed(path) }
    }
  }

  Timer {
    id: flush
    interval: 80
    onTriggered: if (!reader.running) reader.running = true
  }
  Process {
    id: reader
    command: ["/usr/bin/timeout", "6", "/usr/bin/python3", "-BI",
      decodeURIComponent(Qt.resolvedUrl("scripts/desktop-entries.py").toString().replace(/^file:\/\//, ""))]
    stdinEnabled: true
    onStarted: {
      catalog.reading = Object.keys(catalog.pending).slice(0, 128)
      for (const id of catalog.reading) delete catalog.pending[id]
      write(JSON.stringify(catalog.reading) + "\n")
    }
    stdout: StdioCollector { id: reply; waitForEnd: true }
    property bool updated: false
    onExited: function(code, status) {
      catalog.reading = []
      if (code === 0 && status === 0) {
        const next = Object.assign(Object.create(null), catalog.edits)
        const rows = JSON.parse(reply.text)
        let changed = false
        for (const id in rows) {
          if (id in catalog.pending) continue
          const row = catalog.checkedEntry(id, rows[id])
          if (!row && !catalog.missing[id] && !DesktopEntries.byId(id)) {
            if (!(id in next)) continue
            delete next[id]
          } else {
            // A recheck of another app must not invalidate an accepted drop.
            if (row === next[id] || (row && next[id] && row.stamp === next[id].stamp)) continue
            if (row) row.revision = catalog.revision + 1
            next[id] = row
          }
          changed = true
        }
        if (!Object.keys(catalog.missing).length) retry.stop()
        if (changed) {
          catalog.edits = next
          catalog.revision++
          updated = true
        }
      }
      if (Object.keys(catalog.pending).length) flush.start()
      else if (updated) {
        updated = false
        catalog.entriesUpdated()
      }
    }
  }
}
