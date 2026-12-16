import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// A folder's contents above its icon, as the folder asks: a fan of its
// newest files curving up from the icon, a grid, or a list, each with a way
// into the file manager. A click opens a file and closes the popup; a click
// on a folder steps into it, and the path on top leads back.
Item {
  id: pop

  required property var dockWindow
  // The FolderIcon whose contents show, or null.
  property var folderItem: null
  readonly property var dock: dockWindow.dock
  readonly property var folder: folderItem ? folderItem.folder : null
  readonly property var listing: nested ? (subfolderLoader.item ? subfolderLoader.item.result : null) : folderItem ? folderItem.listing : null
  // A closed stack knows the total but only owns a sample. Reserve the
  // card's space without creating clickable or draggable sample rows.
  readonly property bool loading: !listing || !!listing.sample
  readonly property var entries: loading ? [] : listing.items
  readonly property int total: listing ? listing.count : 0
  readonly property bool partial: !!listing && listing.partial
  // The card has room for errors, an empty state and partial-scan notices.
  readonly property string view: {
    const preferred = folder ? Model.folderView(folder.view, total, nested || partial || !total) : "grid"
    if (preferred === "fan" && (fan.height > roomHeight || fan.width > roomWidth)) return "grid"
    return preferred
  }

  // The subfolders stepped into, as { name, path }; the folder itself has none.
  property var trail: []
  readonly property bool nested: trail.length > 0
  readonly property string here: nested ? trail[trail.length - 1].path : folderItem ? folderItem.path : ""
  function enter(entry) { pop.trail = pop.trail.concat([{ name: entry.name, path: entry.path }]) }
  // depth 0 is the folder itself.
  function goTo(depth) { pop.trail = pop.trail.slice(0, depth) }
  function back() { if (pop.nested) pop.goTo(pop.trail.length - 1) }

  onHereChanged: {
    hoveredEntry = null
    lookEntry = null
  }
  // Only the current level needs a full listing and a watch. Restore the
  // icon's own path when going back, switching icons or closing the popup.
  Binding {
    target: pop.folderItem
    property: "nestedPath"
    value: pop.here
    when: pop.nested && !!pop.folderItem
  }
  Loader {
    id: subfolderLoader
    active: pop.nested
    sourceComponent: Component {
      FolderListing {
        dock: pop.dock
        path: pop.here
        sort: pop.folder ? pop.folder.sort : "added"
        limit: Model.SHOWN_MAX
      }
    }
  }

  // The overlay can extend above a short display. Stay inside both bounds.
  property real maxHeight: 600
  readonly property real gap: dockWindow.gap || 0
  readonly property real screenH: dockWindow.screen ? dockWindow.screen.height : 1080
  readonly property real roomWidth: Math.max(0, dockWindow.width - gap * 2)
  readonly property real roomHeight: Math.max(0, Math.min(maxHeight, screenH - (dockWindow.dockTopFromBottom || 0) - gap * 2))

  // Where the folder icon's centre falls, from the left edge: the dock
  // window lines it up with the icon.
  readonly property real anchorX: view === "fan" ? fan.anchorX : width / 2

  visible: !!folderItem
  width: view === "fan" ? fan.width : card.width
  height: view === "fan" ? fan.height : card.height

  readonly property int fontSize: Math.round(dockWindow.iconSize * 0.34)
  readonly property color text: Commons.Color.popups.text
  readonly property color muted: Util.alpha(Commons.Color.popups.text, 0.6)

  // The file under the pointer, for Quick Look; and the file shown there.
  property var hoveredEntry: null
  property var lookEntry: null
  // While Quick Look is open it follows the pointer to the next file.
  onHoveredEntryChanged: if (lookEntry && hoveredEntry) lookEntry = hoveredEntry
  // Replacing a JS array resets both views to the top. Keep their delegates
  // and pointer state for cache-only updates. Images read the latest scan.
  property var rows: []
  onEntriesChanged: {
    if (Model.sameFolderRows(rows, entries)) return
    rows = entries
    hoveredEntry = null
    if (lookEntry) {
      const updated = entries.find(function(e) { return e.path === pop.lookEntry.path })
      // Symlinks and directories have no preview key, but their metadata can change.
      if (!updated || updated.key !== lookEntry.key || updated.dir !== lookEntry.dir || updated.size !== lookEntry.size)
        lookEntry = updated || null
    }
  }
  function hover(entry, on) {
    if (on) pop.hoveredEntry = entry
    else if (pop.hoveredEntry === entry) pop.hoveredEntry = null
  }

  // Space shows or hides Quick Look of the file under the pointer; Escape
  // closes Quick Look, then the popup; Backspace or Alt+Left steps back.
  Item {
    id: keys
    focus: true
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_Space) {
        pop.lookEntry = pop.lookEntry ? null : pop.hoveredEntry
        event.accepted = true
      } else if (event.key === Qt.Key_Escape) {
        if (pop.lookEntry) pop.lookEntry = null
        else pop.dockWindow.closeFolder()
        event.accepted = true
      } else if (pop.nested && (event.key === Qt.Key_Backspace
          || (event.key === Qt.Key_Left && event.modifiers & Qt.AltModifier))) {
        pop.back()
        event.accepted = true
      }
    }
  }

  function open(entry) {
    if (entry.dir) return pop.enter(entry)
    pop.dock.openPath(entry.path)
    pop.dockWindow.closeFolder()
  }
  function openFolder() {
    pop.dock.openPath(pop.here)
    pop.dockWindow.closeFolder()
  }

  // Grows out of the dock each time it opens.
  property real grow: 0
  function startOpen() {
    trail = []
    hoveredEntry = null
    lookEntry = null
    if (!folderItem) return
    grow = 0
    growAnim.restart()
    keys.forceActiveFocus()
  }
  onFolderItemChanged: startOpen()
  Component.onCompleted: if (folderItem) startOpen()
  // A file dragged out goes to whatever takes it: an app's window, a folder,
  // an icon on the dock. The popup stays until the drag ends.
  component DragOut: DragHandler {
    target: null
    onActiveChanged: if (active) pop.dockWindow.draggingOut = true
  }
  function dragEnded() {
    pop.dockWindow.draggingOut = false
    pop.dockWindow.closeFolder()
  }
  NumberAnimation { id: growAnim; target: pop; property: "grow"; to: 1; duration: pop.dock.duration(220); easing.type: Easing.OutCubic }

  // ---- fan

  Item {
    id: fan
    visible: pop.view === "fan"
    enabled: !pop.loading
    readonly property int icon: Math.round(pop.dockWindow.iconSize * 1.15)
    readonly property int step: Math.round(icon * 1.12)
    readonly property int shown: Math.min(Model.FAN_MAX, pop.total)
    readonly property int labelMax: Math.round(pop.fontSize * 16)
    readonly property int curve: Math.round(icon * 0.9)
    readonly property real anchorX: labelMax + Style.spacing.md + icon / 2
    width: anchorX + icon / 2 + curve + Style.spacing.md
    // Include the rise of the file-manager pill rotated by six degrees.
    height: (shown + 1) * step + Math.ceil(anchorX * Math.sin(Math.PI / 30))

    Repeater {
      model: fan.visible ? pop.loading ? 1 : fan.shown + 1 : 0
      delegate: Item {
        id: blade
        required property int index
        // The last blade is the way into the file manager.
        readonly property bool more: index === fan.shown
        readonly property var entry: more || pop.loading ? null : pop.rows[index]
        readonly property real t: (index + 1) / (fan.shown + 1)
        width: fan.width
        height: fan.step
        y: fan.height - (index + 1) * fan.step * pop.grow
        opacity: pop.grow

        Row {
          id: bladeRow
          x: fan.anchorX + fan.icon / 2 + fan.curve * blade.t * blade.t - width
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.spacing.md
          rotation: blade.t * 6
          transformOrigin: Item.Right
          layoutDirection: Qt.LeftToRight

          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(fan.labelMax, bladeName.implicitWidth + Style.spacing.lg * 2)
            height: bladeName.implicitHeight + Style.spacing.sm * 2
            radius: Style.cornerRadius > 0 ? height / 2 : 0
            color: bladeMouse.containsMouse ? Commons.Color.menu.selectedBackground : Commons.Color.popups.background
            border.width: Style.normalBorderWidth
            border.color: Commons.Color.popups.border
            Text {
              id: bladeName
              textFormat: Text.PlainText
              anchors.centerIn: parent
              width: Math.min(implicitWidth, fan.labelMax - Style.spacing.lg * 2)
              elide: Text.ElideMiddle
              text: pop.loading ? pop.dock.t("folder.loading")
                : blade.more ? pop.dock.t("folder.openIn", pop.folder ? pop.folder.name : "") : blade.entry ? Model.fileLabel(blade.entry.name) : ""
              color: blade.more ? Commons.Color.accent : bladeMouse.containsMouse ? Commons.Color.menu.selectedText : pop.text
              font.pixelSize: pop.fontSize
            }
          }
          Item {
            width: fan.icon
            height: fan.icon
            FileThumb {
              id: bladeIcon
              anchors.fill: parent
              visible: !blade.more
              entry: blade.entry ? pop.entries[blade.index] || blade.entry : null
              dock: pop.dock
              cache: false
              scale: bladeMouse.containsMouse ? 1.08 : 1
              Behavior on scale { NumberAnimation { duration: pop.dock.duration(100) } }
            }
            Text {
              textFormat: Text.PlainText
              anchors.centerIn: parent
              visible: blade.more
              text: "↗"
              color: Commons.Color.accent
              font.pixelSize: Math.round(fan.icon * 0.5)
            }
          }
        }
        MouseArea {
          id: bladeMouse
          x: bladeRow.x
          width: bladeRow.width
          height: parent.height
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onContainsMouseChanged: if (blade.entry) pop.hover(blade.entry, containsMouse)
          onClicked: blade.more ? pop.openFolder() : pop.open(blade.entry)
          Drag.dragType: Drag.Automatic
          Drag.supportedActions: Qt.CopyAction
          Drag.mimeData: (bladeMouse.pressed || bladeDrag.active) && blade.entry ? ({ "text/uri-list": Model.fileUrl(blade.entry.path) + "\r\n" }) : ({})
          Drag.imageSource: (bladeMouse.pressed || bladeDrag.active) && bladeIcon.entry ? pop.dock.fileIconSource(bladeIcon.entry) : ""
          Drag.imageSourceSize: Qt.size(fan.icon, fan.icon)
          Drag.active: bladeDrag.active && !!blade.entry
          Drag.onDragFinished: pop.dragEnded()
          DragOut { id: bladeDrag; enabled: !blade.more }
        }
      }
    }
  }

  // ---- grid and list

  // Sized from the screen: wide rather than tall, at most about half the
  // screen's height; past that it scrolls. Views build only the cells in
  // sight.
  Rectangle {
    id: card
    visible: pop.view !== "fan"
    enabled: !pop.loading
    readonly property bool grid: pop.view === "grid"
    readonly property int pad: Style.spacing.lg
    readonly property int cell: Math.max(1, Math.min(Math.round(pop.dockWindow.iconSize * 2.5), Math.floor(pop.roomWidth) - pad * 2))
    readonly property int cellH: Math.round(cell * 1.08)
    readonly property int rowH: Math.round(pop.dockWindow.iconSize * 0.95)
    // Prefer at least four columns, but only when they fit on the display.
    readonly property real maxW: Math.min(pop.roomWidth, 1600, Math.max(pop.dockWindow.width * 0.62, cell * 4 + pad * 2))
    // Room for the views: what is left of half the screen after the frame.
    readonly property real roomH: Math.max(0, Math.min(pop.roomHeight, pop.screenH * 0.5) - header.height - footer.height - pad * 3)
    readonly property int n: pop.loading ? Math.min(pop.total, Model.SHOWN_MAX) : pop.entries.length
    readonly property int cols: Math.max(1, Math.min(12, Math.floor((maxW - pad * 2) / cell), Math.max(4, Math.ceil(Math.sqrt(n * 2.6)))))
    readonly property int rows: Math.max(1, Math.ceil(n / cols))
    readonly property int shownRows: Math.max(1, Math.min(rows, Math.floor(roomH / cellH)))
    readonly property int shownLines: Math.max(1, Math.min(n, Math.floor(roomH / rowH)))
    readonly property real viewH: Math.min(roomH, n === 0 ? rowH * 2 : grid ? shownRows * cellH : shownLines * rowH)
    width: Math.min(pop.roomWidth, (grid ? cols * cell : Math.round(pop.fontSize * 30)) + pad * 2)
    height: header.height + viewH + footer.height + pad * 3
    radius: Model.corner(Style.cornerRadius, 12)
    color: Commons.Color.popups.background
    border.width: Style.normalBorderWidth
    border.color: Commons.Color.popups.border
    opacity: pop.grow
    transform: Translate { y: (1 - pop.grow) * 20 }

    // The mouse's back button steps back; the cells above take only clicks.
    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.BackButton
      onClicked: pop.back()
    }

    Item {
      id: header
      x: card.pad
      y: card.pad
      width: card.width - card.pad * 2
      height: path.height
      // ‹ Folder › Sub › Sub  count: each part but the last leads back to it.
      Row {
        id: path
        width: Math.max(0, Math.min(implicitWidth, parent.width - openLink.width - Style.spacing.lg))
        clip: true
        spacing: Style.spacing.sm
        readonly property int crumbMax: Math.round(header.width / 4)
        Text {
          textFormat: Text.PlainText
          visible: pop.nested
          anchors.verticalCenter: parent.verticalCenter
          text: "‹"
          color: backMouse.containsMouse ? Commons.Color.accent : pop.text
          font.pixelSize: Math.round(pop.fontSize * 1.5)
          MouseArea {
            id: backMouse
            anchors.fill: parent
            anchors.margins: -Style.spacing.sm
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: pop.back()
          }
        }
        Repeater {
          model: pop.folder ? [pop.folder.name].concat(pop.trail.map(function(t) { return t.name })) : []
          delegate: Row {
            id: crumb
            required property string modelData
            required property int index
            readonly property bool last: index === pop.trail.length
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.sm
            Text {
              textFormat: Text.PlainText
              visible: crumb.index > 0
              anchors.verticalCenter: parent.verticalCenter
              text: "›"
              color: pop.muted
              font.pixelSize: pop.fontSize
            }
            Text {
              textFormat: Text.PlainText
              anchors.verticalCenter: parent.verticalCenter
              width: Math.min(implicitWidth, path.crumbMax)
              elide: Text.ElideMiddle
              text: Model.fileLabel(crumb.modelData)
              color: crumb.last ? pop.text : crumbMouse.containsMouse ? Commons.Color.accent : pop.muted
              font.pixelSize: Math.round(pop.fontSize * 1.15)
              font.bold: crumb.last
              MouseArea {
                id: crumbMouse
                anchors.fill: parent
                enabled: !crumb.last
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: pop.goTo(crumb.index)
              }
            }
          }
        }
        Text {
          textFormat: Text.PlainText
          anchors.verticalCenter: parent.verticalCenter
          text: pop.total > 0 && !pop.partial ? String(pop.total) : ""
          color: pop.muted
          font.pixelSize: pop.fontSize
        }
      }
      Text {
        id: openLink
        textFormat: Text.PlainText
        width: Math.min(implicitWidth, parent.width * 0.6)
        elide: Text.ElideRight
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: pop.dock.t("folder.openInFiles") + " ↗"
        color: Commons.Color.accent
        font.pixelSize: pop.fontSize
        font.underline: openMouse.containsMouse
        MouseArea {
          id: openMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: pop.openFolder()
        }
      }
    }

    Text {
      textFormat: Text.PlainText
      x: card.pad
      y: header.y + header.height + card.pad
      width: card.width - card.pad * 2
      height: card.viewH
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      wrapMode: Text.Wrap
      elide: Text.ElideRight
      visible: pop.loading || card.n === 0
      text: pop.loading ? pop.dock.t("folder.loading")
        : pop.listing.failed ? pop.dock.t("folder.failed")
        : pop.partial ? pop.dock.t("folder.partial") : pop.dock.t("folder.empty")
      color: pop.muted
      font.pixelSize: pop.fontSize
    }

    GridView {
      id: gridView
      visible: card.grid
      x: card.pad
      y: header.y + header.height + card.pad
      width: card.cols * card.cell
      height: card.viewH
      cellWidth: card.cell
      cellHeight: card.cellH
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      cacheBuffer: 0
      model: card.visible && card.grid ? pop.rows : []
      delegate: Rectangle {
        id: cellBox
        required property int index
        required property var modelData
        width: card.cell
        height: card.cellH
        radius: Model.corner(Style.cornerRadius, 8)
        color: cellMouse.containsMouse ? Style.hoverFill : "transparent"
        FileThumb {
          id: cellIcon
          entry: pop.entries[cellBox.index] || cellBox.modelData
          dock: pop.dock
          cache: false
          anchors.horizontalCenter: parent.horizontalCenter
          y: Style.spacing.sm
          width: Math.round(pop.dockWindow.iconSize * 1.4)
          height: width
        }
        Text {
          textFormat: Text.PlainText
          anchors.top: cellIcon.bottom
          anchors.topMargin: Style.spacing.xs
          anchors.horizontalCenter: parent.horizontalCenter
          width: parent.width - Style.spacing.sm * 2
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WrapAnywhere
          maximumLineCount: 2
          elide: Text.ElideRight
          text: Model.fileLabel(cellBox.modelData.name)
          color: pop.text
          font.pixelSize: Math.round(pop.fontSize * 0.9)
        }
        MouseArea {
          id: cellMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onContainsMouseChanged: pop.hover(cellBox.modelData, containsMouse)
          onClicked: pop.open(cellBox.modelData)
          Drag.dragType: Drag.Automatic
          Drag.supportedActions: Qt.CopyAction
          Drag.mimeData: cellMouse.pressed || cellDrag.active ? ({ "text/uri-list": Model.fileUrl(cellBox.modelData.path) + "\r\n" }) : ({})
          Drag.imageSource: cellMouse.pressed || cellDrag.active ? pop.dock.fileIconSource(cellIcon.entry) : ""
          Drag.imageSourceSize: Qt.size(pop.dockWindow.iconSize, pop.dockWindow.iconSize)
          Drag.active: cellDrag.active
          Drag.onDragFinished: pop.dragEnded()
          DragOut { id: cellDrag }
        }
      }
    }

    ListView {
      id: listView
      visible: !card.grid
      x: card.pad
      y: header.y + header.height + card.pad
      width: card.width - card.pad * 2
      height: card.viewH
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      cacheBuffer: 0
      model: card.visible && !card.grid ? pop.rows : []
      delegate: Rectangle {
        id: rowBox
        required property int index
        required property var modelData
        width: listView.width
        height: card.rowH
        radius: Model.corner(Style.cornerRadius, 6)
        color: rowMouse.containsMouse ? Commons.Color.menu.selectedBackground : "transparent"
        FileThumb {
          id: rowIcon
          entry: pop.entries[rowBox.index] || rowBox.modelData
          dock: pop.dock
          cache: false
          x: Style.spacing.sm
          anchors.verticalCenter: parent.verticalCenter
          width: Math.round(card.rowH * 0.75)
          height: width
          sourceSize.width: 64
          sourceSize.height: 64
        }
        Text {
          textFormat: Text.PlainText
          anchors.left: rowIcon.right
          anchors.leftMargin: Style.spacing.md
          anchors.right: parent.right
          anchors.rightMargin: Style.spacing.sm
          anchors.verticalCenter: parent.verticalCenter
          elide: Text.ElideMiddle
          text: Model.fileLabel(rowBox.modelData.name)
          color: rowMouse.containsMouse ? Commons.Color.menu.selectedText : pop.text
          font.pixelSize: pop.fontSize
        }
        MouseArea {
          id: rowMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onContainsMouseChanged: pop.hover(rowBox.modelData, containsMouse)
          onClicked: pop.open(rowBox.modelData)
          Drag.dragType: Drag.Automatic
          Drag.supportedActions: Qt.CopyAction
          Drag.mimeData: rowMouse.pressed || rowDrag.active ? ({ "text/uri-list": Model.fileUrl(rowBox.modelData.path) + "\r\n" }) : ({})
          Drag.imageSource: rowMouse.pressed || rowDrag.active ? pop.dock.fileIconSource(rowIcon.entry) : ""
          Drag.imageSourceSize: Qt.size(pop.dockWindow.iconSize, pop.dockWindow.iconSize)
          Drag.active: rowDrag.active
          Drag.onDragFinished: pop.dragEnded()
          DragOut { id: rowDrag }
        }
      }
    }

    // A thin bar while the view scrolls.
    Rectangle {
      readonly property var view: card.grid ? gridView : listView
      visible: view.contentHeight > view.height + 1
      x: card.width - card.pad / 2 - width / 2
      y: view.y + view.height * view.visibleArea.yPosition
      width: 3
      height: Math.max(12, view.height * view.visibleArea.heightRatio)
      radius: Style.cornerRadius > 0 ? 1.5 : 0
      color: Util.alpha(pop.text, 0.3)
    }

    // More than the popup shows: the rest is in the file manager.
    Item {
      id: footer
      x: card.pad
      y: header.y + header.height + card.pad + card.viewH + (height > 0 ? card.pad : 0)
      width: card.width - card.pad * 2
      height: card.n && (pop.partial || pop.total > card.n) ? moreText.implicitHeight : 0
      visible: height > 0
      Text {
        id: moreText
        textFormat: Text.PlainText
        width: Math.min(implicitWidth, parent.width)
        elide: Text.ElideRight
        anchors.horizontalCenter: parent.horizontalCenter
        text: pop.partial ? pop.dock.t("folder.partial") : pop.dock.t("folder.showAll", pop.total)
        color: Commons.Color.accent
        font.pixelSize: pop.fontSize
        font.underline: moreMouse.containsMouse
        MouseArea {
          id: moreMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: pop.openFolder()
        }
      }
    }
  }
}
