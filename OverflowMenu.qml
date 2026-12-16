pragma ComponentBehavior: Bound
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

  // Fit and the underlying lists can change in either order. Reconcile
  // them together, keeping the previous keys until the new cut is ready.
  readonly property var keys: entries.map(e => dockWindow.overflowKey(e, dockWindow.overflowValue(e)))
  property var rowKeys: null
  property var rows: []
  function restoredIndex(previous, index) {
    const selected = previous && previous[index]
    if (!selected) return -1
    // Identical shortcuts have no persistent ID. Keep the same occurrence
    // on a refresh, but never guess which one moved after a list change.
    if (previous === keys || (previous.length === keys.length && previous.every((key, i) => key === keys[i]))) return index
    const next = keys.indexOf(selected)
    return previous.indexOf(selected) === previous.lastIndexOf(selected)
      && next === keys.lastIndexOf(selected) ? next : -1
  }
  function syncRows() {
    if (rowKeys === keys || !dockWindow.overflowOpen) return
    var previous = rowKeys
    var selected = restoredIndex(previous, list.currentIndex)
    rowKeys = keys
    if (rows !== entries) {
      rows = entries
      Qt.callLater(list.ensureVisible)
    }
    if (previous) list.currentIndex = selected
  }
  onKeysChanged: Qt.callLater(syncRows)
  Component.onCompleted: syncRows()

  width: Math.max(1, Math.min(maxWidth, Math.round(Style.spacing.dropdownWidth * 1.25)))
  height: Math.max(1, Math.min(maxHeight, entries.length * rowHeight + 2 * pad))
  radius: Model.corner(Style.cornerRadius, 8)
  color: Commons.Color.menu.background
  border.width: Style.normalBorderWidth
  border.color: Commons.Color.menu.border

  function label(e, item) {
    if (e.kind === "workspace") return dock.t("overflow.workspace", String(Model.spaceSlot(e.key)))
    if (e.kind === "button") return dock.t("overflow.apps")
    if (e.kind === "trash") return dock.t("trash.open")
    if (!item) return ""
    if (e.kind === "app") {
      var shelf = e.key === "shelf"
      var name = dock.nameFor(item.key)
      return shelf ? dock.t("overflow.shelf", name) : dock.t("overflow.app", String(Model.spaceSlot(e.key)), name)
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
    model: menu.rows
    Component.onCompleted: forceActiveFocus()
    Controls.ScrollBar.vertical: Controls.ScrollBar {}
    function ensureVisible() {
      if (currentIndex >= 0) positionViewAtIndex(currentIndex, ListView.Contain)
    }
    onCurrentIndexChanged: Qt.callLater(ensureVisible)
    onHeightChanged: Qt.callLater(ensureVisible)
    function activateSelection(context) {
      if (!currentItem) return
      if (currentItem.y < contentY || currentItem.y + currentItem.height > contentY + height) {
        ensureVisible()
        return
      }
      currentItem.activate(context)
    }
    Keys.onEscapePressed: menu.dockWindow.closeMenu()
    Keys.onReturnPressed: activateSelection(false)
    Keys.onEnterPressed: activateSelection(false)
    Keys.onMenuPressed: activateSelection(true)
    delegate: Rectangle {
      id: row
      required property var modelData
      required property int index
      readonly property var value: menu.dockWindow.overflowValue(modelData)
      function activate(context) {
        // The delegate may already show a replacement before syncRows runs.
        if (menu.restoredIndex(menu.rowKeys, index) !== index) return
        if (menu.rowKeys[index] === menu.dockWindow.overflowKey(modelData, value))
          menu.dockWindow.overflowAction(modelData, context, value)
      }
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
        // A newly created row under a still pointer must not steal selection.
        onPositionChanged: list.currentIndex = row.index
        property var pressedEntry
        property var pressedValue
        property var pressedKeys
        onPressed: { pressedEntry = row.modelData; pressedValue = row.value; pressedKeys = menu.rowKeys }
        onClicked: function(event) {
          if (pressedEntry.kind === row.modelData.kind && pressedEntry.key === row.modelData.key
              && pressedEntry.index === row.modelData.index && menu.restoredIndex(pressedKeys, row.index) === row.index)
            menu.dockWindow.overflowAction(pressedEntry, event.button === Qt.RightButton, pressedValue)
        }
      }
    }
  }
}
