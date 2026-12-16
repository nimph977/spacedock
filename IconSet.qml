import QtQuick
import Quickshell
import Quickshell.Io
import "Model.js" as Model

// The dock's own app icon set (Settings > Icons). Names the chosen set draws
// (or, for "original", the packaged icons the desktop set covers) come from
// scripts/icon-set.sh; everything else from the shell's app library. An empty
// set follows whatever `omarchy icons set` put on the desktop.
QtObject {
  id: lib

  property var appLibrary: null
  property string iconSet: ""
  // Set names for the settings page, "original" included.
  property var sets: []
  property var overrides: Object.create(null)
  property var roles: ({})
  // Redraws reuse the same paths; separate query strings keep desktop icon
  // reloads from racing an in-flight redraw of the dock's own cache.
  property int desktopRevision: 0
  property int overrideRevision: 0

  readonly property string script: decodeURIComponent(Qt.resolvedUrl("scripts/icon-set.sh").toString().replace(/^file:\/\//, ""))
  // Where Omarchy links the icons it redraws in place on a theme switch.
  readonly property string userIcons: "file://" + (Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share") + "/icons/"

  function iconSource(icon) {
    var file = lib.overrides[String(icon || "")]
    if (file) return Model.fileUrl(file) + "?set=" + lib.overrideRevision
    var src = lib.appLibrary ? String(lib.appLibrary.iconSource(icon) || "") : String(Quickshell.iconPath(icon, true) || "")
    return src.indexOf(lib.userIcons) === 0 && src.indexOf("?") < 0 ? src + "?set=" + lib.desktopRevision : src
  }

  // The first of an app's names (Model.iconNames) the set in use draws in
  // the theme's colours, else its own icon. "original" never swaps names.
  function appIconSource(names) {
    if (lib.iconSet !== "original")
      for (var i = 0; i < names.length; i++) if (lib.draws(names[i])) return lib.iconSource(names[i])
    return lib.iconSource(names[0])
  }
  function draws(name) {
    // The overrides hold the chosen set, or the dock's own glyphs alone.
    if (String(lib.overrides[name] || "").indexOf("/spacedock/icons/") >= 0) return true
    return !lib.iconSet && !!lib.desktopDrawn[name]
  }
  // The set's drawing of a glyph the dock also draws itself, else "".
  function glyphSource(name) {
    return lib.draws(name) ? lib.iconSource(name) : ""
  }

  // { name: true } of what the desktop's set draws.
  property var desktopDrawn: Object.create(null)
  property Process drawnProc: Process {
    command: ["bash", lib.script, "drawn"]
    stdout: StdioCollector {
      id: drawnOut
      onStreamFinished: {
        var next = Object.create(null)
        String(drawnOut.text || "").split("\n").forEach(function(n) { if (n) next[n] = true })
        lib.desktopDrawn = next
      }
    }
  }

  // The set the running draw is for, and whether another is due after it.
  property string drawing: ""
  property bool drawAgain: false
  property var drawn: Object.create(null)
  property var drawnRoles: ({})

  function redraw() {
    if (drawProc.running) { lib.drawAgain = true; return }
    lib.drawing = lib.iconSet
    drawProc.running = true
  }

  property bool ready: false
  onIconSetChanged: if (ready) redraw()
  Component.onCompleted: {
    ready = true
    redraw()
  }

  function refreshSets() {
    if (!listProc.running) listProc.running = true
  }

  property Process drawProc: Process {
    // With no set of its own the dock reads desktop drawn names and renders
    // its own glyphs in one pass.
    command: ["timeout", "20", "bash", lib.script, lib.drawing || "follow"]
    onStarted: lib.drawn = Object.create(null)
    stdout: StdioCollector {
      id: drawOut
      onStreamFinished: {
        var next = Object.create(null)
        var palette = {}
        var desktop = lib.drawing === "" ? Object.create(null) : null
        String(drawOut.text || "").split("\n").forEach(function(line) {
          var tab = line.indexOf("\t")
          if (tab > 0) next[line.slice(0, tab)] = line.slice(tab + 1)
          else if (tab === 0) {
            var role = /^\t(icon_[a-z_]+)\t(#[0-9a-f]{6})$/i.exec(line)
            if (role) palette[role[1]] = role[2]
          }
          else if (desktop && line) desktop[line] = true
        })
        if (desktop) lib.desktopDrawn = desktop
        lib.drawnRoles = palette
        lib.drawn = next
      }
    }
    onExited: function(code) {
      if (lib.drawAgain) { lib.drawAgain = false; lib.redraw(); return }
      if (code !== 0 || lib.drawing !== lib.iconSet) return
      lib.overrideRevision++
      lib.roles = lib.drawnRoles
      lib.overrides = lib.drawn
    }
  }

  property Process listProc: Process {
    command: ["bash", lib.script, "list"]
    stdout: StdioCollector {
      id: listOut
      onStreamFinished: lib.sets = String(listOut.text || "").split("\n").filter(function(s) { return s.length > 0 })
    }
  }

  function notifyRevision() {
    refresh.restart()
    settle.restart()
  }

  property bool watchRevisionFile: true

  // Omarchy rewrites this after a theme or desktop-set switch. Redraw our own
  // cache and reload in-place desktop icons right away; bump desktopRevision
  // again once the app library has finished rescanning added or removed links.
  // Only watches when the parent's unified state watcher is not active.
  property FileView revisionFile: FileView {
    path: lib.watchRevisionFile ? Quickshell.env("HOME") + "/.local/state/omarchy/current/icons.revision" : ""
    watchChanges: lib.watchRevisionFile
    printErrors: false
    onFileChanged: { reload(); lib.notifyRevision() }
  }
  property Timer refresh: Timer {
    interval: 25
    onTriggered: {
      lib.desktopRevision++
      lib.redraw()
    }
  }
  property Timer settle: Timer {
    interval: 1500
    onTriggered: {
      lib.desktopRevision++
      if (!lib.iconSet && !drawnProc.running) drawnProc.running = true
    }
  }
}
