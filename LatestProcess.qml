import QtQuick
import Quickshell.Io

// A single worker and one replaceable request. A cancelled process can still
// flush stdout, even if the user has since navigated back to the same path.
Process {
  property int revision: 0
  property int activeRevision: -1
  property var queued: null
  property string group: ""
  property bool alive: true
  readonly property bool current: activeRevision === revision
  signal done(bool ok)
  Component.onDestruction: { alive = false; queued = null; activeRevision = -1 }

  // Repeated refreshes of one source may finish and publish the running
  // request. Replacing the source (or omitting the group) cancels it.
  function submit(args, source, immediate) {
    if (!alive) return
    if (!args || !source || source !== group) {
      ++revision
      group = source || ""
      if (running) running = false
    }
    queued = args
    if (immediate && queued && activeRevision === -1 && !running) startNext()
    else Qt.callLater(startNext)
  }

  function startNext() {
    if (!alive || !queued || activeRevision !== -1) return
    activeRevision = revision
    command = queued
    queued = null
    running = true
    if (!running) Qt.callLater(checkStopped)
  }

  // Quickshell reports a failed start through runningChanged without
  // exited. Give a normal exit its chance to supply the real status first.
  onRunningChanged: if (alive && !running) Qt.callLater(checkStopped)
  function checkStopped() {
    if (alive && !running && activeRevision !== -1) finish(false)
  }
  onExited: function(code, status) { if (alive) finish(code === 0 && status === 0) }
  function finish(ok) {
    var deliver = current
    activeRevision = -1
    if (alive) Qt.callLater(startNext)
    if (alive && deliver) done(ok)
  }
}
