import QtQuick
import Quickshell
import Quickshell.Io

// Only the two private XDG application directories and their parents are watched.
ShellRoot {
  id: harness
  readonly property string home: Quickshell.env("HOME")
  readonly property string appId: "org.spacedock.CatalogTest"
  readonly property string target: home + "/applications/" + appId + ".desktop"
  readonly property string viewerPath: home + "/applications/Viewer.desktop"
  property bool watching: false
  property int step: 0

  AppCatalog {
    id: catalog
    onRevisionChanged: Qt.callLater(harness.sample)
    onWatchInvalidated: {
      harness.watching = false
      restart.restart()
    }
  }
  Timer {
    id: restart
    running: true
    interval: 60
    onTriggered: watch.submit(["inotifywait", "-m", "-e", "create,close_write,move,delete", "--format", "%w%f", "--"]
      .concat(catalog.watchDirectories))
  }
  LatestProcess {
    id: watch
    stderr: SplitParser {
      onRead: function(line) {
        if (line === "Watches established.") {
          harness.watching = true
          catalog.watchReady()
          harness.sample()
        }
      }
    }
    stdout: SplitParser { onRead: function(line) { catalog.changed(line) } }
  }
  Process { id: writer }

  Component {
    id: probe
    AppDrop {
      appId: harness.appId
      appRevision: catalog.entryRevision(appId)
      workspace: -1
      activeWs: 1
      goTo: function() { return false }
      paths: ["/fixture"]
      command: ["printf", "accepted"]
      onExited: Qt.callLater(harness.sample)
    }
  }
  property var hover: null
  readonly property var entry: catalog.entry(appId)
  readonly property var viewer: catalog.entry("Viewer")
  function checkViewer() {
    var expected = ["/usr/bin/false", "25%", "--open=", "--name=", "two words", "$(touch unexpected)"]
    if (!viewer.runInTerminal || JSON.stringify(viewer.command) !== JSON.stringify(expected))
      throw Error("terminal argv " + JSON.stringify(viewer.command))
    if (catalog.windowKey("myviewer") !== "Viewer") throw Error("lost class match")
  }
  function sample() {
    if (!watching || !entry) return
    if (step === 4) {
      if (!hover.accepted) return
      checkViewer()
      if (catalog.entry("Editor")?.name !== "Local") throw Error("missing local TUI")
      step++
      // Let Quickshell's startup rescans settle before the in-place edits.
      writer.exec(["bash", "-ec", "sleep 2 && cp icon applications/Viewer.desktop && cp edited-editor applications/Editor.desktop"])
      return
    }
    if (step === 5) {
      if (!viewer || viewer.icon !== "other" || !viewer.revision) return
      const editor = catalog.entry("Editor")
      if (!editor?.revision) return
      if (editor.name !== "Local" || !editor.runInTerminal || JSON.stringify(editor.command) !== '["fixture-login-editor","--after"]')
        throw Error("lost local TUI " + JSON.stringify(editor))
      checkViewer()
      if (!hover.accepted) throw Error("unrelated icon edit cancelled a hover")
      step++
      writer.exec(["cp", "--", home + "/unavailable", viewerPath])
      return
    }
    if (step === 6) {
      if (viewer || catalog.edits.Viewer !== null) return
      step++
      writer.exec(["bash", "-ec", "sleep 1 && mv bin/stub bin/new-executable"])
      return
    }
    if (step === 7) {
      if (!viewer || viewer.command[0] !== home + "/bin/new-executable") return
      if (catalog.missing.Viewer) throw Error("restored command is still being polled")
      if (!hover.accepted) throw Error("catalog refresh cancelled a hover")
      console.log("APP-RESTORED")
      step++
      writer.exec(["bash", "-ec", "echo 'MimeType=text/plain;' >> \"$1\"", "bash",
        home + "/system/applications/" + appId + ".desktop"])
      return
    }
    if (step === 8) {
      if (hover.accepted) return
      step++
      writer.exec(["bash", "-ec", "mv applications old && mv replacement applications"])
      return
    }
    var expected = { 0: "old", 1: "modified", 2: "replaced", 3: "fallback", 9: "swapped", 10: "after" }[step]
    if (entry.icon !== expected || entry.name !== expected) return
    if (step && !entry.revision) return
    if (step === 9 && !catalog.edits.Added) return
    if (catalog.windowKey("chrome-" + expected + "__other-Default") !== appId
        || catalog.windowKey("app-" + expected) !== appId) throw Error("missing match " + expected)
    if (step && (catalog.windowKey("chrome-old__home-Default") !== "chrome-old__home-Default"
                 || catalog.windowKey("app-old") !== "app-old")) throw Error("stale match")
    console.log("APP-RESULT", step, entry.name, entry.icon, catalog.revision)
    step++
    if (step === 1) writer.exec(["cp", "--", home + "/modified", target])
    else if (step === 2) writer.exec(["mv", "--", home + "/replaced", target])
    else if (step === 3) writer.exec(["rm", "--", target])
    else if (step === 4) hover = probe.createObject(harness)
    else if (step === 10) writer.exec(["cp", "--", home + "/after", target])
    else Qt.quit()
  }
}
