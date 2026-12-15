import QtQuick
import Quickshell

ShellRoot {
  Item {
    id: frame
    width: 1280
    height: 720
    property int iconSize: 36
    property int gap: 4
    property int dockTopFromBottom: iconSize + gap * 4
    property var screen: ({ height: height })
    property var dock: frame
    property int artRadius: 0
    function duration() { return 0 }
    function t(key) { return key }
    function fileIconSource() { return "" }
    function kindIconSource() { return "" }
    function thumbSource() { return "" }

    property string path: "/fixture"
    property var folder: ({ name: "Folder", view: "auto", sort: "name" })
    property var listing: null
    FolderPopup {
      id: popup
      dockWindow: frame
      folderItem: frame
      maxHeight: Math.max(448, Math.round(frame.height * 0.62)) - frame.gap * 2
    }
    QuickLook { id: look; dock: frame; entry: popup.lookEntry }
  }

  Timer {
    property int step: 0
    readonly property var cases: [
      [1280, 720, 36, 10, "auto", "grid"],
      [1280, 720, 64, 10, "auto", "grid"],
      [1280, 720, 64, 10, "fan", "grid"],
      [540, 960, 64, 12, "auto", "grid"],
      [300, 480, 36, 24, "grid", "grid"],
      [300, 480, 36, 24, "list", "list"],
      [1280, 720, 36, 1, "auto", "fan"]
    ]
    running: true
    repeat: true
    interval: 30
    function entries(count, size, dir) {
      return { count: count, items: Array.from({ length: count }, (_, i) => ({
        name: "link" + i, path: frame.path + "/link" + i, dir: dir, size: size, ext: ""
      })), failed: false, partial: false }
    }
    onTriggered: {
      try { checkStep() }
      catch (error) { console.error(error); Qt.quit() }
    }
    function checkStep() {
      if (step > 0) {
        const c = cases[step - 1]
        if (popup.view !== c[5] || popup.width <= 0 || popup.width > frame.width - 2 * frame.gap ||
            popup.height <= 0 || popup.height > popup.maxHeight ||
            popup.height > frame.height - frame.dockTopFromBottom - 2 * frame.gap)
          throw Error("Clipped folder " + c + " in " + popup.view + " at " + popup.width + "x" + popup.height)
        if (step === 2) {
          const card = popup.children.find(i => i instanceof Rectangle)
          const grid = card.children.find(i => i instanceof GridView)
          if (!grid.visible || grid.contentHeight <= grid.height) throw Error("The tall fan must become scrollable")
        }
      }
      if (step < cases.length) {
        const c = cases[step++]
        frame.width = c[0]
        frame.height = c[1]
        frame.iconSize = c[2]
        frame.folder = { name: "Folder", view: c[4], sort: "name" }
        frame.listing = entries(c[3], 12, false)
        return
      }
      popup.lookEntry = popup.entries[0]
      const caption = look.children.find(i => i instanceof Text)
      if (!caption.text.endsWith("12 B")) throw Error("Missing original size")
      frame.listing = entries(1, 27, false)
      if (!caption.text.endsWith("27 B")) throw Error("Outdated link size")
      frame.listing = entries(1, 27, true)
      if (!look.entry.dir || caption.text !== "link0") throw Error("Outdated link type")
      console.log("POPUP_OK")
      Qt.quit()
    }
  }
}
