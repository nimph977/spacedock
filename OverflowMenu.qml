import QtQuick
import QtQuick.Controls as Controls
import qs.Commons
import qs.Commons as Commons
import "DockFit.js" as Fit
import "Model.js" as Model

// A live, scrollable list. Right clicks use the same context menus as the
// original icons. The list and its delegates exist only while » is open.
Rectangle {
  id: menu
  objectName: "spacedockOverflow"

  required property var dockWindow
  required property int maxWidth
  required property int maxHeight
  readonly property var dock: dockWindow.dock
  readonly property int pad: Style.spacing.sm
  readonly property int rowHeight: Style.spacing.popupRowHeight
  readonly property var entries: !dockWindow.fit.overflow ? [] : Fit.hidden(dockWindow.fit.source, dockWindow.fit).filter(function(e) {
    return e.kind !== "drive" || !!menu.dockWindow.overflowFolder(e)
  })

  width: Math.max(1, Math.min(maxWidth, Math.round(Style.spacing.dropdownWidth * 1.25)))
  height: Math.max(1, Math.min(maxHeight, entries.length * rowHeight + 2 * pad))
  radius: Model.corner(Style.cornerRadius, 8)
  color: Commons.Color.menu.background
  border.width: Style.normalBorderWidth
  border.color: Commons.Color.menu.border

  function label(e, item) {
    if (e.kind === "workspace") return dock.t("overflow.workspace", e.key)
    if (e.kind === "button") return dock.t("overflow.apps")
    if (e.kind === "trash") return dock.t("trash.open")
    if (!item) return ""
    if (e.kind === "app") {
      var shelf = e.key === "shelf"
      var name = dock.nameFor(item.key)
      return shelf ? dock.t("overflow.shelf", name) : dock.t("overflow.app", e.key, name)
    }
    if (e.kind === "device") return item.name || item.dns
    return item.name || dock.expandPath(item.path)
  }

  ListView {
    id: list
    anchors.fill: parent
    anchors.margins: menu.pad
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    model: menu.entries
    Component.onCompleted: forceActiveFocus()
    Controls.ScrollBar.vertical: Controls.ScrollBar {}
    Keys.onEscapePressed: menu.dockWindow.closeMenu()
    Keys.onReturnPressed: if (currentItem) currentItem.activate(false)
    Keys.onMenuPressed: if (currentItem) currentItem.activate(true)
    delegate: Rectangle {
      id: row
      required property var modelData
      required property int index
      readonly property var value: menu.dockWindow.overflowValue(modelData)
      function activate(context) { menu.dockWindow.overflowAction(modelData, context, value) }
      width: list.width
      height: menu.rowHeight
      radius: Model.corner(Style.cornerRadius, 4)
      readonly property bool selected: mouse.containsMouse || (ListView.isCurrentItem && list.activeFocus)
      color: selected ? Commons.Color.menu.selectedBackground : "transparent"
      Accessible.role: Accessible.MenuItem
      Accessible.name: label.text
      Accessible.onPressAction: row.activate(false)
      Text {
        id: label
        anchors.fill: parent
        anchors.leftMargin: Style.spacing.rowPaddingX
        anchors.rightMargin: Style.spacing.rowPaddingX
        verticalAlignment: Text.AlignVCenter
        textFormat: Text.PlainText
        text: menu.label(row.modelData, row.value)
        elide: Text.ElideRight
        color: row.selected ? Commons.Color.menu.selectedText : Commons.Color.menu.text
        font.pixelSize: Math.round(13 * Style.fontScale)
        font.bold: row.modelData.kind === "workspace"
      }
      MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onEntered: list.currentIndex = row.index
        property var pressedValue
        onPressed: pressedValue = row.value
        onClicked: function(event) { menu.dockWindow.overflowAction(row.modelData, event.button === Qt.RightButton, pressedValue) }
      }
    }
  }
}
