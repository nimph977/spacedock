import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import "Model.js" as Model

// Entry point: the dock's state and what its clicks and drags do. The dock
// is split into the workspaces: each section holds the apps pinned to that
// workspace and those running there. The shelf holds apps that open on
// whatever workspace is in front.
Item {
  id: root

  property var shell: null
  property string omarchyPath: ""
  property var manifest: null

  // The shell's app library when it hands one over, else Omarchy's own
  // loaded by the grid host.
  readonly property var appLibrary: shell && shell.appLibrary ? shell.appLibrary : appGrid.library
  readonly property string version: manifest && manifest.version ? manifest.version : ""

  readonly property string configPath: Quickshell.env("HOME") + "/.config/omarchy/spacedock.json"
  property var config: Model.normalizeConfig({})
  // A drag shows its result at once; the file catches up.
  property var pins: config.pins

  readonly property int activeWs: {
    var m = Hyprland.focusedMonitor
    return m && m.activeWorkspace ? m.activeWorkspace.id : -1
  }

  // Every mapped app window on a normal workspace, keyed by desktop id.
  readonly property var windows: {
    var appsRevision = DesktopEntries.applications.values.length
    var out = []
    var list = Hyprland.toplevels.values
    for (var i = 0; i < list.length; i++) {
      var t = list[i]
      var w = t.wayland
      if (!w || !w.appId || w.parent || !t.workspace || t.workspace.id < 1) continue
      var entry = DesktopEntries.heuristicLookup(w.appId)
      var ipc = t.lastIpcObject || {}
      var address = String(t.address || "")
      if (address && address.indexOf("0x") !== 0) address = "0x" + address
      out.push({
        // shortcut: terminal apps (org.omarchy.nvim) show as their own app id; claim them via Omarchy's TUI entries when that matters.
        key: entry ? entry.id : w.appId,
        ws: t.workspace.id,
        address: address,
        focused: !!w.activated,
        pid: ipc.pid || 0,
        at: ipc.at || null,
        size: ipc.size || null,
        focusHistory: typeof ipc.focusHistoryID === "number" ? ipc.focusHistoryID : -1,
        toplevel: w
      })
    }
    return out
  }

  // A pinned app that is not installed has nothing to launch: it is left out
  // until it is, and stays in the file.
  readonly property var shownPins: {
    var appsRevision = DesktopEntries.applications.values.length
    var out = {}
    for (var t in root.pins) {
      var list = root.pins[t].filter(function(k) { return !!DesktopEntries.byId(k) })
      if (list.length) out[t] = list
    }
    return out
  }

  readonly property var sections: Model.buildSections(root.shownPins, root.windows, root.activeWs)
  readonly property var shelf: root.config.shelf ? Model.shelfItems(root.shownPins, root.windows, root.activeWs) : []

  function label(id) {
    return root.config.labels[String(id)] || String(id)
  }

  function entry(key) {
    return DesktopEntries.byId(key)
  }

  IconSet {
    id: iconSet
    appLibrary: root.appLibrary
    iconSet: root.config.iconSet
  }
  readonly property var iconSets: iconSet.sets

  function iconFor(key) {
    var e = root.entry(key)
    return iconSet.iconSource(e && e.icon ? e.icon : key)
  }

  // ---- attention ----------------------------------------------------------

  // { address: true } for windows that asked for attention and have not been
  // in focus since. Hyprland reports it as a raw "urgent" event.
  property var urgent: ({})

  function isUrgent(windows) {
    return (windows || []).some(function(w) { return !!root.urgent[w.address] })
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event.name === "urgent") {
        var address = "0x" + String(event.data || "").trim().replace(/^0x/i, "")
        var focused = root.windows.some(function(w) { return w.focused && w.address === address })
        if (focused || root.urgent[address]) return
        var next = Object.assign({}, root.urgent)
        next[address] = true
        root.urgent = next
      } else if (event.name === "configreloaded") {
        root.applyBlur()
      }
      // Smart auto-hide needs window places, which Hyprland's data holds
      // only as of the last refresh.
      if (root.config.autohide === "smart" && root.placeEvents.indexOf(event.name) >= 0) placeRefresh.restart()
    }
  }

  readonly property var placeEvents: ["openwindow", "closewindow", "movewindowv2", "changefloatingmode",
    "fullscreen", "workspacev2", "activewindowv2", "moveworkspacev2"]
  Timer { id: placeRefresh; interval: 120; onTriggered: Hyprland.refreshToplevels() }

  // ---- blur ---------------------------------------------------------------

  // A runtime layer rule for the dock's namespace, kept in a Lua global so a
  // change replaces it instead of piling up rules.
  function applyBlur() {
    var on = root.config.blur ? "true" : "false"
    Quickshell.execDetached(["hyprctl", "eval",
      "if _G.spacedock_blur_rule then _G.spacedock_blur_rule:set_enabled(false) end "
      + "_G.spacedock_blur_rule = hl.layer_rule({ match = { namespace = \"^spacedock$\" }, blur = " + on
      + ", blur_popups = " + on + ", ignore_alpha = 0.05 })"])
  }
  readonly property bool blurWanted: config.blur
  onBlurWantedChanged: applyBlur()
  Component.onCompleted: applyBlur()

  function nameFor(key) {
    var e = root.entry(key)
    return e && e.name ? e.name : key
  }

  // ---- agents -------------------------------------------------------------

  // { session: { state, pids } } as reported by hooks/agent-hook.
  property var agents: ({})
  readonly property var agentByWindow: Model.agentWindows(root.agents, root.windows)

  function agentState(windows) {
    return Model.agentStateOf(windows || [], root.agentByWindow)
  }

  function reportAgent(session, state, pids) {
    var report = Model.parseAgentReport(session, state, pids)
    if (!report) return
    var next = Object.assign({}, root.agents)
    if (report.state === "end") delete next[report.session]
    else next[report.session] = { state: report.state, pids: report.pids }
    root.agents = next
    // A new terminal's pid shows in Hyprland's data only after a refresh.
    Hyprland.refreshToplevels()
  }

  // "done" has been seen once its window is in focus: the badge goes.
  onWindowsChanged: {
    // A window seen in focus, or gone, no longer asks for attention.
    var still = {}
    var dropped = false
    for (var address in root.urgent) {
      var w = root.windows.filter(function(x) { return x.address === address })[0]
      if (w && !w.focused) still[address] = true
      else dropped = true
    }
    if (dropped) root.urgent = still

    var focused = root.windows.filter(function(w) { return w.focused })[0]
    if (!focused || root.agentByWindow[focused.address] !== "done") return
    var next = {}
    var changed = false
    for (var session in root.agents) {
      var agent = root.agents[session]
      var seen = agent.state === "done" && Model.agentWindows({ s: agent }, [focused])[focused.address]
      if (seen) changed = true
      else next[session] = agent
    }
    if (changed) root.agents = next
  }

  // An agent that died without reporting "end" (a killed terminal) is
  // dropped: its own process is the first pid it reported.
  Timer {
    interval: 20000
    repeat: true
    running: Object.keys(root.agents).length > 0
    onTriggered: {
      var pids = []
      for (var session in root.agents) pids.push(String(root.agents[session].pids[0]))
      aliveProc.command = ["bash", "-c", 'for p in "$@"; do [ -d "/proc/$p" ] && echo "$p"; done; true', "alive"].concat(pids)
      aliveProc.running = true
    }
  }

  Process {
    id: aliveProc
    stdout: StdioCollector {
      onStreamFinished: {
        var alive = {}
        String(this.text || "").split("\n").forEach(function(p) { if (p) alive[p] = true })
        var next = {}
        var changed = false
        for (var session in root.agents) {
          if (alive[String(root.agents[session].pids[0])]) next[session] = root.agents[session]
          else changed = true
        }
        if (changed) root.agents = next
      }
    }
  }

  // ---- actions ------------------------------------------------------------

  function goTo(ws) {
    if (ws >= 1 && ws !== root.activeWs) Hyprland.dispatch("hl.dsp.focus({ workspace = \"" + ws + "\" })")
  }

  function launch(key) {
    var e = root.entry(key)
    if (e && root.appLibrary) root.appLibrary.launch(e.id, e.name)
    else if (e) e.execute()
  }

  function focusWindow(w) {
    if (!w) return
    if (!/^0x[0-9a-f]+$/i.test(w.address)) { w.toplevel.activate(); return }
    Hyprland.dispatch("hl.dsp.focus({ window = \"address:" + w.address + "\" })")
  }

  // An app in a section: its window there, else it starts there.
  // shortcut: the app opens on whichever workspace is in front when its window maps; launch through an exec rule if slow starters land elsewhere.
  function activateInSection(item, ws) {
    if (item.windows.length) { root.focusWindow(Model.nextWindow(item.windows)); return }
    root.goTo(ws)
    root.launch(item.key)
  }

  // An app on the shelf: its window on this workspace, else a new one here.
  function activateOnShelf(item) {
    if (item.here.length) root.focusWindow(Model.nextWindow(item.here))
    else root.launch(item.key)
  }

  // A workspace's label: an empty one starts all of its apps.
  function activateSpace(section) {
    root.goTo(section.id)
    if (section.running) return
    section.items.forEach(function(item) { if (item.pinned) root.launch(item.key) })
  }

  function moveWindows(list, ws) {
    list.forEach(function(w) {
      if (/^0x[0-9a-f]+$/i.test(w.address))
        Hyprland.dispatch("hl.dsp.window.move({ workspace = \"" + ws + "\", follow = false, window = \"address:" + w.address + "\" })")
    })
  }

  // A drop: target is "shelf", a workspace id, or "" (off the dock: unpin).
  // Dropped on a section, the app is pinned there and its windows from the
  // section it came from follow it.
  function drop(key, fromWs, target) {
    var current = Model.pinTarget(root.pins, key)
    if (target === "" && !current) return
    if (target === String(fromWs) && current === target) return
    root.setPins(Model.placePin(root.pins, key, target))
    if (target && target !== Model.SHELF && fromWs >= 1 && String(fromWs) !== target)
      root.moveWindows(root.windows.filter(function(w) { return w.key === key && w.ws === fromWs }), target)
  }

  function pinnedAt(key) {
    return Model.pinTarget(root.pins, key)
  }

  function pin(key, target) {
    root.setPins(Model.placePin(root.pins, key, target))
  }

  function quit(item) {
    item.windows.forEach(function(w) { w.toplevel.close() })
  }

  function openMenu() {
    Quickshell.execDetached(["omarchy-menu", "toggle", "root"])
  }

  // The apps button: the menu or Omarchy's app launcher, as set.
  function openApps() {
    if (root.config.menuButton === "grid") appGrid.toggle()
    else root.openMenu()
  }

  AppGridHost {
    id: appGrid
    dock: root
    omarchyPath: root.omarchyPath
  }

  // Docks by screen name, for drops from the app grid.
  property var dockWindows: ({})
  function registerDock(w, name, on) {
    var next = Object.assign({}, root.dockWindows)
    if (on) next[name] = w
    else if (next[name] === w) delete next[name]
    root.dockWindows = next
  }

  // An app dropped from the grid (screen-local point) is pinned where it
  // lands on that screen's dock: a section, the shelf, else not at all.
  function dropFromGrid(screen, x, y, key) {
    var w = root.dockWindows[screen ? String(screen.name || "") : ""]
    if (!w || !key) return
    var target = w.targetAt(Qt.point(x, y - (screen.height - w.height)))
    if (target) root.pin(key, target)
  }

  function expandPath(path) {
    return String(path).replace(/^~(?=\/|$)/, Quickshell.env("HOME"))
  }

  function openFolder(folder) {
    Quickshell.execDetached(["xdg-open", root.expandPath(folder.path)])
  }

  // The icon for a file's kind, drawn from Adwaita's scalable set so every
  // kind is sharp at any size and matches the folder icons.
  function kindIconSource(entry) {
    var name = Model.fileIcon(entry)
    return "file:///usr/share/icons/Adwaita/scalable/" + (name === "folder" ? "places/" : "mimetypes/") + name + ".svg"
  }

  function fileUrl(path) {
    return "file://" + String(path).split("/").map(encodeURIComponent).join("/")
  }

  // Where FileThumb looks, in order: the XDG thumbnail cache (any file a file
  // manager has seen), the picture itself when it is small, the kind's icon.
  // shortcut: cache keys use encodeURIComponent; names with chars GLib escapes differently (e.g. "'") fall through to the icon.
  readonly property string thumbDir: (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/thumbnails/"
  // { "<hash>.png": true } in thumbnails/large, read when a folder lists.
  property var thumbs: ({})
  function refreshThumbs() {
    if (!thumbsProc.running) thumbsProc.running = true
  }
  Process {
    id: thumbsProc
    command: ["find", root.thumbDir + "large", "-maxdepth", "1", "-name", "*.png", "-printf", "%f\n"]
    stdout: StdioCollector {
      id: thumbsOut
      onStreamFinished: {
        var next = {}
        String(thumbsOut.text || "").split("\n").forEach(function(f) { if (f) next[f] = true })
        root.thumbs = next
      }
    }
  }

  function thumbSources(entry) {
    var out = []
    if (!entry.dir) {
      var file = Qt.md5(root.fileUrl(entry.path)) + ".png"
      if (root.thumbs[file]) out.push("file://" + root.thumbDir + "large/" + file)
      if (Model.isPicture(entry) && entry.size < 8000000) out.push(root.fileUrl(entry.path))
    }
    out.push(root.kindIconSource(entry))
    return out
  }

  // For a drag's picture: the first source that is sure to exist.
  function fileIconSource(entry) {
    return Model.isPicture(entry) && entry.size < 8000000 ? root.fileUrl(entry.path) : root.kindIconSource(entry)
  }

  // ---- dropping files ----------------------------------------------------

  // { desktop id: [mime, ...] }, read again when apps come and go.
  property var appMimes: ({})
  readonly property int appsRevision: DesktopEntries.applications.values.length
  onAppsRevisionChanged: mimesProc.running = true
  Process {
    id: mimesProc
    running: true
    command: ["bash", Qt.resolvedUrl("scripts/app-mimes.sh").toString().replace(/^file:\/\//, "")]
    stdout: StdioCollector { id: mimesOut; onStreamFinished: root.appMimes = Model.parseAppMimes(mimesOut.text) }
  }

  // The types of the files a drag carries, looked up when it comes over
  // the dock: { paths: [...], mimes: [...] } of the last lookup.
  property var dropTypes: ({ key: "", mimes: [] })
  function probeDrop(paths) {
    var key = paths.join("\n")
    if (root.dropTypes.key === key || !paths.length) return
    root.dropTypes = { key: key, mimes: [] }
    typesProc.running = false
    typesProc.command = ["file", "--mime-type", "-b", "-L", "--"].concat(paths)
    typesProc.running = true
  }
  Process {
    id: typesProc
    stdout: StdioCollector {
      id: typesOut
      onStreamFinished: root.dropTypes = { key: root.dropTypes.key,
        mimes: String(typesOut.text || "").split("\n").filter(function(m) { return m.indexOf("/") > 0 }) }
    }
  }

  // Whether the app opens every file the drag over it carries.
  function canOpen(key, paths) {
    return root.dropTypes.key === paths.join("\n") && Model.acceptsAll(root.appMimes[key], root.dropTypes.mimes)
  }

  // Opens files with an app; in a section, on that section's workspace.
  function openWith(key, paths, ws) {
    var e = root.entry(key)
    if (!e || !paths.length) return
    if (ws >= 1) root.goTo(ws)
    Model.execWithFiles(e.execString, paths).forEach(function(argv) {
      if (argv.length) Quickshell.execDetached({ command: argv, workingDirectory: e.workingDirectory || Quickshell.env("HOME") })
    })
  }

  function copyInto(folder, paths, done) {
    copyProc.command = ["bash", Qt.resolvedUrl("scripts/copy-into.sh").toString().replace(/^file:\/\//, ""),
      root.expandPath(folder.path)].concat(paths)
    copyProc.done = done || null
    copyProc.running = true
  }
  Process {
    id: copyProc
    property var done: null
    onExited: if (done) done()
  }

  function openPath(path) {
    Quickshell.execDetached(["xdg-open", path])
  }

  // name: "sort", "view" or "display".
  function setFolderOption(index, name, value) {
    root.writeConfig(function(raw) {
      raw.folders = root.config.folders.map(function(f, i) {
        var copy = Object.assign({}, f)
        if (i === index) copy[name] = value
        return copy
      })
    })
  }

  // ---- config -------------------------------------------------------------

  // Every change goes through here: read the file, change it, write it, and
  // show the result at once rather than when the watcher catches up.
  // The file as last read or written: FileView.text() lags behind setText(),
  // so back-to-back changes would undo each other. null while the file on
  // disk is not valid JSON: a file the user broke by hand is not overwritten.
  property var raw: ({})

  function writeConfig(change) {
    if (!root.raw) return
    var raw = JSON.parse(JSON.stringify(root.raw))
    change(raw)
    root.raw = raw
    configFile.setText(JSON.stringify(raw, null, 2) + "\n")
    root.config = Model.normalizeConfig(raw)
    root.pins = root.config.pins
  }

  function setPins(pins) {
    root.pins = pins
    root.writeConfig(function(raw) { raw.pins = pins })
  }

  function setOption(name, value) {
    root.writeConfig(function(raw) { raw[name] = value })
  }

  // ---- Omarchy's own dock ---------------------------------------------------
  // Both docks sit at the bottom edge, so the settings can turn Omarchy's off.
  // Turning it off remembers its visibility in our config to bring it back.
  property string omarchyDockVisibility: ""

  function refreshOmarchyDock() {
    if (!omarchyDockProc.running) omarchyDockProc.running = true
  }

  function setOmarchyDock(on) {
    var mode = Model.omarchyDockMode(on, root.raw ? root.raw.omarchyDockRestore : "")
    if (!on && Model.omarchyDockModes.indexOf(root.omarchyDockVisibility) >= 0) {
      var previous = root.omarchyDockVisibility
      root.writeConfig(function(raw) { raw.omarchyDockRestore = previous })
    }
    root.omarchyDockVisibility = mode
    omarchyDockSet.command = ["omarchy", "dock", "visibility", mode]
    omarchyDockSet.running = true
  }

  Process {
    id: omarchyDockProc
    command: ["omarchy", "dock", "visibility"]
    stdout: StdioCollector {
      onStreamFinished: root.omarchyDockVisibility = String(this.text || "").trim()
    }
  }

  Process {
    id: omarchyDockSet
    onExited: root.refreshOmarchyDock()
  }

  function setLabel(id, text) {
    root.writeConfig(function(raw) {
      var labels = raw.labels && typeof raw.labels === "object" ? raw.labels : {}
      if (text) labels[String(id)] = text
      else delete labels[String(id)]
      raw.labels = labels
    })
  }

  function addFolder(path) {
    path = String(path || "").trim()
    if (!path) return
    root.writeConfig(function(raw) {
      raw.folders = root.config.folders.concat([{ path: path }])
    })
  }

  function removeFolder(index) {
    root.writeConfig(function(raw) {
      raw.folders = root.config.folders.filter(function(f, i) { return i !== index })
    })
  }

  // ---- strings and settings -----------------------------------------------

  Strings { id: strings }
  function t(key, a1, a2) { return strings.t(key, a1, a2) }

  property bool settingsOpen: false

  IpcHandler {
    target: "spacedock"
    function settings(): void { root.settingsOpen = !root.settingsOpen }
    function settingsPage(page: string): void { settingsPanel.page = page; root.settingsOpen = true }
    // hooks/agent-hook: agent <session> <working|waiting|done|end> <pid,pid,...>
    function agent(session: string, state: string, pids: string): void { root.reportAgent(session, state, pids) }
  }

  SettingsPanel {
    id: settingsPanel
    dock: root
  }

  FileView {
    id: configFile
    path: root.configPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var raw
      try { raw = JSON.parse(text() || "{}") || {} } catch (e) { console.warn("[spacedock] spacedock.json is not valid JSON:", e); root.raw = null; return }
      root.raw = raw
      root.config = Model.normalizeConfig(raw)
      root.pins = root.config.pins
    }
  }

  Variants {
    model: Quickshell.screens
    delegate: Component {
      DockWindow {
        required property var modelData
        screen: modelData
        dock: root
      }
    }
  }
}
