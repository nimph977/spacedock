import QtQuick
import qs.Commons
import qs.Commons as Commons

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

  readonly property bool hovered: mouse.containsMouse && !dockWindow.dragging
  onHoveredChanged: dockWindow.hoverIcon(hovered ? icon : null, hovered ? dockWindow.dock.nameFor(key) : "")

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
    opacity: icon.dockWindow.dragKey === icon.key && icon.dockWindow.dragFromWs === icon.ws ? 0.25
      : icon.running ? 1 : 0.5
    scale: icon.hovered ? 1.15 : 1
    transformOrigin: Item.Bottom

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
