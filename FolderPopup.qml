import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// A folder's contents above its icon, as the folder asks: a fan of its
// newest files curving up from the icon, a grid, or a list, each with a way
// into the file manager. A click opens a file and closes the popup.
Item {
  id: pop

  required property var dockWindow
  // The FolderIcon whose contents show, or null.
  property var folderItem: null
  readonly property var dock: dockWindow.dock
  readonly property var folder: folderItem ? folderItem.folder : null
  // shortcut: shows the first 200 entries; page or virtualise if folders get huge.
  readonly property var entries: folderItem ? folderItem.entries.slice(0, 200) : []
  readonly property string view: folder ? Model.folderView(folder.view, entries.length) : "grid"
  // Room above the dock.
  property real maxHeight: 600

  // Where the folder icon's centre falls, from the left edge: the dock
  // window lines it up with the icon.
  readonly property real anchorX: view === "fan" ? fan.anchorX : width / 2

  visible: !!folderItem
  width: view === "fan" ? fan.width : card.width
  height: view === "fan" ? fan.height : card.height

  readonly property int fontSize: Math.round(dockWindow.iconSize * 0.34)
  readonly property color text: Commons.Color.popups.text
  readonly property color muted: Util.alpha(Commons.Color.popups.text, 0.6)

  function open(entry) {
    pop.dock.openPath(entry.path)
    pop.dockWindow.closeFolder()
  }
  function openFolder() {
    pop.dock.openFolder(pop.folder)
    pop.dockWindow.closeFolder()
  }

  // Grows out of the dock each time it opens.
  property real grow: 0
  onFolderItemChanged: if (folderItem) { grow = 0; growAnim.restart() }
  NumberAnimation { id: growAnim; target: pop; property: "grow"; to: 1; duration: Style.duration(220); easing.type: Easing.OutCubic }

  // ---- fan

  Item {
    id: fan
    visible: pop.view === "fan"
    readonly property int icon: Math.round(pop.dockWindow.iconSize * 1.15)
    readonly property int step: Math.round(icon * 1.12)
    readonly property int shown: Math.min(Model.FAN_MAX, pop.entries.length)
    readonly property int labelMax: Math.round(pop.fontSize * 16)
    readonly property int curve: Math.round(icon * 0.9)
    readonly property real anchorX: labelMax + Style.spacing.md + icon / 2
    width: anchorX + icon / 2 + curve + Style.spacing.md
    // The entries and the file-manager pill on top.
    height: (shown + 1) * step

    Repeater {
      model: fan.visible ? fan.shown + 1 : 0
      delegate: Item {
        id: blade
        required property int index
        // The last blade is the way into the file manager.
        readonly property bool more: index === fan.shown
        readonly property var entry: more ? null : pop.entries[index]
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
            radius: height / 2
            color: bladeMouse.containsMouse ? Commons.Color.menu.selectedBackground : Commons.Color.popups.background
            border.width: Style.normalBorderWidth
            border.color: Commons.Color.popups.border
            Text {
              id: bladeName
              anchors.centerIn: parent
              width: Math.min(implicitWidth, fan.labelMax - Style.spacing.lg * 2)
              elide: Text.ElideMiddle
              text: blade.more ? pop.dock.t("folder.openIn", pop.folder ? pop.folder.name : "") : blade.entry ? blade.entry.name : ""
              color: blade.more ? Commons.Color.accent : bladeMouse.containsMouse ? Commons.Color.menu.selectedText : pop.text
              font.pixelSize: pop.fontSize
            }
          }
          Item {
            width: fan.icon
            height: fan.icon
            Image {
              anchors.fill: parent
              visible: !blade.more
              sourceSize.width: 128
              sourceSize.height: 128
              fillMode: Image.PreserveAspectFit
              asynchronous: true
              source: blade.entry ? pop.dock.fileIconSource(blade.entry) : ""
              scale: bladeMouse.containsMouse ? 1.08 : 1
              Behavior on scale { NumberAnimation { duration: Style.duration(100) } }
            }
            Text {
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
          onClicked: blade.more ? pop.openFolder() : pop.open(blade.entry)
        }
      }
    }
  }

  // ---- grid and list

  Rectangle {
    id: card
    visible: pop.view !== "fan"
    readonly property bool grid: pop.view === "grid"
    readonly property int cell: Math.round(pop.dockWindow.iconSize * 2.5)
    readonly property int cols: Math.max(3, Math.min(7, Math.ceil(Math.sqrt(pop.entries.length * 1.6))))
    readonly property int rowH: Math.round(pop.dockWindow.iconSize * 0.95)
    readonly property int pad: Style.spacing.lg
    width: (grid ? cols * cell : Math.round(pop.fontSize * 26)) + pad * 2
    height: Math.min(pop.maxHeight, header.height + list.contentHeight + pad * 3)
    radius: Math.max(Style.cornerRadius, 12)
    color: Commons.Color.popups.background
    border.width: Style.normalBorderWidth
    border.color: Commons.Color.popups.border
    opacity: pop.grow
    transform: Translate { y: (1 - pop.grow) * 20 }

    Item {
      id: header
      x: card.pad
      y: card.pad
      width: card.width - card.pad * 2
      height: title.implicitHeight
      Text {
        id: title
        text: pop.folder ? pop.folder.name : ""
        color: pop.text
        font.pixelSize: Math.round(pop.fontSize * 1.15)
        font.bold: true
      }
      Text {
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
      anchors.centerIn: list
      visible: pop.entries.length === 0
      text: pop.dock.t("folder.empty")
      color: pop.muted
      font.pixelSize: pop.fontSize
    }

    Flickable {
      id: list
      x: card.pad
      y: header.y + header.height + card.pad
      width: card.width - card.pad * 2
      height: card.height - y - card.pad
      contentHeight: card.grid ? gridBox.height : listBox.height
      clip: true
      boundsBehavior: Flickable.StopAtBounds

      Grid {
        id: gridBox
        visible: card.grid
        columns: card.cols
        Repeater {
          model: card.visible && card.grid ? pop.entries : []
          delegate: Rectangle {
            required property var modelData
            width: card.cell
            height: Math.round(card.cell * 1.05)
            radius: Math.max(Style.cornerRadius, 8)
            color: cellMouse.containsMouse ? Style.hoverFill : "transparent"
            Image {
              id: cellIcon
              anchors.horizontalCenter: parent.horizontalCenter
              y: Style.spacing.sm
              width: Math.round(pop.dockWindow.iconSize * 1.4)
              height: width
              sourceSize.width: 128
              sourceSize.height: 128
              fillMode: Image.PreserveAspectFit
              asynchronous: true
              source: pop.dock.fileIconSource(modelData)
            }
            Text {
              anchors.top: cellIcon.bottom
              anchors.topMargin: Style.spacing.xs
              anchors.horizontalCenter: parent.horizontalCenter
              width: parent.width - Style.spacing.sm * 2
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.WrapAnywhere
              maximumLineCount: 2
              elide: Text.ElideRight
              text: modelData.name
              color: pop.text
              font.pixelSize: Math.round(pop.fontSize * 0.9)
            }
            MouseArea {
              id: cellMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: pop.open(modelData)
            }
          }
        }
      }

      Column {
        id: listBox
        visible: !card.grid
        width: list.width
        Repeater {
          model: card.visible && !card.grid ? pop.entries : []
          delegate: Rectangle {
            required property var modelData
            width: listBox.width
            height: card.rowH
            radius: Math.max(Style.cornerRadius, 6)
            color: rowMouse.containsMouse ? Commons.Color.menu.selectedBackground : "transparent"
            Image {
              id: rowIcon
              x: Style.spacing.sm
              anchors.verticalCenter: parent.verticalCenter
              width: Math.round(card.rowH * 0.75)
              height: width
              sourceSize.width: 64
              sourceSize.height: 64
              fillMode: Image.PreserveAspectFit
              asynchronous: true
              source: pop.dock.fileIconSource(modelData)
            }
            Text {
              anchors.left: rowIcon.right
              anchors.leftMargin: Style.spacing.md
              anchors.right: parent.right
              anchors.rightMargin: Style.spacing.sm
              anchors.verticalCenter: parent.verticalCenter
              elide: Text.ElideMiddle
              text: modelData.name
              color: rowMouse.containsMouse ? Commons.Color.menu.selectedText : pop.text
              font.pixelSize: pop.fontSize
            }
            MouseArea {
              id: rowMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: pop.open(modelData)
            }
          }
        }
      }
    }
  }
}
