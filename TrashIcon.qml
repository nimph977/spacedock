import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

Item {
  id: icon

  required property var dockWindow
  readonly property var dock: dockWindow.dock
  readonly property var trash: dock.trash
  readonly property bool hovered: mouse.containsMouse && !dockWindow.dragging
  readonly property string label: trash.count > 0
    ? dock.t(trash.recoveryIncomplete ? "trash.recoveryIncompleteCount" : "trash.count", Commons.I18n.formatNumber(trash.count))
    : dock.t(trash.recoveryIncomplete ? "trash.recoveryIncomplete" : "trash.empty")
  readonly property bool unpin: dockWindow.iconDragging && dockWindow.dropTarget === ""
    && (dockWindow.dragFolder >= 0 || !!dock.pinnedAt(dockWindow.dragKey)) && dockWindow.inside(icon, dockWindow.dragAt)
  readonly property bool highlighted: (drop.containsDrag && dockWindow.dropOwner === drop) || unpin

  visible: dock.config.trash && trash.count >= 0
  width: dockWindow.slotSize
  height: width
  onHoveredChanged: dockWindow.hoverIcon(hovered ? icon : null, label)
  onLabelChanged: if (hovered) dockWindow.hoverIcon(icon, label)
  onVisibleChanged: if (!visible && dockWindow.menuAnchor === icon) dockWindow.closeMenu()

  function openMenu() {
    var w = dockWindow
    armedAction = null
    w.closeFolder()
    w.closePreview()
    w.hovered = null
    w.menuWs = 0
    trash.prepare()
    w.menuEntries = menuEntries()
    w.menuAnchor = icon
  }

  function menuEntries() {
    var count = trash.count
    var confirmed = trash.ticket
    var entries = [{ text: dock.t("trash.open"), run: function() { trash.open() } }]
    if (trash.recoveryIncomplete)
      entries.push({ header: dock.t("trash.recoveryIncomplete") })
    if (count > 0 && dock.hasFiles)
      entries.push({ text: dock.t("trash.restore"), run: function() { trash.open(true) } })
    if (count > 0 && !trash.busy) {
      if (!confirmed || !confirmed.digest)
        return entries.concat([{ header: dock.t(confirmed ? "trash.unavailable" : "trash.checking") }])
      const remove = function() {
        if (icon.armedAction !== remove) return
        icon.armedAction = null
        trash.empty(confirmed)
      }
      entries.push({ text: dock.t("trash.emptyAction"), submenu: [
        { header: dock.t("trash.warning") },
        { text: dock.t("trash.cancel"), defaultAction: true, run: function() {} },
        { text: dock.t("trash.confirm", Commons.I18n.formatNumber(count)), destructive: true,
          run: remove }
      ] })
    }
    return entries
  }

  // A clipped, scrolling submenu can put Delete under the original click.
  // Arm only this visit to the confirmation, never the outer menu.
  property var armedAction: null
  Timer {
    id: confirmDelay
    interval: Math.max(600, (Qt.styleHints.mouseDoubleClickInterval || 0) + 100)
    onTriggered: {
      if (icon.dockWindow.menuAnchor !== icon) return
      var row = icon.dockWindow.menuEntries.find(function(entry) { return entry.destructive })
      if (row) icon.armedAction = row.run
    }
  }
  Connections {
    target: icon.dockWindow
    function onMenuEntriesChanged() {
      confirmDelay.stop()
      if (icon.dockWindow.menuAnchor !== icon) {
        // The menu closes immediately before invoking the selected action.
        if (icon.armedAction) Qt.callLater(function() { icon.armedAction = null })
        return
      }
      icon.armedAction = null
      if (icon.dockWindow.menuEntries.some(function(entry) { return entry.destructive }))
        confirmDelay.start()
    }
  }

  Connections {
    target: icon.trash
    ignoreUnknownSignals: true
    function onRevisionChanged() {
      if (icon.dockWindow.menuAnchor === icon) icon.dockWindow.closeMenu()
    }
    function onCountChanged() {
      if (icon.dockWindow.menuAnchor === icon) icon.dockWindow.closeMenu()
    }
    function onCurrentChanged() {
      if (icon.trash.current && icon.dockWindow.menuAnchor === icon) icon.trash.prepare()
    }
    function onTicketChanged() {
      if (icon.trash.ticket && icon.dockWindow.menuAnchor === icon)
        icon.dockWindow.menuEntries = icon.menuEntries()
    }
  }

  Rectangle {
    anchors.fill: parent
    radius: Model.corner(Style.cornerRadius, 8)
    color: Style.hoverFill
    border.width: icon.highlighted ? 1 : 0
    border.color: icon.dock.ink.accent
    visible: icon.highlighted || (icon.hovered && icon.dock.config.hover === "glow")
  }

  SmoothIcon {
    anchors.centerIn: parent
    width: icon.dockWindow.iconSize
    height: width
    source: icon.trash.icon
    opacity: icon.trash.busy ? 0.55 : 1
    scale: icon.highlighted || (icon.hovered && icon.dock.config.hover === "scale") ? 1.15 : 1
    anchors.verticalCenterOffset: icon.hovered && icon.dock.config.hover === "lift" ? -Math.round(width * 0.18) : 0
    Behavior on scale { NumberAnimation { duration: icon.dock.duration(120); easing.type: Easing.OutCubic } }
    Behavior on anchors.verticalCenterOffset { NumberAnimation { duration: icon.dock.duration(140); easing.type: Easing.OutCubic } }
  }

  Rectangle {
    visible: icon.dock.config.trashCount && icon.trash.count > 0
    anchors.right: parent.right
    anchors.top: parent.top
    height: Math.max(14, Math.round(icon.dockWindow.iconSize * 0.43))
    width: Math.max(height, badge.implicitWidth + Style.spacing.md)
    radius: Style.cornerRadius > 0 ? height / 2 : 0
    color: icon.dock.solidPalette.background
    border.color: icon.dock.solidPalette.accent
    Text {
      id: badge
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: icon.trash.count > 99 ? "99+" : Commons.I18n.formatNumber(icon.trash.count)
      font.pixelSize: Math.round(parent.height * 0.7)
      font.bold: true
      color: icon.dock.solidPalette.accent
    }
  }

  // GIO moves the originals itself. CopyAction transfers the URLs without
  // asking the source to delete anything, even when trashing fails.
  DropArea {
    id: drop
    anchors.fill: parent
    onEntered: function(drag) {
      if (icon.trash.busy || !(drag.supportedActions & Qt.CopyAction) || !Model.droppedPaths(drag.urls).length) {
        drag.accepted = false
        return
      }
      icon.dockWindow.dropOwner = drop
      drag.accept(Qt.CopyAction)
    }
    onExited: icon.dockWindow.leaveDrop(drop)
    onDropped: function(event) {
      if (icon.dockWindow.finishDrop(drop, event) && (event.supportedActions & Qt.CopyAction)
          && icon.trash.move(Model.droppedPaths(event.urls))) event.accept(Qt.CopyAction)
      else event.accepted = false
    }
  }

  MouseArea {
    id: mouse
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    onClicked: function(event) {
      if (event.button === Qt.RightButton) icon.openMenu()
      else {
        icon.dockWindow.closeMenu()
        icon.dockWindow.closeFolder()
        icon.dockWindow.closePreview()
        icon.trash.open()
      }
    }
  }
}
