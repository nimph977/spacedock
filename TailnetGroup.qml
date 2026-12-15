import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model
import "DockFit.js" as Fit

// The tailnet's online machines at the dock's end. Folded (as set) it is the
// Tailscale mark, which opens while the pointer rests on it or files are
// dragged over it. A machine: a click shows its menu, files dropped on it are
// sent with Taildrop.
Item {
  id: group

  required property var dockWindow
  readonly property var dock: dockWindow.dock
  readonly property var devices: dock.tailnet.devices
  readonly property string dropKey: "tailnet"
  readonly property var plan: dockWindow.fit.rows.tailnet
  readonly property bool collapsed: plan.folded

  visible: plan.count > 0 && devices.length > 0
  height: dockWindow.slotSize
  // As on the shelf: only the folding animates.
  property real progress: collapsed ? 0 : 1
  readonly property real unfold: dockWindow.animateFold ? progress : collapsed ? 0 : 1
  Behavior on progress {
    enabled: group.dockWindow.animateFold
    NumberAnimation { duration: group.dock.duration(220); easing.type: Easing.OutCubic }
  }
  readonly property int rowWidth: Fit.rowWidth(dockWindow.fit, Math.min(plan.count, devices.length))
  width: Math.round(dockWindow.slotSize + (rowWidth - dockWindow.slotSize) * unfold)
  clip: unfold < 1

  HoverHandler { id: groupHover }
  Timer { running: groupHover.hovered && group.dockWindow.canDwell; interval: 450; onTriggered: group.dockWindow.dwell(group) }

  Row {
    id: row
    spacing: group.dockWindow.iconGap
    // Folded, the machines under the mark take no hover, clicks or drops.
    enabled: !group.collapsed && group.unfold === 1
    opacity: group.collapsed ? 0 : 1
    visible: opacity > 0
    Behavior on opacity { enabled: !group.dockWindow.snapFit; NumberAnimation { duration: group.dock.duration(180) } }
    Repeater {
      model: group.devices
      delegate: Device {}
    }
  }

  // The Tailscale mark: a 3×3 grid of dots, the inactive ones faded.
  Item {
    width: group.dockWindow.slotSize
    height: group.dockWindow.slotSize
    enabled: group.collapsed
    opacity: group.collapsed ? 1 : 0
    visible: opacity > 0
    Behavior on opacity { enabled: !group.dockWindow.snapFit; NumberAnimation { duration: group.dock.duration(180) } }
    readonly property string art: group.dock.glyphSource("tailscale")
    // The icon set's Tailscale icon in the theme's colours, where the set has one.
    SmoothIcon {
      visible: parent.art !== ""
      anchors.centerIn: parent
      width: group.dockWindow.iconSize
      height: width
      sourceSize: Qt.size(width * 2, height * 2)
      source: parent.art
      scale: mark.scale
    }
    Grid {
      id: mark
      visible: parent.art === ""
      readonly property int dot: Math.round(group.dockWindow.iconSize * 0.22)
      anchors.centerIn: parent
      columns: 3
      spacing: Math.round(group.dockWindow.iconSize * 0.1)
      scale: markMouse.containsMouse ? 1.15 : 1
      Behavior on scale { NumberAnimation { duration: group.dock.duration(120); easing.type: Easing.OutCubic } }
      Repeater {
        model: [0.24, 0.24, 0.24, 1, 1, 1, 0.24, 1, 0.24]
        delegate: Rectangle {
          required property real modelData
          width: mark.dot
          height: mark.dot
          radius: width / 2
          color: group.dock.ink.text
          opacity: modelData
        }
      }
    }
    MouseArea {
      id: markMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: { group.dock.refreshTailnet(); group.dockWindow.openItem(group) }
    }
  }

  component Device: Item {
    id: device
    required property var modelData
    required property int index
    visible: index < group.plan.count
    width: group.dockWindow.slotSize
    height: group.dockWindow.slotSize

    readonly property bool hovered: mouse.containsMouse && device.enabled && !group.dockWindow.dragging
    onHoveredChanged: group.dockWindow.hoverIcon(hovered ? device : null, modelData.name)
    readonly property string hoverStyle: group.dock.config.hover

    readonly property bool dropOver: drop.containsDrag && group.dockWindow.dropOwner === drop
    readonly property bool dropOk: dropOver && drop.armed && modelData.canSend
    DropArea {
      id: drop
      property string peerId: ""
      property string dns: ""
      property bool armed: false
      anchors.fill: parent
      onEntered: function(drag) {
        if (!(drag.supportedActions & Qt.CopyAction) || !Model.droppedPaths(drag.urls).length) {
          drag.accepted = false
          return
        }
        peerId = device.modelData.id || ""
        dns = device.modelData.dns || ""
        armed = group.dockWindow.enterSlot(drop, drag, JSON.stringify([peerId, dns]))
        drag.accept(Qt.CopyAction)
      }
      onExited: {
        var peer = group.devices[device.index]
        group.dockWindow.exitSlot(drop, peer && peer.id === peerId && peer.dns === dns)
      }
      onDropped: function(event) {
        // Capture the recipient while the row is still held open. The
        // backing list can change before Qt retires its old delegates.
        var peer = group.devices[device.index]
        var current = armed && row.opacity === 1
          && peerId && dns && peer && peer.id === peerId && peer.dns === dns && peer.canSend
          && !group.devices.some(function(p) { return p.id !== peerId && p.dns === dns })
        var paths = Model.droppedPaths(event.urls)
        if (!group.dockWindow.finishDrop(drop, event) || !current || !(event.supportedActions & Qt.CopyAction) || !paths.length) {
          event.accepted = false
          return
        }
        event.accept(Qt.CopyAction)
        group.dock.sendTo(peer, paths)
      }
    }

    // As behind an app: the glow on hover and under a drop it takes.
    Rectangle {
      anchors.centerIn: parent
      width: group.dockWindow.iconSize * 1.2
      height: width
      radius: width / 2
      color: group.dock.ink.accent
      opacity: device.dropOk ? 0.35 : device.hovered && device.hoverStyle === "glow" ? 0.28 : 0
      visible: opacity > 0
      scale: device.dropOk || (device.hovered && device.hoverStyle === "glow") ? 1 : 0.8
      Behavior on scale { NumberAnimation { duration: group.dock.duration(160); easing.type: Easing.OutCubic } }
      Behavior on opacity { NumberAnimation { duration: group.dock.duration(160) } }
    }

    SmoothIcon {
      anchors.centerIn: parent
      anchors.verticalCenterOffset: device.hovered && device.hoverStyle === "lift" ? -Math.round(group.dockWindow.iconSize * 0.18) : 0
      width: group.dockWindow.iconSize
      height: width
      sourceSize: Qt.size(width * 2, height * 2)
      fillMode: Image.PreserveAspectFit
      source: group.dock.deviceIconSource(device.modelData.os)
      transformOrigin: Item.Bottom
      // A drag of files it cannot take (Taildrop off for it) dims it.
      opacity: device.dropOver && !device.dropOk ? 0.3 : 1
      scale: device.dropOk ? 1.2 : device.hovered && device.hoverStyle === "scale" ? 1.15 : 1
      Behavior on scale { NumberAnimation { duration: group.dock.duration(120); easing.type: Easing.OutCubic } }
      Behavior on opacity { NumberAnimation { duration: group.dock.duration(160) } }
      Behavior on anchors.verticalCenterOffset { NumberAnimation { duration: group.dock.duration(140); easing.type: Easing.OutCubic } }
    }

    MouseArea {
      id: mouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      onClicked: group.dockWindow.openDeviceMenu(device, device.modelData)
    }
  }
}
