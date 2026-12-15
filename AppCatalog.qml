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
  property int revision: 0
  property var edits: Object.create(null)
  property var pending: Object.create(null)
  signal entriesUpdated()
  Connections {
    target: DesktopEntries
    function onApplicationsChanged() { catalog.revision++ }
  }
  readonly property var windowKey: {
    var revision = catalog.revision
    return AppResolver.create(DesktopEntries, catalog.edits)
  }
  function entry(key) {
    var revision = catalog.revision
    return key in edits ? edits[key] : DesktopEntries.byId(key)
  }

  function changed(path) {
    if (!path.endsWith(".desktop")) return
    var slash = path.lastIndexOf("/")
    if (directories.indexOf(path.slice(0, slash)) < 0) return
    var id = path.slice(slash + 1, -8)
    if (!id) return
    pending[id] = true
    if (!flush.running) {
      revision++
      flush.start()
    }
  }

  Timer {
    id: flush
    interval: 80
    onTriggered: if (!reader.running) reader.running = true
  }
  Process {
    id: reader
    command: ["/usr/bin/timeout", "6", "/usr/bin/python3", "-I",
      decodeURIComponent(Qt.resolvedUrl("scripts/desktop-entries.py").toString().replace(/^file:\/\//, ""))]
    stdinEnabled: true
    onStarted: {
      var ids = Object.keys(catalog.pending).slice(0, 128)
      for (const id of ids) delete catalog.pending[id]
      write(JSON.stringify(ids) + "\n")
    }
    stdout: StdioCollector { id: reply; waitForEnd: true }
    onExited: function(code, status) {
      if (code === 0 && status === 0) {
        const next = Object.assign(Object.create(null), catalog.edits)
        const rows = JSON.parse(reply.text)
        for (const id in rows) {
          if (id in catalog.pending) continue
          if (!rows[id] && !DesktopEntries.byId(id)) delete next[id]
          else {
            if (rows[id]) rows[id].revision = catalog.revision + 1
            next[id] = rows[id]
          }
        }
        catalog.edits = next
        catalog.revision++
      }
      if (Object.keys(catalog.pending).length) flush.start()
      else if (code === 0 && status === 0) catalog.entriesUpdated()
    }
  }
}
