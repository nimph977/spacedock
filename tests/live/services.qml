import QtQuick
import Quickshell
import Quickshell.Io
import "Dock" as Dock

// Use the real entry point, file watcher, config reader and folder scanner.
ShellRoot {
  id: harness
  readonly property string home: Quickshell.env("HOME")
  property int refreshes: 0

  Dock.Spacedock {
    id: dock
    shell: QtObject {
      property QtObject appLibrary: QtObject {
        function iconSource(icon) { return "" }
        function refreshIcons() { ++harness.refreshes }
      }
    }
  }
  Process {
    id: writer
    command: ["bash", "-ec",
      "cp edited data/applications/Fixture.desktop && cp edited Downloads/Sub/second"]
    onExited: function(code) { if (code) throw Error("fixture write failed") }
  }
  Timer {
    running: true
    repeat: true
    interval: 50
    property int step: 0
    onTriggered: {
      const w = Object.values(dock.dockWindows)[0]
      if (!w || !dock.fsWatchOk || dock.config.folders.length !== 2) return
      function folder(i) { return w.overflowFolder({ kind: "folder", index: i }) }
      if (!step) {
        if (harness.refreshes) throw Error("unnecessary icon scan on startup")
        w.toggleFolder(folder(0))
        step++
        return
      }
      const overlay = w.contentItem.children.find(c => c instanceof Loader && c.item instanceof Dock.DockOverlay)
      if (!overlay) return
      const loader = overlay.item.contentItem.children.find(c => c instanceof Loader && c.item instanceof Dock.FolderPopup)
      if (!loader) return
      const pop = loader.item
      const names = pop.entries.map(e => e.name)
      if (step === 1 && names.includes("Sub")) {
        pop.enter(pop.entries.find(e => e.name === "Sub"))
        step++
      } else if (step === 2 && names.includes("first") && dock.watchedDirs.includes(harness.home + "/Downloads/Sub")) {
        // Wait for installation of the watch on the new level.
        writeLater.start()
        step++
      } else if (step === 3 && names.includes("second") && dock.entry("Fixture")?.icon === "updated" && harness.refreshes) {
        w.toggleFolder(folder(1))
        step++
      } else if (step === 4 && names.join() === "last" && !dock.watchedDirs.includes(harness.home + "/Downloads/Sub")) {
        console.log("SPACEDOCK_POPUPS_OK")
        Qt.quit()
      }
    }
  }
  Timer { id: writeLater; interval: 1100; onTriggered: writer.running = true }
}
