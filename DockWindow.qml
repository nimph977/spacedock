import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// One screen's dock along the bottom edge: the menu button, the shelf, a
// section per workspace, then the folders. The window is taller than the
// dock to leave room for the menu and the name above it; the mask lets
// clicks through everywhere else.
PanelWindow {
  id: window

  property var dock: null

  readonly property var monitor: Hyprland.monitorFor(screen)
  readonly property int monitorWs: monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : -1
  // A fullscreen window on this screen hides the dock.
  readonly property bool fullscreen: {
    var list = Hyprland.toplevels.values
    for (var i = 0; i < list.length; i++) {
      var t = list[i]
      if (!t.workspace || t.workspace.id !== window.monitorWs) continue
      var ipc = t.lastIpcObject
      if (ipc && ipc.fullscreen >= 2) return true
    }
    return false
  }

  readonly property int gap: Style.spacing.sm
  readonly property int iconSize: Math.round(dock.config.iconSize * Style.fontScale)
  readonly property int iconInset: Style.spacing.md
  readonly property int slotSize: iconSize + iconInset * 2
  readonly property int dockHeight: slotSize + gap * 2
  readonly property int previewHeight: Math.round(200 * Style.fontScale)
  // Room above the dock for the menu, the preview and a folder's contents.
  readonly property int popupRoom: Math.max(Style.spacing.popupRowHeight * 16, previewHeight + Style.spacing.md * 2 + gap,
                                            Math.round((screen ? screen.height : 1080) * 0.62))

  color: "transparent"
  WlrLayershell.namespace: "spacedock"
  WlrLayershell.layer: WlrLayer.Top
  // An open folder takes the keyboard for Space (Quick Look) and Escape
  // through the focus grab. Not Exclusive: switching to it ends the grab.
  WlrLayershell.keyboardFocus: folderPopup.visible ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
  anchors { bottom: true; left: true; right: true }
  implicitHeight: dockHeight + gap + popupRoom
  exclusionMode: ExclusionMode.Normal
  exclusiveZone: window.fullscreen || dock.config.autohide !== "off" ? 0 : dockHeight + gap

  mask: Region {
    item: window.fullscreen ? null : window.shown ? body : revealStrip
    Region { item: menu.visible ? menu : null }
    Region { item: preview.visible ? preview : null }
    Region { item: folderPopup.visible ? folderPopup : null }
    Region { item: quickLook.visible ? quickLook : null }
    Region { item: window.dragging ? window.contentItem : null }
  }

  // ---- auto-hide ----------------------------------------------------------

  // "always" hides the dock until the pointer rests on the screen's bottom
  // edge; "smart" only while a window on this screen reaches under it.
  readonly property string autohide: dock.config.autohide
  readonly property var area: monitor ? Model.monitorArea({
    x: monitor.x, y: monitor.y, width: monitor.width, height: monitor.height, scale: monitor.scale,
    transform: monitor.lastIpcObject ? monitor.lastIpcObject.transform || 0 : 0
  }) : null
  readonly property bool covered: autohide === "always" || (autohide === "smart" && !!area
    && Model.coversBottom(dock.windows.filter(function(w) { return w.ws === window.monitorWs }), area, dockHeight + gap * 2))
  property bool revealed: false
  // A drag of files is over one of the dock's drop targets.
  property bool dropHover: false
  readonly property bool busy: window.dropHover || menu.visible || preview.visible || folderPopup.visible || window.dragging || bodyHover.hovered
  readonly property bool shown: !window.fullscreen && (!window.covered || window.revealed || window.busy)

  function updateHide() {
    if (window.revealed && !window.busy) hideTimer.restart()
    else hideTimer.stop()
  }
  onBusyChanged: updateHide()
  onRevealedChanged: updateHide()

  // Windows grow into a zone the dock gives up without an event that says so.
  onExclusiveZoneChanged: zoneSettle.restart()
  Timer { id: zoneSettle; interval: 400; onTriggered: Hyprland.refreshToplevels() }

  Timer { id: hideTimer; interval: 600; onTriggered: window.revealed = false }
  // A short rest on the edge, so a pointer passing on its way to a window's
  // bottom does not pull the dock up.
  Timer { id: revealTimer; interval: 150; onTriggered: window.revealed = true }

  Item {
    id: revealStrip
    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
    height: 3
    HoverHandler {
      onHoveredChanged: if (hovered) revealTimer.restart(); else revealTimer.stop()
    }
    // A drag of files brings a hidden dock up too.
    DropArea {
      anchors.fill: parent
      onEntered: function(drag) { window.revealed = true }
    }
  }

  // ---- model --------------------------------------------------------------

  readonly property var sectionsById: {
    var map = {}
    dock.sections.forEach(function(s) { map[String(s.id)] = s })
    return map
  }
  readonly property var shelfByKey: {
    var map = {}
    dock.shelf.forEach(function(i) { map[i.key] = i })
    return map
  }

  KeyedModel { id: sectionKeys }
  KeyedModel { id: shelfKeys }
  function syncModels() {
    sectionKeys.sync(dock.sections.map(function(s) { return String(s.id) }))
    shelfKeys.sync(dock.shelf.map(function(i) { return i.key }))
  }
  Connections {
    target: window.dock
    function onSectionsChanged() { window.syncModels() }
    function onShelfChanged() { window.syncModels() }
  }
  Component.onCompleted: { syncModels(); dock.registerDock(window, screen ? screen.name : "", true) }
  Component.onDestruction: dock.registerDock(window, screen ? screen.name : "", false)

  // ---- name above the hovered icon ---------------------------------------

  property Item hovered: null
  property string hoveredName: ""
  function hoverIcon(item, name) {
    if (item) { window.hovered = item; window.hoveredName = name }
    else if (window.hovered) window.hovered = null
  }

  // ---- workspace preview -------------------------------------------------

  // The Section whose workspace is shown above it. It opens once the pointer
  // has rested on a section not in front, and stays while the pointer is on
  // the section or the picture. Never while the monitor is gone: asking for
  // frames then has crashed Hyprland.
  property Item previewSection: null
  readonly property bool canPreview: dock.config.previews && !!monitor && monitor.name !== "FALLBACK"

  function showPreview(section) {
    if (!window.canPreview || window.dragging || menu.visible || folderPopup.visible || !section || section.active) return
    previewClose.stop()
    window.previewSection = section
  }

  function leavePreview() {
    previewClose.restart()
  }

  function previewHovered(hovered) {
    if (hovered) previewClose.stop()
    else previewClose.restart()
  }

  function closePreview() {
    previewClose.stop()
    window.previewSection = null
  }

  Timer {
    id: previewClose
    interval: 250
    onTriggered: window.previewSection = null
  }

  // ---- drag ---------------------------------------------------------------

  property bool dragging: false
  property string dragKey: ""
  property int dragFromWs: -1
  property point dragAt
  // "shelf", a workspace id, "" (off the dock: unpin) or null (no change).
  property var dropTarget: null

  function startDrag(key, fromWs, at) {
    window.closeMenu()
    window.closeFolder()
    window.closePreview()
    window.hovered = null
    window.dragKey = key
    window.dragFromWs = fromWs
    window.dragAt = at
    window.dragging = true
    window.dropTarget = window.targetAt(at)
  }

  function moveDrag(at) {
    window.dragAt = at
    window.dropTarget = window.targetAt(at)
  }

  function endDrag() {
    var target = window.dropTarget
    var key = window.dragKey
    var from = window.dragFromWs
    window.cancelDrag()
    if (target !== null) window.dock.drop(key, from, target)
  }

  function cancelDrag() {
    window.dragging = false
    window.dragKey = ""
    window.dropTarget = null
  }

  function inside(item, at) {
    if (!item || !item.visible || item.width <= 0) return false
    var p = item.mapFromItem(window.contentItem, at.x, at.y)
    return p.x >= 0 && p.x < item.width && p.y >= -window.gap && p.y < item.height + window.gap
  }

  function targetAt(at) {
    // Well above the dock: taken off it.
    if (at.y < body.y - window.slotSize) return ""
    if (window.inside(shelfBox, at)) return "shelf"
    for (var i = 0; i < sectionRepeater.count; i++) {
      var s = sectionRepeater.itemAt(i)
      if (window.inside(s, at)) return s.key
    }
    return null
  }

  // ---- menu ---------------------------------------------------------------

  property var menuEntries: []
  property Item menuAnchor: null
  // The workspace of the app whose menu is open, -1 on the shelf.
  property int menuWs: 0

  function openMenu(anchor, item, ws) {
    var d = window.dock
    var pinned = d.pinnedAt(item.key)
    var out = []
    if (ws >= 1 && pinned !== String(ws))
      out.push({ text: d.t("menu.pinHere", d.label(ws)), run: function() { d.pin(item.key, String(ws)) } })
    if (d.config.shelf && pinned !== "shelf")
      out.push({ text: d.t("menu.pinShelf"), run: function() { d.pin(item.key, "shelf") } })
    if (pinned)
      out.push({ text: d.t("menu.unpin"), run: function() { d.pin(item.key, "") } })
    if (item.windows.length)
      out.push({ text: item.windows.length > 1 ? d.t("menu.closeAll", item.windows.length) : d.t("menu.close"), run: function() { d.quit(item) } })
    window.hovered = null
    window.closePreview()
    window.menuEntries = out
    window.menuWs = ws
    window.menuAnchor = anchor
  }

  function closeMenu() {
    window.menuAnchor = null
  }

  // ---- folders ------------------------------------------------------------

  property Item openFolderItem: null
  // A file is being dragged out of the open folder.
  property bool draggingOut: false

  function toggleFolder(item) {
    var opening = window.openFolderItem !== item
    window.closeMenu()
    window.closePreview()
    window.hovered = null
    window.openFolderItem = opening ? item : null
    if (opening) item.refresh()
  }

  function closeFolder() {
    window.openFolderItem = null
  }

  // Sort, how the icon shows, how the contents show, as macOS's dock does.
  function openFolderMenu(item) {
    var d = window.dock
    var f = item.folder
    var i = item.index
    function pick(name, values) {
      return values.map(function(v) {
        return { text: d.t("folder." + name + "." + v), checked: f[name] === v,
                 run: function() { d.setFolderOption(i, name, v) } }
      })
    }
    window.closeFolder()
    window.closePreview()
    window.hovered = null
    window.menuEntries = [].concat(
      [{ header: d.t("folder.sortBy") }], pick("sort", Model.FOLDER_SORTS),
      [{ header: d.t("folder.displayAs") }], pick("display", Model.FOLDER_DISPLAYS),
      [{ header: d.t("folder.viewAs") }], pick("view", Model.FOLDER_VIEWS),
      [{ header: "" },
       { text: d.t("folder.openInFiles"), run: function() { d.openFolder(f) } },
       { text: d.t("folder.remove"), run: function() { d.removeFolder(i) } }])
    window.menuAnchor = item
  }

  HyprlandFocusGrab {
    active: menu.visible || folderPopup.visible
    windows: [window]
    onCleared: { window.closeMenu(); if (!window.draggingOut) window.closeFolder() }
  }

  // ---- the dock -----------------------------------------------------------

  readonly property color fill: {
    var c = dock.config
    var base = c.background === "bar" ? Commons.Color.bar.background
      : c.background === "black" ? Qt.rgba(0, 0, 0, 1)
      : c.background === "accent" ? Qt.tint(Commons.Color.popups.background, Util.alpha(Commons.Color.accent, 0.22))
      : c.background === "none" ? Qt.rgba(0, 0, 0, 0)
      : Commons.Color.popups.background
    return Qt.rgba(base.r, base.g, base.b, base.a * c.opacity / 100)
  }

  Rectangle {
    id: body
    anchors.horizontalCenter: parent.horizontalCenter
    y: window.shown ? window.height - height - window.gap : window.height + 2
    width: strip.width + window.gap * 2
    height: window.slotSize + window.gap * 2
    radius: dock.config.radius
    color: window.fill
    border.width: dock.config.border && dock.config.background !== "none" ? Style.normalBorderWidth : 0
    border.color: Style.normalBorderColor
    opacity: window.fullscreen ? 0 : 1

    HoverHandler { id: bodyHover }

    // A right click on the dock's empty space: the settings, also there when
    // the apps button is hidden.
    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.RightButton
      onClicked: function(event) {
        window.hovered = null
        window.menuEntries = [{ text: window.dock.t("menu.settings"), run: function() { window.dock.settingsOpen = true } }]
        window.menuWs = 0
        menuSpot.x = event.x
        window.menuAnchor = menuSpot
      }
      Item { id: menuSpot; width: 1; height: 1 }
    }
    DropArea {
      anchors.fill: parent
      // Taken, so it hears the drag leave; the icons above it take drops.
      onEntered: function(drag) { window.dropHover = true }
      onExited: window.dropHover = false
      onDropped: window.dropHover = false
    }

    Behavior on width { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
    Behavior on y { NumberAnimation { duration: Style.duration(200); easing.type: Easing.OutCubic } }

    Row {
      id: strip
      x: window.gap
      y: window.gap
      spacing: window.gap

      // The Omarchy menu, drawn as Omarchy's dock draws its apps button.
      Item {
        id: appsButton
        visible: window.dock.config.menuButton !== "hidden"
        width: window.slotSize
        height: window.slotSize
        Grid {
          id: glyph
          readonly property int square: Math.round(window.iconSize * 0.22)
          anchors.centerIn: parent
          columns: 3
          spacing: Math.round(window.iconSize * 0.1)
          scale: menuMouse.containsMouse ? 1.15 : 1
          Behavior on scale { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
          Repeater {
            model: 9
            delegate: Rectangle {
              width: glyph.square
              height: glyph.square
              radius: Math.max(1, Math.round(glyph.square * 0.2))
              color: Commons.Color.bar.text
            }
          }
        }
        MouseArea {
          id: menuMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          acceptedButtons: Qt.LeftButton | Qt.RightButton
          onClicked: function(event) {
            if (event.button === Qt.LeftButton) { window.dock.openApps(); return }
            window.hovered = null
            window.menuEntries = [{ text: window.dock.t("menu.settings"), run: function() { window.dock.settingsOpen = true } }]
            window.menuAnchor = parent
          }
        }
      }

      Divider { visible: appsButton.visible && shelfBox.visible }

      // The shelf: apps that open on the workspace in front.
      // The shelf: apps that open on the workspace in front. Folded, it is a
      // stack (running apps on top) that opens while the pointer rests on
      // it, a drag is on, or one of its apps has the menu open.
      Rectangle {
        id: shelfBox
        visible: window.dock.config.shelf && (shelfKeys.count > 0 || window.dragging)
        readonly property bool collapsed: window.dock.config.shelfCollapse && !shelfOpen.hovering
          && !window.dragging && !(menu.visible && window.menuWs === -1) && window.dock.shelf.length > 1
        readonly property var stackItems: window.dock.shelf.filter(function(i) { return i.windows.length > 0 })
          .concat(window.dock.shelf.filter(function(i) { return i.windows.length === 0 }))
        width: Math.max(shelfContent.width, window.slotSize)
        height: window.slotSize
        radius: Math.max(Style.cornerRadius, 8)
        color: window.dropTarget === "shelf" ? Style.hoverFill : "transparent"
        border.width: window.dropTarget === "shelf" ? 1 : 0
        border.color: Commons.Color.accent

        HoverHandler {
          id: shelfOpen
          property bool hovering: false
          onHoveredChanged: {
            if (hovered) shelfTimer.restart()
            else { shelfTimer.stop(); hovering = false }
          }
        }
        Timer { id: shelfTimer; interval: 450; onTriggered: shelfOpen.hovering = true }

        Item {
          id: shelfContent
          height: parent.height
          clip: true
          width: shelfBox.collapsed ? shelfStack.width : shelfRow.implicitWidth
          Behavior on width { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }

          Row {
            id: shelfRow
            // Folded, the icons under the stack take no hover or clicks.
            enabled: !shelfBox.collapsed
            opacity: shelfBox.collapsed ? 0 : 1
            Behavior on opacity { NumberAnimation { duration: Style.duration(180) } }
            Repeater {
              model: shelfKeys
              delegate: AppIcon {
                dockWindow: window
                item: window.shelfByKey[key] || null
                ws: -1
                onActivated: if (item) window.dock.activateOnShelf(item)
                onMenuRequested: if (item) window.openMenu(this, item, -1)
              }
            }
          }

          IconStack {
            id: shelfStack
            x: Style.spacing.xs
            dockWindow: window
            height: parent.height
            items: shelfBox.stackItems
            running: shelfBox.stackItems.length > 0 && shelfBox.stackItems[0].windows.length > 0
            agentState: shelfBox.collapsed ? window.dock.agentState([].concat.apply([], window.dock.shelf.map(function(i) { return i.windows }))) : ""
            enabled: shelfBox.collapsed
            opacity: shelfBox.collapsed ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Style.duration(180) } }
            onClicked: shelfOpen.hovering = true
          }
        }
      }

      Divider { visible: appsButton.visible || shelfBox.visible }

      Row {
        spacing: Style.spacing.xs
        Repeater {
          id: sectionRepeater
          model: sectionKeys
          delegate: Section {
            dockWindow: window
          }
        }
      }

      Divider { visible: folderRepeater.count > 0 }

      Repeater {
        id: folderRepeater
        model: window.dock.config.folders
        delegate: FolderIcon {
          dockWindow: window
        }
      }
    }
  }

  component Divider: Rectangle {
    width: 1
    height: Math.round(window.slotSize * 0.6)
    y: Math.round((window.slotSize - height) / 2)
    color: Commons.Color.bar.text
    opacity: 0.18
  }

  // ---- overlays -----------------------------------------------------------

  // The dragged app under the pointer.
  Image {
    visible: window.dragging
    x: window.dragAt.x - width / 2
    y: window.dragAt.y - height / 2
    width: window.iconSize
    height: window.iconSize
    source: window.dragging ? window.dock.iconFor(window.dragKey) : ""
    opacity: window.dropTarget === "" ? 0.4 : 0.9
    z: 10
  }

  Rectangle {
    id: nameTip
    readonly property point at: window.hovered ? window.hovered.mapToItem(window.contentItem, window.hovered.width / 2, 0) : Qt.point(0, 0)
    visible: !!window.hovered && !menu.visible && !window.dragging && !preview.visible && !folderPopup.visible
    x: Math.round(at.x - width / 2)
    y: body.y - height - window.gap
    width: tipText.implicitWidth + Style.spacing.lg * 2
    height: tipText.implicitHeight + Style.spacing.sm * 2
    radius: Math.max(Style.cornerRadius, 6)
    color: Commons.Color.tooltip.background
    border.width: Style.normalBorderWidth
    border.color: Commons.Color.tooltip.border
    Text {
      id: tipText
      anchors.centerIn: parent
      text: window.hoveredName
      color: Commons.Color.tooltip.text
      font.pixelSize: Math.round(window.iconSize * 0.34)
    }
  }

  Preview {
    id: preview
    dockWindow: window
    section: window.previewSection
    readonly property point at: section ? section.mapToItem(window.contentItem, section.width / 2, 0) : Qt.point(0, 0)
    x: Math.max(window.gap, Math.min(window.width - width - window.gap, Math.round(at.x - width / 2)))
    y: body.y - height - window.gap
    z: 5
  }

  FolderPopup {
    id: folderPopup
    dockWindow: window
    folderItem: window.openFolderItem
    maxHeight: body.y - window.gap * 2
    readonly property point at: folderItem ? folderItem.mapToItem(window.contentItem, folderItem.width / 2, 0) : Qt.point(0, 0)
    x: Math.max(window.gap, Math.min(window.width - width - window.gap, Math.round(at.x - anchorX)))
    y: body.y - height - window.gap
    z: 6
  }

  // Above the popup when there is room, else beside it.
  QuickLook {
    id: quickLook
    dock: window.dock
    entry: folderPopup.visible ? folderPopup.lookEntry : null
    readonly property real above: folderPopup.y - window.gap * 2
    readonly property bool onTop: above >= 260
    readonly property real sideRoom: Math.max(folderPopup.x, window.width - folderPopup.x - folderPopup.width) - window.gap * 2
    maxW: onTop ? Math.min(window.width * 0.5, 900) : Math.min(sideRoom, 900)
    maxH: onTop ? above : body.y - window.gap * 2
    x: onTop ? Math.max(window.gap, Math.min(window.width - width - window.gap, folderPopup.x + folderPopup.anchorX - width / 2))
      : folderPopup.x >= window.width - folderPopup.x - folderPopup.width ? folderPopup.x - width - window.gap
      : folderPopup.x + folderPopup.width + window.gap
    y: onTop ? folderPopup.y - height - window.gap : body.y - height - window.gap
    z: 7
  }

  Rectangle {
    id: menu
    readonly property point at: window.menuAnchor ? window.menuAnchor.mapToItem(window.contentItem, window.menuAnchor.width / 2, 0) : Qt.point(0, 0)
    visible: !!window.menuAnchor && window.menuEntries.length > 0
    x: Math.max(window.gap, Math.min(window.width - width - window.gap, Math.round(at.x - width / 2)))
    y: body.y - height - window.gap
    // From the widest text, never from the rows (they take the menu's width).
    readonly property real widest: {
      var w = 0
      for (var i = 0; i < menuColumn.children.length; i++) w = Math.max(w, menuColumn.children[i].textWidth || 0)
      return w
    }
    width: Math.max(Style.spacing.dropdownWidth * 0.75, widest + Style.spacing.rowPaddingX * 2) + Style.spacing.sm * 2
    height: menuColumn.implicitHeight + Style.spacing.sm * 2
    radius: Math.max(Style.cornerRadius, 8)
    color: Commons.Color.menu.background
    border.width: Style.normalBorderWidth
    border.color: Commons.Color.menu.border

    Column {
      id: menuColumn
      x: Style.spacing.sm
      y: Style.spacing.sm
      width: menu.width - Style.spacing.sm * 2
      Repeater {
        model: window.menuEntries
        // A header names the group below it (an empty one is a gap); a
        // checked entry is the current choice.
        delegate: Rectangle {
          required property var modelData
          readonly property bool header: modelData.header !== undefined
          readonly property bool checks: window.menuEntries.some(function(e) { return e.checked !== undefined })
          width: menuColumn.width
          height: header ? (modelData.header ? Math.round(Style.spacing.popupRowHeight * 0.8) : Style.spacing.sm) : Style.spacing.popupRowHeight
          radius: Math.max(Style.cornerRadius, 4)
          color: !header && rowMouse.containsMouse ? Commons.Color.menu.selectedBackground : "transparent"
          Text {
            anchors.verticalCenter: parent.verticalCenter
            x: Style.spacing.rowPaddingX
            visible: !parent.header && modelData.checked === true
            text: "✓"
            color: rowMouse.containsMouse ? Commons.Color.menu.selectedText : Commons.Color.accent
            font.pixelSize: Math.round(window.iconSize * 0.36)
          }
          readonly property real textWidth: rowLabel.x + rowLabel.implicitWidth - Style.spacing.rowPaddingX
          Text {
            id: rowLabel
            anchors.verticalCenter: parent.verticalCenter
            x: Style.spacing.rowPaddingX + (parent.checks && !parent.header ? Math.round(window.iconSize * 0.55) : 0)
            text: parent.header ? modelData.header : modelData.text
            color: parent.header ? Util.alpha(Commons.Color.menu.text, 0.55)
              : rowMouse.containsMouse ? Commons.Color.menu.selectedText : Commons.Color.menu.text
            font.pixelSize: Math.round(window.iconSize * (parent.header ? 0.3 : 0.36))
            font.bold: parent.header
          }
          MouseArea {
            id: rowMouse
            anchors.fill: parent
            enabled: !parent.header
            hoverEnabled: true
            onClicked: { window.closeMenu(); modelData.run() }
          }
        }
      }
    }
  }
}
