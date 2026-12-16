import QtQuick
import Quickshell

ShellRoot {
  QtObject {
    id: mock
    property var dock: mock
    property bool animates: false
    property int iconSize: 36
    property int gap: 4
    property bool broken: false
    function iconFor(key) { return Qt.resolvedUrl(key === "A" && !broken ? "A.svg" : "missing.svg") }
  }
  IconStack {
    id: stack
    dockWindow: mock
    items: [{ key: "A" }, { key: "B" }]
    height: 40
  }
  Timer {
    running: true
    repeat: true
    interval: 10
    property int step: 0
    function showing(cell) { return cell.children.find(image => image.visible && image.status === Image.Ready) }
    function failed(cell) { return cell.children.some(image => image.status === Image.Error) }
    onTriggered: {
      const a = stack.children.find(cell => cell instanceof SmoothIcon && cell.entry.key === "A")
      const b = stack.children.find(cell => cell instanceof SmoothIcon && cell.entry.key === "B")
      if (step === 0 && showing(a) && failed(b)) {
        mock.broken = true
        step++
      } else if (step === 1 && failed(a)) {
        if (!showing(a)) throw Error("failed refresh cleared A")
        mock.broken = false
        stack.items = [{ key: "B" }, { key: "A" }]
        step++
      } else if (step === 2 && showing(a) && failed(b)) {
        if (showing(b)) throw Error("B inherited A's image")
        stack.items = []
        console.log("STACK-OK")
        Qt.quit()
      }
    }
  }
}
