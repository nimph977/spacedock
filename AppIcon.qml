import QtQuick
import "Model.js" as Model

// One app in a section or on the shelf: its icon, a dot per window (a bar for
// the focused one), dimmed while a pinned app is not running. A press that
// moves becomes a drag the dock window carries; a press that does not is a
// click (left: activated, right: menu).
Item {
  id: icon

  required property var dockWindow
  property var ink: dockWindow.dock.ink
  required property string key
  // The model item (Model.buildSections / shelfItems) or null.
  property var item: null
  // The workspace the icon sits in, -1 on the shelf.
  property int ws: -1
  // Windows the dots count: those on this workspace, or on the shelf those
  // on the one in front.
  readonly property var dotWindows: !item ? [] : ws >= 1 ? item.windows : (item.here || [])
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
  readonly property string urgency: attention !== "off" && item ? Model.windowUrgency(item.windows, dockWindow.dock.urgent) : ""
  readonly property bool urgent: urgency !== ""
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
    duration: icon.dockWindow.dock.duration(380)
    easing.type: Easing.OutBack
    easing.overshoot: 2
  }

  // Files dragged over the icon: taken when the app opens all of their
  // types, then opened with it (in a section, on its workspace).
  property var dropCheck: null
  readonly property bool dropOver: dockWindow.dropOwner === drop
  readonly property bool dropOk: dropOver && !!dropCheck && dropCheck.accepted
  onDropOverChanged: if (!dropOver) cancelDrop()
  function cancelDrop() {
    if (dropCheck) dropCheck.destroy()
    dropCheck = null
  }
  Component.onDestruction: cancelDrop()
  readonly property alias fileDrop: drop
  Item {
    id: drop
    anchors.fill: parent
    function key() { return JSON.stringify(["app", icon.ws, icon.key]) }
    function enter(paths) {
      icon.dropCheck = icon.dockWindow.dock.probeDrop(icon.key, paths, icon.ws)
      return !!icon.dropCheck
    }
    function submit(paths) {
      if (!icon.item || !icon.dropCheck || !icon.dropCheck.submit(icon.key, paths, icon.ws)) return false
      icon.dropCheck = null
      return true
    }
  }

  // The glow behind a hovered icon, and the ring an urgent one pulses.
  // Instantiated lazily so resting icons allocate zero glow/pulse objects.
  Loader {
    active: icon.dropOk || (icon.urgent && icon.attention === "pulse") || (icon.hovered && icon.hoverStyle === "glow")
    anchors.centerIn: image
    sourceComponent: Component {
      Rectangle {
        id: glow
        anchors.centerIn: parent
        width: icon.size * 1.2
        height: width
        radius: width / 2
        color: icon.urgent && icon.attention === "pulse" ? icon.ink.warning : icon.ink.accent
        property real pulse: 0
        opacity: icon.dropOk ? 0.35
          : icon.urgent && icon.attention === "pulse" ? (pulsing.running ? 0.15 + 0.3 * pulse : 0.3)
          : icon.hovered && icon.hoverStyle === "glow" ? 0.28 : 0
        scale: icon.dropOk || (icon.hovered && icon.hoverStyle === "glow") ? 1 : 0.8
        SequentialAnimation on pulse {
          id: pulsing
          running: icon.visible && icon.urgency === "pulse" && icon.attention === "pulse" && icon.dockWindow.dock.animates && icon.dockWindow.shown
          loops: Animation.Infinite
          NumberAnimation { to: 1; duration: 600; easing.type: Easing.InOutSine }
          NumberAnimation { to: 0; duration: 600; easing.type: Easing.InOutSine }
          onRunningChanged: if (!running) glow.pulse = 0
        }
      }
    }
  }

  Loader {
    id: bouncerLoader
    readonly property bool wanted: icon.visible && icon.urgent && icon.attention === "bounce" && icon.dockWindow.dock.animates && icon.dockWindow.shown
    onWantedChanged: if (wanted) setSource(Qt.resolvedUrl("Bounce.qml"), { active: true }); else setSource("")
    Component.onCompleted: if (wanted) setSource(Qt.resolvedUrl("Bounce.qml"), { active: true })
  }
  readonly property real hop: bouncerLoader.item ? bouncerLoader.item.hop : 0

  SmoothIcon {
    id: image
    anchors.centerIn: parent
    width: icon.size
    height: icon.size
    sourceSize: Qt.size(icon.size * 2, icon.size * 2)
    source: icon.dockWindow.dock.iconFor(icon.key)
    // A drag of files it cannot open dims it. Whether it runs is the dots'
    // to say, as on macOS: a closed app is not dimmed.
    opacity: icon.dockWindow.dragKey === icon.key && icon.dockWindow.dragFromWs === icon.ws ? 0.25
      : icon.dropOver && !icon.dropOk ? 0.3 : 1
    scale: icon.dropOk ? 1.2 : icon.hovered && icon.hoverStyle === "scale" ? 1.15 : 1
    transformOrigin: Item.Bottom
    anchors.verticalCenterOffset: -(icon.hovered && icon.hoverStyle === "lift" ? Math.round(icon.size * 0.18) : 0)
      - Math.round(icon.size * 0.35 * icon.hop)
    Behavior on anchors.verticalCenterOffset { enabled: icon.hop === 0; NumberAnimation { duration: icon.dockWindow.dock.duration(140); easing.type: Easing.OutCubic } }

    Behavior on scale { NumberAnimation { duration: icon.dockWindow.dock.duration(120); easing.type: Easing.OutCubic } }
    Behavior on opacity { NumberAnimation { duration: icon.dockWindow.dock.duration(160) } }
  }

  // The coding agents in this app's windows: their state on a badge, and
  // the agent's own icon in the corner, unless the app is that agent.
  readonly property var agentWindows: icon.ws >= 1 ? icon.dotWindows : (icon.item ? icon.item.windows : [])
  readonly property var agent: agentWindows.length > 0 ? icon.dockWindow.dock.agentSummary(agentWindows) : Model.EMPTY_AGENT
  readonly property bool agentMark: !!agent.agent && icon.key !== "omarchy-agent-" + agent.agent && icon.key !== "org.omarchy." + agent.agent

  Loader {
    active: icon.agentMark
    x: image.x - width * 0.2
    y: image.y + image.height - height * 0.8
    width: Math.round(icon.size * 0.46)
    height: width
    z: 2
    sourceComponent: Component {
      SmoothIcon {
        anchors.fill: parent
        source: icon.dockWindow.dock.agentLogo(icon.agent.agent)
        sourceSize: Qt.size(width * 2, height * 2)
      }
    }
  }

  Loader {
    id: badgeLoader
    readonly property bool wanted: icon.agent.state !== ""
    z: 2
    function load() {
      setSource(Qt.resolvedUrl("AgentBadge.qml"), {
        state: Qt.binding(function() { return icon.agent.state }),
        count: Qt.binding(function() { return icon.agent.count }),
        size: Qt.binding(function() { return Math.round(icon.size * 0.42) }),
        motion: Qt.binding(function() { return icon.visible && icon.dockWindow.dock.animates && icon.dockWindow.shown })
      })
    }
    onWantedChanged: if (wanted) load(); else setSource("")
    Component.onCompleted: if (wanted && !source.toString()) load()
    x: image.x + image.width - width * 0.7
    y: image.y - height * 0.3
  }

  Row {
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    anchors.bottomMargin: icon.dockWindow.indicatorMargin
    spacing: 3
    Repeater {
      model: Math.min(3, icon.dotWindows.length)
      delegate: Rectangle {
        required property int index
        readonly property bool bar: icon.focused && index === 0
        width: bar ? 10 : height
        height: icon.dockWindow.spacing.dot
        radius: icon.dockWindow.dock.radius > 0 ? height / 2 : 0
        color: bar ? icon.ink.accent : icon.ink.text
        Behavior on width { NumberAnimation { duration: icon.dockWindow.dock.duration(160); easing.type: Easing.OutCubic } }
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
      if (moved) {
        icon.dockWindow.endDrag(mapToItem(icon.dockWindow.contentItem, event.x, event.y))
        moved = false
        return
      }
      if (!containsMouse) return
      if (event.button === Qt.RightButton) icon.menuRequested()
      else if (event.button === Qt.LeftButton) icon.activated()
    }
    onCanceled: if (moved) { icon.dockWindow.cancelDrag(); moved = false }
  }
}
