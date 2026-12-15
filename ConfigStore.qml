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
  property string confirming: ""
  signal moveFinished(bool success)
  signal failed()

  function change(patch, callback) {
    // failed() would discard pin moves whose save is still unconfirmed.
    if (!revision && confirming) return false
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
    if (awaiting || confirming) {
      request = awaiting ? { op: "read", ticket: awaiting, ids: moving }
        : retries ? { op: "read", includeReceipt: true } : { op: "read", saveId: confirming }
      reloadDue = false
    } else if (hasPending()) {
      const job = { op: moving.length ? "move" : "save", ids: moving, revision: revision, changes: pending }
      const id = Date.now().toString(16) + "-" + Math.random().toString(16).slice(2)
      if (moving.length) job.moveId = id
      else job.saveId = id
      request = job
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
    if (request && !worker.running) finish(75, "", true)
  }

  function finish(code, output, workerMissing) {
    var job = request
    if (!job) return
    request = null
    var result = null
    if (code === 0 || code === 75) {
      try { result = JSON.parse(output) } catch (e) {}
    }
    // A worker can disappear after committing. Keep this batch and any
    // later edits separate until a read verifies the exact save receipt.
    if (job.op === "save" && (code !== 0 || !result || !result.revision || result.saveId !== job.saveId)) {
      confirming = job.saveId
      Qt.callLater(store.pump)
      return
    }
    // Either the move reply or its confirmation can be lost. Only poll
    // our own id. The compositor claim blocking us may be another move.
    const moveId = job.moveId || awaiting
    const waitingForMove = moveId && (code !== 0 || !result || result.moveId !== moveId ||
      !result.revision || !result.value || typeof result.moved !== "boolean")
    const waitingForLayouts = code === 75 && result && result.waiting
    // Missing replies say nothing about a commit. Keep its callbacks and
    // newer edits separate until a snapshot includes a receipt or an
    // explicit null. A directory lock can also clear without a file event.
    var checking = !!confirming
    const waitingForSave = checking && (code !== 0 || !result || typeof result.revision !== "string" || !result.revision
      || !result.value || typeof result.value !== "object" || Array.isArray(result.value)
      || (result.saveId !== null && (typeof result.saveId !== "string" || !result.saveId)))
    var pendingEdit = hasPending()
    if (waitingForMove || waitingForLayouts || waitingForSave ||
        (code === 75 && job.op === "read" && !pendingEdit && (!workerMissing || retries < 3))) {
      if (moveId) awaiting = moveId
      reloadDue = true
      retries = Math.min(10, retries + 1)
      // Start with safe defaults even if a previous move still needs a
      // layout refresh. A busy directory alone can keep queuing edits.
      if (retries > 3) {
        if (revision && waitingForSave && (code !== 75 || workerMissing || waitingForLayouts)) {
          revision = ""
          value = saved
        }
        loaded = true
      }
      retry.restart()
      return
    }
    var callbacks = savingCallbacks
    savingCallbacks = []
    retries = 0
    retry.stop()
    if (moveId) {
      awaiting = ""
      moving = []
      revision = result.revision
      value = saved = result.value
      moveFinished(result.moved)
      if (result.moved) store.deliver(callbacks)
      Qt.callLater(store.pump)
      return
    }
    var rejected = checking && result.saveId !== confirming
    const resume = checking && !revision
    confirming = ""
    var reading = job.op === "read" && !checking
    var changed = reading && result && result.revision !== revision
    if (rejected || !result || !result.revision || (changed && pendingEdit)) {
      // A stale local change must not be replayed against a newer file.
      var wasMoving = moving.length > 0
      var notify = !reading || !!revision || wasMoving
      moving = []
      pending = {}
      pendingCallbacks = []
      // A receipt mismatch still gives us the current file for rollback.
      revision = rejected && result.revision || ""
      if (revision) saved = result.value
      else if (!reading || result || (code === 75 && pendingEdit)) reloadDue = true
      value = saved
      if (wasMoving) moveFinished(false)
      else if (notify) failed()
      else console.warn("[spacedock] Cannot read spacedock.json. Settings are read-only.")
    } else {
      revision = result.revision
      if (changed) saved = value = result.value
      if (!reading) {
        saved = result.value || Object.assign({}, saved, job.changes)
        // Restore queued edits before callbacks inspect the visible pins.
        // A queued rotation publishes its pins only after the move.
        if (resume) value = moving.length ? saved : Object.assign({}, saved, pending)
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
  Timer { id: retry; interval: (store.awaiting ? 300 : 250) * store.retries; onTriggered: store.pump() }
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
