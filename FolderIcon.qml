import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// A folder on the dock: its icon, or with "stack" its newest files piled up.
// It lists the folder when it loads, when its popup opens and, as a stack,
// every half minute. Left click shows the contents, right click the menu.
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

  property var listing: []
  readonly property var entries: Model.sortEntries(listing, folder.sort)
  readonly property bool stack: folder.display === "stack" && entries.length > 0

  width: dockWindow.slotSize
  height: dockWindow.slotSize

  readonly property bool hovered: mouse.containsMouse && !dockWindow.dragging
  onHoveredChanged: dockWindow.hoverIcon(hovered && dockWindow.openFolderItem !== folderIcon ? this : null, folder.name)

  function refresh() {
    lister.running = false
    lister.running = true
  }
  Component.onCompleted: refresh()
  onPathChanged: refresh()

  // shortcut: polls a stack every 30 s instead of watching the directory; use inotifywait if it lags.
  Timer {
    interval: 30000
    repeat: true
    running: folderIcon.folder.display === "stack"
    onTriggered: folderIcon.refresh()
  }

  Process {
    id: lister
    command: Model.listCommand(folderIcon.path)
    stdout: StdioCollector {
      id: listOut
      // An unchanged folder keeps its entries, so an open popup is not rebuilt.
      onStreamFinished: if (listOut.text !== folderIcon.listingText) {
        folderIcon.listingText = listOut.text
        folderIcon.listing = Model.parseListing(listOut.text, folderIcon.path)
      }
    }
  }
  property string listingText: ""

  // Thumbnails of what the popup shows, made in the background in its order
  // and cached on disk; each shows up as it is ready.
  onEntriesChanged: {
    thumbMaker.running = false
    thumbMaker.command = dock.thumbCommand(entries.slice(0, Model.SHOWN_MAX))
    thumbMaker.running = true
  }
  Process {
    id: thumbMaker
    stdout: SplitParser { onRead: function(key) { folderIcon.dock.thumbReady(key) } }
  }

  Item {
    id: art
    anchors.centerIn: parent
    width: folderIcon.dockWindow.iconSize
    height: width
    opacity: !folderIcon.drive && folderIcon.dockWindow.dragging && folderIcon.dockWindow.dragFolder === folderIcon.index ? 0.25 : 1
    scale: folderIcon.dropOver ? 1.15 : folderIcon.hovered && folderIcon.dock.config.hover === "scale" ? 1.15 : 1
    transformOrigin: Item.Bottom
    Behavior on scale { NumberAnimation { duration: folderIcon.dock.duration(120); easing.type: Easing.OutCubic } }

    Image {
      anchors.fill: parent
      visible: !folderIcon.stack
      sourceSize.width: width * 2
      sourceSize.height: height * 2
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
        z: 3 - index
        rotation: [0, -8, 7][index]
      }
    }
  }

  // Files dropped on the folder are copied into it.
  property var dropPaths: []
  readonly property bool dropOver: drop.containsDrag
  DropArea {
    id: drop
    anchors.fill: parent
    onEntered: function(drag) {
      folderIcon.dropPaths = Model.droppedPaths(drag.urls)
      folderIcon.dockWindow.dropHover = true
      if (folderIcon.dropPaths.length) drag.accept(Qt.CopyAction)
      else drag.accepted = false
    }
    onExited: folderIcon.dockWindow.dropHover = false
    onDropped: function(drop) {
      folderIcon.dockWindow.dropHover = false
      if (!folderIcon.dropPaths.length) return
      drop.accept(Qt.CopyAction)
      folderIcon.dock.copyInto(folderIcon.folder, folderIcon.dropPaths, folderIcon.refresh)
    }
  }

  Rectangle {
    anchors.fill: parent
    radius: Model.corner(Style.cornerRadius, 8)
    color: Style.hoverFill
    border.width: 1
    border.color: folderIcon.dock.ink.accent
    visible: folderIcon.dropOver && folderIcon.dropPaths.length > 0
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
      if (moved) { folderIcon.dockWindow.endDrag(); moved = false; return }
      if (!containsMouse) return
      if (event.button === Qt.RightButton) folderIcon.dockWindow.openFolderMenu(folderIcon)
      else folderIcon.dockWindow.toggleFolder(folderIcon)
    }
    onCanceled: if (moved) { folderIcon.dockWindow.cancelDrag(); moved = false }
  }
}
