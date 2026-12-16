import QtQuick
import "DockFit.js" as Fit

// Up to three app icons fanned out, the first in front: a folded workspace
// section or a folded shelf. A click on it is the owner's to handle.
Item {
  id: stack

  required property var dockWindow
  // Model items ({ key, ... }); the first three show.
  property var items: []
  property string agentState: ""
  // An app in it asks for attention: the whole stack hops.
  property bool urgent: false
  signal clicked()

  readonly property int small: Fit.stackSize(dockWindow.iconSize)
  readonly property int step: Fit.stackStep(small)
  readonly property int rise: Math.max(1, Math.round(small * 0.1))
  readonly property int shown: Math.min(Fit.STACK_MAX, items.length)
  readonly property int lift: Math.round(small * 0.35 * (bouncerLoader.item ? bouncerLoader.item.hop : 0))
  Loader {
    id: bouncerLoader
    readonly property bool wanted: stack.visible && stack.urgent && stack.dockWindow.dock.animates && stack.dockWindow.shown
    onWantedChanged: if (wanted) setSource(Qt.resolvedUrl("Bounce.qml"), { active: true }); else setSource("")
    Component.onCompleted: if (wanted) setSource(Qt.resolvedUrl("Bounce.qml"), { active: true })
  }
  implicitWidth: Fit.stackWidth(dockWindow.iconSize, dockWindow.gap, shown)

  Repeater {
    model: stack.shown
    delegate: SmoothIcon {
      required property int index
      readonly property var entry: stack.items[index]
      readonly property string ownerKey: entry ? entry.key : ""
      x: Math.round(stack.dockWindow.gap / 2) + index * stack.step
      y: Math.round((stack.height - stack.small + (stack.shown - 1) * stack.rise) / 2) - index * stack.rise - stack.lift
      z: stack.shown - index
      width: stack.small
      height: stack.small
      sourceSize: Qt.size(stack.small * 2, stack.small * 2)
      // Reusing a position must clear the previous app's buffer. Keep the
      // binding live for theme changes and other refreshes of the same app.
      onOwnerKeyChanged: {
        source = ""
        if (ownerKey) source = Qt.binding(function() { return stack.dockWindow.dock.iconFor(ownerKey) })
      }
    }
  }

  Loader {
    id: badgeLoader
    readonly property bool wanted: stack.agentState !== ""
    function load() {
      setSource(Qt.resolvedUrl("AgentBadge.qml"), {
        state: Qt.binding(function() { return stack.agentState }),
        motion: Qt.binding(function() { return stack.visible && stack.dockWindow.dock.animates && stack.dockWindow.shown }),
        size: Qt.binding(function() { return Math.round(stack.dockWindow.iconSize * 0.36) })
      })
    }
    onWantedChanged: if (wanted) load(); else setSource("")
    Component.onCompleted: if (wanted && !source.toString()) load()
    // Keep the ring clear of the next divider even at full pulse.
    anchors.right: parent.right
    anchors.rightMargin: item ? item.pulseMargin : 0
    y: Math.round((stack.height - stack.small) / 2) - height * 0.5 - stack.lift
    z: 5
  }

  MouseArea {
    anchors.fill: parent
    enabled: stack.enabled
    cursorShape: Qt.PointingHandCursor
    onClicked: stack.clicked()
  }
}
