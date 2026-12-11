import QtQuick
import Quickshell
import "Model.js" as Model

// The apps button's launcher: Omarchy's own app grid, the one its dock opens,
// loaded from Omarchy's files on first use rather than copied, so it keeps
// Omarchy's look, search and menus. It asks its dock for a few functions
// (gridDock below). If it does not load (Omarchy moved it), the button
// opens the Omarchy menu instead.
Item {
  id: host

  required property var dock
  property string omarchyPath: ""
  readonly property string gridPath: (omarchyPath || "/usr/share/omarchy") + "/shell/plugins/dock/AppGrid.qml"
  // The shell hands plugins no app library: Omarchy's own is loaded here for
  // the grid (search rows, remove) and for the dock's icons, which then
  // follow the set picked in Omarchy's menu (Look > Icons).
  readonly property string libraryPath: (omarchyPath || "/usr/share/omarchy") + "/shell/services/AppLibrary.qml"

  property bool wanted: false
  property bool pendingOpen: false
  property bool failed: false

  function toggle() {
    if (host.failed) { host.dock.openMenu(); return }
    if (loader.item) { loader.item.toggle(); return }
    host.pendingOpen = true
    host.wanted = true
  }

  // What Omarchy's AppGrid calls on its dock.
  QtObject {
    id: gridDock
    function launchEntry(entry) { if (entry) host.dock.launch(host.key(entry.id)) }
    function isPinned(key) { return host.dock.pinnedAt(host.key(key)) !== "" }
    function setPinned(key, pinned) {
      key = host.key(key)
      var d = host.dock
      if (!pinned) d.pin(key, "")
      else if (d.pinnedAt(key) === "") d.pin(key, d.config.shelf ? Model.SHELF : String(Math.max(1, d.activeWs)))
    }
    // An app dragged out of the grid is pinned where it is dropped on a dock.
    function moveExternalDrag(screen, x, y) { host.dock.gridDragMove(screen, x, y) }
    function endExternalDrag() { host.dock.gridDragEnd() }
    function dropExternalDrag(screen, x, y, key) { host.dock.dropFromGrid(screen, x, y, host.key(key)) }
  }

  function key(id) { return String(id || "").replace(/\.desktop$/, "") }

  function loadFailed(what) {
    console.warn("[spacedock] Omarchy's " + what + " did not load; the apps button opens the menu")
    host.failed = true
    if (host.pendingOpen) host.dock.openMenu()
    host.pendingOpen = false
  }

  readonly property bool useOwnLibrary: !(host.dock && host.dock.shell && host.dock.shell.appLibrary)
  readonly property var library: useOwnLibrary && libraryLoader.status === Loader.Ready ? libraryLoader.item : null

  Loader {
    id: libraryLoader
    active: host.useOwnLibrary
    source: active ? "file://" + host.libraryPath : ""
    onStatusChanged: if (status === Loader.Error) host.loadFailed("AppLibrary.qml")
  }

  Loader {
    id: loader
    active: host.wanted && (!host.useOwnLibrary || libraryLoader.status === Loader.Ready)
    source: active ? "file://" + host.gridPath : ""
    onStatusChanged: if (status === Loader.Error) host.loadFailed("AppGrid.qml")
    onLoaded: {
      item.appLibrary = host.dock.appLibrary
      item.dock = gridDock
      if (host.pendingOpen) item.open()
      host.pendingOpen = false
    }
  }
}
