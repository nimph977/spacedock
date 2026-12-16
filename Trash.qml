import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "Model.js" as Model

// One GIO monitor for all screens, including Trash on mounted volumes.
Item {
  id: trash

  required property var dock
  readonly property bool watching: dock.config.trash && dock.displayAwake
  property int count: -1
  property int revision: 0
  property bool current: false
  property var ticket: null
  readonly property bool busy: operation.active || recovery.active
  readonly property bool recoveryIncomplete: recovery.failed
  readonly property string icon: dock.svgSource(Model.trashArt(count > 0 || recoveryIncomplete, dock.iconPalette))
  readonly property string scripts: decodeURIComponent(Qt.resolvedUrl("scripts/").toString().replace(/^file:\/\//, ""))

  // A failed exec can produce neither started nor exited. Gate writes on
  // started, and release the request even if the program never starts.
  component Job: Process {
    id: job
    property bool active: false
    property string input: ""
    property Timer startup: Timer {
      interval: 2000
      onTriggered: {
        job.running = false
        job.finish(-1)
      }
    }
    signal done(int code)

    function start(args, input = "") {
      command = args
      job.input = input
      active = true
      startup.restart()
      running = true
    }
    function finish(code) {
      if (!active) return
      startup.stop()
      active = false
      input = ""
      done(code)
    }
    onStarted: {
      startup.stop()
      if (active && input) write(input + "\n")
    }
    onExited: function(code, status) { finish(status === 0 ? code : -1) }
  }

  // Invalidate before debouncing. Even an in-flight count or snapshot of
  // exactly the same size belongs to the previous revision.
  function changed() {
    current = false
    ticket = null
    ++revision
    if (watching) refresh.restart()
  }
  Component.onCompleted: monitor.running = watching
  onWatchingChanged: {
    if (watching && recovery.failed) recovery.pending = true
    changed()
    monitor.running = watching
  }
  Process {
    id: monitor
    command: ["stdbuf", "-oL", "gio", "monitor", "--dir=trash:///"]
    onRunningChanged: trash.changed()
    stdout: SplitParser { onRead: trash.changed() }
  }
  Timer {
    id: refresh
    interval: 180
    onTriggered: {
      if (!trash.watching || trash.busy) return
      if (query.active) return restart()
      if (recovery.pending) {
        recovery.start(trash.helper("recover", 5))
        return
      }
      query.revision = trash.revision
      query.start(["/usr/bin/timeout", "-k", "1", "5", "gio", "info", "-a", "trash::item-count", "trash:///"])
    }
  }
  Job {
    id: query
    property int revision
    stdout: StdioCollector { id: info; waitForEnd: true }
    onDone: function(code) {
      if (!trash.watching || revision !== trash.revision) return
      trash.count = code === 0 ? Model.trashCount(info.text) : -1
      trash.current = trash.count >= 0
    }
  }
  // Recover from a failed read or a monitor lost on a GVfs restart.
  Timer {
    running: trash.watching && (!monitor.running || trash.count < 0 || recovery.failed)
    interval: 30000
    repeat: true
    onTriggered: {
      if (!monitor.running) monitor.running = true
      if (recovery.failed) recovery.pending = true
      trash.changed()
    }
  }

  function helper(action, seconds) {
    return ["/usr/bin/timeout", "-k", "2", String(seconds), "/usr/bin/python3", "-BI", scripts + "trash.py", action]
  }

  // An interrupted rename may hide the last item from GVfs. Repair even
  // an apparently empty basket on startup and after an interrupted worker.
  Job {
    id: recovery
    property bool pending: true
    property bool failed: false
    onDone: function(code) {
      pending = false
      if (code !== 0 && !failed) trash.notify("trash.recoveryFailed")
      failed = code !== 0
      trash.changed()
    }
  }

  // Only enumerate when someone asks for the menu. The list never crosses
  // into QML. The helper must reproduce its digest before deleting anything.
  function prepare() {
    if (!watching || !current || count <= 0 || busy || (ticket && ticket.digest)) return
    if (!monitor.running) { ticket = { digest: "" }; return }
    // A previous menu's scan may still be finishing after a monitor event.
    scan.requested = revision
    if (scan.active) return
    ticket = null
    scan.revision = revision
    scan.start(helper("snapshot", 5).concat([String(count)]))
  }
  Job {
    id: scan
    property int requested: -1
    property int revision
    stdout: StdioCollector { id: result; waitForEnd: true }
    onDone: function(code) {
      if (revision !== trash.revision) {
        if (requested === trash.revision) Qt.callLater(trash.prepare)
        return
      }
      var digest = result.text.trim()
      trash.ticket = { digest: code === 0 && /^[a-f0-9]{64}$/.test(digest) ? digest : "" }
    }
  }

  function notify(key, first, second) {
    Quickshell.execDetached(["omarchy-notification-send", dock.t(key, first, second)])
  }

  // Resolve the default at click time so changing file managers works live.
  function open(restore) {
    if (opener.active) return
    opener.start(["/usr/bin/timeout", "-k", "1", "10", "/usr/bin/python3", "-BI", scripts + "open-trash.py"]
      .concat(restore ? ["--restore"] : []))
  }
  Job {
    id: opener
    onDone: function(code) {
      if (code !== 0) trash.notify(code === 3 ? "trash.folioMissing" : "trash.openFailed")
    }
  }

  function move(paths) {
    if (!Array.isArray(paths) || !paths.length || paths.length > 4096 || busy || !watching || count < 0) return false
    var data = JSON.stringify(paths)
    if (data.length > 512 * 1024) return false
    changed()
    operation.emptying = false
    operation.start(helper("move", 120), data)
    return true
  }

  function empty(confirmed) {
    if (busy || !watching || !monitor.running || !current || count <= 0
        || !confirmed || confirmed !== ticket || !confirmed.digest) return
    changed()
    operation.emptying = true
    operation.start(helper("empty", 60).concat([String(count)]), confirmed.digest)
  }

  Job {
    id: operation
    property bool emptying
    stdinEnabled: true
    stdout: StdioCollector { id: progress; waitForEnd: true }
    onDone: function(code) {
      if (emptying && code !== 0) recovery.pending = true
      trash.changed()
      if (code === 0) return
      if (!emptying) return trash.notify("trash.moveFailed")
      // The helper flushes each successful unlink/rmdir before continuing.
      // A hard timeout may have prevented the last update from arriving.
      var last = /(?:^|\n)(\d{1,4}) (\d{1,4})$/.exec(progress.text.trim())
      if (last && +last[1] > 0 && +last[1] <= +last[2] && +last[2] <= 4096)
        return trash.notify(code === 3 ? "trash.partial" : "trash.interruptedAfter",
          Commons.I18n.formatNumber(+last[1]), Commons.I18n.formatNumber(+last[2]))
      trash.notify(code === 2 ? "trash.changed" : code === 1 ? "trash.emptyFailed" : "trash.interrupted")
    }
  }
}
