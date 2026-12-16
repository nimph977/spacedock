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
    readonly property bool wanted: dockWindow.poofRunning
    z: 20
    function playReq() {
      var req = overlay.dockWindow.poofRequest
      if (!item || !req) return
      var y = Math.max(overlay.dockYOffset + req.at.y, overlay.dockWindow.iconSize)
      item.play(Qt.point(req.at.x, y), req.source)
      if (!item.visible) overlay.dockWindow.poofRunning = false
    }
    function load() {
      setSource(Qt.resolvedUrl("Poof.qml"), {
        dock: overlay.dock,
        size: Qt.binding(function() { return overlay.dockWindow.iconSize })
      })
    }
    onWantedChanged: if (wanted) load(); else setSource("")
    Component.onCompleted: if (wanted && !source.toString()) load()
    onLoaded: playReq()
    Connections {
      target: overlay.dockWindow
      function onPoofRequestChanged() { poofLoader.playReq() }
    }
    Connections {
      target: poofLoader.item
      function onVisibleChanged() {
        if (poofLoader.item && !poofLoader.item.visible) overlay.dockWindow.poofRunning = false
      }
    }
  }

  // ---- workspace preview --------------------------------------------------

  Loader {
    id: previewLoader
    readonly property bool wanted: dockWindow.previewOpen
    z: 5
    function load() {
      setSource(Qt.resolvedUrl("Preview.qml"), {
        dockWindow: overlay.dockWindow,
        section: Qt.binding(function() { return overlay.dockWindow.previewSection })
      })
    }
    onWantedChanged: if (wanted) load(); else setSource("")
    Component.onCompleted: if (wanted && !source.toString()) load()
    onLoaded: {
      // Over its section as it will be once open: the section opens from its
      // left edge, which stays put under the pointer.
      var p = item
      p.x = Qt.binding(function() {
        var sec = p.section
        var atX = sec ? overlay.dockWindow.bodyX + overlay.dockWindow.stripX(sec) + sec.openWidth / 2 : 0
        return Math.max(overlay.dockWindow.gap, Math.min(overlay.width - p.width - overlay.dockWindow.gap, Math.round(atX - p.width / 2)))
      })
      p.y = Qt.binding(function() { return overlay.dockTopY - p.height - overlay.dockWindow.gap })
    }
  }

  // ---- folder popup & Quick Look ------------------------------------------

  Loader {
    id: folderLoader
    // Keep the popup warm while DockOverlay stays alive (2 s idle), avoiding
    // repeated teardown/rebuilds when browsing stacks back-to-back.
    readonly property bool wanted: dockWindow.folderOpen
    z: 6
    function load() {
      setSource(Qt.resolvedUrl("FolderPopup.qml"), {
        dockWindow: overlay.dockWindow,
        folderItem: Qt.binding(function() { return overlay.dockWindow.openFolderItem }),
        maxHeight: Qt.binding(function() { return overlay.dockTopY - overlay.dockWindow.gap * 2 })
      })
    }
    onWantedChanged: if (wanted && !source.toString()) load()
    Component.onCompleted: if (wanted && !source.toString()) load()
    onLoaded: {
      var pop = item
      pop.x = Qt.binding(function() {
        var _x = overlay.dockWindow.bodyX
        var anchor = overlay.dockWindow.popupAnchor(pop.folderItem)
        var at = anchor ? anchor.mapToItem(overlay.dockWindow.contentItem, anchor.width / 2, 0) : Qt.point(0, 0)
        return Math.max(overlay.dockWindow.gap, Math.min(overlay.width - pop.width - overlay.dockWindow.gap, Math.round(at.x - pop.anchorX)))
      })
      pop.y = Qt.binding(function() { return overlay.dockTopY - pop.height - overlay.dockWindow.gap })
    }
  }

  // Prefer the top when it fits. In tight spaces compare the available
  // height above the caption with the width beside the folder.
  Loader {
    id: quickLookLoader
    readonly property bool wanted: !!folderLoader.item && folderLoader.item.visible && !!folderLoader.item.lookEntry
    z: 7
    function load() {
      setSource(Qt.resolvedUrl("QuickLook.qml"), {
        dock: overlay.dock,
        entry: Qt.binding(function() {
          var fp = folderLoader.item
          return fp && fp.visible ? fp.lookEntry : null
        })
      })
    }
    onWantedChanged: if (wanted) load(); else setSource("")
    Component.onCompleted: if (wanted && !source.toString()) load()
    onLoaded: {
      var ql = item
      function metrics() {
        var fp = folderLoader.item
        var above = fp ? Math.max(0, fp.roomHeight - fp.height - fp.gap) : 0
        var sideRoom = fp ? Math.max(0, Math.max(fp.x, overlay.width - fp.x - fp.width) - fp.gap * 2) : 0
        var onTop = above >= 260 || above - ql.captionH > sideRoom
        return { fp: fp, above: above, sideRoom: sideRoom, onTop: onTop }
      }
      ql.maxW = Qt.binding(function() {
        var m = metrics()
        return m.onTop ? Math.min(overlay.width * 0.5, 900) : Math.min(m.sideRoom, 900)
      })
      ql.maxH = Qt.binding(function() {
        var m = metrics()
        return m.onTop ? m.above : m.fp ? m.fp.roomHeight : 0
      })
      ql.x = Qt.binding(function() {
        var m = metrics(), fp = m.fp
        if (!fp) return 0
        return m.onTop
          ? Math.max(overlay.dockWindow.gap, Math.min(overlay.width - ql.width - overlay.dockWindow.gap, fp.x + fp.anchorX - ql.width / 2))
          : fp.x >= overlay.width - fp.x - fp.width ? fp.x - ql.width - overlay.dockWindow.gap
          : fp.x + fp.width + overlay.dockWindow.gap
      })
      ql.y = Qt.binding(function() {
        var m = metrics(), fp = m.fp
        return !fp ? 0 : m.onTop ? fp.y - ql.height - overlay.dockWindow.gap : overlay.dockTopY - ql.height - overlay.dockWindow.gap
      })
    }
  }

  // ---- overflow and context menu ------------------------------------------

  Loader {
    id: overflowLoader
    readonly property bool wanted: dockWindow.overflowOpen
    focus: true
    z: 8
    function load() {
      setSource(Qt.resolvedUrl("OverflowMenu.qml"), {
        dockWindow: overlay.dockWindow,
        maxWidth: Qt.binding(function() { return overlay.width - 2 * dockWindow.gap }),
        maxHeight: Qt.binding(function() {
          return Math.min(overlay.dockTopY, dockWindow.screen ? dockWindow.screen.height - dockWindow.dockTopFromBottom : overlay.dockTopY)
            - 2 * dockWindow.gap
        })
      })
    }
    onWantedChanged: if (wanted) load(); else setSource("")
    Component.onCompleted: if (wanted && !source.toString()) load()
    onLoaded: {
      var om = item
      om.x = Qt.binding(function() {
        return Math.max(dockWindow.gap, Math.min(overlay.width - om.width - dockWindow.gap,
          dockWindow.bodyX + dockWindow.stripX(dockWindow.overflowButton) + dockWindow.overflowButton.width - om.width))
      })
      om.y = Qt.binding(function() { return overlay.dockTopY - om.height - dockWindow.gap })
    }
  }

  Loader {
    id: menuLoader
    active: dockWindow.menuOpen && !dockWindow.overflowOpen
    // A Loader is a focus scope. Its focused child still handles the
    // folder's keys when a temporary context menu gives the scope back.
    onActiveChanged: if (!active && folderLoader.item && folderLoader.item.visible) folderLoader.forceActiveFocus()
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
