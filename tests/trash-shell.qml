import QtQuick
import Quickshell

ShellRoot {
  id: shell
  property var config: ({trash: true, trashCount: false})
  property bool displayAwake: true
  property var solidPalette: ({accent: "blue", background: "black"})
  property var ink: solidPalette
  property var trash: basket
  property bool hasFiles: false
  property bool failStart: false
  function t(key) { return key }
  function svgSource(svg) { return "" }
  function duration(n) { return 0 }

  Trash { id: basket; dock: shell }
  TrashIcon { id: icon; dockWindow: win }
  QtObject {
    id: win
    property var dock: shell
    property int slotSize: 40
    property int iconSize: 32
    property bool iconDragging: false
    property var hovered
    property int menuWs
    property var menuEntries
    property var menuAnchor: null
    function closeFolder() {}
    function closePreview() {}
    function closeMenu() { menuAnchor = null }
    function confirm() { return menuEntries[1].submenu[1].run }
  }

  Timer {
    property int step: 0
    property var stale
    running: true
    repeat: true
    interval: 10
    function check(ok) {
      if (!ok) { console.log("SD_FAIL", step); Qt.quit() }
    }
    onTriggered: {
      if (step === 0 && basket.current) {
        check(!basket.move(["/" + "x".repeat(600000)]))
        basket.open(true)
        icon.openMenu()
        step++
      } else if (step === 1 && basket.ticket) {
        check(!win.menuEntries[1].submenu)
        win.closeMenu()
        icon.openMenu()
        step++
      } else if (step === 2 && basket.ticket) {
        stale = win.confirm()
        Quickshell.execDetached(["change"])
        step++
      } else if (step === 3 && !basket.current) {
        check(!basket.ticket && !win.menuAnchor && basket.count === 1)
        stale()
        check(!basket.busy)
        icon.openMenu()
        check(!win.menuEntries[1].submenu)
        step++
      } else if (step === 4 && !win.menuAnchor) {
        // Another event arrived while the snapshot was in flight.
        icon.openMenu()
        step++
      } else if (step === 5 && basket.ticket) {
        check(basket.ticket.digest === "a".repeat(64))
        stale()
        check(!basket.busy)
        win.confirm()()
        check(basket.busy)
        step++
      } else if (step === 6 && basket.current) {
        shell.failStart = true
        check(basket.move(["/never"]))
        step++
      } else if (step === 7 && !basket.busy) {
        shell.failStart = false
        check(basket.move(["/fake"]))
        step++
      } else if (step === 8 && basket.current) {
        console.log("SD_DONE")
        Qt.quit()
      }
    }
  }
}
