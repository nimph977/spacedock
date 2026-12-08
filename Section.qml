import QtQuick
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons

// One workspace: its label, then its apps. A collapsed section (not in front,
// with collapsing on, more than one app unless those fold too) shows its apps
// as a small stack instead, and opens out when the workspace comes to the
// front or the pointer rests on it. Clicking the label or the stack goes
// to the workspace, and starts its pinned apps when nothing runs there.
Item {
  id: sec

  required property var dockWindow
  required property string key
  readonly property var dock: dockWindow.dock
  readonly property var section: dockWindow.sectionsById[key] || null
  readonly property int ws: Number(key)
  // Left while the pointer is on the dock, it stays open until it leaves.
  onActiveChanged: if (!active && dockWindow.engaged) dockWindow.openItem(sec)
  readonly property bool active: !!section && section.active
  readonly property bool collapsed: dock.config.collapse && !active && !dockWindow.isOpen(sec)
    && (items.length > 1 || dock.config.collapseSingle)
  readonly property bool dropTarget: dockWindow.dropTarget === key
  readonly property string dropKey: key
  // Where room is open for an app dragged in from the launcher, -1 for none.
  readonly property int gapIndex: dropTarget && dockWindow.gridDragging && !collapsed ? dockWindow.dropIndex : -1
  // Where an app dropped at this point (window coordinates) goes among the
  // pins; -1 while folded (the end).
  function insertIndex(at) {
    return sec.collapsed ? -1 : sec.dockWindow.slotIndex(cells, sec.pinnedCount, at)
  }
  readonly property var items: section ? section.items : []
  // Pins come first; a line parts them from apps that only run here.
  readonly property int pinnedCount: items.filter(function(i) { return i.pinned }).length
  // The strongest agent state on the workspace, shown while it is folded.
  readonly property string agentState: dock.agentState([].concat.apply([], sec.items.map(function(i) { return i.windows })))
  readonly property bool urgent: dock.config.attention !== "off" && dock.isUrgent([].concat.apply([], sec.items.map(function(i) { return i.windows })))

  readonly property int pad: Style.spacing.sm
  width: labelBox.width + content.width + pad * 2
  // Its width once open, for the preview to take its place at once.
  readonly property real openWidth: labelBox.width + row.implicitWidth + pad * 2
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
      if (hovered) {
        openTimer.restart()
        // Fresh window places by the time the preview shows, so its tiles
        // do not move once it is up.
        Hyprland.refreshToplevels()
      }
      else {
        openTimer.stop()
        if (sec.dockWindow.previewSection === sec) sec.dockWindow.leavePreview()
      }
    }
  }
  Timer {
    id: openTimer
    interval: 450
    onTriggered: {
      if (!sec.dockWindow.dragging) sec.dockWindow.openItem(sec)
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
    // Only the folding animates here: room opening in the row is followed
    // frame by frame, or the clip would lag behind the icons it pushes.
    property real unfold: sec.collapsed ? 0 : 1
    Behavior on unfold { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
    width: Math.round(stack.width + (row.implicitWidth - stack.width) * unfold)

    Row {
      id: row
      spacing: sec.dockWindow.iconGap
      enabled: !sec.collapsed
      opacity: sec.collapsed ? 0 : 1
      Behavior on opacity { NumberAnimation { duration: Style.duration(180) } }
      Repeater {
        id: cells
        model: keys
        delegate: Row {
          id: cell
          required property string key
          required property int index
          readonly property bool split: index > 0 && index === sec.pinnedCount
          readonly property real centre: appIcon.x + appIcon.width / 2
          DropGap { dockWindow: sec.dockWindow; open: cell.index === sec.gapIndex }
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
            id: appIcon
            dockWindow: sec.dockWindow
            key: cell.key
            item: sec.itemsByKey[cell.key] || null
            ws: sec.ws
            onActivated: if (item) sec.dock.activateInSection(item, sec.ws)
            onMenuRequested: if (item) sec.dockWindow.openMenu(this, item, sec.ws)
          }
          DropGap {
            dockWindow: sec.dockWindow
            trailing: true
            open: cell.index === sec.items.length - 1 && sec.gapIndex === sec.items.length
          }
        }
      }
      // An empty workspace: the room is all there is.
      DropGap {
        visible: sec.items.length === 0
        dockWindow: sec.dockWindow
        alone: true
        open: sec.gapIndex === 0
      }
    }

    IconStack {
      id: stack
      dockWindow: sec.dockWindow
      height: parent.height
      items: sec.items
      running: !!sec.section && sec.section.running
      agentState: sec.collapsed ? sec.agentState : ""
      enabled: sec.collapsed
      opacity: sec.collapsed ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: Style.duration(180) } }
      onClicked: if (sec.section) sec.dock.activateSpace(sec.section)
    }
  }
}
