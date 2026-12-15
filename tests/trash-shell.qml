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
  function t(key, a, b) { return b === undefined ? key : key + " " + a + " " + b }
  function svgSource(svg) { return svg }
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
    function closeMenu() { menuAnchor = null; menuEntries = [] }
    function showConfirmation() {
      menuEntries = [{ back: menuEntries }, { header: "" }].concat(menuEntries[1].submenu)
      return menuEntries.find(function(entry) { return entry.destructive }).run
    }
  }

  Timer {
    property int step: 0
    property var stale
    property var confirm
    property string fullIcon
    property double openedAt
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
        stale = win.showConfirmation()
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
        confirm = win.showConfirmation()
        check(win.menuEntries[3].defaultAction && win.menuEntries[3].text === "trash.cancel")
        // Even if scrolling puts Delete exactly under Empty, an immediate
        // second activation cannot delete. The menu closes before run().
        win.closeMenu()
        confirm()
        check(!basket.busy)
        icon.openMenu()
        openedAt = Date.now()
        confirm = win.showConfirmation()
        step++
      } else if (step === 6 && icon.armedAction) {
        check(Date.now() - openedAt >= 500)
        // Going back and reopening the same submenu starts a fresh delay.
        win.menuEntries = win.menuEntries[0].back
        openedAt = Date.now()
        confirm = win.showConfirmation()
        confirm()
        check(!basket.busy)
        step++
      } else if (step === 7 && icon.armedAction) {
        check(Date.now() - openedAt >= 500)
        stale()
        check(!basket.busy)
        win.closeMenu()
        confirm()
        check(basket.busy)
        step++
      } else if ((step === 8 || step === 10 || step === 12) && basket.current) {
        icon.openMenu()
        step++
      } else if ((step === 9 || step === 11 || step === 13) && basket.ticket) {
        basket.empty(basket.ticket)
        check(basket.busy)
        step++
      } else if (step === 14 && basket.current) {
        shell.failStart = true
        check(basket.move(["/never"]))
        step++
      } else if (step === 15 && !basket.busy) {
        shell.failStart = false
        check(basket.move(["/fake"]))
        step++
      } else if (step === 16 && basket.current) {
        fullIcon = basket.icon
        icon.openMenu()
        step++
      } else if (step === 17 && basket.ticket) {
        basket.empty(basket.ticket)
        check(basket.busy)
        step++
      } else if ((step === 18 || step === 19) && basket.current) {
        // A missing drive can hide the last item from the GVfs count.
        const label = step === 18 ? "trash.recoveryIncomplete" : "trash.recoveryIncompleteCount"
        check(basket.count === (step === 18 ? 0 : 1) && basket.recoveryIncomplete)
        check(icon.label === label && basket.icon === fullIcon)
        check(icon.menuEntries()[1].header === "trash.recoveryIncomplete")
        shell.displayAwake = false
        shell.displayAwake = true
        check(!basket.current && icon.label === label)
        step++
      } else if (step === 20 && basket.current) {
        check(basket.count === 0 && !basket.recoveryIncomplete)
        check(icon.label === "trash.empty" && basket.icon !== fullIcon)
        check(icon.menuEntries().length === 1)
        console.log("SD_DONE")
        Qt.quit()
      }
    }
  }
}
