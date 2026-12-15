import QtQuick
import qs.Commons

// Up to three app icons fanned out, the first in front: a folded workspace
// section or a folded shelf. A click on it is the owner's to handle.
Item {
  id: stack

  required property var dockWindow
  // Model items ({ key, ... }); the first three show.
  property var items: []
  // Dimmed while nothing in it runs.
  property bool running: true
  property string agentState: ""
  // An app in it asks for attention: the whole stack hops.
  property bool urgent: false
  signal clicked()

  readonly property int small: Math.round(dockWindow.iconSize * 0.62)
  readonly property int step: Math.round(small * 0.32)
  readonly property int shown: Math.min(3, items.length)
  readonly property int lift: Math.round(small * 0.35 * bouncer.hop)
  Bounce { id: bouncer; active: stack.visible && stack.urgent && stack.dockWindow.dock.animates && stack.dockWindow.shown }
  width: shown ? small + step * (shown - 1) + Style.spacing.sm : 0

  Repeater {
    model: stack.shown
    delegate: SmoothIcon {
      required property int index
      readonly property var entry: stack.items[index]
      readonly property string ownerKey: entry ? entry.key : ""
      x: index * stack.step
      y: Math.round((stack.height - stack.small) / 2) - index * 2 - stack.lift
      z: 3 - index
      width: stack.small
      height: stack.small
      sourceSize: Qt.size(stack.small * 2, stack.small * 2)
      // Reusing a position must clear the previous app's buffer. Keep the
      // binding live for theme changes and other refreshes of the same app.
      onOwnerKeyChanged: {
        source = ""
        if (ownerKey) source = Qt.binding(function() { return stack.dockWindow.dock.iconFor(ownerKey) })
      }
      opacity: (stack.running ? 1 : 0.45) * (1 - index * 0.18)
    }
  }

  AgentBadge {
    state: stack.agentState
    motion: stack.visible && stack.dockWindow.dock.animates && stack.dockWindow.shown
    size: Math.round(stack.dockWindow.iconSize * 0.36)
    // Keep the ring clear of the next divider even at full pulse.
    anchors.right: parent.right
    anchors.rightMargin: pulseMargin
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
