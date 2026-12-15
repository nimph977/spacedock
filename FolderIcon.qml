import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// A folder on the dock: its icon, or with "stack" its newest files piled up.
// Opening it or changing a watched stack refreshes its contents.
// Left click shows the contents, right click the menu.
// A plugged-in drive is one too, which stays put: it leaves when ejected.
Item {
  id: folderIcon

  required property var dockWindow
  required property var modelData
  required property int index
  readonly property var folder: modelData
  readonly property bool drive: !!folder.disk
  readonly property var dock: dockWindow.dock
  readonly property string path: dock.expandPath(folder.path)

  readonly property alias listing: files.result
  readonly property alias entries: files.entries
  readonly property bool stack: folder.display === "stack" && entries.length > 0

  width: dockWindow.slotSize
  height: dockWindow.slotSize

  readonly property bool hovered: mouse.containsMouse && !dockWindow.dragging
  onHoveredChanged: dockWindow.hoverIcon(hovered && dockWindow.openFolderItem !== folderIcon ? this : null, folder.name)

  readonly property bool popupOpen: dockWindow.openFolderItem === folderIcon
  property string nestedPath: ""
  // The Loader can destroy the popup before its Binding gets to reset us.
  onPopupOpenChanged: if (!popupOpen) nestedPath = ""

  FolderListing {
    id: files
    dock: folderIcon.dock
    path: folderIcon.path
    sort: folderIcon.folder.sort
    limit: folderIcon.popupOpen && !folderIcon.nestedPath ? Model.SHOWN_MAX : folderIcon.folder.display === "stack" ? 3 : 0
  }
  function refresh() { files.refresh() }

  Item {
    id: art
    anchors.centerIn: parent
    width: folderIcon.dockWindow.iconSize
    height: width
    opacity: !folderIcon.drive && folderIcon.dockWindow.dragging && folderIcon.dockWindow.dragFolder === folderIcon.index ? 0.25 : 1
    scale: folderIcon.dropOver ? 1.15 : folderIcon.hovered && folderIcon.dock.config.hover === "scale" ? 1.15 : 1
    transformOrigin: Item.Bottom
    Behavior on scale { NumberAnimation { duration: folderIcon.dock.duration(120); easing.type: Easing.OutCubic } }

    SmoothIcon {
      anchors.fill: parent
      visible: !folderIcon.stack
      sourceSize: Qt.size(width * 2, height * 2)
      fillMode: Image.PreserveAspectFit
      source: folderIcon.dock.folderIconSource(folderIcon.folder.icon)
    }

    // The newest three, the first on top, each turned a little.
    Repeater {
      model: folderIcon.stack ? Math.min(3, folderIcon.entries.length) : 0
      delegate: FileThumb {
        required property int index
        entry: folderIcon.entries[index]
        dock: folderIcon.dock
        raised: true
        anchors.centerIn: parent
        // As tall as an app icon; a wide picture may reach into the slot's margin.
        width: parent.width * 1.2
        height: parent.height
        sourceSize: Qt.size(Math.ceil(width * 2), Math.ceil(height * 2))
        z: 3 - index
        rotation: [0, -8, 7][index]
      }
    }
  }

  // Files dropped on the folder are copied into it.
  readonly property bool dropOver: drop.containsDrag && dockWindow.dropOwner === drop
  DropArea {
    id: drop
    property string selectedKey: ""
    property bool armed: false
    anchors.fill: parent
    onEntered: function(drag) {
      if (!(drag.supportedActions & Qt.CopyAction) || !Model.droppedPaths(drag.urls).length) {
        drag.accepted = false
        return
      }
      selectedKey = folderIcon.dockWindow.folderKey(folderIcon.folder)
      armed = folderIcon.dockWindow.enterSlot(drop, drag, selectedKey)
      drag.accept(Qt.CopyAction)
    }
    function current() {
      var w = folderIcon.dockWindow
      return selectedKey === w.folderKey(folderIcon.folder)
        && (!folderIcon.drive || folderIcon.dock.driveFolders.some(d => w.folderKey(d) === selectedKey))
    }
    onExited: folderIcon.dockWindow.exitSlot(drop, current())
    onDropped: function(event) {
      var paths = Model.droppedPaths(event.urls)
      if (!folderIcon.dockWindow.finishDrop(drop, event) || !armed || !current() || !(event.supportedActions & Qt.CopyAction) || !paths.length) {
        event.accepted = false
        return
      }
      event.accept(Qt.CopyAction)
      folderIcon.dock.copyInto(folderIcon.folder, paths)
    }
  }

  Rectangle {
    anchors.fill: parent
    radius: Model.corner(Style.cornerRadius, 8)
    color: Style.hoverFill
    border.width: 1
    border.color: folderIcon.dock.ink.accent
    visible: folderIcon.dropOver
  }

  // A press that moves becomes a drag: let go off the dock, the folder leaves it.
  MouseArea {
    id: mouse
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    property point pressAt
    property bool moved: false
    onPressed: function(event) {
      pressAt = Qt.point(event.x, event.y)
      moved = false
    }
    onPositionChanged: function(event) {
      if (!pressed || !(pressedButtons & Qt.LeftButton) || folderIcon.drive) return
      var p = mapToItem(folderIcon.dockWindow.contentItem, event.x, event.y)
      if (!moved && Math.hypot(event.x - pressAt.x, event.y - pressAt.y) > 6) {
        moved = true
        folderIcon.dockWindow.startDrag("", -1, p, folderIcon.index)
      }
      if (moved) folderIcon.dockWindow.moveDrag(p)
    }
    onReleased: function(event) {
      if (moved) {
        folderIcon.dockWindow.endDrag(mapToItem(folderIcon.dockWindow.contentItem, event.x, event.y))
        moved = false
        return
      }
      if (!containsMouse) return
      if (event.button === Qt.RightButton) folderIcon.dockWindow.openFolderMenu(folderIcon)
      else folderIcon.dockWindow.toggleFolder(folderIcon)
    }
    onCanceled: if (moved) { folderIcon.dockWindow.cancelDrag(); moved = false }
  }
}
