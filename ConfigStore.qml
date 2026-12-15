import QtQuick
import Quickshell
import Quickshell.Io

// Serialize saves, workspace moves and external edits. Slider changes share
// one pending patch. The previous good snapshot survives an unreadable file.
Item {
  id: store

  readonly property string path: Quickshell.env("HOME") + "/.config/omarchy/spacedock.json"
  readonly property string script: decodeURIComponent(Qt.resolvedUrl("scripts/state.py").toString().replace(/^file:\/\//, ""))
  // Do not probe optional services before reading the user's preferences.
  property bool loaded: false
  property var saved: ({ agentIcons: false, agentStatus: false, drives: false, tailnet: false, trash: false, folders: [] })
  property var value: saved
  property string revision: ""
  property var pending: ({})
  property var moving: []
  property var request: null
  property bool reloadDue: true
  property var pendingCallbacks: []
  property var savingCallbacks: []
  property int retries: 0
  property string awaiting: ""
  signal moveFinished(bool success)
  signal failed()

  function change(patch, callback) {
    if (!revision || moving.length) { failed(); return false }
    pending = Object.assign({}, pending, patch)
    if (callback) pendingCallbacks.push(callback)
    value = Object.assign({}, value, patch)
    flush.restart()
    return true
  }

  function move(ids, pins) {
    if (!revision || moving.length) return false
    moving = ids
    if (pins) pending = Object.assign({}, pending, { pins: pins })
    pump()
    return true
  }

  function hasPending() {
    return moving.length || pendingCallbacks.length || Object.keys(pending).length
  }

  function pump() {
    if (request || worker.running || retry.running) return
    if (awaiting) {
      request = { op: "read", ticket: awaiting }
      reloadDue = false
    } else if (hasPending()) {
      request = { op: moving.length ? "move" : "save", ids: moving, revision: revision, changes: pending }
      pending = {}
      savingCallbacks = pendingCallbacks
      pendingCallbacks = []
    } else if (reloadDue) {
      request = { op: "read" }
      reloadDue = false
    } else return
    worker.running = true
    if (!worker.running) Qt.callLater(checkStopped)
  }

  function checkStopped() {
    if (request && !worker.running) finish(75, "")
  }

  function finish(code, output) {
    var job = request
    if (!job) return
    request = null
    var result = null
    if (code === 0 || code === 75) {
      try { result = JSON.parse(output) } catch (e) {}
    }
    // A claimed move can finish long after the worker times out. Poll
    // its ticket, never submit the move again or signal failure early.
    if (code === 75 && (awaiting || (result && result.waiting))) {
      if (job.op === "move") awaiting = result.waiting
      reloadDue = true
      retries = Math.min(10, retries + 1)
      retry.restart()
      return
    }
    var callbacks = savingCallbacks
    savingCallbacks = []
    // A busy writer or an unfinished compositor transaction can clear
    // without another file change. Retry reads only, never replay a move.
    var pendingEdit = hasPending()
    if (code === 75 && job.op === "read" && !pendingEdit && retries < 3) {
      reloadDue = true
      retries++
      retry.restart()
      return
    }
    retries = 0
    retry.stop()
    if (awaiting) {
      awaiting = ""
      retries = 0
      retry.stop()
      var ok = !!(result && result.revision && result.moved)
      moving = []
      revision = result && result.revision || ""
      if (revision) saved = result.value
      else reloadDue = true
      value = saved
      moveFinished(ok)
      if (ok) store.deliver(callbacks)
      Qt.callLater(store.pump)
      return
    }
    var reading = job.op === "read"
    var changed = reading && result && result.revision !== revision
    if (!result || !result.revision || (changed && pendingEdit)) {
      // A stale local change must not be replayed against a newer file.
      var wasMoving = moving.length > 0
      var notify = !reading || !!revision || wasMoving
      moving = []
      pending = {}
      pendingCallbacks = []
      revision = ""
      value = saved
      reloadDue = reloadDue || !reading || !!result || (code === 75 && pendingEdit)
      if (wasMoving) moveFinished(false)
      else if (notify) failed()
      else console.warn("[spacedock] Cannot read spacedock.json. Settings are read-only.")
    } else {
      revision = result.revision
      if (changed) saved = value = result.value
      if (!reading) {
        saved = Object.assign({}, saved, job.changes)
        if (job.op === "move") {
          if (result.value) saved = result.value
          value = saved
          moving = []
          moveFinished(true)
        }
        // Each callback observes its own committed batch, even when a
        // later edit is already visible in the optimistic value.
        store.deliver(callbacks)
      }
    }
    loaded = true
    Qt.callLater(store.pump)
  }

  function deliver(callbacks) {
    for (const done of callbacks) {
      try { done(saved) } catch (error) { console.warn("[spacedock] Save callback failed", error) }
    }
  }

  Component.onCompleted: pump()
  Timer { id: retry; interval: 300 * store.retries; onTriggered: store.pump() }
  Timer { id: flush; interval: 75; onTriggered: store.pump() }
  FileView {
    path: store.path
    preload: false
    blockAllReads: true
    printErrors: false
    watchChanges: true
    onFileChanged: { store.reloadDue = true; flush.restart() }
  }
  Process {
    id: worker
    command: ["/usr/bin/timeout", "-k", "2", "8", "/usr/bin/python3", "-I", "-S", store.script]
    stdinEnabled: true
    onStarted: write(JSON.stringify(store.request) + "\n")
    onRunningChanged: if (!running) Qt.callLater(store.checkStopped)
    stdout: StdioCollector { id: reply; waitForEnd: true }
    onExited: function(code) { store.finish(code, reply.text) }
  }
}
