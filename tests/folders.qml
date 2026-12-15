import QtQuick
import Quickshell

// Only the directory and preview workers run. All files and services belong
// to the temporary fixture, and no display or input is needed.
ShellRoot {
  QtObject {
    id: mock
    property bool fsWatchOk: true
    property var ink: ({ accent: "blue" })
    property int artRadius: 0
    property string previewScript: Quickshell.env("WRAPPER")
    signal folderDirty(string dir)
    function duration() { return 0 }
    function expandPath(p) { return p }
    function folderIconSource() { return "" }
    function thumbCommand() { return null }
    function thumbSource() { return "" }
    function kindIconSource() { return "" }
    function fileIconSource() { return "" }
    function t(key) { return key }
  }
  Item {
    id: frame
    width: 1400
    property var dock: mock
    property int iconSize: 36
    property int slotSize: 42
    property bool dragging: false
    property var openFolderItem: null
    FolderIcon {
      id: icon
      dockWindow: frame
      index: 0
      modelData: ({ name: "root", path: Quickshell.env("FIXTURE"), sort: "kind", display: "stack", view: "auto" })
    }
    Loader {
      id: popupLoader
      active: !!frame.openFolderItem
      sourceComponent: FolderPopup { dockWindow: frame; folderItem: frame.openFolderItem }
    }
    QuickLook { id: look; dock: mock; entry: popupLoader.item ? popupLoader.item.lookEntry : null }
  }

  Timer {
    // Both the debounce interval and the full scan take longer than this.
    interval: 70
    repeat: true
    running: sequence.step === 1 || sequence.step === 2
    onTriggered: mock.folderDirty(icon.path)
  }
  Timer {
    id: sequence
    property int step: 0
    property size reserved
    readonly property var popup: popupLoader.item
    interval: 20
    repeat: true
    running: true
    onTriggered: {
      try { checkStep() }
      catch (error) { console.error(error); Qt.quit() }
    }
    function checkStep() {
      if (step === 0) {
        if (icon.entries.length !== 3) return
        frame.openFolderItem = icon
        if (!popup.loading || popup.entries.length || popup.total !== 31 || popup.view !== "grid")
          throw Error("The closed stack was activated as a popup")
        reserved = Qt.size(popup.width, popup.height)
      } else if (step === 1) {
        if (popup.loading) return
        if (popup.entries.length !== 31 || popup.width !== reserved.width || popup.height !== reserved.height)
          throw Error("Unexpected full scan: " + popup.entries.length + " entries, " + popup.width + "x" + popup.height)
      } else if (step === 2) {
        // A second scan must finish before the stream of changes stops.
        if (popup.entries.length !== 32) return
        popup.enter(popup.entries[0])
      } else if (step === 3) {
        if (popup.loading) return
        if (icon.nestedPath !== icon.path + "/sub" || icon.entries.length !== 3)
          throw Error("The visible directory was not selected")
        popup.lookEntry = popup.entries[0]
      } else if (step === 4) {
        if (!look.isText) return
        if (look.excerpt !== "updated") throw Error("Quick Look used the stale revision")
        popup.back()
      } else if (step === 5) {
        if (popup.loading) return
        if (icon.nestedPath || popup.entries.length !== 32 || popup.lookEntry)
          throw Error("Returning to the root retained the nested listing")
        popup.enter(popup.entries[0])
        frame.openFolderItem = null
      } else {
        stop()
        if (popup || icon.nestedPath || icon.entries.length !== 3)
          throw Error("Closing the popup retained its nested path")
        console.log("FOLDER_OK")
        Qt.quit()
      }
      step++
    }
  }
}
