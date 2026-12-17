import QtQuick
import Quickshell
import Quickshell.Wayland
import "Dock" as Dock
import "Dock/Model.js" as Model

ShellRoot {
  // Compile the entry point, but never start its services, watchers or commands.
  Component { id: entryPoint; Dock.Spacedock {} }

  QtObject {
    id: mock
    readonly property bool portrait: Quickshell.env("TEST_MODE") === "540x960"
    property var config: Model.normalizeConfig({ iconSize: portrait ? 50 : undefined, folders: [], trash: false, tailnet: false, drives: false })
    readonly property var monitorBlocks: ({})
    function sectionsFor(block, monitorName, monitorWs) { return [] }
    property var windows: []
    property var shelf: []
    property var driveFolders: []
    property var tailnet: ({ devices: [] })
    property bool hasFiles: false
    property QtObject trash: QtObject { property int count: 0; property string icon: ""; property bool busy: false }
    property var ink: ({ text: "#fff", accent: "#aaa", background: "#111" })
    property var iconPalette: ink
    property string fill: ink.background
    property int radius: 0
    property int artRadius: 0
    property bool animates: false
    property bool reordering: false
    signal reorderStarted()
    signal reorderFinished(var path)
    function duration() { return 0 }
    function t(key) { return key }
    function glyphSource() { return "" }
    function thumbSource() { return "" }
    function kindIconSource() { return "" }
    function fileIconSource() { return "" }
    function deviceIconSource() { return "" }
  }

  Dock.DockWindow {
    id: panel
    dock: mock
    Item {
      id: anchor
      width: panel.slotSize
      property string path: "/fixture"
      property var folder: ({ name: "Fixture", view: "auto", sort: "added" })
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

  function scrollingView(popup) {
    for (const child of popup.children) {
      const view = child.children.find(c => c.visible && (c instanceof GridView || c instanceof ListView))
      if (view) return view
    }
    throw Error("No visible folder view")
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
          if (panel.width !== (mock.portrait ? 540 : 1280) || panel.height !== panel.implicitHeight) return
          check(entryPoint.status === Component.Ready, "Entry point unavailable")
          check(panel.shown && panel.bodyX > 0 && panel.dockTopFromBottom === panel.dockHeight + panel.bottomGap, "Dock misplaced")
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
          anchor.entries = Array.from({ length: mock.portrait ? 10 : 24 }, (_, i) => ({
            name: i + ".bin", path: anchor.path + "/" + i + ".bin", ext: "bin", size: i, dir: false
          }))
          popup.lookEntry = anchor.entries[0]
        } else if (step === 3) {
          const items = loaded(overlay)
          const grid = items.find(item => item instanceof Dock.FolderPopup)
          const look = items.find(item => item instanceof Dock.QuickLook)
          check(grid && grid.view === "grid" && grid.total === anchor.entries.length, "Folder did not expand to a grid")
          check(look && look.entry.name === "0.bin", "Quick Look missing")
          checkBounds(overlay, grid)
          checkBounds(overlay, look)
          check(look.x + look.width <= grid.x || look.y + look.height <= grid.y, "Quick Look overlaps folder")
          look.excerpt = "Text preview"
          checkBounds(overlay, look)
          check(look.artW > 0 && look.artH > 0, "Empty text preview")
          check(look.x + look.width <= grid.x || look.y + look.height <= grid.y, "Text preview overlaps folder")
          if (mock.portrait) {
            check(look.y + look.height < grid.y && look.artW >= 160, "Preview squeezed beside the grid")
            console.log("SPACEDOCK_POPUPS_OK")
            Qt.quit()
            return
          }
          anchor.entries = Array.from({ length: 80 }, (_, i) => ({
            name: i + ".bin", path: anchor.path + "/" + i + ".bin", ext: "bin", size: i, dir: false,
            key: String(i).padStart(32, "0")
          }))
        } else if (step >= 4 && step <= 7) {
          const popup = loaded(overlay).find(item => item instanceof Dock.FolderPopup)
          const view = scrollingView(popup)
          check(step < 6 ? view instanceof GridView : view instanceof ListView, "Wrong folder view")
          const index = step < 6 ? 24 : 7
          const thumb = step < 6 ? "local" : "large/test.png"
          if (step === 4 || step === 6) {
            view.contentY = 201
            const entries = anchor.entries.slice()
            entries[index] = Object.assign({}, entries[index], { thumb: thumb })
            anchor.entries = entries
          } else {
            check(view.contentY === 201, "Thumbnail update lost the scroll position")
            const image = view.itemAtIndex(index)?.children.find(c => c instanceof Dock.FileThumb)
            check(image?.entry.thumb === thumb, "Thumbnail update missed the visible row")
            if (step === 5) anchor.folder = { name: "Fixture", view: "list", sort: "added" }
          }
        } else if (step === 8) {
          panel.closeFolder()
          // Exercise the real layer-shell keyboard mode, which the
          // offscreen Item used by the geometry tests cannot expose.
          mock.config = Model.normalizeConfig({ folders: [], trash: false, tailnet: true, drives: false })
          mock.tailnet = { devices: Array.from({length: 80}, (_, i) => ({
            id: "p" + i, name: "Peer " + i, dns: "p" + i + ".test", canSend: true
          })) }
          panel.openItems = ["tailnet"]
          panel.hotKey = "tailnet"
          panel.toggleOverflow()
        } else if (step === 9) {
          const menu = loaded(overlay).find(item => item instanceof Dock.OverflowMenu)
          check(menu && panel.overflowOpen, "Missing overflow menu")
          check(overlay.WlrLayershell.keyboardFocus === WlrKeyboardFocus.OnDemand, "Overflow lost keyboard access")
          const entry = menu.entries.find(e => e.kind === "device")
          check(entry, "Missing hidden device")
          panel.overflowAction(entry, true, panel.overflowValue(entry))
        } else if (step === 10) {
          check(panel.menuOpen && !panel.overflowOpen, "Device menu did not replace overflow")
          check(overlay.WlrLayershell.keyboardFocus === WlrKeyboardFocus.OnDemand, "Context menu lost keyboard access")
          panel.closeMenu()
        } else if (step === 11) {
          check(overlay.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None, "Closed menu still takes keyboard focus")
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
