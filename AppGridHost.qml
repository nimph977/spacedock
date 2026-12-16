import QtQuick
import Quickshell
import "AppGridSearch.js" as GridSearch
import "Model.js" as Model

// The apps button's launcher: Omarchy's own app grid, the one its dock opens,
// loaded from Omarchy's files on first use rather than copied, so it keeps
// Omarchy's look, search and menus. It asks its dock for a few functions
// (gridDock below). If it does not load (Omarchy moved it), the button
// opens the Omarchy menu instead.
Item {
  id: host

  required property var dock
  property var catalog: null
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

  // AppGrid passes desktop ids, not filenames. A trailing ".desktop" can
  // be part of the id (org.telegram.desktop.desktop on disk).
  QtObject {
    id: gridDock
    function launchEntry(entry) { if (entry) host.dock.launch(entry.id) }
    function isPinned(key) { return host.dock.pinnedAt(key) !== "" }
    function setPinned(key, pinned) {
      var d = host.dock
      if (!pinned) d.pin(key, "")
      else if (d.pinnedAt(key) === "") d.pin(key, d.config.shelf ? Model.SHELF : String(Math.max(1, d.activeWs)))
    }
    // An app dragged out of the grid is pinned where it is dropped on a dock.
    function moveExternalDrag(screen, x, y) { host.dock.gridDragMove(screen, x, y) }
    // AppGrid closes its fullscreen overlay only after these calls return.
    // A dock error must never leave the launcher holding input.
    function endExternalDrag() {
      try { host.dock.gridDragEnd() }
      catch (error) { console.warn("[spacedock] Grid drag cleanup failed", error) }
    }
    function dropExternalDrag(screen, x, y, key) {
      try { host.dock.dropFromGrid(screen, x, y, key) }
      catch (error) { console.warn("[spacedock] Grid drop failed", error) }
    }
  }

  function loadFailed(what) {
    console.warn("[spacedock] Omarchy's " + what + " did not load; the apps button opens the menu")
    host.failed = true
    if (host.pendingOpen) host.dock.openMenu()
    host.pendingOpen = false
  }

  readonly property bool useOwnLibrary: !(host.dock && host.dock.shell && host.dock.shell.appLibrary)
  readonly property var sourceLibrary: useOwnLibrary ? libraryLoader.item : host.dock.shell.appLibrary
  readonly property var library: sourceLibrary && catalog ? gridLibrary : sourceLibrary

  // AppLibrary normally searches Quickshell's snapshot. Give the same
  // Omarchy search function the dock's edits before it filters and ranks.
  QtObject {
    id: gridLibrary
    signal appsChanged()
    signal removalNeedsTerminal()
    function sortedEntries(query) {
      const source = host.sourceLibrary
      const edits = host.catalog.edits
      if (!Object.keys(edits).length) return source.sortedEntries(query)
      const rows = GridSearch.search(host.libraryPath, source, edits, query)
      // AppGrid passes only the icon to iconSource. Version explicit file
      // URLs on the grid's copy, leaving theme lookups and the dock alone.
      for (const row of rows) {
        const entry = row.entry
        if (!entry.revision || !entry.icon) continue
        const icon = entry.icon.startsWith("/") ? Model.fileUrl(entry.icon) : entry.icon
        if (icon.startsWith("file://"))
          row.entry = Object.assign({}, entry, { icon: icon + (icon.includes("?") ? "&" : "?") + "entry=" + entry.revision })
      }
      return rows
    }
    function entryName(entry) { return host.sourceLibrary.entryName(entry) }
    function iconSource(icon) { return host.sourceLibrary.iconSource(icon) }
    function version(entry) { return host.sourceLibrary.version ? host.sourceLibrary.version(entry) : "" }
    function refreshVersions() { if (host.sourceLibrary.refreshVersions) host.sourceLibrary.refreshVersions() }
    function refreshIcons() { if (host.sourceLibrary.refreshIcons) host.sourceLibrary.refreshIcons() }
    function launch(id, name) { host.sourceLibrary.launch(id, name) }
    // Omarchy's remover accepts a filename and only adds a missing suffix.
    function remove(id, name) { if (id) host.sourceLibrary.remove(id + ".desktop", name) }
  }
  Connections {
    target: host.sourceLibrary
    ignoreUnknownSignals: true
    function onAppsChanged() { gridLibrary.appsChanged() }
    function onRemovalNeedsTerminal() { gridLibrary.removalNeedsTerminal() }
  }
  Connections {
    target: host.catalog
    function onEntriesUpdated() {
      gridLibrary.appsChanged()
      if (host.sourceLibrary && host.sourceLibrary.refreshDesktopEntries)
        host.sourceLibrary.refreshDesktopEntries()
    }
  }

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
