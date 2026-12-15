import QtQuick
import Quickshell
import Quickshell.Io
import "Dock" as Dock

// Keep Omarchy's own AppGrid, AppLibrary, search and launch utility. Only
// intercept the dock actions, so the grid cannot launch or pin a real app.
ShellRoot {
  id: harness
  Dock.Spacedock { id: dock }
  QtObject {
    id: actions
    property var shell: null
    property var appLibrary: dock.appLibrary
    property var config: dock.config
    property string pinned: ""
    property string launched: ""
    property string dropped: ""
    function pinnedAt(key) { return key === pinned ? "shelf" : "" }
    function pin(key, ws) { pinned = ws ? key : "" }
    function launch(key) { launched = key }
    function gridDragMove() {}
    function gridDragEnd() {}
    function dropFromGrid(screen, x, y, key) { dropped = key }
  }
  function checkChat(grid) {
    const key = "org.telegram.desktop"
    const index = grid.apps.findIndex(e => e.name === "Chat")
    const chat = grid.apps[index]
    if (!chat || chat.id !== key || dock.entry(key)?.name !== "Chat") throw Error("missing Chat")
    actions.launched = actions.dropped = ""
    grid.dock.setPinned(chat.id, true)
    if (actions.pinned !== key || !grid.dock.isPinned(key) || grid.dock.isPinned("org.telegram"))
      throw Error("wrong pin " + actions.pinned)
    grid.dock.setPinned(chat.id, false)
    if (actions.pinned) throw Error("failed to unpin Chat")
    grid.launch(index)
    grid.open()
    grid.dragTo(chat, Qt.point(10, 10))
    grid.dropDrag()
    if (actions.launched !== key || actions.dropped !== key)
      throw Error("wrong launch or drop " + actions.launched + " " + actions.dropped)
    grid.open()
  }
  Process {
    id: writer
    onExited: function(code) { if (code) throw Error("fixture write failed") }
  }
  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/launched"
    watchChanges: true
    onFileChanged: reload()
  }
  Image {
    id: icon
    width: 64
    height: 64
    sourceSize: Qt.size(128, 128)
    fillMode: Image.PreserveAspectFit
  }
  Timer {
    running: true
    repeat: true
    interval: 50
    property int step: 0
    property int settled: 0
    onTriggered: {
      if (!dock.fsWatchOk || !dock.entry("Fixture") || !dock.appLibrary) return
      const host = dock.children.find(c => c instanceof Dock.AppGridHost)
      if (step === 0) {
        host.dock = actions
        host.toggle()
        step++
        return
      }
      const grid = host.children.find(c => c instanceof Loader && c.item?.setFilter)?.item
      if (!grid) return
      if (step === 1) {
        if (grid.apps.some(e => e.name === "Other")) throw Error("unexpected second app")
        harness.checkChat(grid)
        writer.exec(["cp", "other-app", "data/applications/org.telegram.desktop"])
        step++
      } else if (step === 2 && grid.apps.some(e => e.name === "Other")) {
        // Wait until Quickshell's directory and startup rescans have settled.
        if (++settled < 40) return
        harness.checkChat(grid)
        if (grid.apps.find(e => e.name === "Other").id !== "org.telegram") throw Error("wrong Other id")
        grid.setFilter("Updated")
        if (grid.apps.length) throw Error("unexpected search hit")
        dock.launch("Editor")
        writer.exec(["cp", "edited", "data/applications/Fixture.desktop"])
        step++
      } else if (step === 3 && dock.entry("Fixture")?.name === "Updated" && calls.text().trim()) {
        // The open grid must apply the current query without a manual rebuild.
        icon.source = grid.appLibrary.iconSource(grid.apps[0]?.icon)
        if (grid.apps.length !== 1 || grid.apps[0].name !== "Updated" || icon.paintedWidth !== 64
            || icon.paintedHeight !== 64 || dock.iconFor("Fixture") !== String(icon.source))
          throw Error("stale open grid")
        for (const term of ["Painter", "canvas", "Illustrator"]) {
          grid.setFilter(term)
          if (grid.apps.length !== 1 || grid.apps[0].id !== "Fixture") throw Error("missing " + term)
        }
        writer.exec(["cp", "edited-tui", "data/applications/Editor.desktop"])
        step++
      } else if (step === 4 && dock.entry("Editor")?.revision) {
        if (grid.appLibrary.iconSource(grid.apps[0]?.icon) !== String(icon.source))
          throw Error("editing Editor invalidated Fixture's icon")
        // Change the aspect ratio without changing the icon path. Keep the
        // first image cached until the edited entry reaches the open grid.
        writer.exec(["bash", "-ec",
          "echo '<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"64\"><rect width=\"32\" height=\"64\"/></svg>' > changed.svg && "
          + "echo StartupWMClass=Portrait >> data/applications/Fixture.desktop"])
        step++
      } else if (step === 5 && dock.entry("Fixture")?.startupClass === "Portrait") {
        icon.source = grid.appLibrary.iconSource(grid.apps[0]?.icon)
        if (icon.paintedWidth !== 32 || icon.paintedHeight !== 64 || dock.iconFor("Fixture") !== String(icon.source))
          throw Error("stale SVG after in-place edit")
        grid.setFilter("")
        grid.close()
        writer.exec(["cp", "later", "data/applications/Fixture.desktop"])
        step++
      } else if (step === 6 && dock.entry("Fixture")?.icon === "latest") {
        grid.open()
        const app = grid.apps.find(e => e.id === "Fixture")
        if (!app || app.icon !== "latest" || app.name !== "Renamed") throw Error("stale reopened grid")
        grid.setFilter("canvas")
        if (grid.apps.length) throw Error("stale keywords")
        dock.launch("Editor")
        step++
      } else if (step === 7 && calls.text().trim().split("\n").length === 2) {
        console.log("SPACEDOCK_POPUPS_OK")
        Qt.quit()
      }
    }
  }
}
