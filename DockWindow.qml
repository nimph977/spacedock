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
  // Between apps in a row, so their icons do not run together.
  readonly property int iconGap: Style.spacing.md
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
  readonly property bool busy: window.dropHover || menu.visible || preview.visible || folderPopup.visible || window.dragging || window.gridDragging || bodyHover.hovered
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
    function onDriveFoldersChanged() { window.syncDrives() }
  }
  Component.onCompleted: { syncModels(); syncDrives(); dock.registerDock(window, screen ? screen.name : "", true) }

  // Drives by their device: one that went stays on the dock, marked as
  // leaving, until it has sunk away (DriveSlot), then forgetDrive drops it.
  ListModel { id: driveKeys }
  property var driveByDev: ({})
  function syncDrives() {
    var map = Object.assign({}, window.driveByDev)
    var keys = window.dock.driveFolders.map(function(d) { map[d.dev] = d; return d.dev })
    // Before any row is added, so a new icon starts with its drive.
    window.driveByDev = map
    for (var i = 0; i < driveKeys.count; i++) {
      var k = driveKeys.get(i).key
      driveKeys.setProperty(i, "leaving", keys.indexOf(k) < 0)
    }
    keys.forEach(function(k) {
      for (var j = 0; j < driveKeys.count; j++) if (driveKeys.get(j).key === k) return
      driveKeys.append({ key: k, leaving: false })
    })
  }
  function forgetDrive(key) {
    for (var i = 0; i < driveKeys.count; i++) {
      if (driveKeys.get(i).key !== key || !driveKeys.get(i).leaving) continue
      driveKeys.remove(i)
      var map = Object.assign({}, window.driveByDev)
      delete map[key]
      window.driveByDev = map
      return
    }
  }
  Component.onDestruction: dock.registerDock(window, screen ? screen.name : "", false)

  // ---- name above the hovered icon ---------------------------------------

  property Item hovered: null
  property string hoveredName: ""
  function hoverIcon(item, name) {
    if (item) { window.hovered = item; window.hoveredName = name }
    else if (window.hovered) window.hovered = null
  }

  // ---- folding and the layout under the pointer ---------------------------

  // The folded sections and shelf the pointer opened. They stay open until
  // the pointer leaves the dock and its popups: folding one on the left of
  // the pointer would push the dock right, again with every section opened.
  property var openItems: []
  function openItem(item) {
    if (window.openItems.indexOf(item) < 0) window.openItems = window.openItems.concat([item])
  }
  function isOpen(item) {
    return window.openItems.indexOf(item) >= 0
  }

  // While the pointer is on the dock, the item under it keeps its place on
  // screen: a section opening or folding grows or shrinks the dock around
  // it, never moves it (scroll anchoring, as browsers do it). Once the
  // pointer is gone the dock folds and slides back to the centre at once.
  property Item anchorItem: null
  property real anchorAt: 0
  // 0 keeps the anchor in place, 1 centres the dock; in between, the slide.
  property real centring: 1
  NumberAnimation on centring {
    id: toCentre
    running: false
    to: 1
    duration: window.dock.duration(220)
    easing.type: Easing.OutCubic
  }

  function holdAnchor(item) {
    toCentre.stop()
    window.anchorAt = body.x + window.stripX(item)
    window.anchorItem = item
    window.centring = 0
  }

  // Where an item of the strip (or of the sections' row) starts in the body.
  function stripX(item) {
    return strip.x + item.x + (item.parent === strip ? 0 : item.parent.x)
  }

  function pickAnchor(p) {
    var c = strip.childAt(p.x - strip.x, strip.height / 2)
    if (c === sectionsRow) c = sectionsRow.childAt(p.x - strip.x - sectionsRow.x, sectionsRow.height / 2)
    if (c && (c !== window.anchorItem || window.centring > 0)) window.holdAnchor(c)
  }

  // The pointer is on the dock, or on something it opened.
  readonly property bool engaged: bodyHover.hovered || preview.visible || menu.visible || folderPopup.visible || window.dragging || window.gridDragging
    || window.dropHover
  onEngagedChanged: {
    settle.stop()
    if (!engaged) settle.restart()
    // Back mid-slide: stop where the dock is.
    else if (window.anchorItem && window.centring > 0) window.holdAnchor(window.anchorItem)
  }
  Timer { id: settle; interval: 350; onTriggered: { window.openItems = []; toCentre.restart() } }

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
  // The folder being dragged, by its index, or -1 for an app.
  property int dragFolder: -1
  // "shelf", a workspace id, "" (off the dock: unpin) or null (no change).
  property var dropTarget: null

  // folder: the index of a folder dragged instead of an app.
  function startDrag(key, fromWs, at, folder) {
    window.closeMenu()
    window.closeFolder()
    window.closePreview()
    window.hovered = null
    window.dragKey = key
    window.dragFromWs = fromWs
    window.dragAt = at
    window.dragFolder = folder === undefined ? -1 : folder
    window.dragging = true
    window.dropTarget = window.targetAt(at)
  }

  function moveDrag(at) {
    window.dragAt = at
    window.dropTarget = window.targetAt(at)
  }

  // Let go off the dock, a pin or a folder goes up in a puff of smoke.
  function endDrag() {
    var target = window.dropTarget
    var key = window.dragKey
    var from = window.dragFromWs
    var folder = window.dragFolder
    if (target === "" && (folder >= 0 || window.dock.pinnedAt(key))) poof.play(Qt.point(window.dragAt.x, Math.max(window.dragAt.y, window.iconSize)), dragGhost.source)
    window.cancelDrag()
    if (folder >= 0) { if (target === "") window.dock.removeFolder(folder) }
    else if (target !== null) window.dock.drop(key, from, target)
  }

  function cancelDrag() {
    window.dragging = false
    window.dragKey = ""
    window.dragFolder = -1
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
    if (window.dragFolder >= 0) return null
    var item = window.targetItem(at)
    return item ? item.dropKey : null
  }

  // The shelf or the section under a point, or null.
  function targetItem(at) {
    if (window.inside(shelfBox, at)) return shelfBox
    for (var i = 0; i < sectionRepeater.count; i++) {
      var s = sectionRepeater.itemAt(i)
      if (window.inside(s, at)) return s
    }
    return null
  }

  // How many of a row's first `count` cells have their icon left of the
  // point: where an app dropped there goes.
  function slotIndex(cells, count, at) {
    var n = 0
    for (var i = 0; i < count; i++) {
      var c = cells.itemAt(i)
      if (c && c.mapToItem(window.contentItem, c.centre, 0).x < at.x) n = i + 1
    }
    return n
  }

  // ---- an app dragged in from Omarchy's app launcher ----------------------

  // The launcher keeps the pointer for the whole drag and reports where it
  // is (Spacedock.gridDragMove). The dock comes up, a folded section or shelf
  // the app rests on opens (spring-loaded, as Finder's folders do), and room
  // opens where it would land: before pin dropIndex of dropTarget.
  property bool gridDragging: false
  property point gridAt
  property int dropIndex: -1
  // Set for the frame the app lands in: the room closes at once as its icon
  // takes the place.
  property bool gapSnap: false
  // The app that just landed, and where: its icon pops in (AppIcon).
  property string landKey: ""
  property string landTarget: ""

  function gridMove(at) {
    window.gridDragging = true
    window.gridAt = at
    var item = at.y < body.y - window.slotSize ? null : window.targetItem(at)
    if (item !== spring.item) {
      spring.item = item
      if (item && item.collapsed) spring.restart()
      else spring.stop()
    }
    window.dropTarget = item ? item.dropKey : null
    window.dropIndex = item ? item.insertIndex(at) : -1
    // The item under the pointer keeps its place as rooms open around it.
    if (item) window.pickAnchor(body.mapFromItem(window.contentItem, at.x, at.y))
  }

  function gridEnd() {
    if (!window.gridDragging) return
    spring.stop()
    spring.item = null
    window.gridDragging = false
    window.dropTarget = null
    window.dropIndex = -1
  }

  function gridDrop(at, key) {
    // Where the room stands, as the user sees it, even if the dock moved under
    // a still pointer since.
    if (!window.gridDragging) window.gridMove(at)
    var target = window.dropTarget
    var index = window.dropIndex
    window.gapSnap = true
    window.gridEnd()
    if (target) {
      window.landKey = key
      window.landTarget = target
      window.dock.pin(key, target, index)
    }
    Qt.callLater(function() { window.gapSnap = false; window.landKey = "" })
  }

  Timer {
    id: spring
    property Item item: null
    interval: 400
    onTriggered: {
      window.openItem(item)
      window.dropIndex = item.insertIndex(window.gridAt)
    }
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
    // herdr's agents in a terminal, or T3 Code's latest threads: each opens
    // where it runs.
    var rows = d.agentSummary(item.windows).rows
    if (rows.length) {
      out.push({ header: d.t(rows[0].pane !== undefined ? "menu.agents" : "menu.threads") })
      rows.forEach(function(r) { out.push({ text: r.text, state: r.state, run: function() { d.openAgentRow(r) } }) })
      out.push({ header: "" })
    }
    if (ws >= 1 && pinned !== String(ws))
      out.push({ text: d.t("menu.pinHere", String(ws)), run: function() { d.pin(item.key, String(ws)) } })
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

  // A tailnet machine: open it in Files, send it files, copy its names and
  // addresses (a submenu).
  function openDeviceMenu(anchor, device) {
    var d = window.dock
    var copy = [device.name, device.dns, device.ipv6, device.ipv4]
      .filter(function(v) { return !!v })
      .map(function(v) { return { text: v, run: function() { d.copyText(v) } } })
    window.hovered = null
    window.closePreview()
    window.closeFolder()
    window.menuEntries = [].concat(
      d.hasFiles ? [{ text: d.t("tailnet.open"), run: function() { d.openDevice(device) } }] : [],
      device.canSend ? [{ text: d.t("tailnet.send"), run: function() { d.sendTo(device) } }] : [],
      [{ text: d.t("tailnet.copy"), submenu: copy }])
    window.menuWs = 0
    window.menuAnchor = anchor
  }

  // The apps button's and the empty dock's menu: smart auto-hide at hand, and
  // the settings.
  function openSettingsMenu(anchor) {
    var d = window.dock
    window.hovered = null
    window.menuEntries = [
      { text: d.t("menu.autohideSmart"), checked: d.config.autohide === "smart",
        run: function() { d.setOption("autohide", d.config.autohide === "smart" ? "off" : "smart") } },
      { text: d.t("menu.settings"), run: function() { d.settingsOpen = true } }]
    window.menuWs = 0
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

  // Sort, how the icon shows, how the contents show, as macOS's dock does;
  // a drive's options are those of every drive, and it ejects.
  function openFolderMenu(item) {
    var d = window.dock
    var f = item.folder
    var i = item.index
    var drive = item.drive
    function pick(name, values) {
      return values.map(function(v) {
        return { text: d.t("folder." + name + "." + v), checked: f[name] === v,
                 run: function() { if (drive) d.setDriveOption(name, v); else d.setFolderOption(i, name, v) } }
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
       drive ? { text: d.t("drive.eject"), run: function() { d.eject(f) } }
             : { text: d.t("folder.remove"), run: function() { d.removeFolder(i) } }])
    window.menuAnchor = item
  }

  HyprlandFocusGrab {
    active: menu.visible || folderPopup.visible
    windows: [window]
    onCleared: { window.closeMenu(); if (!window.draggingOut) window.closeFolder() }
  }

  // ---- the dock -----------------------------------------------------------

  Rectangle {
    id: body
    readonly property real centredX: (window.width - width) / 2
    readonly property real anchoredX: window.anchorItem ? window.anchorAt - window.stripX(window.anchorItem) : centredX
    x: Math.max(0, Math.min(window.width - width, Math.round(anchoredX + (centredX - anchoredX) * window.centring)))
    y: window.shown ? window.height - height - window.gap : window.height + 2
    width: strip.width + window.gap * 2
    height: window.slotSize + window.gap * 2
    radius: dock.radius
    color: window.dock.fill
    border.width: dock.config.border && dock.config.background !== "none" ? Style.normalBorderWidth : 0
    border.color: Style.normalBorderColor
    opacity: window.fullscreen ? 0 : 1

    HoverHandler {
      id: bodyHover
      onPointChanged: if (hovered) window.pickAnchor(point.position)
    }

    // A right click on the dock's empty space: the settings, also there when
    // the apps button is hidden.
    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.RightButton
      onClicked: function(event) {
        menuSpot.x = event.x
        window.openSettingsMenu(menuSpot)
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

    // No animation of its own: it follows its sections' frame by frame, so
    // the edges, the centring and the icons move as one.
    Behavior on y { NumberAnimation { duration: window.dock.duration(200); easing.type: Easing.OutCubic } }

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
        readonly property string art: window.dock.glyphSource("spacedock-apps")
        // The icon set's drawing in the theme's colours, where the set has one.
        SmoothIcon {
          visible: appsButton.art !== ""
          anchors.centerIn: parent
          width: window.iconSize
          height: width
          sourceSize: Qt.size(width * 2, height * 2)
          source: appsButton.art
          scale: glyph.scale
        }
        Grid {
          id: glyph
          visible: appsButton.art === ""
          readonly property int square: Math.round(window.iconSize * 0.22)
          anchors.centerIn: parent
          columns: 3
          spacing: Math.round(window.iconSize * 0.1)
          scale: menuMouse.containsMouse ? 1.15 : 1
          Behavior on scale { NumberAnimation { duration: window.dock.duration(120); easing.type: Easing.OutCubic } }
          Repeater {
            model: 9
            delegate: Rectangle {
              width: glyph.square
              height: glyph.square
              radius: Style.cornerRadius > 0 ? Math.max(1, Math.round(glyph.square * 0.2)) : 0
              color: window.dock.ink.text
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
            if (event.button === Qt.LeftButton) window.dock.openApps()
            else window.openSettingsMenu(parent)
          }
        }
      }

      Divider { visible: appsButton.visible && shelfBox.visible }

      // The shelf: apps that open on the workspace in front. Folded, it is a
      // stack (running apps on top) that opens while the pointer rests on
      // it, a drag is on, or one of its apps has the menu open.
      Rectangle {
        id: shelfBox
        visible: window.dock.config.shelf && (shelfKeys.count > 0 || window.dragging || window.gridDragging)
        readonly property string dropKey: "shelf"
        readonly property int gapIndex: window.dropTarget === "shelf" && window.gridDragging && !collapsed ? window.dropIndex : -1
        function insertIndex(at) { return collapsed ? -1 : window.slotIndex(shelfCells, shelfKeys.count, at) }
        readonly property bool collapsed: window.dock.config.shelfCollapse && !window.isOpen(shelfBox)
          && !window.dragging && !(menu.visible && window.menuWs === -1) && window.dock.shelf.length > 1
        readonly property var stackItems: window.dock.shelf.filter(function(i) { return i.windows.length > 0 })
          .concat(window.dock.shelf.filter(function(i) { return i.windows.length === 0 }))
        width: Math.max(shelfContent.width, window.slotSize)
        height: window.slotSize
        radius: Model.corner(Style.cornerRadius, 8)
        color: window.dropTarget === "shelf" ? Style.hoverFill : "transparent"
        border.width: window.dropTarget === "shelf" ? 1 : 0
        border.color: window.dock.ink.accent

        HoverHandler {
          onHoveredChanged: if (hovered) shelfTimer.restart(); else shelfTimer.stop()
        }
        Timer { id: shelfTimer; interval: 450; onTriggered: window.openItem(shelfBox) }

        Item {
          id: shelfContent
          height: parent.height
          clip: unfold < 1
          // As in a section: only the folding animates here.
          property real unfold: shelfBox.collapsed ? 0 : 1
          Behavior on unfold { NumberAnimation { duration: window.dock.duration(220); easing.type: Easing.OutCubic } }
          width: Math.round(shelfStack.width + (shelfRow.implicitWidth - shelfStack.width) * unfold)

          Row {
            id: shelfRow
            spacing: window.iconGap
            // Folded, the icons under the stack take no hover or clicks.
            enabled: !shelfBox.collapsed
            opacity: shelfBox.collapsed ? 0 : 1
            Behavior on opacity { NumberAnimation { duration: window.dock.duration(180) } }
            Repeater {
              id: shelfCells
              model: shelfKeys
              delegate: Row {
                id: shelfCell
                required property string key
                required property int index
                readonly property real centre: shelfIcon.x + shelfIcon.width / 2
                DropGap { dockWindow: window; open: shelfCell.index === shelfBox.gapIndex }
                AppIcon {
                  id: shelfIcon
                  dockWindow: window
                  key: shelfCell.key
                  item: window.shelfByKey[shelfCell.key] || null
                  ws: -1
                  onActivated: if (item) window.dock.activateOnShelf(item)
                  onMenuRequested: if (item) window.openMenu(this, item, -1)
                }
                DropGap {
                  dockWindow: window
                  trailing: true
                  open: shelfCell.index === shelfKeys.count - 1 && shelfBox.gapIndex === shelfKeys.count
                }
              }
            }
            DropGap {
              visible: shelfKeys.count === 0
              dockWindow: window
              alone: true
              open: shelfBox.gapIndex === 0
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
            urgent: window.dock.config.attention === "bounce" && window.dock.isUrgent([].concat.apply([], window.dock.shelf.map(function(i) { return i.windows })))
            enabled: shelfBox.collapsed
            opacity: shelfBox.collapsed ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: window.dock.duration(180) } }
            onClicked: window.openItem(shelfBox)
          }
        }
      }

      Divider { visible: appsButton.visible || shelfBox.visible }

      Row {
        id: sectionsRow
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

      Divider { visible: tailnetGroup.visible }

      TailnetGroup {
        id: tailnetGroup
        dockWindow: window
      }

      // Plugged-in drives, always last.
      Divider { visible: driveKeys.count > 0 }

      Repeater {
        model: driveKeys
        delegate: DriveSlot {}
      }
    }
  }

  // A drive comes in as if plugged in: its room opens, then it rises into
  // it. Ejected or pulled out, it sinks away first and its room closes after.
  component DriveSlot: Item {
    id: slot
    required property string key
    required property bool leaving
    required property int index
    // 0 gone, 1 in place: the first half opens the room, the second moves the icon.
    property real shown: 0
    Behavior on shown { NumberAnimation { duration: window.dock.duration(520); easing.type: Easing.InOutSine } }
    Component.onCompleted: shown = Qt.binding(function() { return slot.leaving ? 0 : 1 })
    onShownChanged: if (leaving && shown === 0) window.forgetDrive(key)
    onLeavingChanged: if (leaving) {
      if (window.openFolderItem === icon) window.closeFolder()
      if (window.menuAnchor === icon) window.closeMenu()
    }

    function ease(t) { return 1 - Math.pow(1 - Math.max(0, Math.min(1, t)), 3) }
    readonly property real room: ease(shown * 2)
    readonly property real rise: ease(shown * 2 - 1)

    width: Math.round(window.slotSize * room)
    height: window.slotSize
    visible: width > 0
    // It sinks into the dock as into a slot, not out under its edge.
    clip: shown < 1

    FolderIcon {
      id: icon
      dockWindow: window
      modelData: window.driveByDev[slot.key] || ({ path: "", disk: slot.key })
      index: slot.index
      enabled: !slot.leaving
      x: Math.round((slot.width - width) / 2)
      y: Math.round((1 - slot.rise) * window.slotSize * 0.7)
      opacity: slot.rise
      scale: 0.6 + 0.4 * slot.rise
      transformOrigin: Item.Bottom
    }
  }

  component Divider: Rectangle {
    width: 1
    height: Math.round(window.slotSize * 0.6)
    y: Math.round((window.slotSize - height) / 2)
    color: window.dock.ink.text
    opacity: 0.18
  }

  // ---- overlays -----------------------------------------------------------

  // The dragged app or folder under the pointer. Pulled off the dock, it
  // shrinks and dims: let go now and it is unpinned.
  Image {
    id: dragGhost
    visible: window.dragging
    x: window.dragAt.x - width / 2
    y: window.dragAt.y - height / 2
    width: window.iconSize
    height: window.iconSize
    sourceSize: Qt.size(width * 2, height * 2)
    fillMode: Image.PreserveAspectFit
    source: !window.dragging ? ""
      : window.dragFolder >= 0 ? window.dock.folderIconSource((window.dock.config.folders[window.dragFolder] || {}).icon)
      : window.dock.iconFor(window.dragKey)
    readonly property bool armed: window.dropTarget === "" && (window.dragFolder >= 0 || !!window.dock.pinnedAt(window.dragKey))
    opacity: armed ? 0.4 : 0.9
    scale: armed ? 0.82 : 1
    Behavior on scale { NumberAnimation { duration: window.dock.duration(140); easing.type: Easing.OutCubic } }
    z: 10
  }

  Poof {
    id: poof
    dock: window.dock
    size: window.iconSize
  }

  Rectangle {
    id: nameTip
    readonly property point at: window.hovered ? window.hovered.mapToItem(window.contentItem, window.hovered.width / 2, 0) : Qt.point(0, 0)
    visible: !!window.hovered && !menu.visible && !window.dragging && !preview.visible && !folderPopup.visible
    x: Math.round(at.x - width / 2)
    y: body.y - height - window.gap
    width: tipText.implicitWidth + Style.spacing.lg * 2
    height: tipText.implicitHeight + Style.spacing.sm * 2
    radius: Model.corner(Style.cornerRadius, 6)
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
    // Over its section as it will be once open: the section opens from its
    // left edge, which stays put under the pointer.
    readonly property real atX: section ? body.x + window.stripX(section) + section.openWidth / 2 : 0
    x: Math.max(window.gap, Math.min(window.width - width - window.gap, Math.round(atX - width / 2)))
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
    radius: Model.corner(Style.cornerRadius, 8)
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
          readonly property bool checks: window.menuEntries.some(function(e) { return e.checked !== undefined || e.state !== undefined })
          width: menuColumn.width
          height: header ? (modelData.header ? Math.round(Style.spacing.popupRowHeight * 0.8) : Style.spacing.sm) : Style.spacing.popupRowHeight
          radius: Model.corner(Style.cornerRadius, 4)
          color: !header && rowMouse.containsMouse ? Commons.Color.menu.selectedBackground : "transparent"
          Text {
            anchors.verticalCenter: parent.verticalCenter
            x: Style.spacing.rowPaddingX
            visible: !parent.header && modelData.checked === true
            text: "✓"
            color: rowMouse.containsMouse ? Commons.Color.menu.selectedText : Commons.Color.accent
            font.pixelSize: Math.round(window.iconSize * 0.36)
          }
          AgentBadge {
            anchors.verticalCenter: parent.verticalCenter
            x: Style.spacing.rowPaddingX
            visible: !parent.header && !!modelData.state
            state: parent.header ? "" : modelData.state || ""
            size: Math.round(window.iconSize * 0.34)
            motion: window.dock.animates
          }
          readonly property real textWidth: rowLabel.x + rowLabel.implicitWidth - Style.spacing.rowPaddingX
            + (modelData.submenu ? arrow.implicitWidth + Style.spacing.lg : 0)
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
          // An entry with a submenu opens it in the menu's place.
          Text {
            id: arrow
            visible: !!modelData.submenu
            anchors.verticalCenter: parent.verticalCenter
            anchors.right: parent.right
            anchors.rightMargin: Style.spacing.rowPaddingX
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
                window.menuEntries = [{ text: "‹  " + modelData.text, back: window.menuEntries }, { header: "" }].concat(modelData.submenu)
                return
              }
              if (modelData.back) { window.menuEntries = modelData.back; return }
              window.closeMenu()
              modelData.run()
            }
          }
        }
      }
    }
  }
}
