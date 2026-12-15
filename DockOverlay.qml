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
  // An open folder takes the keyboard for Space (Quick Look) and Escape
  // through the focus grab. Not Exclusive: switching to it ends the grab.
  WlrLayershell.keyboardFocus: dockWindow.folderOpen || dockWindow.overflowOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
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
    active: dockWindow.menuOpen || dockWindow.folderOpen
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

  // Above the popup when there is room, else beside it.
  Loader {
    id: quickLookLoader
    active: !!folderLoader.item && folderLoader.item.visible && !!folderLoader.item.lookEntry
    z: 7
    sourceComponent: Component {
      QuickLook {
        readonly property var fp: folderLoader.item
        dock: overlay.dock
        entry: fp && fp.visible ? fp.lookEntry : null
        readonly property real above: fp ? fp.y - overlay.dockWindow.gap * 2 : 0
        readonly property bool onTop: above >= 260
        readonly property real sideRoom: fp ? Math.max(fp.x, overlay.width - fp.x - fp.width) - overlay.dockWindow.gap * 2 : 0
        maxW: onTop ? Math.min(overlay.width * 0.5, 900) : Math.min(sideRoom, 900)
        maxH: onTop ? above : overlay.dockTopY - overlay.dockWindow.gap * 2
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
    z: 8
    sourceComponent: Component {
      Rectangle {
        id: menu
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
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          clip: true
          Connections {
            target: overlay.dockWindow
            function onMenuEntriesChanged() { menuView.cancelFlick(); menuView.contentY = 0 }
          }

          Column {
            id: menuColumn
            width: menuView.width
            Repeater {
              model: dockWindow.menuEntries
              // A header names the group below it (an empty one is a gap); a
              // checked entry is the current choice.
              delegate: Rectangle {
                required property var modelData
                readonly property bool header: modelData.header !== undefined
                readonly property bool checks: menu.hasChecks
                width: menuColumn.width
                height: header ? (modelData.header ? Math.round(Style.spacing.popupRowHeight * 0.8) : Style.spacing.sm) : Style.spacing.popupRowHeight
                radius: Model.corner(Style.cornerRadius, 4)
                color: !header && rowMouse.containsMouse ? Commons.Color.menu.selectedBackground : "transparent"
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  x: Style.spacing.rowPaddingX
                  visible: !parent.header && modelData.checked === true
                  textFormat: Text.PlainText
                  text: "✓"
                  color: rowMouse.containsMouse ? Commons.Color.menu.selectedText : Commons.Color.accent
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
                    : rowMouse.containsMouse ? Commons.Color.menu.selectedText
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
                  onClicked: {
                    // A submenu opens under a row back to the menu it came from.
                    if (modelData.submenu) {
                      dockWindow.menuEntries = [{ text: "‹  " + modelData.text, back: dockWindow.menuEntries }, { header: "" }].concat(modelData.submenu)
                      return
                    }
                    if (modelData.back) { dockWindow.menuEntries = modelData.back; return }
                    var action = modelData.run
                    dockWindow.closeMenu()
                    action()
                  }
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
