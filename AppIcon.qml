import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// One app in a section or on the shelf: its icon, a dot per window (a bar for
// the focused one), dimmed while a pinned app is not running. A press that
// moves becomes a drag the dock window carries; a press that does not is a
// click (left: activated, right: menu).
Item {
  id: icon

  required property var dockWindow
  required property string key
  // The model item (Model.buildSections / shelfItems) or null.
  property var item: null
  // The workspace the icon sits in, -1 on the shelf.
  property int ws: -1
  // Windows the dots count: those on this workspace, or on the shelf those
  // on the one in front.
  readonly property var dotWindows: !item ? [] : ws >= 1 ? item.windows : (item.here || [])
  readonly property bool running: !!item && item.windows.length > 0
  readonly property bool focused: dotWindows.some(function(w) { return w.focused })

  signal activated()
  signal menuRequested()

  readonly property int size: dockWindow.iconSize
  width: dockWindow.slotSize
  height: dockWindow.slotSize

  // A disabled MouseArea still reports the pointer: an icon under a folded
  // stack is not hovered.
  readonly property bool hovered: mouse.containsMouse && icon.enabled && !dockWindow.dragging
  readonly property string hoverStyle: dockWindow.dock.config.hover
  readonly property string attention: dockWindow.dock.config.attention
  // A window of this app asked for attention and has not been seen since.
  readonly property bool urgent: attention !== "off" && dockWindow.dock.isUrgent(item ? item.windows : [])
  onHoveredChanged: dockWindow.hoverIcon(hovered ? icon : null, hovered ? dockWindow.dock.nameFor(key) : "")

  // Just dropped here from the launcher: it pops into the room it was given.
  readonly property bool landed: dockWindow.landKey === key && dockWindow.landTarget === (ws >= 1 ? String(ws) : "shelf")
  onLandedChanged: if (landed) land.restart()
  Component.onCompleted: if (landed) land.restart()
  NumberAnimation {
    id: land
    target: icon
    property: "scale"
    from: 0.3
    to: 1
    duration: Style.duration(380)
    easing.type: Easing.OutBack
    easing.overshoot: 2
  }

  // Files dragged over the icon: taken when the app opens all of their
  // types, then opened with it (in a section, on its workspace).
  property var dropPaths: []
  readonly property bool dropOver: drop.containsDrag
  readonly property bool dropOk: dropOver && dockWindow.dock.canOpen(key, dropPaths)
  DropArea {
    id: drop
    anchors.fill: parent
    onEntered: function(drag) {
      icon.dropPaths = Model.droppedPaths(drag.urls)
      icon.dockWindow.dropHover = true
      if (!icon.dropPaths.length) { drag.accepted = false; return }
      icon.dockWindow.dock.probeDrop(icon.dropPaths)
      drag.accept(Qt.CopyAction)
    }
    onExited: icon.dockWindow.dropHover = false
    onDropped: function(drop) {
      icon.dockWindow.dropHover = false
      if (!icon.dropOk) return
      drop.accept(Qt.CopyAction)
      icon.dockWindow.dock.openWith(icon.key, icon.dropPaths, icon.ws)
    }
  }

  // The glow behind a hovered icon, and the ring an urgent one pulses.
  Rectangle {
    anchors.centerIn: image
    width: icon.size * 1.2
    height: width
    radius: width / 2
    color: icon.urgent && icon.attention === "pulse" ? Commons.Color.warning : Commons.Color.accent
    opacity: icon.dropOk ? 0.35
      : icon.urgent && icon.attention === "pulse" ? 0.15 + 0.3 * icon.pulse
      : icon.hovered && icon.hoverStyle === "glow" ? 0.28 : 0
    scale: icon.dropOk || (icon.hovered && icon.hoverStyle === "glow") ? 1 : 0.8
    Behavior on scale { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
    Behavior on opacity { enabled: !icon.urgent; NumberAnimation { duration: Style.duration(160) } }
  }

  property real pulse: 0
  SequentialAnimation on pulse {
    running: icon.urgent && icon.attention === "pulse"
    loops: Animation.Infinite
    NumberAnimation { to: 1; duration: 600; easing.type: Easing.InOutSine }
    NumberAnimation { to: 0; duration: 600; easing.type: Easing.InOutSine }
    onRunningChanged: if (!running) icon.pulse = 0
  }

  // Bounce while urgent: two hops, then a rest.
  property real hop: 0
  SequentialAnimation on hop {
    running: icon.urgent && icon.attention === "bounce"
    loops: Animation.Infinite
    NumberAnimation { to: 1; duration: 180; easing.type: Easing.OutQuad }
    NumberAnimation { to: 0; duration: 260; easing.type: Easing.OutBounce }
    NumberAnimation { to: 0.6; duration: 150; easing.type: Easing.OutQuad }
    NumberAnimation { to: 0; duration: 220; easing.type: Easing.OutBounce }
    PauseAnimation { duration: 1400 }
    onRunningChanged: if (!running) icon.hop = 0
  }

  Image {
    id: image
    anchors.centerIn: parent
    width: icon.size
    height: icon.size
    sourceSize.width: icon.size * 2
    sourceSize.height: icon.size * 2
    source: icon.dockWindow.dock.iconFor(icon.key)
    asynchronous: true
    smooth: true
    mipmap: true
    // A drag of files it cannot open dims it.
    opacity: icon.dockWindow.dragKey === icon.key && icon.dockWindow.dragFromWs === icon.ws ? 0.25
      : icon.dropOver && !icon.dropOk ? 0.3
      : icon.running ? 1 : 0.5
    scale: icon.dropOk ? 1.2 : icon.hovered && icon.hoverStyle === "scale" ? 1.15 : 1
    transformOrigin: Item.Bottom
    anchors.verticalCenterOffset: -(icon.hovered && icon.hoverStyle === "lift" ? Math.round(icon.size * 0.18) : 0)
      - Math.round(icon.size * 0.35 * icon.hop)
    Behavior on anchors.verticalCenterOffset { enabled: icon.hop === 0; NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

    Behavior on scale { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
    Behavior on opacity { NumberAnimation { duration: Style.duration(160) } }
  }

  AgentBadge {
    state: icon.dockWindow.dock.agentState(icon.ws >= 1 ? icon.dotWindows : (icon.item ? icon.item.windows : []))
    size: Math.round(icon.size * 0.42)
    x: image.x + image.width - width * 0.7
    y: image.y - height * 0.3
    z: 2
  }

  Row {
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    anchors.bottomMargin: Math.max(1, Math.round(icon.dockWindow.iconInset / 3))
    spacing: 3
    Repeater {
      model: Math.min(3, icon.dotWindows.length)
      delegate: Rectangle {
        required property int index
        readonly property bool bar: icon.focused && index === 0
        width: bar ? 10 : 4
        height: 4
        radius: 2
        color: bar ? Commons.Color.accent : Commons.Color.bar.text
        Behavior on width { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
      }
    }
  }

  MouseArea {
    id: mouse
    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
    cursorShape: Qt.PointingHandCursor
    property point pressAt
    property bool moved: false

    onPressed: function(event) {
      pressAt = Qt.point(event.x, event.y)
      moved = false
    }
    onPositionChanged: function(event) {
      if (!pressed || !(pressedButtons & Qt.LeftButton)) return
      var p = mapToItem(icon.dockWindow.contentItem, event.x, event.y)
      if (!moved && Math.hypot(event.x - pressAt.x, event.y - pressAt.y) > 6) {
        moved = true
        icon.dockWindow.startDrag(icon.key, icon.ws, p)
      }
      if (moved) icon.dockWindow.moveDrag(p)
    }
    onReleased: function(event) {
      if (moved) { icon.dockWindow.endDrag(); moved = false; return }
      if (!containsMouse) return
      if (event.button === Qt.RightButton) icon.menuRequested()
      else if (event.button === Qt.LeftButton) icon.activated()
    }
    onCanceled: if (moved) { icon.dockWindow.cancelDrag(); moved = false }
  }
}
