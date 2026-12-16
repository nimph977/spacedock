pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Io

// One shared inotifywait. Keep the old watches alive until their replacement
// confirms installation, so navigating a folder leaves state and app edits covered.
Item {
  id: watch

  required property var directories
  required property string stateDir
  required property string layoutDir
  property var active: null
  property var starting: null
  property bool ready: false
  property var missing: []
  property var invalidated: []
  property bool interrupted: false
  signal changed(string path)
  signal installed(string directory, bool replaced)

  readonly property string signature: JSON.stringify(directories)
  onSignatureChanged: restart()
  Component.onCompleted: restart()

  function restart(path) {
    if (path && !invalidated.includes(path)) invalidated.push(path)
    ready = false
    if (starting) {
      starting.cancel()
      starting = null
    }
    retry.stop()
    if (!start.running) start.start()
  }

  function activate(job) {
    const previous = active
    active = job
    starting = null
    missing = job.plan.missing.map(i => job.paths[i])
    const changedPaths = invalidated
    const reconcile = interrupted
    invalidated = []
    interrupted = false
    ready = true
    retry.interval = 1000
    // Reconcile new or replaced paths, including descendants. Navigating
    // between levels should leave unrelated closed stacks idle.
    for (const dir of job.paths) {
      const replaced = reconcile || changedPaths.some(path => dir === path || dir.startsWith(path + "/"))
      if (replaced || !previous || !previous.paths.includes(dir)) installed(dir, replaced)
    }
    if (previous) previous.cancel()
  }

  function failed(job) {
    // A gap without an active observer can hide any edit, including an
    // in-place launcher or layout write that leaves the directory unchanged.
    if (active === job) active = null
    if (!active) interrupted = true
    if (starting === job) starting = null
    job.cancel()
    ready = false
    if (!starting && !start.running) retry.restart()
  }

  Timer {
    id: start
    interval: 150
    onTriggered: {
      watch.starting = watch.active === first ? second : first
      watch.starting.begin()
    }
  }
  Timer {
    id: retry
    interval: 1000
    onTriggered: {
      interval = Math.min(60000, interval * 2)
      watch.restart()
    }
  }

  Observer { id: first }
  Observer { id: second }
  component Observer: LatestProcess {
    id: job
    property var paths: []
    property var plan: null
    property string snapshot: ""
    property bool verified: false

    function begin() {
      paths = watch.directories
      plan = null
      snapshot = ""
      verified = false
      const script = decodeURIComponent(Qt.resolvedUrl("scripts/folder-watch.py").toString().replace(/^file:\/\//, ""))
      probe.submit(["timeout", "-k", "0.3", "3", "python3", "-BIS", script, "--two-phase", watch.stateDir, watch.layoutDir].concat(paths))
    }
    function cancel() {
      probe.submit(null)
      submit(null)
    }

    // Recheck the inode map in the same helper after inotifywait has attached.
    // A link or a missing directory may have changed during installation itself.
    property LatestProcess probe: LatestProcess {
      stdinEnabled: true
      stdout: SplitParser {
        onRead: function(line) {
          if (!probe.current || watch.starting !== job) return
          if (job.plan) {
            job.verified = line === job.snapshot
            return
          }
          job.snapshot = line
          try { job.plan = JSON.parse(line) }
          catch (error) { watch.failed(job); return }
          job.submit(["/usr/bin/env", "LC_ALL=C", "inotifywait", "-m",
            "-e", "create,delete,moved_to,moved_from,close_write,move_self,delete_self,unmount",
            "--no-newline", "--format", "%e:%w%f%0", "--"].concat(Object.values(job.plan.nodes)))
        }
      }
      onDone: function(ok) {
        if (watch.starting !== job) return
        if (!ok || !job.plan) watch.failed(job)
        else if (job.verified) watch.activate(job)
        else watch.restart()
      }
    }

    stderr: SplitParser {
      onRead: function(line) {
        if (job.current && watch.starting === job && line === "Watches established.") probe.write("\n")
      }
    }
    stdout: SplitParser {
      splitMarker: "\u0000"
      onRead: function(line) {
        if (!job.current || !job.plan) return
        const colon = line.indexOf(":")
        if (colon < 0) return
        const event = line.slice(0, colon)
        const full = line.slice(colon + 1)
        const affected = job.plan.guards[full.replace(/\/$/, "") || "/"]
        if (affected && !event.includes("CLOSE_WRITE")) {
          for (const i of affected) watch.restart(job.paths[i])
        }
        if (/MOVE_SELF|DELETE_SELF|UNMOUNT/.test(event)) return
        // inotify reports one name even when several views use this inode.
        const slash = full.lastIndexOf("/")
        const routes = job.plan.routes[full.slice(0, slash) || "/"]
        if (routes) {
          for (const i of routes) watch.changed((job.paths[i] === "/" ? "" : job.paths[i]) + full.slice(slash))
        }
      }
    }
    onDone: watch.failed(job)
  }
}
