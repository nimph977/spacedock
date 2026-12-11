import QtQuick
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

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
  readonly property string agentState: dock.itemsAgentState(sec.items)
  readonly property bool urgent: dock.config.attention !== "off" && dock.itemsUrgent(sec.items)

  readonly property int pad: Style.spacing.sm
  // Exact row width even while collapsed (row hidden), preventing any 1-frame
  // jump on unfold or preview placement.
  readonly property real rowWidth: row.visible && row.implicitWidth > 0 ? row.implicitWidth
    : sec.items.length > 0 ? sec.items.length * sec.dockWindow.slotSize
      + Math.max(0, sec.items.length - 1) * sec.dockWindow.iconGap
      + (sec.pinnedCount > 0 && sec.pinnedCount < sec.items.length ? 1 + Style.spacing.xs : 0) : 0
  width: labelBox.width + content.width + pad * 2
  // Its width once open, for the preview to take its place at once.
  readonly property real openWidth: labelBox.width + rowWidth + pad * 2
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
    radius: Model.innerRadius(sec.dock.radius, sec.dockWindow.gap)
    color: sec.dropTarget ? Style.hoverFill : sec.active ? Style.selectedAccentFill : "transparent"
    border.width: sec.dropTarget ? 1 : 0
    border.color: sec.dock.ink.accent
    Behavior on color { ColorAnimation { duration: sec.dock.duration(180) } }
  }

  HoverHandler {
    onHoveredChanged: {
      if (hovered) {
        openTimer.restart()
        // Fresh window places by the time the preview shows, so its tiles
        // do not move once it is up.
        if (sec.dockWindow.canPreview && !sec.active && !sec.dockWindow.dragging)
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
    width: Math.max(digit.tightBoundingRect.width, Math.round(sec.dockWindow.iconSize * 0.45)) + Style.spacing.sm
    height: parent.height

    // The number in the middle, centred by the digits' own outline, not their
    // text box: side bearings and the room for descenders would set it off.
    // The workspace's layout, when shown, sits on the line of the apps' dots.
    Item {
      anchors.fill: parent
      opacity: sec.active || (sec.section && sec.section.running) ? 1 : 0.5

      TextMetrics { id: digit; font: label.font; text: label.text }
      Text {
        id: label
        readonly property rect tight: digit.tightBoundingRect
        x: parent.width / 2 - (tight.x + tight.width / 2)
        y: parent.height / 2 - (baselineOffset + tight.y + tight.height / 2)
        text: sec.ws
        font.pixelSize: Math.round(sec.dockWindow.iconSize * 0.36)
        font.bold: sec.active
        color: sec.agentState === "waiting" || sec.urgent ? sec.dock.ink.warning : sec.active ? sec.dock.ink.accent : sec.dock.ink.text
      }
      Image {
        visible: sec.dock.config.layoutIcons
        width: Math.round(sec.dockWindow.iconSize * 0.16)
        height: width
        x: (parent.width - width) / 2
        // Centred on AppIcon's dots: 4 high, their margin off the bottom.
        y: parent.height - Math.max(1, Math.round(sec.dockWindow.iconInset / 3)) - 2 - height / 2
        readonly property string mode: sec.dock.layouts[sec.key] || ""
        source: visible ? sec.dock.layoutMarkSource(mode, label.color) : ""
        sourceSize: Qt.size(width * 2, height * 2)
        smooth: true
        mipmap: true
      }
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
    // Not while open: an icon's hop rises above the row.
    clip: unfold < 1
    // Only the folding animates here: room opening in the row is followed
    // frame by frame, or the clip would lag behind the icons it pushes.
    property real unfold: sec.collapsed ? 0 : 1
    Behavior on unfold { NumberAnimation { duration: sec.dock.duration(220); easing.type: Easing.OutCubic } }
    width: Math.round(stack.width + (sec.rowWidth - stack.width) * unfold)

    Row {
      id: row
      spacing: sec.dockWindow.iconGap
      // Only once fully open: a click while it unfolds goes to the stack.
      enabled: content.unfold === 1
      opacity: sec.collapsed ? 0 : 1
      visible: opacity > 0
      Behavior on opacity { NumberAnimation { duration: sec.dock.duration(180) } }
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
            color: sec.dock.ink.text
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
      urgent: sec.urgent && sec.dock.config.attention === "bounce"
      enabled: sec.collapsed || content.unfold < 1
      opacity: sec.collapsed ? 1 : 0
      visible: opacity > 0
      Behavior on opacity { NumberAnimation { duration: sec.dock.duration(180) } }
      onClicked: if (sec.section) sec.dock.activateSpace(sec.section)
    }
  }
}
