import QtQuick
import Quickshell
import "Dock" as Dock
import "Dock/Model.js" as Model

ShellRoot {
  // Compile the entry point, but never start its services, watchers or commands.
  Component { id: entryPoint; Dock.Spacedock {} }

  QtObject {
    id: mock
    property var config: Model.normalizeConfig({ folders: [], trash: false, tailnet: false, drives: false })
    property var sections: []
    property var shelf: []
    property var driveFolders: []
    property var tailnet: ({ devices: [] })
    property QtObject trash: QtObject { property int count: 0; property string icon: ""; property bool busy: false }
    property var ink: ({ text: "#fff", accent: "#aaa", background: "#111" })
    property var solidPalette: ink
    property string fill: ink.background
    property int radius: 0
    property int artRadius: 0
    property bool animates: false
    property bool reordering: false
    signal reorderStarted()
    signal reorderFinished(var path)
    function registerDock() {}
    function duration() { return 0 }
    function t(key) { return key }
    function glyphSource() { return "" }
    function thumbSource() { return "" }
    function kindIconSource() { return "" }
    function fileIconSource() { return "" }
  }

  Dock.DockWindow {
    id: panel
    dock: mock
    Item {
      id: anchor
      width: panel.slotSize
      property string path: "/fixture"
      property var folder: ({ name: "Fixture", view: "auto" })
      property var entries: [{ name: "sample.bin", path: path + "/sample.bin", ext: "bin", size: 42, dir: false }]
      readonly property var listing: ({ items: entries, count: entries.length, failed: false, partial: false })
      function refresh() {}
    }
  }

  function check(condition, message) {
    if (!condition) throw new Error(message)
  }

  // Inspect the components the real lazy loaders created, without relying on child order.
  function loaded(window) {
    return window.contentItem.children.filter(child => child instanceof Loader && child.item).map(child => child.item)
  }

  function checkBounds(overlay, item) {
    check(item.visible && item.width > 0 && item.height > 0, "Empty popup")
    check(item.x >= panel.gap && item.x + item.width <= overlay.width - panel.gap, "Popup clipped horizontally")
    check(item.y >= 0 && item.y + item.height <= overlay.dockTopY - panel.gap, "Popup clipped or covering dock")
  }

  Timer {
    running: true
    repeat: true
    interval: 30
    property int step: 0
    onTriggered: {
      try {
        const overlay = loaded(panel).find(item => item instanceof Dock.DockOverlay)
        if (step === 0) {
          if (panel.width !== 1280 || panel.height !== panel.implicitHeight) return
          check(entryPoint.status === Component.Ready, "Entry point unavailable")
          check(panel.shown && panel.bodyX > 0 && panel.dockTopFromBottom === panel.dockHeight + panel.gap, "Dock misplaced")
          check(!overlay && !panel.overlayWanted, "Overlay allocated at startup")
          panel.openSettingsMenu(anchor)
        } else if (step === 1) {
          if (!overlay || overlay.width !== panel.width || overlay.height !== overlay.implicitHeight) return
          const menu = loaded(overlay)[0]
          check(panel.menuOpen && menu && menu.x === panel.gap, "Menu missing at left edge")
          checkBounds(overlay, menu)
          anchor.x = panel.width - anchor.width
          panel.toggleFolder(anchor)
        } else if (step === 2) {
          const popup = loaded(overlay).find(item => item instanceof Dock.FolderPopup)
          check(!panel.menuOpen && panel.folderOpen && popup && popup.view === "fan", "Folder did not replace menu")
          checkBounds(overlay, popup)
          check(popup.x + popup.width === overlay.width - panel.gap, "Fan misplaced at right edge")
          anchor.entries = Array.from({ length: 24 }, (_, i) => ({
            name: i + ".bin", path: anchor.path + "/" + i + ".bin", ext: "bin", size: i, dir: false
          }))
          popup.lookEntry = anchor.entries[0]
        } else if (step === 3) {
          const items = loaded(overlay)
          const grid = items.find(item => item instanceof Dock.FolderPopup)
          const look = items.find(item => item instanceof Dock.QuickLook)
          check(grid && grid.view === "grid" && grid.total === 24, "Folder did not expand to a grid")
          check(look && look.entry.name === "0.bin", "Quick Look missing")
          checkBounds(overlay, grid)
          checkBounds(overlay, look)
          check(look.x + look.width <= grid.x || look.y + look.height <= grid.y, "Quick Look overlaps folder")
          panel.closeFolder()
        } else {
          check(!panel.folderOpen && !panel.overlayWanted, "Folder still open")
          if (overlay) return
          console.log("SPACEDOCK_POPUPS_OK")
          Qt.quit()
        }
        step++
      } catch (error) {
        console.error(error, error.stack)
        Qt.quit()
      }
    }
  }
}
