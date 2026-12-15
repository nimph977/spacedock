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
      "mv Downloads/Sub saved && cp edited data/applications/Fixture.desktop && mkdir Downloads/Sub && cp edited Downloads/Sub/second"]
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
        dock.setDriveOption("view", "grid")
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
      } else if (step === 3 && names.join() === "second" && dock.entry("Fixture")?.icon === "updated" && harness.refreshes) {
        writer.exec(["bash", "-ec", "mv Downloads/Sub/second saved-second && rmdir Downloads/Sub"])
        step++
      } else if (step === 4 && pop.listing?.failed && dock.unwatchedDirs.includes(harness.home + "/Downloads/Sub")) {
        // Wait until the old inode is gone and the nearest parent is watched.
        writer.exec(["bash", "-ec", "mkdir Downloads/Sub && cp edited Downloads/Sub/third"])
        step++
      } else if (step === 5 && names.join() === "third" && !dock.unwatchedDirs.includes(harness.home + "/Downloads/Sub")) {
        // The new watches must keep working after the reconciliation scan.
        writer.exec(["bash", "-ec", "cp replacement data/applications/Fixture.desktop && cp edited Downloads/Sub/fourth"])
        step++
      } else if (step === 6 && names.length === 2 && names.includes("fourth") && dock.entry("Fixture")?.icon === "replaced") {
        w.toggleFolder(folder(1))
        step++
      } else if (step === 7 && names.join() === "last" && !dock.watchedDirs.includes(harness.home + "/Downloads/Sub")) {
        // The Downloads stack is closed. Replace its entire subtree and
        // the application directory, then edit the new launcher in place.
        writer.exec(["bash", "-ec",
          "mv Downloads saved-root && mkdir Downloads && cp edited Downloads/new-stack && "
          + "mv data/applications old-apps && mkdir data/applications && cp swapped data/applications/Fixture.desktop"])
        step++
      } else if (step === 8 && folder(0).entries[0]?.name === "new-stack" && dock.entry("Fixture")?.icon === "swapped") {
        writer.exec(["cp", "edited", "data/applications/Fixture.desktop"])
        step++
      } else if (step === 9 && dock.entry("Fixture")?.icon === "updated") {
        console.log("SPACEDOCK_POPUPS_OK")
        Qt.quit()
      }
    }
  }
  Timer { id: writeLater; interval: 1100; onTriggered: writer.running = true }
}
