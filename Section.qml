import QtQuick
import qs.Commons
import qs.Commons as Commons

// One workspace: its label, then its apps. A collapsed section (not in front,
// with collapsing on) shows its apps as a small stack instead, and opens out
// when the workspace comes to the front. Clicking the label or the stack goes
// to the workspace, and starts its pinned apps when nothing runs there.
Item {
  id: sec

  required property var dockWindow
  required property string key
  readonly property var dock: dockWindow.dock
  readonly property var section: dockWindow.sectionsById[key] || null
  readonly property int ws: Number(key)
  readonly property bool active: !!section && section.active
  readonly property bool collapsed: dock.config.collapse && !active && !hovering && dockWindow.previewSection !== sec
  readonly property bool dropTarget: dockWindow.dropTarget === key
  readonly property var items: section ? section.items : []
  // Pins come first; a line parts them from apps that only run here.
  readonly property int pinnedCount: items.filter(function(i) { return i.pinned }).length
  // The strongest agent state on the workspace, shown while it is folded.
  readonly property string agentState: dock.agentState([].concat.apply([], sec.items.map(function(i) { return i.windows })))
  readonly property bool urgent: dock.config.attention !== "off" && dock.isUrgent([].concat.apply([], sec.items.map(function(i) { return i.windows })))
  // A collapsed section opens while the pointer rests on it.
  property bool hovering: false

  readonly property int pad: Style.spacing.sm
  width: labelBox.width + content.width + pad * 2
  height: dockWindow.slotSize

  readonly property var itemsByKey: {
    var map = {}
    sec.items.forEach(function(i) { map[i.key] = i })
    return map
  }

  KeyedModel { id: keys }
  onItemsChanged: keys.sync(sec.items.map(function(i) { return i.key }))
  Component.onCompleted: keys.sync(sec.items.map(function(i) { return i.key }))

  Rectangle {
    anchors.fill: parent
    radius: Math.max(Style.cornerRadius, 8)
    color: sec.dropTarget ? Style.hoverFill : sec.active ? Style.selectedAccentFill : "transparent"
    border.width: sec.dropTarget ? 1 : 0
    border.color: Commons.Color.accent
    Behavior on color { ColorAnimation { duration: Style.duration(180) } }
  }

  HoverHandler {
    onHoveredChanged: {
      if (hovered) openTimer.restart()
      else {
        openTimer.stop()
        sec.hovering = false
        if (sec.dockWindow.previewSection === sec) sec.dockWindow.leavePreview()
      }
    }
  }
  Timer {
    id: openTimer
    interval: 450
    onTriggered: {
      sec.hovering = !sec.dockWindow.dragging
      sec.dockWindow.showPreview(sec)
    }
  }

  Item {
    id: labelBox
    x: sec.pad
    width: Math.max(label.implicitWidth, Math.round(sec.dockWindow.iconSize * 0.45)) + Style.spacing.sm
    height: parent.height

    Text {
      id: label
      anchors.centerIn: parent
      text: sec.dock.label(sec.ws)
      font.pixelSize: Math.round(sec.dockWindow.iconSize * 0.36)
      font.bold: sec.active
      color: sec.agentState === "waiting" || sec.urgent ? Commons.Color.warning : sec.active ? Commons.Color.accent : Commons.Color.bar.text
      opacity: sec.active || (sec.section && sec.section.running) ? 1 : 0.5
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: if (sec.section) sec.dock.activateSpace(sec.section)
    }
  }

  Item {
    id: content
    x: labelBox.x + labelBox.width
    height: parent.height
    clip: true
    width: sec.collapsed ? stack.width : row.implicitWidth
    Behavior on width { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }

    Row {
      id: row
      opacity: sec.collapsed ? 0 : 1
      Behavior on opacity { NumberAnimation { duration: Style.duration(180) } }
      Repeater {
        model: keys
        delegate: Row {
          id: cell
          required property string key
          required property int index
          readonly property bool split: index > 0 && index === sec.pinnedCount
          Rectangle {
            visible: cell.split
            width: 1
            height: Math.round(sec.dockWindow.slotSize * 0.45)
            anchors.verticalCenter: parent.verticalCenter
            color: Commons.Color.bar.text
            opacity: 0.18
          }
          Item { visible: cell.split; width: Style.spacing.xs; height: 1 }
          AppIcon {
            dockWindow: sec.dockWindow
            key: cell.key
            item: sec.itemsByKey[cell.key] || null
            ws: sec.ws
            onActivated: if (item) sec.dock.activateInSection(item, sec.ws)
            onMenuRequested: if (item) sec.dockWindow.openMenu(this, item, sec.ws)
          }
        }
      }
    }

    // Up to three icons fanned out, the first in front.
    Item {
      id: stack
      readonly property int small: Math.round(sec.dockWindow.iconSize * 0.62)
      readonly property int step: Math.round(small * 0.32)
      readonly property int shown: Math.min(3, sec.items.length)
      width: shown ? small + step * (shown - 1) + Style.spacing.sm : 0
      height: parent.height
      opacity: sec.collapsed ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: Style.duration(180) } }

      Repeater {
        model: stack.shown
        delegate: Image {
          required property int index
          readonly property var entry: sec.items[index]
          x: index * stack.step
          y: Math.round((stack.height - stack.small) / 2) - index * 2
          z: 3 - index
          width: stack.small
          height: stack.small
          sourceSize.width: stack.small * 2
          sourceSize.height: stack.small * 2
          source: entry ? sec.dock.iconFor(entry.key) : ""
          asynchronous: true
          mipmap: true
          opacity: (sec.section && sec.section.running ? 1 : 0.45) * (1 - index * 0.18)
        }
      }

      AgentBadge {
        state: sec.collapsed ? sec.agentState : ""
        size: Math.round(sec.dockWindow.iconSize * 0.36)
        x: stack.small + stack.step * Math.max(0, stack.shown - 1) - width * 0.6
        y: Math.round((stack.height - stack.small) / 2) - height * 0.5
        z: 5
      }

      MouseArea {
        anchors.fill: parent
        enabled: sec.collapsed
        cursorShape: Qt.PointingHandCursor
        onClicked: if (sec.section) sec.dock.activateSpace(sec.section)
      }
    }
  }
}
