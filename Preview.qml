import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// A live picture of a workspace above its section: its windows where they
// are on screen, the most recently used on top. Clicking a window focuses it,
// clicking around them goes to the workspace. An empty workspace shows the
// apps its label would start. Captures run only while the picture is shown.
Item {
  id: preview

  required property var dockWindow
  readonly property var dock: dockWindow.dock
  // The Section it shows, or null.
  property Item section: null
  readonly property int ws: section ? section.ws : -1
  readonly property bool shown: !!section

  readonly property var workspace: Hyprland.workspaces.values.find(function(w) { return w.id === preview.ws }) || null
  readonly property var monitor: workspace && workspace.monitor ? workspace.monitor : dockWindow.monitor
  readonly property var area: monitor ? Model.monitorArea({
    x: monitor.x, y: monitor.y, width: monitor.width, height: monitor.height, scale: monitor.scale,
    transform: monitor.lastIpcObject ? monitor.lastIpcObject.transform || 0 : 0
  }) : { x: 0, y: 0, width: 16, height: 9 }

  readonly property int pad: Style.spacing.md
  readonly property int boxHeight: dockWindow.previewHeight
  readonly property int boxWidth: Math.min(Math.round(boxHeight * area.width / area.height), Math.round(dockWindow.width * 0.45))

  readonly property var windows: shown ? dock.windows.filter(function(w) { return w.ws === preview.ws }) : []
  readonly property var byAddress: {
    var map = {}
    preview.windows.forEach(function(w) { map[w.address] = w })
    return map
  }
  readonly property var layout: Model.previewLayout(preview.windows, preview.area, boxWidth, boxHeight, 3)
  readonly property var layoutByAddress: {
    var map = {}
    preview.layout.forEach(function(t) { map[t.address] = t })
    return map
  }
  // Tiles follow the windows by address, so a window that moves keeps its
  // capture instead of starting a new one.
  KeyedModel { id: tiles }
  onLayoutChanged: tiles.sync(preview.layout.map(function(t) { return t.address }))
  Component.onCompleted: {
    tiles.sync(preview.layout.map(function(t) { return t.address }))
    if (shown) Hyprland.refreshToplevels()
  }
  readonly property var pinned: section && section.section ? section.section.items.filter(function(i) { return i.pinned }) : []

  width: boxWidth + pad * 2
  height: boxHeight + pad * 2
  visible: shown
  opacity: shown ? 1 : 0
  Behavior on opacity { NumberAnimation { duration: preview.dock.duration(140); easing.type: Easing.OutCubic } }

  // Window places come from Hyprland's last report; ask for a fresh one.
  onShownChanged: if (shown) Hyprland.refreshToplevels()

  HoverHandler {
    id: hover
    onHoveredChanged: preview.dockWindow.previewHovered(hovered)
  }

  Rectangle {
    anchors.fill: parent
    radius: Model.corner(Style.cornerRadius, 10)
    color: Commons.Color.popups.background
    border.width: Style.normalBorderWidth
    border.color: Commons.Color.popups.border
  }

  Rectangle {
    id: box
    x: preview.pad
    y: preview.pad
    width: preview.boxWidth
    height: preview.boxHeight
    radius: Model.corner(Style.cornerRadius, 6)
    color: Commons.Color.background
    clip: true

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        if (preview.section && preview.section.section) preview.dock.activateSpace(preview.section.section)
        preview.dockWindow.closePreview()
      }
    }

    Repeater {
      model: tiles
      delegate: Item {
        id: tile
        required property string key
        readonly property var place: preview.layoutByAddress[key] || { x: 0, y: 0, width: 1, height: 1, z: 0 }
        readonly property var win: preview.byAddress[key] || null
        x: place.x
        y: place.y
        // Above the box's own click area, the latest used on top.
        z: 100 + place.z
        width: place.width
        height: place.height

        Rectangle {
          anchors.fill: parent
          radius: Style.cornerRadius > 0 ? 3 : 0
          color: Util.alpha(Commons.Color.foreground, 0.08)
          Image {
            anchors.centerIn: parent
            readonly property int side: Math.min(parent.width, parent.height) * 0.4
            width: side
            height: side
            sourceSize.width: side * 2
            sourceSize.height: side * 2
            source: tile.win ? preview.dock.iconFor(tile.win.key) : ""
            visible: capture.opacity < 1
            asynchronous: true
          }
        }

        ScreencopyView {
          id: capture
          anchors.fill: parent
          captureSource: tile.win && preview.shown ? tile.win.toplevel : null
          live: true
          // Fades in over the icon instead of popping.
          opacity: hasContent ? 1 : 0
          Behavior on opacity { NumberAnimation { duration: preview.dock.duration(160) } }
          constraintSize: Qt.size(Math.round(tile.width * 2), Math.round(tile.height * 2))
        }

        Rectangle {
          anchors.fill: parent
          radius: Style.cornerRadius > 0 ? 3 : 0
          color: "transparent"
          border.width: tileMouse.containsMouse ? 2 : 1
          border.color: tileMouse.containsMouse ? Commons.Color.accent : Util.alpha(Commons.Color.foreground, 0.15)
        }

        AgentBadge {
          state: tile.win ? preview.dock.agentState([tile.win]) : ""
          size: Math.round(preview.dockWindow.iconSize * 0.42)
          motion: preview.dock.animates
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: 4
        }

        MouseArea {
          id: tileMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            if (tile.win) preview.dock.focusWindow(tile.win)
            preview.dockWindow.closePreview()
          }
        }
      }
    }

    // Nothing runs there: the apps the label would start.
    Column {
      anchors.centerIn: parent
      visible: preview.layout.length === 0
      spacing: Style.spacing.md
      Row {
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: Style.spacing.md
        Repeater {
          model: preview.pinned
          delegate: Image {
            required property var modelData
            width: preview.dockWindow.iconSize
            height: preview.dockWindow.iconSize
            sourceSize.width: width * 2
            sourceSize.height: height * 2
            source: preview.dock.iconFor(modelData.key)
            asynchronous: true
          }
        }
      }
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        text: preview.pinned.length ? preview.dock.t("preview.startSet") : preview.dock.t("preview.empty")
        color: Util.alpha(Commons.Color.foreground, 0.6)
        font.pixelSize: Math.round(preview.dockWindow.iconSize * 0.34)
      }
    }
  }

  Text {
    x: box.x + Style.spacing.md
    y: box.y + Style.spacing.sm
    z: 5
    text: preview.ws
    color: Commons.Color.foreground
    style: Text.Outline
    styleColor: Commons.Color.background
    font.pixelSize: Math.round(preview.dockWindow.iconSize * 0.42)
    font.bold: true
  }
}
