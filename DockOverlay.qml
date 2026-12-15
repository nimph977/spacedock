import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// Lazy overlay window above the dock for popups, workspace previews, context
// menus, drag ghosts and poof smoke. Created on demand and destroyed once idle
// so the dock's permanent Wayland surface stays small.
PanelWindow {
  id: overlay

  required property var dockWindow
  readonly property var dock: dockWindow.dock

  screen: dockWindow.screen
  color: "transparent"
  WlrLayershell.namespace: "spacedock"
  WlrLayershell.layer: WlrLayer.Top
  // Keep the grab through » and its context menus. Exclusive ends the grab.
  readonly property bool wantsKeyboard: !dockWindow.obscured && (dockWindow.folderOpen || dockWindow.menuOpen)
  WlrLayershell.keyboardFocus: wantsKeyboard ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
  anchors { bottom: true; left: true; right: true }
  implicitHeight: dockWindow.dockHeight + dockWindow.gap + dockWindow.popupRoom
  exclusionMode: ExclusionMode.Ignore

  readonly property real dockTopY: overlay.height - dockWindow.dockTopFromBottom
  readonly property real dockYOffset: overlay.height - dockWindow.height

  mask: Region {
    item: menuLoader.item && menuLoader.item.visible ? menuLoader.item : null
    Region { item: previewLoader.item && previewLoader.item.visible ? previewLoader.item : null }
    Region { item: folderLoader.item && folderLoader.item.visible ? folderLoader.item : null }
    Region { item: quickLookLoader.item && quickLookLoader.item.visible ? quickLookLoader.item : null }
    Region { item: overflowLoader.item }
  }

  HyprlandFocusGrab {
    active: overlay.wantsKeyboard
    windows: [dockWindow, overlay]
    onCleared: { dockWindow.closeMenu(); if (!dockWindow.draggingOut) dockWindow.closeFolder() }
  }

  // ---- drag ghost ---------------------------------------------------------

  // The dragged app or folder under the pointer. Pulled off the dock, it
  // shrinks and dims: let go now and it is unpinned.
  Image {
    id: dragGhost
    visible: dockWindow.iconDragging
    x: dockWindow.dragAt.x - width / 2
    y: overlay.dockYOffset + dockWindow.dragAt.y - height / 2
    width: dockWindow.iconSize
    height: dockWindow.iconSize
    sourceSize: Qt.size(width * 2, height * 2)
    fillMode: Image.PreserveAspectFit
    source: !dockWindow.iconDragging ? ""
      : dockWindow.dragFolder >= 0 ? dock.folderIconSource((dock.config.folders[dockWindow.dragFolder] || {}).icon)
      : dock.iconFor(dockWindow.dragKey)
    readonly property bool armed: dockWindow.dropTarget === "" && (dockWindow.dragFolder >= 0 || !!dock.pinnedAt(dockWindow.dragKey))
    opacity: armed ? 0.4 : 0.9
    scale: armed ? 0.82 : 1
    Behavior on scale { NumberAnimation { duration: dock.duration(140); easing.type: Easing.OutCubic } }
    z: 10
  }

  // ---- poof ---------------------------------------------------------------

  Loader {
    id: poofLoader
    active: dockWindow.poofRunning
    z: 20
    sourceComponent: Component {
      Poof {
        id: poof
        dock: overlay.dock
        size: overlay.dockWindow.iconSize
        function playReq(req) {
          if (!req) return
          var y = Math.max(overlay.dockYOffset + req.at.y, overlay.dockWindow.iconSize)
          play(Qt.point(req.at.x, y), req.source)
          if (!visible) overlay.dockWindow.poofRunning = false
        }
        Component.onCompleted: playReq(overlay.dockWindow.poofRequest)
        Connections {
          target: overlay.dockWindow
          function onPoofRequestChanged() { poof.playReq(overlay.dockWindow.poofRequest) }
        }
        onVisibleChanged: if (!visible) overlay.dockWindow.poofRunning = false
      }
    }
  }

  // ---- workspace preview --------------------------------------------------

  Loader {
    id: previewLoader
    active: dockWindow.previewOpen
    z: 5
    sourceComponent: Component {
      Preview {
        dockWindow: overlay.dockWindow
        section: overlay.dockWindow.previewSection
        // Over its section as it will be once open: the section opens from its
        // left edge, which stays put under the pointer.
        readonly property real atX: section ? overlay.dockWindow.bodyX + overlay.dockWindow.stripX(section) + section.openWidth / 2 : 0
        x: Math.max(overlay.dockWindow.gap, Math.min(overlay.width - width - overlay.dockWindow.gap, Math.round(atX - width / 2)))
        y: overlay.dockTopY - height - overlay.dockWindow.gap
      }
    }
  }

  // ---- folder popup & Quick Look ------------------------------------------

  Loader {
    id: folderLoader
    active: dockWindow.folderOpen
    z: 6
    sourceComponent: Component {
      FolderPopup {
        dockWindow: overlay.dockWindow
        folderItem: overlay.dockWindow.openFolderItem
        maxHeight: overlay.dockTopY - overlay.dockWindow.gap * 2
        readonly property point at: {
          var _x = overlay.dockWindow.bodyX
          var anchor = overlay.dockWindow.popupAnchor(folderItem)
          return anchor ? anchor.mapToItem(overlay.dockWindow.contentItem, anchor.width / 2, 0) : Qt.point(0, 0)
        }
        x: Math.max(overlay.dockWindow.gap, Math.min(overlay.width - width - overlay.dockWindow.gap, Math.round(at.x - anchorX)))
        y: overlay.dockTopY - height - overlay.dockWindow.gap
      }
    }
  }

  // Prefer the top when it fits. In tight spaces compare the available
  // height above the caption with the width beside the folder.
  Loader {
    id: quickLookLoader
    active: !!folderLoader.item && folderLoader.item.visible && !!folderLoader.item.lookEntry
    z: 7
    sourceComponent: Component {
      QuickLook {
        readonly property var fp: folderLoader.item
        dock: overlay.dock
        entry: fp && fp.visible ? fp.lookEntry : null
        readonly property real above: fp ? Math.max(0, fp.roomHeight - fp.height - fp.gap) : 0
        readonly property real sideRoom: fp ? Math.max(0, Math.max(fp.x, overlay.width - fp.x - fp.width) - fp.gap * 2) : 0
        readonly property bool onTop: above >= 260 || above - captionH > sideRoom
        maxW: onTop ? Math.min(overlay.width * 0.5, 900) : Math.min(sideRoom, 900)
        maxH: onTop ? above : fp ? fp.roomHeight : 0
        x: !fp ? 0
          : onTop ? Math.max(overlay.dockWindow.gap, Math.min(overlay.width - width - overlay.dockWindow.gap, fp.x + fp.anchorX - width / 2))
          : fp.x >= overlay.width - fp.x - fp.width ? fp.x - width - overlay.dockWindow.gap
          : fp.x + fp.width + overlay.dockWindow.gap
        y: !fp ? 0 : onTop ? fp.y - height - overlay.dockWindow.gap : overlay.dockTopY - height - overlay.dockWindow.gap
      }
    }
  }

  // ---- overflow and context menu ------------------------------------------

  Loader {
    id: overflowLoader
    active: dockWindow.overflowOpen
    focus: true
    z: 8
    sourceComponent: Component {
      OverflowMenu {
        dockWindow: overlay.dockWindow
        maxWidth: overlay.width - 2 * dockWindow.gap
        maxHeight: Math.min(overlay.dockTopY, dockWindow.screen ? dockWindow.screen.height - dockWindow.dockTopFromBottom : overlay.dockTopY)
          - 2 * dockWindow.gap
        x: Math.max(dockWindow.gap, Math.min(overlay.width - width - dockWindow.gap,
            dockWindow.bodyX + dockWindow.stripX(dockWindow.overflowButton) + dockWindow.overflowButton.width - width))
        y: overlay.dockTopY - height - dockWindow.gap
      }
    }
  }

  Loader {
    id: menuLoader
    active: dockWindow.menuOpen && !dockWindow.overflowOpen
    // A Loader is a focus scope. Its focused child still handles the
    // folder's keys when a temporary context menu gives the scope back.
    onActiveChanged: if (!active && folderLoader.item) folderLoader.forceActiveFocus()
    z: 8
    sourceComponent: Component {
      Rectangle {
        id: menu
        objectName: "spacedockMenu"
        property int currentIndex: -1
        property var windowGroup: null
        function resetSelection() {
          const entries = overlay.dockWindow.menuEntries
          // checkMenuWindows updates each original row by toplevel. Only
          // a different menu needs a fresh selection and scroll position.
          if (windowGroup && windowGroup === entries[0]) return
          windowGroup = entries[0]?.choices ? entries[0] : null
          function safe(e) { return e.header === undefined && !e.destructive }
          var index = entries.findIndex(e => safe(e) && e.defaultAction === true)
          // A submenu starts with Back. Never preselect a destructive action.
          currentIndex = index >= 0 ? index : entries.findIndex(safe)
          menuView.cancelFlick()
          menuView.contentY = 0
          Qt.callLater(ensureVisible)
        }
        function ensureVisible() {
          var row = menuRows.itemAt(currentIndex)
          if (!row) return
          menuColumn.forceLayout()
          var above = menuRows.itemAt(currentIndex - 1)
          const entries = overlay.dockWindow.menuEntries
          const top = above && entries[currentIndex - 1]?.header !== undefined
            && row.height + above.height <= menuView.height ? above.y : row.y
          if (top < menuView.contentY) menuView.contentY = top
          else if (row.y + row.height > menuView.contentY + menuView.height)
            menuView.contentY = row.y + row.height - menuView.height
        }
        function moveSelection(step) {
          const entries = overlay.dockWindow.menuEntries
          var index = currentIndex < 0 && step < 0 ? entries.length : currentIndex
          for (let n = 0; n < entries.length; n++) {
            index = (index + step + entries.length) % entries.length
            if (entries[index].header === undefined) { currentIndex = index; break }
          }
        }
        function activate(index, clickY) {
          const window = overlay.dockWindow
          const entries = window.menuEntries
          var entry = entries[index]
          if (!entry || entry.header !== undefined) return
          if (entry.submenu) window.menuEntries = window.submenuEntries(entries, index)
          else if (entry.back) {
            window.menuEntries = entry.back
            currentIndex = entry.backIndex
          } else {
            menuColumn.forceLayout()
            const row = menuRows.itemAt(index)
            if (!row) return
            const top = row.y - menuView.contentY
            if (top < 0 || top + row.height > menuView.height) {
              // Return may arrive before the selection has scrolled into view.
              // Reveal it first and require another press, as in ».
              if (clickY === undefined && index === currentIndex) {
                menuView.cancelFlick()
                ensureVisible()
                return
              }
              // Only an ordinary pointer action can use a clipped row.
              const hit = clickY >= 0 && clickY < row.height
                && top + clickY >= 0 && top + clickY < menuView.height
              if (entry.destructive || !hit) {
                window.closeMenu()
                return
              }
            }
            const action = entry.run
            window.closeMenu()
            action()
          }
        }
        function back() {
          const first = overlay.dockWindow.menuEntries[0]
          if (first && first.back) activate(0)
          else overlay.dockWindow.closeMenu()
        }
        Component.onCompleted: { resetSelection(); forceActiveFocus() }
        onCurrentIndexChanged: Qt.callLater(ensureVisible)
        Keys.onUpPressed: moveSelection(-1)
        Keys.onDownPressed: moveSelection(1)
        Keys.onReturnPressed: activate(currentIndex)
        Keys.onEnterPressed: activate(currentIndex)
        Keys.onSpacePressed: activate(currentIndex)
        Keys.onRightPressed: if (overlay.dockWindow.menuEntries[currentIndex]?.submenu) activate(currentIndex)
        Keys.onLeftPressed: back()
        Keys.onEscapePressed: back()

        // The text should stay legible when the strip needs smaller icons.
        readonly property real unit: Math.max(dockWindow.iconSize, 34 * Style.fontScale)
        readonly property point at: {
          var _x = overlay.dockWindow.bodyX
          var anchor = dockWindow.popupAnchor(dockWindow.menuAnchor)
          return anchor ? anchor.mapToItem(dockWindow.contentItem, anchor.width / 2, 0) : Qt.point(0, 0)
        }
        readonly property bool hasChecks: dockWindow.menuEntries.some(function(e) { return e.checked !== undefined || e.state !== undefined })
        visible: dockWindow.menuOpen
        x: Math.max(dockWindow.gap, Math.min(overlay.width - width - dockWindow.gap, Math.round(at.x - width / 2)))
        y: overlay.dockTopY - height - dockWindow.gap
        // From the widest text, never from the rows (they take the menu's width).
        readonly property real widest: {
          var w = 0
          for (var i = 0; i < menuColumn.children.length; i++) w = Math.max(w, menuColumn.children[i].textWidth || 0)
          return w
        }
        readonly property real room: Math.min(overlay.height, overlay.screen ? overlay.screen.height : overlay.height)
          - dockWindow.dockTopFromBottom - dockWindow.gap * 2
        width: Math.min(Math.max(0, overlay.width - dockWindow.gap * 2),
          Math.max(Style.spacing.dropdownWidth * 0.75, widest + Style.spacing.rowPaddingX * 2) + Style.spacing.sm * 2)
        height: Math.min(Math.max(0, room), menuColumn.implicitHeight + Style.spacing.sm * 2)
        radius: Model.corner(Style.cornerRadius, 8)
        color: Commons.Color.menu.background
        border.width: Style.normalBorderWidth
        border.color: Commons.Color.menu.border

        Flickable {
          id: menuView
          anchors.fill: parent
          anchors.margins: Style.spacing.sm
          contentWidth: width
          contentHeight: menuColumn.implicitHeight
          onHeightChanged: Qt.callLater(menu.ensureVisible)
          onContentHeightChanged: Qt.callLater(menu.ensureVisible)
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          clip: true
          Connections {
            target: overlay.dockWindow
            function onMenuEntriesChanged() { menu.resetSelection() }
          }

          Column {
            id: menuColumn
            width: menuView.width
            Repeater {
              id: menuRows
              model: dockWindow.menuEntries
              // A header names the group below it (an empty one is a gap); a
              // checked entry is the current choice.
              delegate: Rectangle {
                required property int index
                required property var modelData
                readonly property bool header: modelData.header !== undefined
                readonly property bool selected: menu.activeFocus && index === menu.currentIndex
                readonly property bool checks: menu.hasChecks
                width: menuColumn.width
                height: header ? (modelData.header ? Math.round(Style.spacing.popupRowHeight * 0.8) : Style.spacing.sm) : Style.spacing.popupRowHeight
                radius: Model.corner(Style.cornerRadius, 4)
                color: selected ? Commons.Color.menu.selectedBackground : rowMouse.containsMouse ? Style.hoverFill : "transparent"
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  x: Style.spacing.rowPaddingX
                  visible: !parent.header && modelData.checked === true
                  textFormat: Text.PlainText
                  text: "✓"
                  color: parent.selected ? Commons.Color.menu.selectedText : Commons.Color.accent
                  font.pixelSize: Math.round(menu.unit * 0.36)
                }
                AgentBadge {
                  anchors.verticalCenter: parent.verticalCenter
                  x: Style.spacing.rowPaddingX
                  visible: !parent.header && !!modelData.state
                  state: parent.header ? "" : modelData.state || ""
                  size: Math.round(menu.unit * 0.34)
                  motion: dock.animates
                }
                readonly property real textWidth: rowLabel.x + rowLabel.implicitWidth - Style.spacing.rowPaddingX
                  + (modelData.submenu ? arrow.implicitWidth + Style.spacing.lg : 0)
                Text {
                  id: rowLabel
                  anchors.verticalCenter: parent.verticalCenter
                  x: Style.spacing.rowPaddingX + (parent.checks && !parent.header ? Math.round(menu.unit * 0.55) : 0)
                  width: Math.max(0, parent.width - x - Style.spacing.rowPaddingX
                    - (modelData.submenu ? arrow.implicitWidth + Style.spacing.lg : 0))
                  elide: Text.ElideRight
                  maximumLineCount: 1
                  textFormat: Text.PlainText
                  text: parent.header ? modelData.header : modelData.text
                  color: parent.header ? Util.alpha(Commons.Color.menu.text, 0.55)
                    : parent.selected ? Commons.Color.menu.selectedText
                    : modelData.destructive ? Commons.Color.urgent : Commons.Color.menu.text
                  font.pixelSize: Math.round(menu.unit * (parent.header ? 0.3 : 0.36))
                  font.bold: parent.header
                }
                // An entry with a submenu opens it in the menu's place.
                Text {
                  id: arrow
                  visible: !!modelData.submenu
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.right: parent.right
                  anchors.rightMargin: Style.spacing.rowPaddingX
                  textFormat: Text.PlainText
                  text: "›"
                  color: rowLabel.color
                  font.pixelSize: rowLabel.font.pixelSize
                }
                MouseArea {
                  id: rowMouse
                  anchors.fill: parent
                  enabled: !parent.header
                  hoverEnabled: true
                  onClicked: function(event) { menu.activate(index, event.y) }
                }
              }
            }
          }
        }

        Rectangle {
          visible: menuView.contentHeight > menuView.height
          x: menu.width - Style.spacing.sm / 2 - width / 2
          y: menuView.y + Math.min(menuView.height - height, menuView.height * menuView.visibleArea.yPosition)
          width: 3
          height: Math.max(12, menuView.height * menuView.visibleArea.heightRatio)
          radius: Style.cornerRadius > 0 ? 1.5 : 0
          color: Util.alpha(Commons.Color.menu.text, 0.3)
        }
      }
    }
  }
}
