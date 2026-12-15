import QtQuick
import Quickshell.Io

// A hover is advisory. On submission check the files again in the scope
// that will open them, even if the hover succeeded before the drop.
Process {
  id: probe

  required property string appId
  required property var paths
  required property int workspace
  required property int activeWs
  required property int appsRevision
  required property var goTo
  property int revision: -1
  property string result: "pending"
  property bool dropped: false
  readonly property bool accepted: result === "yes" && revision === appsRevision
  readonly property string script: decodeURIComponent(Qt.resolvedUrl("scripts/drop-check.py").toString().replace(/^file:\/\//, ""))
  readonly property string request: JSON.stringify([appId + ".desktop", paths]) + "\n"

  signal finished(bool ok)

  // Keep the entire selection off both exec and uwsm command lines.
  command: ["timeout", "8", "/usr/bin/python3", "-I", script]
  stdinEnabled: true
  stdout: StdioCollector { id: stamp; waitForEnd: true }
  Component.onCompleted: {
    revision = appsRevision
    running = true
  }
  onStarted: write(request)

  function submit(key, files, ws) {
    if (dropped || revision !== appsRevision || key !== appId || ws !== workspace
        || JSON.stringify(files) !== JSON.stringify(paths) || result === "no") return false
    dropped = true
    if (accepted) opener.running = true
    return true
  }

  // Quickshell emits runningChanged(false) without exited on failed start.
  onRunningChanged: if (!running && result === "pending") checked(false)
  onExited: function(code, status) {
    checked(code === 0 && status === 0 && !!stamp.text.trim())
  }
  function checked(ok) {
    if (result !== "pending") return
    result = ok ? "yes" : "no"
    if (!dropped) return
    if (accepted) opener.running = true
    else finish(false)
  }

  property Process launcher: Process {
    id: opener
    // A scope inherits stdin and reports the helper's exit status. Ask the
    // dock about the workspace only after the final MIME check succeeds.
    command: ["timeout", "15", "uwsm-app", "-t", "scope", "--", "/usr/bin/python3", "-I", probe.script, "--launch"]
    stdinEnabled: true
    onStarted: write(probe.request + stamp.text.trim() + "\n")
    property bool authorized: false
    property Timer focusWait: Timer {
      interval: 1200
      onTriggered: opener.respond(false)
    }
    // A dispatch can succeed before Hyprland has switched focus.
    readonly property bool focused: probe.activeWs === probe.workspace
    onFocusedChanged: if (focused && focusWait.running) respond(true)
    function respond(ok) {
      focusWait.stop()
      authorized = ok && probe.accepted
      write(authorized ? "open\n" : "cancel\n")
    }
    stdout: SplitParser {
      onRead: function(line) {
        if (line !== "spacedock-ready" || opener.authorized || opener.focusWait.running) return
        if (probe.workspace === -1) opener.respond(true)
        else if (!probe.accepted || probe.workspace < 1 || probe.goTo(probe.workspace) !== true) opener.respond(false)
        else if (opener.focused) opener.respond(true)
        else opener.focusWait.start()
      }
    }
    onExited: function(code, status) { probe.finish(authorized && code === 0 && status === 0) }
    onRunningChanged: if (!running && !authorized) probe.finish(false)
  }

  function finish(ok) {
    if (!dropped) return
    revision = -1
    dropped = false
    finished(ok)
    probe.destroy()
  }
}
