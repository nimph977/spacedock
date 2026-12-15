import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  id: root
  readonly property string home: Quickshell.env("FIXTURE")
  readonly property bool fsWatchOk: watch.ready
  readonly property var unwatchedDirs: watch.missing
  property bool displayAwake: true
  signal folderDirty(string dir)
  function thumbCommand() { return null }
  function watchRestoredFolder(dir) { if (watch.ready && watch.missing.includes(dir)) watch.restart(dir) }

  FolderListing { id: direct; dock: root; path: root.home + "/parent/sub"; sort: "name"; limit: 120 }
  FolderListing { id: alias; dock: root; path: root.home + "/alias"; sort: "name"; limit: 3 }
  FolderWatch {
    id: watch
    stateDir: root.home + "/state"
    layoutDir: ""
    directories: [stateDir, direct.path, alias.path]
    onInstalled: function(dir, replaced) { if (replaced) root.folderDirty(dir) }
    onChanged: function(full) { root.folderDirty(full.slice(0, full.lastIndexOf("/"))) }
  }
  Process {
    id: writer
    workingDirectory: root.home
    onExited: function(code) { if (code) throw Error("Failed to update fixture") }
  }
  Timer {
    property int step: 0
    interval: 30
    repeat: true
    running: true
    onTriggered: {
      if (!watch.ready || watch.missing.length || writer.running) return
      const a = direct.entries.map(e => e.name).join()
      const b = alias.entries.map(e => e.name).join()
      if (step === 0 && a === "first" && b === a) {
        writer.exec(["touch", "parent/sub/second"])
      } else if (step === 1 && a === "first,second" && b === a) {
        writer.exec(["bash", "-ec", "mv parent saved; mkdir -p parent/sub; touch parent/sub/replacement"])
      } else if (step === 2 && a === "replacement" && b === a) {
        writer.exec(["touch", "parent/sub/later"])
      } else if (step === 3 && a === "later,replacement" && b === a) {
        // Replace the intermediate link without changing the configured alias.
        writer.exec(["bash", "-ec", "ln -s other next; mv -T next link"])
      } else if (step === 4 && a === "later,replacement" && b === "new") {
        writer.exec(["touch", "alias/last"])
      } else if (step === 5 && a === "later,replacement" && b === "last,new") {
        console.log("ALIAS_OK")
        Qt.quit()
      } else return
      step++
    }
  }
}
