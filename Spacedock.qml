import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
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
  readonly property real radius: Model.dockRadius(config, Style.cornerRadius)
  // Every dock animation runs for duration(ms), as the shell's run for
  // Style.duration(ms), but by the dock's own Animations setting.
  function duration(ms) { return Model.motionDuration(root.config.motion, ms, Style.reduceMotion) }
  // True while at least one real (non-FALLBACK) display is awake.
  readonly property bool displayAwake: {
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++) {
      if (screens[i] && screens[i].name !== "FALLBACK") return true
    }
    return false
  }
  onDisplayAwakeChanged: if (displayAwake) {
    backdropRead.restart()
    if (root.config.agentStatus && root.hasT3Window) t3Read.restart()
    if ((root.config.agentStatus || root.config.agentIcons) && root.nonT3Pids.length > 0) procScanSoon.restart()
    if (root.config.tailnet) root.refreshTailnet()
  }
  // Looping cues (bounce, pulse, spinners) keep their tempo and only stop.
  readonly property bool animates: displayAwake && duration(100) > 0
  // A drag shows its result at once; the file catches up.
  property var pins: config.pins

  readonly property int activeWs: {
    var m = Hyprland.focusedMonitor
    return m && m.activeWorkspace ? m.activeWorkspace.id : -1
  }

  // Cached DesktopEntries.heuristicLookup(appId), reset when installed apps change.
  readonly property var _lookupStore: ({ map: {}, rev: -1 })
  function lookupApp(appId) {
    var store = root._lookupStore
    var rev = root.appsRevision
    if (store.rev !== rev) { store.map = {}; store.rev = rev }
    var key = String(appId || "")
    if (key in store.map) return store.map[key]
    var entry = DesktopEntries.heuristicLookup(key)
    store.map[key] = entry || null
    return entry
  }

  // Every mapped app window on a normal workspace, keyed by desktop id.
  readonly property var windows: {
    var appsRevision = root.appsRevision
    var out = []
    var list = Hyprland.toplevels.values
    for (var i = 0; i < list.length; i++) {
      var t = list[i]
      var w = t.wayland
      if (!w || !w.appId || w.parent || !t.workspace || t.workspace.id < 1) continue
      var entry = root.lookupApp(w.appId)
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
    var appsRevision = root.appsRevision
    var out = {}
    for (var t in root.pins) {
      var list = root.pins[t].filter(function(k) { return !!DesktopEntries.byId(k) })
      if (list.length) out[t] = list
    }
    return out
  }

  readonly property var sections: Model.buildSections(root.shownPins, root.windows, root.activeWs, root.config.defaultSpaces ? 5 : 0)
  readonly property var shelf: root.config.shelf ? Model.shelfItems(root.shownPins, root.windows, root.activeWs) : []

  // ---- whole workspaces --------------------------------------------------

  property var reorderPath: []
  readonly property bool reordering: reorderPath.length > 0
  signal reorderStarted()
  signal reorderFinished(var path)

  function reorderWorkspaces(path) {
    if (root.reordering || !root.raw || path.length < 2) return false
    root.reorderPath = path
    root.reorderStarted()
    var script = decodeURIComponent(Qt.resolvedUrl("scripts/reorder.lua").toString().replace(/^file:\/\//, ""))
    reorderProc.command = ["hyprctl", "repl", "return assert(loadfile(" + JSON.stringify(script) + "))({" + path.join(",") + "})"]
    reorderProc.running = true
    return true
  }

  Process {
    id: reorderProc
    stdout: StdioCollector {
      onStreamFinished: {
        var ok = text.trim() === "spacedock-ok"
        if (ok) {
          var path = root.reorderPath
          if (path.some(function(id) { return root.pins[id] })) root.setPins(Model.rotateSlots(root.pins, path))
          root.layouts = Model.rotateSlots(root.layouts, path)
          layoutRead.restart()
          Quickshell.execDetached(["omarchy-shell", "-q", "omarchy.workspaces", "refresh"])
        } else {
          console.warn("[spacedock] Workspace reorder failed:", text.trim())
          Quickshell.execDetached(["omarchy-notification-send", root.t("workspace.moveFailed")])
        }
        Hyprland.refreshMonitors()
        Hyprland.refreshWorkspaces()
        Hyprland.refreshToplevels()
        reorderSettle.success = ok
        reorderSettle.restart()
      }
    }
  }

  // Let the landing slide finish and the three IPC replies catch up before
  // releasing the held sections. No delegate ever displays the spare id.
  Timer {
    id: reorderSettle
    property bool success: false
    interval: Math.max(50, root.duration(180))
    onTriggered: {
      var path = root.reorderPath
      root.reorderPath = []
      root.reorderFinished(success ? path : [])
    }
  }

  // ---- workspace layouts --------------------------------------------------

  // { id: "dwindle" | "scrolling" | "floating" } for the sections, read as
  // Omarchy's bar reads them. Super + L rewrites a file in layoutDir, which
  // the unified filesystem watcher sees.
  property var layouts: ({})
  readonly property string layoutDir: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/workspace-layouts"
  readonly property string layoutIds: root.config.layoutIcons ? root.sections.map(function(s) { return s.id }).join(" ") : ""
  onLayoutIdsChanged: layoutRead.restart()

  Timer {
    id: layoutRead
    interval: 150
    onTriggered: {
      if (!root.layoutIds) return
      if (layoutProc.running) { restart(); return }
      layoutProc.command = ["sh", "-c", "for id; do echo \"$id $(omarchy-hyprland-workspace-layout-current \"$id\")\"; done", "sh"]
        .concat(root.layoutIds.split(" "))
      layoutProc.running = true
    }
  }
  Process {
    id: layoutProc
    stdout: StdioCollector { onStreamFinished: root.layouts = Model.parseLayouts(this.text) }
  }

  function entry(key) {
    return DesktopEntries.byId(key)
  }

  IconSet {
    id: iconSet
    appLibrary: root.appLibrary
    iconSet: root.config.iconSet
    watchRevisionFile: !root.fsWatchOk
  }
  readonly property var iconSets: iconSet.sets
  function glyphSource(name) { return iconSet.glyphSource(name) }

  function iconFor(key) {
    var e = root.entry(key)
    return iconSet.appIconSource(Model.iconNames(e && e.icon ? e.icon : "", key))
  }

  // ---- attention ----------------------------------------------------------

  // { address: true } for windows that asked for attention and have not been
  // in focus since. Hyprland reports it as a raw "urgent" event.
  property var urgent: ({})

  function isUrgent(windows) {
    if (!windows || !windows.length) return false
    for (var i = 0; i < windows.length; i++) if (root.urgent[windows[i].address]) return true
    return false
  }
  function itemsUrgent(items) {
    return Model.itemsUrgent(items, root.urgent)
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
        root._lastBlurSig = ""
        root.applyBlur()
        // Workspaces with no layout of their own follow Hyprland's.
        if (root.config.layoutIcons) layoutRead.restart()
      }
      // Smart auto-hide needs window places, which Hyprland's data holds
      // only as of the last refresh.
      if (root.config.autohide === "smart" && root.placeEvents.indexOf(event.name) >= 0) placeRefresh.restart()
      // Wake adaptive process scanner back to responsive cadence on desktop activity.
      if ((root.config.agentStatus || root.config.agentIcons) && root.activityEvents.indexOf(event.name) >= 0) {
        root._procIdleStep = 0
        if (root.nonT3Pids.length > 0 && root.displayAwake) procScanSoon.restart()
      }
    }
  }

  readonly property var placeEvents: ["openwindow", "closewindow", "movewindowv2", "changefloatingmode",
    "fullscreen", "workspacev2", "activewindowv2", "moveworkspacev2"]
  readonly property var activityEvents: ["openwindow", "closewindow", "activewindowv2", "workspacev2"]
  Timer { id: placeRefresh; interval: 120; onTriggered: Hyprland.refreshToplevels() }

  // ---- blur ---------------------------------------------------------------

  // A runtime layer rule for the dock's namespace, kept in a Lua global so a
  // change replaces it instead of piling up rules. Only blurs while the dock
  // actually has a visible background card, with ignore_alpha scaled below
  // the card's own opacity to clip outer corner fringe.
  property string _lastBlurSig: ""
  function applyBlur() {
    var on = root.blurWanted ? "true" : "false"
    var alpha = Model.blurIgnoreAlpha(root.fill.a)
    var sig = on + ":" + alpha
    if (sig === root._lastBlurSig) return
    root._lastBlurSig = sig
    Quickshell.execDetached(["hyprctl", "eval",
      "if _G.spacedock_blur_sig ~= \"" + sig + "\" then "
      + "if _G.spacedock_blur_rule then _G.spacedock_blur_rule:set_enabled(false) end "
      + "_G.spacedock_blur_rule = hl.layer_rule({ match = { namespace = \"^spacedock$\" }, blur = " + on
      + ", blur_popups = " + on + ", ignore_alpha = " + alpha + " }) "
      + "_G.spacedock_blur_sig = \"" + sig + "\" end"])
  }
  readonly property bool blurWanted: config.blur && config.background !== "none" && config.opacity > 0
  readonly property real blurAlpha: Model.blurIgnoreAlpha(root.fill.a)
  onBlurWantedChanged: blurDebounce.restart()
  onBlurAlphaChanged: blurDebounce.restart()
  Timer { id: blurDebounce; interval: 120; onTriggered: root.applyBlur() }
  Component.onCompleted: {
    blurDebounce.restart()
    backdropRead.restart()
    fsWatchRestart.restart()
    if (root.config.agentStatus && root.hasT3Window) t3Read.restart()
    if ((root.config.agentStatus || root.config.agentIcons) && root.nonT3Pids.length > 0) procScanSoon.restart()
    if (root.config.tailnet) root.refreshTailnet()
  }

  // ---- contrast -----------------------------------------------------------

  // The dock is see-through, so its text and accents are read against its
  // fill laid over the wallpaper's tone under it, and nudged lighter or
  // darker where a theme's own colour would not read there.
  readonly property color fill: {
    var c = root.config
    var base = c.background === "bar" ? Commons.Color.bar.background
      : c.background === "black" ? Qt.rgba(0, 0, 0, 1)
      : c.background === "accent" ? Qt.tint(Commons.Color.popups.background, Util.alpha(Commons.Color.accent, 0.22))
      : c.background === "none" ? Qt.rgba(0, 0, 0, 0)
      : Commons.Color.popups.background
    return Qt.rgba(base.r, base.g, base.b, base.a * c.opacity / 100)
  }
  // The theme's background until the wallpaper is sampled, and for a video.
  property color wallpaperTone: Commons.Color.background
  readonly property var backdrop: Model.over(root.fill, root.wallpaperTone)
  function readable(c, bg, ratio) {
    var r = Model.readable(c, bg, ratio)
    return Qt.rgba(r.r, r.g, r.b, c.a)
  }
  readonly property QtObject ink: QtObject {
    // Text 4.5:1 and marks 3:1, as WCAG asks; the accent also sits on the
    // active workspace's accent-tinted highlight, so it is read against that.
    readonly property color text: root.readable(Commons.Color.bar.text, root.backdrop, 4.5)
    readonly property color accent: root.readable(Commons.Color.accent, Model.over(Style.selectedAccentFill, root.backdrop), 3)
    readonly property color warning: root.readable(Commons.Color.warning, root.backdrop, 3)
  }

  // Unified filesystem watcher: watches Omarchy's state dir, workspace layouts
  // (when enabled) and stack folders in one inotifywait process instead of
  // polling timers or multiple watchers.
  signal folderDirty(string dir)
  readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/omarchy/current"
  property bool backdropAgain: false
  property bool fsWatchOk: false
  property bool _fsWatchRestarting: false

  readonly property var stackFolderDirs: {
    var seen = {}
    var out = []
    function add(f) {
      if (!f || f.display !== "stack" || !f.path) return
      var p = root.expandPath(f.path).replace(/\/+$/, "")
      if (p && !seen[p]) { seen[p] = true; out.push(p) }
    }
    var list = root.config.folders || []
    for (var i = 0; i < list.length; i++) add(list[i])
    var drives = root.driveFolders || []
    for (var j = 0; j < drives.length; j++) add(drives[j])
    return out
  }
  readonly property var watchedDirs: {
    var out = [root.stateDir]
    if (root.config.layoutIcons) out.push(root.layoutDir)
    return out.concat(root.stackFolderDirs)
  }
  readonly property string watchSignature: watchedDirs.join("\n")
  onWatchSignatureChanged: fsWatchRestart.restart()

  function sampleBackdrop() {
    if (backdropProc.running) { root.backdropAgain = true; return }
    backdropProc.running = true
  }
  Timer {
    id: backdropRead
    interval: 25
    onTriggered: root.sampleBackdrop()
  }
  Process {
    id: backdropProc
    command: ["bash", decodeURIComponent(Qt.resolvedUrl("scripts/backdrop.sh").toString().replace(/^file:\/\//, "")),
      String(Quickshell.screens.length ? Quickshell.screens[0].width : 1920),
      String(Quickshell.screens.length ? Quickshell.screens[0].height : 1080)]
    stdout: StdioCollector {
      id: backdropOut
      onStreamFinished: {
        var m = String(backdropOut.text || "").match(/^(\d+) (\d+) (\d+)/)
        root.wallpaperTone = m ? Qt.rgba(m[1] / 255, m[2] / 255, m[3] / 255, 1) : Commons.Color.background
      }
    }
    onExited: if (root.backdropAgain) { root.backdropAgain = false; root.sampleBackdrop() }
  }
  Timer {
    id: fsWatchRestart
    interval: 150
    onTriggered: {
      root._fsWatchRestarting = true
      fsWatch.running = false
      fsWatch.command = ["bash", "-c",
        "mkdir -p \"$1\"; [ -n \"$2\" ] && mkdir -p \"$2\"; shift 2; "
        + "dirs=(); for d in \"$@\"; do [ -d \"$d\" ] && dirs+=(\"$d\"); done; "
        + "[ ${#dirs[@]} -gt 0 ] || exit 1; "
        + "exec inotifywait -m -q -e create,delete,moved_to,moved_from,close_write --format '%w%f' \"${dirs[@]}\"",
        "bash", root.stateDir, root.config.layoutIcons ? root.layoutDir : ""].concat(root.watchedDirs)
      root._fsWatchRestarting = false
      fsWatch.running = true
      fsWatchHealth.restart()
    }
  }
  Timer {
    id: fsWatchHealth
    interval: 800
    onTriggered: if (fsWatch.running) root.fsWatchOk = true
  }
  Process {
    id: fsWatch
    onExited: {
      fsWatchHealth.stop()
      if (!root._fsWatchRestarting) root.fsWatchOk = false
    }
    stdout: SplitParser {
      onRead: function(line) {
        var full = String(line || "").trim()
        if (!full) return
        if (full.indexOf(root.stateDir + "/") === 0) {
          var name = full.slice(root.stateDir.length + 1)
          if (name === "background") backdropRead.restart()
          else if (name === "theme" || name === "theme.generation") { themeColorsFile.reload(); backdropRead.restart() }
          else if (name === "icons.revision") iconSet.notifyRevision()
        } else if (root.config.layoutIcons && full.indexOf(root.layoutDir + "/") === 0) {
          layoutRead.restart()
        } else {
          var slash = full.lastIndexOf("/")
          if (slash > 0) root.folderDirty(full.slice(0, slash))
        }
      }
    }
  }
  Connections {
    target: Commons.Color
    function onBackgroundChanged() {
      // Drop the previous theme's wallpaper tone right away so light-to-dark
      // switches never leave dark text on a dark dock while magick runs.
      root.wallpaperTone = Commons.Color.background
      themeColorsFile.reload()
      backdropRead.restart()
    }
  }
  // Fallback poll only if inotifywait is unavailable.
  Timer {
    interval: 60000
    running: !root.fsWatchOk && root.displayAwake
    repeat: true
    onTriggered: root.sampleBackdrop()
  }

  function nameFor(key) {
    var e = root.entry(key)
    return e && e.name ? e.name : key
  }

  // ---- agents -------------------------------------------------------------

  // { session: { state, pids } } as reported by hooks/agent-hook.
  property var agents: ({})
  readonly property var agentByWindow: Model.agentWindows(root.agents, root.windows)
  // Process/herdr scan and T3 Code threads kept separately so T3 Code is
  // purely event-driven on its SQLite WAL and non-T3 process scans back off
  // on idle.
  property var procScan: ({ procs: {}, herdr: {}, sessions: {} })
  property var t3Scan: null
  property string _lastProcJson: ""
  property string _lastT3Json: ""
  readonly property var agentScan: ({
    procs: root.procScan.procs || {},
    herdr: root.procScan.herdr || {},
    sessions: root.procScan.sessions || {},
    t3: root.t3Scan
  })
  readonly property var agentInfo: Model.agentInfo(root.agentScan, root.windows, root.agentByWindow)

  // { agent, state, count, rows } of an icon's windows, with what the
  // settings turn off left out.
  function agentSummary(windows) {
    if (!windows || !windows.length || (!root.config.agentStatus && !root.config.agentIcons))
      return Model.EMPTY_AGENT
    var a = Model.agentSummary(windows, root.agentInfo)
    if (a === Model.EMPTY_AGENT) return a
    if (!root.config.agentStatus || !root.config.agentIcons) {
      return {
        agent: root.config.agentIcons ? a.agent : "",
        state: root.config.agentStatus ? a.state : "",
        count: root.config.agentStatus ? a.count : 0,
        rows: root.config.agentStatus ? a.rows : []
      }
    }
    return a
  }
  function agentState(windows) {
    return root.config.agentStatus ? root.agentSummary(windows).state : ""
  }
  function itemsAgentState(items) {
    return root.config.agentStatus ? Model.itemsAgentState(items, root.agentInfo) : ""
  }
  // The agent's launcher icon, drawn by the icon set in use.
  function agentLogo(agent) {
    return agent ? iconSet.appIconSource(["omarchy-agent-" + agent]) : ""
  }

  // A row of an agent's menu: its window, and in herdr its pane.
  function openAgentRow(row) {
    root.focusWindow(root.windows.filter(function(w) { return w.address === row.address })[0])
    if (row.pane) Quickshell.execDetached(["herdr"].concat(row.session === "default" ? [] : ["--session", row.session])
      .concat(["agent", "focus", row.pane]))
  }

  readonly property string agentScript: decodeURIComponent(Qt.resolvedUrl("scripts/agents.py").toString().replace(/^file:\/\//, ""))
  readonly property string t3Dir: (Quickshell.env("T3CODE_HOME") || Quickshell.env("HOME") + "/.t3") + "/userdata"
  readonly property bool hasT3Window: {
    for (var i = 0; i < root.windows.length; i++) if (/t3code/i.test(root.windows[i].key)) return true
    return false
  }
  readonly property var nonT3Pids: {
    var out = []
    var seen = {}
    for (var i = 0; i < root.windows.length; i++) {
      var w = root.windows[i]
      if (w.pid > 0 && !/t3code/i.test(w.key) && !seen[w.pid]) {
        seen[w.pid] = true
        out.push(String(w.pid))
      }
    }
    return out
  }
  readonly property string nonT3PidSig: nonT3Pids.join(",")
  onNonT3PidSigChanged: {
    root._procIdleStep = 0
    if ((root.config.agentStatus || root.config.agentIcons) && root.nonT3Pids.length > 0 && root.displayAwake)
      procScanSoon.restart()
    else if (!root.nonT3Pids.length) {
      root._lastProcJson = ""
      root.procScan = { procs: {}, herdr: {}, sessions: {} }
    }
  }

  // T3 Code: event-driven via inotifywait on statev2.sqlite / -wal; 0% CPU on idle.
  readonly property bool wantT3: root.displayAwake && root.config.agentStatus && root.hasT3Window
  property bool t3WatchOk: false
  onWantT3Changed: {
    if (wantT3) t3Read.restart()
    else if (!root.config.agentStatus || !root.hasT3Window) {
      root._lastT3Json = ""
      root.t3Scan = null
    }
  }
  Process {
    id: t3Watch
    running: root.wantT3
    command: ["sh", "-c", "[ -d \"$1\" ] || exit 1; exec inotifywait -m -q -e modify,close_write,create,moved_to --format '%f' \"$1\"", "sh", root.t3Dir]
    onRunningChanged: if (running) t3WatchHealth.restart(); else { t3WatchHealth.stop(); root.t3WatchOk = false }
    onExited: { t3WatchHealth.stop(); root.t3WatchOk = false }
    stdout: SplitParser {
      onRead: function(name) {
        name = String(name || "").trim()
        if (name.indexOf("statev2.sqlite") === 0 && !t3Read.running) t3Read.start()
      }
    }
  }
  Timer {
    id: t3WatchHealth
    interval: 800
    onTriggered: if (t3Watch.running) root.t3WatchOk = true
  }
  Timer {
    id: t3Read
    interval: 600
    onTriggered: {
      if (!root.config.agentStatus || !root.hasT3Window || t3ScanProc.running) return
      t3ScanProc.running = true
    }
  }
  // Fallback poll only if inotifywait is unavailable for T3's userdata dir.
  Timer {
    interval: 10000
    repeat: true
    running: root.wantT3 && !root.t3WatchOk
    onTriggered: if (!t3ScanProc.running) t3ScanProc.running = true
  }
  Process {
    id: t3ScanProc
    command: ["python3", "-S", root.agentScript, "--t3-only"]
    stdout: StdioCollector {
      onStreamFinished: {
        var txt = String(this.text || "")
        if (txt === root._lastT3Json) return
        root._lastT3Json = txt
        try {
          var parsed = JSON.parse(txt)
          root.t3Scan = Array.isArray(parsed) ? parsed : null
        } catch (e) {}
      }
    }
  }

  // Non-T3 process & herdr scan: immediate on window/focus changes, adaptive
  // backoff on idle so idle CPU stays near zero.
  property int _procIdleStep: 0
  readonly property bool hasHerdrWindow: Object.keys(root.procScan.herdr || {}).length > 0
  readonly property bool herdrBusy: {
    var sessions = root.procScan.sessions || {}
    for (var s in sessions) {
      var list = sessions[s] || []
      for (var i = 0; i < list.length; i++) {
        var st = list[i] && list[i].agent_status
        if (st === "working" || st === "blocked") return true
      }
    }
    return false
  }
  readonly property int procScanInterval: hasHerdrWindow ? (herdrBusy ? 3000 : 6000)
    : _procIdleStep === 0 ? 5000 : _procIdleStep === 1 ? 10000 : _procIdleStep === 2 ? 20000 : 30000

  function runProcScan() {
    if (procScanProc.running || !root.nonT3Pids.length) return
    procScanProc.command = ["python3", "-S", root.agentScript].concat(root.nonT3Pids)
    procScanProc.running = true
  }
  Timer {
    id: procScanSoon
    interval: 250
    onTriggered: root.runProcScan()
  }
  Timer {
    id: procScanTimer
    interval: root.procScanInterval
    repeat: true
    triggeredOnStart: true
    running: root.displayAwake && (root.config.agentStatus || root.config.agentIcons) && root.nonT3Pids.length > 0
    onRunningChanged: {
      if (!running && !(root.config.agentStatus || root.config.agentIcons)) {
        root._lastProcJson = ""
        root.procScan = { procs: {}, herdr: {}, sessions: {} }
      }
    }
    onTriggered: root.runProcScan()
  }
  Process {
    id: procScanProc
    stdout: StdioCollector {
      onStreamFinished: {
        var txt = String(this.text || "")
        if (txt === root._lastProcJson) {
          if (!root.hasHerdrWindow && root._procIdleStep < 3) root._procIdleStep++
          return
        }
        root._procIdleStep = 0
        root._lastProcJson = txt
        var scan = Model.parseAgentScan(txt)
        if (scan) root.procScan = scan
      }
    }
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
      if (aliveProc.running) return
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

  // index counts the pins shown in target (uninstalled ones are hidden); -1
  // or missing puts the app at the end.
  function pin(key, target, index) {
    var shown = root.shownPins[target] || []
    var at = index >= 0 && index < shown.length ? (root.pins[target] || []).indexOf(shown[index]) : -1
    root.setPins(Model.placePin(root.pins, key, target, at))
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

  // An app dragged out of the grid (screen-local point): the dock on that
  // screen opens room for it where it would land, the others let go.
  function gridDragMove(screen, x, y) {
    var name = screen ? String(screen.name || "") : ""
    for (var n in root.dockWindows) {
      var w = root.dockWindows[n]
      if (n === name) w.gridMove(Qt.point(x, y - (screen.height - w.height)))
      else w.gridEnd()
    }
  }
  function gridDragEnd() {
    for (var n in root.dockWindows) root.dockWindows[n].gridEnd()
  }
  // Dropped, it is pinned where its room opened: a section, the shelf, else
  // not at all.
  function dropFromGrid(screen, x, y, key) {
    var w = root.dockWindows[screen ? String(screen.name || "") : ""]
    if (w && key) w.gridDrop(Qt.point(x, y - (screen.height - w.height)), key)
  }

  function expandPath(path) {
    return String(path).replace(/^~(?=\/|$)/, Quickshell.env("HOME"))
  }

  function openFolder(folder) {
    Quickshell.execDetached(["xdg-open", root.expandPath(folder.path)])
  }

  // Thumbnails live in our own disk cache, made in the
  // background by scripts/thumbs.sh: a key names a file's version, so an
  // edited file gets a new thumbnail and the old one ages out.
  readonly property string thumbDir: (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/spacedock/thumbs/"
  function thumbKey(entry) {
    return Qt.md5(entry.path + "\n" + entry.modified + "\n" + entry.size)
  }
  // Makes the entries' thumbnails in their order, printing each key as it is ready.
  // Returns null when every entry either needs no thumbnail or is already ready.
  function thumbCommand(entries) {
    var args = ["bash", Qt.resolvedUrl("scripts/thumbs.sh").toString().replace(/^file:\/\//, ""), root.thumbDir, "256"]
    for (var i = 0; i < entries.length; i++) {
      var e = entries[i]
      var kind = Model.thumbKind(e)
      if (!kind) continue
      var key = root.thumbKey(e)
      if (root.thumbs[key]) continue
      args.push(kind, key, e.path)
    }
    return args.length > 4 ? args : null
  }

  // Files with no thumbnail and folders are drawn as Omarchy's Files draws
  // them, in the theme's colors.toml. Built as SVG data URLs so drags and
  // Quick Look can take them like any picture.
  readonly property string themeDir: root.stateDir + "/theme"
  property var themeColors: ({})
  FileView {
    id: themeColorsFile
    path: root.themeDir + "/colors.toml"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.themeColors = Model.parseThemeColors(text())
  }
  function css(c) {
    return "rgb(" + Math.round(c.r * 255) + "," + Math.round(c.g * 255) + "," + Math.round(c.b * 255) + ")"
  }
  // Square on Omarchy's default, softly rounded on themes that round windows.
  readonly property real artRadius: Math.min(10, Style.cornerRadius)
  // Fitted to the folder popups' card (Model.fitPalette), so folders and
  // file cards stand off it on any theme.
  readonly property var artPalette: Model.fitPalette(root.basePalette, Commons.Color.popups.background)
  readonly property var basePalette: {
    var c = root.themeColors
    var fg = Commons.Color.foreground, bg = Commons.Color.background
    return {
      background: root.css(bg),
      foreground: root.css(fg),
      lighter: c.lighter_background || root.css(Qt.tint(bg, Qt.rgba(fg.r, fg.g, fg.b, 0.12))),
      dark: c.dark_background || root.css(Qt.darker(bg, 1.3)),
      muted: c.muted || root.css(Commons.Color.muted),
      accent: root.css(Commons.Color.accent),
      colors: c,
      radius: root.artRadius,
      font: "monospace"
    }
  }
  function svgSource(svg) {
    return "data:image/svg+xml;utf8," + encodeURIComponent(svg)
  }
  // On the dock (`raised`) the paper is lighter, or it sinks into the dock.
  // Fitted to what shows through the dock.
  readonly property var raisedPalette: {
    var fg = Commons.Color.foreground
    return Model.fitPalette(Object.assign({}, root.basePalette, { lighter: root.css(Qt.tint(Commons.Color.background, Qt.rgba(fg.r, fg.g, fg.b, 0.3))) }), root.backdrop)
  }
  // Solid dock icons (folders, drives, tailnet machines) fill in the accent
  // right on the dock, so their accent and cut-out glyph fit the dock backdrop.
  readonly property var solidPalette: Model.fitSolidPalette(root.basePalette, root.backdrop)

  // Memoize generated SVG data URLs per palette revision so large folders and
  // repeated icon evaluations avoid regenerating SVGs and running WCAG searches.
  property int _artGen: 0
  readonly property var _svgStore: ({ map: {}, count: 0, gen: 0 })
  onArtPaletteChanged: _artGen++
  onRaisedPaletteChanged: _artGen++
  onSolidPaletteChanged: _artGen++
  onThemeColorsChanged: _artGen++
  onBackdropChanged: _artGen++
  function _cachedSvg(cacheKey, build) {
    var gen = root._artGen
    var store = root._svgStore
    if (store.gen !== gen || store.count >= 256) {
      store.map = {}
      store.count = 0
      store.gen = gen
    }
    var hit = store.map[cacheKey]
    if (hit !== undefined) return hit
    var val = root.svgSource(build())
    store.map[cacheKey] = val
    store.count++
    return val
  }

  function kindIconSource(entry, raised) {
    var kind = Model.fileKind(entry)
    var ext = entry.dir ? "" : entry.ext
    var pal = raised ? root.raisedPalette : root.artPalette
    if (kind === "audio") return root.svgSource(Model.kindArt(kind, ext, String(entry.name || ""), pal))
    var ck = "k|" + (raised ? "1" : "0") + "|" + kind + "|" + ext
    return root._cachedSvg(ck, function() { return Model.kindArt(kind, ext, "", pal) })
  }
  // A folder's own icon on the dock, from its freedesktop name.
  function folderIconSource(icon) {
    var pal = root.solidPalette
    var key = String(icon || "folder")
    return root._cachedSvg("f|" + key, function() {
      if (key === Model.DRIVE_ICON) return Model.driveArt(pal)
      return Model.folderArt(Model.placeGlyph(key), pal, true)
    })
  }

  // A tailnet machine on the dock, in the same paper as a folder there.
  function deviceIconSource(os) {
    var pal = root.solidPalette
    var key = String(os || "")
    var font = Style.font.family
    return root._cachedSvg("d|" + key + "|" + font, function() {
      return Model.deviceArt(Model.osGlyph(key), Object.assign({ glyphFont: font }, pal))
    })
  }

  function layoutMarkSource(mode, fallbackColor) {
    var m = String(mode || "")
    var color = Model.layoutColor(m, root.themeColors, root.backdrop) || root.css(fallbackColor)
    return root._cachedSvg("l|" + m + "|" + color, function() { return Model.layoutMark(m, color) })
  }

  function agentSpinnerSource(color) {
    var c = root.css(color)
    return root._cachedSvg("s|" + c, function() { return Model.agentSpinnerSvg(c) })
  }

  function fileUrl(path) {
    return "file://" + String(path).split("/").map(encodeURIComponent).join("/")
  }

  // { key: true } of the thumbnails that are ready, gathered in batches so
  // a folder full of cached ones updates the views once.
  property var thumbs: ({})
  property var thumbsPending: []
  function thumbReady(key) {
    root.thumbsPending.push(key)
    if (!thumbsFlush.running) thumbsFlush.start()
  }
  Timer {
    id: thumbsFlush
    interval: 80
    onTriggered: {
      var next = Object.assign({}, root.thumbs)
      root.thumbsPending.forEach(function(k) { next[k] = true })
      root.thumbsPending = []
      root.thumbs = next
    }
  }

  // Where FileThumb looks, in order: the file's thumbnail, then its kind's icon.
  function thumbSources(entry, raised) {
    var out = []
    var key = root.thumbKey(entry)
    if (root.thumbs[key]) out.push("file://" + root.thumbDir + key + ".png")
    out.push(root.kindIconSource(entry, raised))
    return out
  }

  // For a drag's picture.
  function fileIconSource(entry) {
    return root.thumbSources(entry)[0]
  }

  // ---- dropping files ----------------------------------------------------

  // { desktop id: [mime, ...] }, loaded lazily on first file drag and
  // refreshed when apps come and go thereafter.
  property var appMimes: ({})
  property bool _mimesLoaded: false
  readonly property int appsRevision: DesktopEntries.applications.values.length
  onAppsRevisionChanged: {
    if (root._mimesLoaded && !mimesProc.running) mimesProc.running = true
  }
  function ensureMimes() {
    if (root._mimesLoaded || mimesProc.running) return
    root._mimesLoaded = true
    mimesProc.running = true
  }
  Process {
    id: mimesProc
    running: false
    command: ["bash", Qt.resolvedUrl("scripts/app-mimes.sh").toString().replace(/^file:\/\//, "")]
    stdout: StdioCollector { id: mimesOut; onStreamFinished: root.appMimes = Model.parseAppMimes(mimesOut.text) }
  }

  // The types of the files a drag carries, looked up when it comes over
  // the dock: { paths: [...], mimes: [...] } of the last lookup.
  property var dropTypes: ({ key: "", mimes: [] })
  function probeDrop(paths) {
    root.ensureMimes()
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

  // ---- drives --------------------------------------------------------------

  // Mounted filesystems of plugged-in disks (Model.parseDrives), as folders
  // with the shared options. Omarchy mounts them; the mount table changing
  // reads the disks again.
  property var drives: []
  property string _lastDriveJson: ""
  readonly property var driveFolders: root.config.drives ? root.drives.map(function(d) {
    return Object.assign({ icon: Model.DRIVE_ICON }, root.config.driveFolder, d)
  }) : []
  Process {
    id: driveProc
    command: ["lsblk", "-J", "-l", "-p", "-o", "PATH,PKNAME,TYPE,LABEL,MOUNTPOINT,HOTPLUG"]
    // Unchanged, the drives keep their icons (a popup may be open on one).
    stdout: StdioCollector {
      id: driveOut
      onStreamFinished: {
        var txt = String(driveOut.text || "")
        if (txt === root._lastDriveJson) return
        root._lastDriveJson = txt
        var next = Model.parseDrives(txt)
        if (JSON.stringify(next) !== JSON.stringify(root.drives)) root.drives = next
      }
    }
  }
  Process {
    running: root.config.drives
    command: ["findmnt", "--poll", "-n", "-o", "ACTION"]
    onRunningChanged: if (running) driveRead.restart()
    stdout: SplitParser { onRead: driveRead.restart() }
  }
  Timer {
    id: driveRead
    interval: 300
    onTriggered: { driveProc.running = false; driveProc.running = true }
  }

  // Unmounts the drive's disk, locks it if encrypted, powers it off; a
  // notification says when it can be pulled out, or why not.
  function eject(drive) {
    Quickshell.execDetached(["bash", Qt.resolvedUrl("scripts/eject.sh").toString().replace(/^file:\/\//, ""),
      drive.disk, root.t("drive.ejected", drive.name), root.t("drive.ejectFailed", drive.name)])
  }

  // name: "sort", "view" or "display", for every drive.
  function setDriveOption(name, value) {
    root.writeConfig(function(raw) {
      raw.driveFolder = Object.assign({}, root.config.driveFolder)
      raw.driveFolder[name] = value
    })
  }

  // ---- tailnet -------------------------------------------------------------

  // The tailnet's online machines while Tailscale runs (Model.parseTailnet).
  // Queries tailscaled's local Unix socket directly when available (fast, no
  // Go CLI startup) and falls back to `tailscale status --json`.
  property var tailnet: ({ devices: [], fileSharing: false })
  property string _lastTailnetJson: ""
  function refreshTailnet() {
    if (!root.config.tailnet || tailnetProc.running) return
    tailnetProc.running = true
  }
  Process {
    id: tailnetProc
    command: ["sh", "-c",
      "if [ -S /run/tailscale/tailscaled.sock ] && command -v curl >/dev/null 2>&1; then "
      + "curl -fsS --max-time 2 --unix-socket /run/tailscale/tailscaled.sock http://local-tailscaled.sock/localapi/v0/status; "
      + "else exec tailscale status --json; fi"]
    // Unchanged, the group keeps its icons (a drag may be resting on one).
    stdout: StdioCollector {
      id: tailnetOut
      onStreamFinished: {
        var txt = String(tailnetOut.text || "")
        if (txt === root._lastTailnetJson) return
        root._lastTailnetJson = txt
        var next = Model.parseTailnet(txt)
        if (JSON.stringify(next) !== JSON.stringify(root.tailnet)) root.tailnet = next
      }
    }
    onExited: function(code) {
      if (code !== 0 && root.tailnet.devices.length) {
        root._lastTailnetJson = ""
        root.tailnet = Model.parseTailnet("")
      }
    }
  }
  Timer {
    interval: 60000
    repeat: true
    running: root.config.tailnet && root.displayAwake
    triggeredOnStart: true
    onTriggered: root.refreshTailnet()
  }

  // Omarchy's Files opens a machine over sftp; without it a click copies.
  property bool hasFiles: false
  Process {
    running: true
    command: ["bash", "-c", "command -v folio"]
    onExited: function(code) { root.hasFiles = code === 0 }
  }

  function openDevice(device) {
    Quickshell.execDetached(["folio", "sftp://" + device.dns + "/"])
  }

  // No paths: Omarchy's sender asks which files.
  function sendTo(device, paths) {
    if (!paths || !paths.length) Quickshell.execDetached(["omarchy-tailscale-send", device.dns])
    else Quickshell.execDetached(["bash", Qt.resolvedUrl("scripts/tailnet-send.sh").toString().replace(/^file:\/\//, ""), device.dns].concat(paths))
  }

  function copyText(text) {
    if (text) Quickshell.execDetached(["wl-copy", "--", text])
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
  property string settingsPage: "appearance"
  onSettingsOpenChanged: if (settingsOpen) iconSet.refreshSets()

  IpcHandler {
    target: "spacedock"
    function settings(): void { root.settingsOpen = !root.settingsOpen }
    function settingsPage(page: string): void {
      root.settingsPage = page
      if (settingsLoader.item) settingsLoader.item.page = page
      root.settingsOpen = true
    }
    // hooks/agent-hook: agent <session> <working|waiting|done|end> <pid,pid,...>
    function agent(session: string, state: string, pids: string): void { root.reportAgent(session, state, pids) }
  }

  // Loaded on demand so the 600-line settings UI holds zero RAM while closed.
  Loader {
    id: settingsLoader
    active: root.settingsOpen
    sourceComponent: Component {
      SettingsPanel {
        dock: root
        page: root.settingsPage
        onPageChanged: root.settingsPage = page
      }
    }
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
