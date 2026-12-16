import QtQuick
import Quickshell.Io
import "Model.js" as Model

// Shared by the dock icon and by every level below it. Only a closed stack
// needs a three-entry snapshot. A closed plain folder needs no work at all.
Item {
  id: files

  required property var dock
  required property string path
  required property string sort
  required property int limit

  property var result: null
  property var previous: null
  readonly property var entries: result ? result.items : []
  readonly property string directory: path.replace(/\/+$/, "") || "/"
  readonly property bool missingWatch: !!dock && (dock.unwatchedDirs || []).includes(directory)
  readonly property string source: JSON.stringify([path, sort])
  readonly property string script: decodeURIComponent(Qt.resolvedUrl("scripts/list-folder.py").toString().replace(/^file:\/\//, ""))

  // Read the properties directly: a derived binding can still have the
  // previous limit when onLimitChanged starts a new scan.
  function request() { return JSON.stringify([path, sort, limit]) }
  function refresh() {
    dirty.stop()
    // A closed stack can wait for the watch to attach. Its installation
    // notification starts the first scan. The timer also covers a failed
    // or slow watch. Never delay opening a popup.
    if (limit === 3 && !scan.group && !dock?.fsWatchOk) dirty.start()
    else readDirectory()
  }
  function readDirectory(immediate) {
    scan.submit(Model.listCommand(script, path, sort, limit), request(), immediate)
  }
  // Launch the full popup scan immediately before the overlay builds so the
  // helper runs in parallel with QML constructing DockOverlay and FolderPopup.
  function openNow() {
    dirty.stop()
    previous = null
    thumbs.submit(null)
    var req = JSON.stringify([path, sort, Model.SHOWN_MAX])
    scan.submit(Model.listCommand(script, path, sort, Model.SHOWN_MAX), req, true)
  }

  function reset() {
    dirty.stop()
    result = null
    previous = null
    thumbs.submit(null)
    refresh()
  }

  // Throttle instead of restarting the timer on every write: a busy
  // directory must still make progress while changes keep arriving.
  Timer {
    id: dirty
    interval: files.limit === 3 && !scan.group ? 500 : 250
    onTriggered: files.readDirectory()
  }
  Connections {
    target: files.limit ? files.dock : null
    function onFolderDirty(dir) {
      if (dir !== files.directory) return
      if (dirty.running && !scan.group && files.dock.fsWatchOk) files.refresh()
      else if (!dirty.running) dirty.start()
    }
  }
  Timer {
    interval: 60000
    repeat: true
    running: files.limit > 0 && (!files.dock.fsWatchOk || files.missingWatch) && files.dock.displayAwake
    onTriggered: files.refresh()
  }

  onSourceChanged: reset()
  onLimitChanged: {
    previous = null
    if (limit === 3 && result && !result.failed) {
      // Closing a popup only needs another scan if a refresh was pending.
      result = Object.assign({}, result, { sample: true, items: entries.slice(0, 3) })
      thumbs.submit(dock.thumbCommand(path, entries), request())
      if (scan.activeRevision !== -1 || scan.queued) refresh()
    } else if (limit === 0) {
      reset()
    } else {
      thumbs.submit(null)
      if ((scan.activeRevision === -1 && !scan.queued) || scan.group !== request()) refresh()
    }
  }
  Component.onCompleted: refresh()

  LatestProcess {
    id: scan
    stdout: StdioCollector { id: output }
    onDone: function(ok) {
      var text = ok ? output.text : ""
      var same = files.previous === text
      var listing = same ? files.result : Model.parseListing(text, files.path, files.limit)
      // Creation can race the check for the nearest existing parent.
      if (files.missingWatch && !listing.failed) files.dock.watchRestoredFolder(files.directory)
      if (same) return
      files.previous = text
      listing.sample = files.limit === 3
      files.result = listing
      thumbs.submit(files.dock.thumbCommand(files.path, files.entries), files.request())
    }
  }

  LatestProcess {
    id: thumbs
    property string resumeKey: ""
    property string readingKey: ""
    onStarted: { resumeKey = ""; readingKey = "" }
    stdout: SplitParser {
      onRead: function(key) {
        if (!thumbs.current) return
        if (key === "stale" && !dirty.running) dirty.start()
        else if (/^reading [a-f0-9]{32}$/.test(key)) thumbs.readingKey = key.slice(8)
        else if (/^more [a-f0-9]{32}$/.test(key)) thumbs.resumeKey = key.slice(5)
        else if (/^[a-f0-9]{32}$/.test(key)) files.dock.thumbReady(key)
      }
    }
    onDone: function(ok) {
      // Navigation cancels the worker. A newer scan of the same view may
      // already have queued a different set of files, which takes priority.
      // On a hard timeout, skip the interrupted source instead of retrying it forever.
      const key = ok ? resumeKey : readingKey
      readingKey = "" // A failed start of the next batch has no started signal.
      if (!key || queued || group !== files.request()) return
      const index = files.entries.findIndex(e => e.key === key)
      if (index >= 0) submit(files.dock.thumbCommand(files.path, files.entries.slice(ok ? index : index + 1)), group)
    }
  }
}
