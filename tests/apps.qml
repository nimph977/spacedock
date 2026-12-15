import QtQuick
import Quickshell
import Quickshell.Io

// Only the two private XDG application directories are watched in this shell.
ShellRoot {
  id: harness
  readonly property string home: Quickshell.env("HOME")
  readonly property string appId: "org.spacedock.CatalogTest"
  readonly property string target: home + "/applications/" + appId + ".desktop"
  property bool watching: false
  property int step: 0

  AppCatalog {
    id: catalog
    onRevisionChanged: Qt.callLater(harness.sample)
  }
  Process {
    id: watch
    command: ["inotifywait", "-m", "-e", "close_write,moved_to,delete", "--format", "%w%f", "--"]
      .concat(catalog.directories)
    running: true
    stderr: SplitParser {
      onRead: function(line) {
        if (line === "Watches established.") {
          harness.watching = true
          harness.sample()
        }
      }
    }
    stdout: SplitParser { onRead: function(line) { catalog.changed(line) } }
  }
  Process { id: writer }

  readonly property var entry: catalog.entry(appId)
  readonly property string icon: entry ? entry.icon : ""
  readonly property string label: entry ? entry.name : ""
  function sample() {
    if (!watching || !entry) return
    var expected = ["old", "modified", "replaced", "fallback"][step]
    if (icon !== expected || label !== expected) return
    if (step && !entry.revision) return
    if (catalog.windowKey("chrome-" + expected + "__other-Default") !== appId
        || catalog.windowKey("app-" + expected) !== appId) throw Error("missing match " + expected)
    if (step && (catalog.windowKey("chrome-old__home-Default") !== "chrome-old__home-Default"
                 || catalog.windowKey("app-old") !== "app-old")) throw Error("stale match")
    console.log("APP-RESULT", step, label, icon, catalog.revision)
    step++
    if (step === 1) writer.exec(["cp", "--", home + "/modified", target])
    else if (step === 2) writer.exec(["mv", "--", home + "/replaced", target])
    else if (step === 3) writer.exec(["rm", "--", target])
    else Qt.quit()
  }
}
