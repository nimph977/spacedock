import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model
import "DockFit.js" as Fit

// One screen's dock along the bottom edge: the menu button, the shelf, a
// section per workspace, then the folders. The window is taller than the
// dock to leave room for the menu and the name above it; the mask lets
// clicks through everywhere else.
PanelWindow {
  id: window

  property var dock: null

  readonly property var monitor: screen
    ? Hyprland.monitors.values.find(function(m) { return m && m.name === window.screen.name }) || null : null
  readonly property int monitorWs: monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : -1
  // This monitor's block of Omarchy's workspaces and its sections.
  readonly property int block: Model.monitorBlock(dock.monitorBlocks, screen ? screen.name : "", monitorWs)
  readonly property var sections: dock.sectionsFor(block, screen ? screen.name : "", monitorWs)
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

  // An incomplete monitor report is common at startup. Wait for explicit
  // DPMS off or disablement before dismissing this output's popups.
  readonly property bool outputOff: monitor?.lastIpcObject?.dpmsStatus === false
    || monitor?.lastIpcObject?.disabled === true
  // Also hide the input strip and release any popup's focus grab.
  readonly property bool obscured: outputOff || fullscreen || Model.scratchpadOpen(monitor)
  onObscuredChanged: if (obscured) {
    revealTimer.stop()
    window.hovered = null
    window.revealed = false
    window.clearFileDrop()
    window.draggingOut = false
    window.closeMenu()
    window.closeFolder()
    if (window.iconDragging) window.cancelDrag()
    if (window.workspaceDrag && window.workspaceDrag.held) window.workspaceDrag.cancel()
    if (window.gridDragging) window.gridEnd()
    window.poofRunning = false
  }

  readonly property var spacing: Fit.spacing(dock.config.density, Style.spacing.sm, Style.spacing.md)
  readonly property bool bare: !Model.hasBackground(dock.config)
  readonly property int gap: spacing.gap
  readonly property int requestedSize: Math.round(dock.config.iconSize * Style.fontScale)
  readonly property int iconSize: fit.size
  readonly property int iconInset: fit.inset
  readonly property int indicatorMargin: Math.max(1, Math.round(iconInset / 3))
  readonly property int slotSize: fit.slot
  // Between apps in a row, so their icons do not run together.
  readonly property int iconGap: fit.iconGap
  readonly property int dockHeight: Math.max(slotSize, heldHeight) + gap * 2
  // Density controls the space inside the dock. Its distance from the
  // screen edge stays the same as the icons expand and contract.
  readonly property int bottomGap: Math.max(4, Style.spacing.md - 1)
  readonly property int dockExtent: dockHeight + bottomGap
  readonly property int previewHeight: Math.round(200 * Style.fontScale)
  // Room above the dock for the name tooltip and bounce hop (popups live in
  // the lazy DockOverlay window so this permanent surface stays small).
  readonly property int tipRoom: Math.max(48, Math.round(requestedSize * 1.6))
  // Room above the dock for the menu, the preview and a folder's contents.
  readonly property int popupRoom: Math.max(Style.spacing.popupRowHeight * 16, previewHeight + Style.spacing.md * 2 + gap,
                                            Math.round((screen ? screen.height : 1080) * 0.62))

  readonly property bool menuOpen: overflowOpen || (!!window.menuAnchor && window.menuEntries.length > 0)
  readonly property bool previewOpen: !!window.previewSection
  readonly property bool folderOpen: !!window.openFolderItem
  property bool poofRunning: false
  property var poofRequest: null
  readonly property real bodyX: body.x
  readonly property real dockTopFromBottom: window.height - body.y

  // Load DockOverlay on demand and destroy it after 2 s idle so zero popup
  // QML objects or giant Wayland buffers remain in memory at rest.
  readonly property bool overlayWanted: menuOpen || previewOpen || folderOpen || window.iconDragging || window.poofRunning
  property bool overlayLoaded: false
  onOverlayWantedChanged: {
    if (overlayWanted) { overlayUnload.stop(); overlayLoaded = true }
    else overlayUnload.restart()
  }
  Timer {
    id: overlayUnload
    interval: 2000
    onTriggered: if (!window.overlayWanted) { window.overlayLoaded = false; Qt.callLater(gc) }
  }

  color: "transparent"
  WlrLayershell.namespace: "spacedock"
  WlrLayershell.layer: WlrLayer.Top
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  anchors { bottom: true; left: true; right: true }
  implicitHeight: dockExtent + tipRoom
  exclusionMode: ExclusionMode.Normal
  exclusiveZone: window.obscured || dock.config.autohide !== "off" ? 0 : dockExtent

  mask: Region {
    item: window.obscured ? null : window.shown ? body : revealStrip
    Region {
      x: body.x + pinZone.x
      y: body.y + pinZone.y
      width: pinZone.visible ? pinZone.width : 0
      height: pinZone.visible ? pinZone.height : 0
    }
    Region { item: !window.obscured && window.dragging ? window.contentItem : null }
    // A dock that hides keeps its edge while out: a pointer sliding along
    // the screen's bottom holds it up instead of dropping it and calling it
    // straight back.
    Region { item: !window.obscured && window.shown && window.covered ? revealStrip : null }
  }

  // Keep blur local to the card, away from the tooltip area.
  readonly property Item activeHighlight: {
    if (!window.bare || !window.shown || workspaceDrag.source) return null
    for (var i = 0; i < sectionRepeater.count; i++) {
      var section = sectionRepeater.itemAt(i)
      if (section && section.active) return section.highlight
    }
    return null
  }
  BackgroundEffect.blurRegion: window.activeHighlight ? highlightBlur
    : window.dock.blurWanted && body.visible ? dockBlur : null
  Region {
    id: dockBlur
    // Let Hyprland's ignore_alpha follow Qt's rounded corners. A second
    // curve in whole Wayland pixels cuts bright steps into the fill at
    // fractional scales. The shadow alone stays below the alpha cutoff.
    x: body.x
    y: body.y
    width: body.width
    height: body.height
  }
  Region {
    id: highlightBlur
    // Region.item observes the item's own geometry, but misses movement
    // of its ancestors when the dock recentres or another section opens.
    readonly property Item card: window.activeHighlight
    x: card && card.parent ? body.x + strip.x + sectionsRow.x + card.parent.x + card.x : 0
    y: card && card.parent ? body.y + strip.y + sectionsRow.y + card.parent.y + card.y : 0
    width: card ? card.width : 0
    height: card ? card.height : 0
    radius: card ? Math.min(card.radius, width / 2, height / 2) : 0
  }

  // ---- auto-hide ----------------------------------------------------------

  // "always" hides the dock until the pointer rests on the screen's bottom
  // edge; "smart" only while a window on this screen reaches under it.
  readonly property string autohide: dock.config.autohide
  readonly property var area: monitor ? Model.monitorArea({
    x: monitor.x, y: monitor.y, width: monitor.width, height: monitor.height, scale: monitor.scale,
    transform: monitor.lastIpcObject ? monitor.lastIpcObject.transform || 0 : 0
  }) : null
  readonly property bool covered: {
    if (autohide !== "smart") return autohide === "always"
    if (!area || monitorWs < 1) return false
    // Use the compositor's geometry directly. Dialogs cover the dock even
    // though they share a parent's icon and have no window menu of their own.
    const clients = []
    const list = Hyprland.toplevels.values
    for (let i = 0; i < list.length; i++) {
      const t = list[i]
      if (!t.workspace || t.workspace.id !== window.monitorWs || (t.monitor && t.monitor !== window.monitor)) continue
      const ipc = t.lastIpcObject
      if (ipc && !ipc.hidden && ipc.mapped !== false) clients.push(ipc)
    }
    return Model.coversBottom(clients, area, dockExtent + gap)
  }
  property bool revealed: false
  // One persistent DropArea owns the gesture. A delegate can vanish without
  // receiving an exit, or receive one just because the row moved under it.
  property var dropPaths: null
  readonly property bool dropHover: dropPaths !== null
  readonly property string pinPath: dropHover ? Model.pinFolderPath(dropPaths, dock.config.folders, dock.expandPath("~")) : ""
  onPinPathChanged: {
    directoryCheck.accepted = false
    directoryCheck.submit(pinPath ? ["timeout", "3", "/usr/bin/test", "-d", pinPath] : null)
  }
  LatestProcess {
    id: directoryCheck
    objectName: "folderDropCheck"
    property bool accepted: false
    onDone: function(ok) { accepted = ok }
  }
  property Item dropOwner: null
  property var dropSlot: null
  Connections {
    target: window.dropOwner
    function onVisibleChanged() { if (target && !target.visible) window.dropOwner = null }
    function onEnabledChanged() { if (target && !target.enabled) window.dropOwner = null }
  }
  function clearFileDrop() {
    window.dropOwner = null
    window.dropSlot = null
    window.dropPaths = null
  }

  // Follow the visible row down to the icon. Each fileDrop supplies its
  // identity, an optional hover check and the action to submit.
  function fileTargetAt(item, at) {
    if (pinZone.visible && pinZone.contains(pinZone.mapFromItem(window.contentItem, at.x, at.y)))
      return pinZone
    while (item && item.visible && item.enabled) {
      const drop = item.fileDrop
      if (drop) return drop
      const p = item.mapFromItem(window.contentItem, at.x, at.y)
      item = item.childAt(p.x, p.y)
    }
    return null
  }

  function trackFileDrop(at, paths) {
    var target = window.fileTargetAt(strip, at)
    var key = target ? target.key() : ""
    // Measure from the panel's fixed left and bottom edges, even when
    // the dock recentres or fitting a new row changes the panel height.
    var old = window.dropSlot
    var y = at.y - window.height
    if (old && (at.x < old.x || at.x >= old.right || y < old.y || y >= old.bottom)) {
      // Crossing the old edge isn't a fresh entry if the replacement
      // already covered the previous pointer position.
      if (!target || key === old.key
          || !target.contains(target.mapFromItem(window.contentItem, old.lastX, old.lastY + window.height)))
        window.dropSlot = null
    }
    if (!window.dropSlot && target) {
      const origin = target.mapToItem(window.contentItem, 0, 0)
      const end = target.mapToItem(window.contentItem, target.width, target.height)
      window.dropSlot = { key: key, x: origin.x, right: end.x,
                          y: origin.y - window.height, bottom: end.y - window.height }
    }
    if (window.dropSlot) {
      window.dropSlot.lastX = at.x
      window.dropSlot.lastY = y
      if (key !== window.dropSlot.key) target = null
    }
    if (target !== window.dropOwner) {
      window.dropOwner = null
      if (target && (!target.enter || target.enter(paths))) window.dropOwner = target
    }
    if (!window.dropHover) window.dropPaths = paths
    if (!window.dropSlot) window.unfoldForFiles(at)
  }
  readonly property bool busy: window.dropHover || window.menuOpen || window.previewOpen || window.folderOpen || window.dragging || window.gridDragging || bodyHover.hovered
  readonly property bool shown: !window.obscured && (!window.covered || window.revealed || window.busy)

  function updateHide() {
    if (window.revealed && !window.busy && !edgeHover.hovered) hideTimer.restart()
    else hideTimer.stop()
  }
  onBusyChanged: updateHide()
  onRevealedChanged: updateHide()

  // Windows grow into a zone the dock gives up without an event that says so.
  onExclusiveZoneChanged: if (window.autohide === "smart") zoneSettle.restart()
  Timer { id: zoneSettle; interval: 400; onTriggered: Hyprland.refreshToplevels() }

  Timer { id: hideTimer; interval: 600; onTriggered: window.revealed = false }
  // A short rest on the edge, so a pointer passing on its way to a window's
  // bottom does not pull the dock up.
  Timer { id: revealTimer; interval: 150; onTriggered: window.revealed = true }

  Item {
    id: revealStrip
    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
    // Keep the revealed dock open while crossing its bottom margin.
    height: window.shown && window.covered ? window.bottomGap : 3
    HoverHandler {
      id: edgeHover
      onHoveredChanged: {
        if (hovered) revealTimer.restart(); else revealTimer.stop()
        window.updateHide()
      }
    }
    // A drag of files brings a hidden dock up too.
    DropArea {
      anchors.fill: parent
      onEntered: function(drag) { window.revealed = true }
    }
  }

  // ---- model --------------------------------------------------------------

  readonly property var sectionsById: {
    var map = {}, list = window.sections
    for (var i = 0; i < list.length; i++) map[String(list[i].id)] = list[i]
    return map
  }
  readonly property var shelfByKey: {
    var map = {}, list = dock.shelf
    for (var i = 0; i < list.length; i++) map[list[i].key] = list[i]
    return map
  }

  KeyedModel { id: sectionKeys }
  KeyedModel { id: shelfKeys }
  function syncSections() {
    if (dock.reordering) return
    sectionKeys.sync(window.fit.ids)
  }
  function syncShelf() {
    shelfKeys.sync(dock.shelf.map(function(i) { return i.key }))
  }
  Connections {
    target: window.dock
    // Hold the old contents until Hyprland has reported the entire rotation.
    function onReorderStarted() {
      for (var i = 0; i < sectionRepeater.count; i++) {
        var item = sectionRepeater.itemAt(i)
        item.heldSection = Object.assign({ layout: window.dock.layouts[item.key] }, item.section)
      }
    }
    function onReorderFinished(path) {
      if (path.length) {
        var ids = []
        for (var i = 0; i < sectionKeys.count; i++) ids.push(Number(sectionKeys.get(i).key))
        var from = ids.indexOf(path[0]), to = ids.indexOf(path[path.length - 1])
        if (from >= 0 && to >= 0) {
          sectionKeys.move(from, to, 1)
          for (var j = Math.min(from, to); j <= Math.max(from, to); j++)
            sectionKeys.setProperty(j, "key", String(ids[j]))
        }
        workspaceDrag.landed()
      } else if (workspaceDrag.source) workspaceDrag.cancel()
      for (var k = 0; k < sectionRepeater.count; k++) sectionRepeater.itemAt(k).heldSection = null
      window.syncSections()
    }
    function onShelfChanged() { window.checkMenuOwner(); window.syncShelf() }
    function onWindowsChanged() { window.checkMenuWindows() }
    function onTailnetChanged() { window.checkMenuOwner() }
    function onDriveFoldersChanged() { window.syncDrives() }
  }
  onSectionsChanged: {
    window.checkMenuOwner()
    if (workspaceDrag.held && window.sections.map(function(s) { return s.id }).join() !== window.dragIds)
      workspaceDrag.cancel()
  }
  Component.onCompleted: {
    syncShelf()
    syncDrives()
    ready = true
    updateFit()
  }

  // Drives by mount and disk generation: one that went stays on the dock, marked as
  // leaving, until it has sunk away (DriveSlot), then forgetDrive drops it.
  ListModel { id: driveKeys }
  property var driveByKey: ({})
  function folderKey(d) { return JSON.stringify([d.dev, d.disk, d.sequence, d.mountId, d.path]) }
  function syncDrives() {
    var map = Object.assign({}, window.driveByKey)
    var keys = window.dock.driveFolders.map(function(d) {
      var key = window.folderKey(d)
      map[key] = d
      return key
    })
    // Before any row is added, so a new icon starts with its drive.
    window.driveByKey = map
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
      var map = Object.assign({}, window.driveByKey)
      delete map[key]
      window.driveByKey = map
      return
    }
  }

  // ---- name above the hovered icon ---------------------------------------

  property Item hovered: null
  property string hoveredName: ""
  function hoverIcon(item, name) {
    if (item) { window.hovered = item; window.hoveredName = name }
    else if (window.hovered) window.hovered = null
  }

  // ---- folding and the layout under the pointer ---------------------------

  // Keeping the previous workspace open does not give it hover priority.
  property var openItems: []
  property string hotKey: ""
  function keepOpen(key) {
    if (window.openItems.indexOf(key) < 0) window.openItems = [key].concat(window.openItems)
  }

  // Near a screen edge even scroll anchoring may run out of room. A row
  // sliding under a resting pointer must not start another unfolding cycle.
  property real lastDwellX: -100
  readonly property bool canDwell: !fitFrozen && !menuOpen && !folderOpen
    && Math.abs(bodyHover.point.scenePosition.x - lastDwellX) >= 3
  function dwell(item) {
    window.lastDwellX = bodyHover.point.scenePosition.x
    window.holdAnchor(item)
    window.openItem(item)
  }

  function openItem(item, files) {
    if (!item || window.dragging) return
    var key = item.dropKey
    if (window.fitFrozen && !files) {
      if (item.collapsed && item.extraWidth <= window.dragRoom) window.springKey = key
      return
    }
    window.hotKey = key
    if (window.openItems[window.openItems.length - 1] !== key)
      window.openItems = window.openItems.filter(function(k) { return k !== key }).concat([key])
    if (files) window.updateFit(true)
  }

  // The background owns the drag over folded groups. Refit once, before
  // choosing an icon, and keep the group open across gaps between icons.
  function unfoldForFiles(at) {
    if (window.dragging || window.gridDragging || window.dock.reordering) return
    var tg = tailnetLoader.item
    var item = tg && window.inside(tg, at) ? tg : window.targetItem(at)
    if (!item || !item.collapsed) return
    window.holdAnchor(item)
    window.openItem(item, true)
  }

  // Measure labels independently of the size being solved for. Bold is the
  // wider case, so focusing a workspace never costs its neighbours a pixel.
  FontMetrics { id: digits; font.pixelSize: 100; font.bold: true }
  readonly property var fitInput: {
    var c = dock.config, opened = window.openItems
    function group(key, count, fold) {
      var visit = opened.indexOf(key)
      return { key: key, count: count, visit: visit, folded: fold && visit < 0,
               extra: key === "shelf" || key === "tailnet" }
    }
    var shelf = c.shelf ? dock.shelf.length : 0
    var devices = c.tailnet ? dock.tailnet.devices.length : 0
    return {
      available: window.width || (screen ? screen.width : 0),
      size: requestedSize, scale: Style.fontScale, md: spacing.inset, sm: gap, xs: Style.spacing.xs, compact: spacing.compact,
      hot: opened.includes(window.hotKey) ? window.hotKey : "",
      sections: window.sections.map(function(s) {
        var key = String(s.id), n = s.items.length
        var g = group(key, n, c.collapse && !s.active && (n > 1 || c.collapseSingle))
        g.digits = digits.advanceWidth(String(Model.spaceSlot(s.id))) / 100
        g.active = s.active
        g.running = s.running
        g.pins = s.items.filter(function(i) { return i.pinned }).length
        return g
      }),
      shelf: group("shelf", shelf, c.shelfCollapse && shelf > 1),
      tailnet: group("tailnet", devices, Model.tailnetFolded(c.tailnetFold, devices)),
      button: c.menuButton !== "hidden", folders: c.folders.length, drives: driveKeys.count,
      trash: c.trash && dock.trash.count >= 0
    }
  }
  // Window titles and focus events often rebuild the lists without changing
  // any geometry. Avoid touching the layout and its anchors in that case.
  readonly property string fitSignature: JSON.stringify(fitInput)
  property bool ready: false
  property var fit: Fit.plan(fitInput)
  property int heldHeight: 0
  property string dragIds: ""
  readonly property bool fitFrozen: dragging || gridDragging || dock.reordering || dropHover || draggingOut
  property bool snapFit: false
  // Disabling a Behavior prevents new animations but does not stop one
  // already in flight. Use the final width immediately under pressure.
  readonly property bool animateFold: !snapFit && !fitFrozen
  function updateFit(unfold) {
    if (!window.ready || (window.fitFrozen && !unfold)) return
    var next = Fit.plan(window.fitInput, window.fit)
    window.snapFit = !!unfold || window.fit.level > 0 || !Fit.animationFits(window.fitInput, next)
    window.fit = next
    window.syncSections()
    if (!next.overflow && (window.overflowOpen || window.menuAnchor === more)) window.closeMenu()
  }
  onFitSignatureChanged: updateFit()
  onFitFrozenChanged: {
    if (fitFrozen) dragIds = window.sections.map(function(s) { return s.id }).join()
    else {
      springKey = ""
      updateFit()
    }
  }

  // A launcher drag keeps the plan. Offer an empty shelf, spring expansion
  // and a landing gap only from genuinely spare width, in that order.
  property string springKey: ""
  readonly property int shelfRoom: slotSize + 1 + 2 * fit.gap
  readonly property bool emptyShelf: (iconDragging || gridDragging) && dock.config.shelf && !shelfKeys.count
    && fit.width + shelfRoom <= width
  readonly property int dragRoom: width - fit.width - (emptyShelf ? shelfRoom : 0)
  function roomForGap(item) {
    return window.dragRoom >= window.slotSize + window.iconGap + (window.springKey === item.dropKey ? item.extraWidth : 0)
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
    if (workspaceDrag.source) return
    // Fast path: pointer is still over the current anchor item.
    if (window.anchorItem && window.centring === 0 && window.anchorItem.visible) {
      var ax = window.stripX(window.anchorItem)
      if (p.x >= ax && p.x < ax + window.anchorItem.width) return
    }
    var c = strip.childAt(p.x - strip.x, strip.height / 2)
    if (c === sectionsRow) c = sectionsRow.childAt(p.x - strip.x - sectionsRow.x, sectionsRow.height / 2)
    if (c && (c !== window.anchorItem || window.centring > 0)) window.holdAnchor(c)
  }

  // The pointer is on the dock, or on something it opened.
  readonly property bool engaged: bodyHover.hovered || window.previewOpen || window.menuOpen || window.folderOpen || window.dragging || window.gridDragging
    || window.dropHover
  onEngagedChanged: {
    settle.stop()
    if (!engaged) { window.lastDwellX = -100; settle.restart() }
    // Back mid-slide: stop where the dock is.
    else {
      // Re-entering with files before settle fires must not shrink the
      // surface under the selected icon.
      window.heldHeight = window.dropHover ? Math.max(window.heldHeight, window.slotSize) : window.slotSize
      if (window.anchorItem && window.centring > 0) window.holdAnchor(window.anchorItem)
    }
  }
  Timer {
    id: settle
    interval: 350
    onTriggered: {
      window.openItems = []
      window.hotKey = ""
      window.heldHeight = 0
      toCentre.restart()
    }
  }

  // ---- workspace preview -------------------------------------------------

  // The Section whose workspace is shown above it. It opens once the pointer
  // has rested on a section not in front, and stays while the pointer is on
  // the section or the picture. Never while the monitor is gone: asking for
  // frames then has crashed Hyprland.
  property Item previewSection: null
  readonly property bool canPreview: dock.config.previews && !obscured
    && Model.outputPresent(monitor, Quickshell.screens, Hyprland.monitors.values)
  onCanPreviewChanged: if (!canPreview && previewSection) window.closePreview()

  function showPreview(section) {
    if (!window.canPreview || window.dragging || window.menuOpen || window.folderOpen || !section || section.active) return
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

  property alias workspaceDrag: workspaceDrag
  property bool iconDragging: false
  readonly property bool dragging: iconDragging || !!workspaceDrag.source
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
    window.iconDragging = true
    window.dropTarget = window.targetAt(at)
  }

  function moveDrag(at) {
    window.dragAt = at
    window.dropTarget = window.targetAt(at)
  }

  // Let go off the dock, a pin or a folder goes up in a puff of smoke.
  function endDrag(at) {
    if (!window.iconDragging) return
    if (at) window.dragAt = at
    var target = window.targetAt(window.dragAt)
    if (target !== window.dropTarget) target = null
    var key = window.dragKey
    var from = window.dragFromWs
    var folder = window.dragFolder
    if (target === "" && (folder >= 0 || window.dock.pinnedAt(key))) {
      var src = folder >= 0 ? window.dock.folderIconSource((window.dock.config.folders[folder] || {}).icon)
        : window.dock.iconFor(key)
      if (window.dock.duration(560) > 0) {
        window.poofRequest = { at: window.dragAt, source: src }
        window.poofRunning = true
      }
    }
    window.cancelDrag()
    if (folder >= 0) { if (target === "") window.dock.removeFolder(folder) }
    else if (target !== null) window.dock.drop(key, from, target)
  }

  function cancelDrag() {
    window.iconDragging = false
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
    // Dropping a dock shortcut on Trash only unpins it, just like dragging
    // it off the dock. Only file URLs go through the Trash drop area.
    if (at.y < body.y - window.slotSize || window.inside(trashLoader.item, at)) return ""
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
    if (window.obscured) return
    window.gridDragging = true
    window.gridAt = at
    var item = at.y < body.y - window.slotSize ? null : window.targetItem(at)
    if (item !== spring.item) {
      window.springKey = ""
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
    // The launcher can release without a final move, and a closing app
    // can shift the rows even with the plan frozen.
    if (!window.gridDragging) window.gridMove(at)
    var item = !window.obscured && body.width <= window.width && at.x >= 0 && at.x < window.width
      ? window.targetItem(at) : null
    var target = item && (item === shelfBox ? window.dock.config.shelf : item.section) ? item.dropKey : null
    var index = target ? item.insertIndex(at) : -1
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
      if (!item) return
      window.openItem(item)
      window.dropIndex = item.insertIndex(window.gridAt)
    }
  }

  // ---- menu ---------------------------------------------------------------

  property var menuEntries: []
  property Item menuAnchor: null
  onMenuAnchorChanged: {
    if (menuAnchor) window.overflowOpen = false
    if (menuAnchor !== more) window.menuOwner = null
  }
  // The workspace of the app whose menu is open, -1 on the shelf.
  property int menuWs: 0

  // Keep the original row order and titles. A shelf window can move while
  // its menu stays open, but no other window can take over its row.
  function checkMenuWindows() {
    var group = window.menuEntries[0]
    if (!window.menuAnchor || !group || !group.choices) return
    var live = Model.liveWindows(group.choices, window.dock.windows, group.key, group.ws)
    if (live.length !== group.choices.length) { window.closeMenu(); return }
    var byHandle = new Map(live.map(function(w) { return [w.toplevel, w] }))
    if (byHandle.size !== group.choices.length) { window.closeMenu(); return }
    var entries = null
    group.choices.forEach(function(row, i) {
      var current = byHandle.get(row.toplevel)
      var ws = group.ws === -1 ? current.ws : 0
      if (row.ws === ws && row.focused === current.focused) return
      if (!entries) entries = window.menuEntries.slice()
      row.ws = ws
      row.focused = current.focused
      entries[i + 1] = Object.assign({}, entries[i + 1], {
        text: ws ? window.dock.t("menu.shelfWindow", Model.spaceSlot(ws), row.title) : row.title, checked: row.focused
      })
    })
    if (entries) window.menuEntries = entries
  }

  // Hidden workspaces need not have delegates. A menu anchored at » still
  // belongs to the app on its original workspace, or the original peer.
  property var menuOwner: null
  function menuDevice(owner) {
    return window.dock.tailnet.devices.find(function(p) {
      return p.id === owner.id && p.dns === owner.dns && p.canSend === owner.canSend
    })
  }
  function checkMenuOwner() {
    var owner = window.menuOwner
    if (!owner) return
    var d = window.dock
    if (window.menuWs === 0) {
      const peer = window.menuDevice(owner)
      if (!peer) window.closeMenu()
      else if (peer.name !== owner.name || peer.ipv4 !== owner.ipv4 || peer.ipv6 !== owner.ipv6) {
        const entries = window.deviceEntries(peer)
        window.menuOwner = peer
        // Copy is the device menu's only submenu. Refresh its parent too.
        window.menuEntries = window.menuEntries[0].back ? window.submenuEntries(entries, entries.length - 1) : entries
      }
    } else {
      var section = window.sections.find(function(s) { return s.id === window.menuWs })
      var items = window.menuWs < 0 ? d.shelf : section && section.items
      if (!items || !items.some(function(i) { return i.key === owner.key })) window.closeMenu()
    }
  }

  function openMenu(anchor, item, ws) {
    var d = window.dock
    var pinned = d.pinnedAt(item.key)
    var out = []
    var choices = Model.windowChoices(item.windows, ws)
    if (choices.length) {
      const group = { header: d.t("menu.windows"), choices: choices, key: item.key, ws: ws }
      out.push(group)
      choices.forEach(function(row, i) {
        if (!row.title) row.title = d.t("menu.window", i + 1)
        out.push({
          text: row.ws ? d.t("menu.shelfWindow", Model.spaceSlot(row.ws), row.title) : row.title,
          checked: row.focused,
          run: function() {
            // The overlay closes the menu before invoking its action.
            var live = Model.liveWindows([row], d.windows, group.key, group.ws)
            if (live.length === 1) d.focusWindow(live[0])
          }
        })
      })
      out.push({ header: "" })
    }
    // herdr's agents in a terminal, or T3 Code's latest threads: each opens
    // where it runs.
    var rows = d.agentSummary(item.windows).rows
    if (rows.length) {
      out.push({ header: d.t(rows[0].pane !== undefined ? "menu.agents" : "menu.threads") })
      rows.forEach(function(r) {
        var owner = item.windows.find(function(w) { return w.address === r.address })
        out.push({ text: r.text, state: r.state, run: function() { d.openAgentRow(r, owner, ws) } })
      })
      out.push({ header: "" })
    }
    if (Model.isSpaceId(ws) && pinned !== String(ws))
      out.push({ text: d.t("menu.pinHere", String(Model.spaceSlot(ws))), run: function() { d.pin(item.key, String(ws)) } })
    if (d.config.shelf && pinned !== "shelf")
      out.push({ text: d.t("menu.pinShelf"), run: function() { d.pin(item.key, "shelf") } })
    if (pinned)
      out.push({ text: d.t("menu.unpin"), run: function() { d.pin(item.key, "") } })
    if (item.windows.length)
      out.push({ text: item.windows.length > 1 ? d.t("menu.closeAll", item.windows.length) : d.t("menu.close"), run: function() { d.quit(item, ws) } })
    window.hovered = null
    window.closePreview()
    window.menuEntries = out
    window.menuWs = ws
    window.menuOwner = anchor === more ? item : null
    window.menuAnchor = anchor
  }

  // A tailnet machine: open it in Files, send it files, copy its names and
  // addresses (a submenu).
  function deviceEntries(device) {
    var d = window.dock
    var copy = ["name", "dns", "ipv6", "ipv4"]
      .filter(function(field) { return !!device[field] })
      .map(function(field) {
        var value = device[field]
        return { text: value, run: function() {
          var peer = window.menuDevice(device)
          if (peer && peer[field] === value) d.copyText(value)
        } }
      })
    return [].concat(
      d.hasFiles ? [{ text: d.t("tailnet.open"), run: function() { d.openDevice(device) } }] : [],
      device.canSend ? [{ text: d.t("tailnet.send"), run: function() { d.sendTo(device) } }] : [],
      [{ text: d.t("tailnet.copy"), submenu: copy }])
  }
  function openDeviceMenu(anchor, device) {
    window.hovered = null
    window.closePreview()
    window.closeFolder()
    window.menuEntries = window.deviceEntries(device)
    window.menuWs = 0
    window.menuAnchor = anchor
    window.menuOwner = device
  }

  function submenuEntries(entries, index) {
    var entry = entries[index]
    return [{ text: "‹  " + entry.text, back: entries, backIndex: index }, { header: "" }].concat(entry.submenu)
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
    window.overflowOpen = false
    window.menuAnchor = null
    if (window.menuEntries.length) window.menuEntries = []
  }

  // ---- overflow -----------------------------------------------------------

  property bool overflowOpen: false
  readonly property alias overflowButton: more
  function toggleOverflow() {
    var opening = !window.overflowOpen
    window.closeMenu()
    window.closeFolder()
    window.closePreview()
    window.hovered = null
    window.overflowOpen = opening
  }

  // A folder or menu opened from » still belongs to the original delegate,
  // e.g. unplugging its drive must close it. Only the anchor is different.
  function popupAnchor(item) {
    return item && !item.visible && more.visible ? more : item
  }
  function overflowFolder(entry) {
    if (entry.kind === "folder") return folderRepeater.itemAt(entry.index)
    var slot = driveRepeater.itemAt(entry.index)
    return slot && !slot.leaving ? slot.folderIcon : null
  }
  // Resolve a row's label and its action from the same model value. Reading
  // Repeater.itemAt alone misses replacements that preserve the row count.
  function overflowValue(entry) {
    var d = window.dock
    if (entry.kind === "folder") return d.config.folders[entry.index]
    if (entry.kind === "drive") {
      var icon = window.overflowFolder(entry)
      return icon && icon.folder
    }
    if (entry.kind === "device") return d.tailnet.devices[entry.index]
    if (entry.kind === "app") {
      var section = window.sectionsById[entry.key]
      return entry.key === "shelf" ? d.shelf[entry.index] : section && section.items[entry.index]
    }
    return null
  }
  // Validate both keyboard selection and mouse presses by the occupant
  // of the slot, which can move independently of the overflow cut.
  function overflowKey(entry, item) {
    if (entry.index !== undefined && !item) return ""
    var key = [entry.kind, entry.key]
    if (entry.kind === "app") key.push(item.key)
    // Two shortcuts can share a path but have different names or options.
    else if (entry.kind === "folder") key.push(item.path, item.name, item.icon, item.sort, item.display, item.view)
    else if (entry.kind === "drive") key.push(window.folderKey(item))
    else if (entry.kind === "device") key.push(item.id, item.dns)
    return JSON.stringify(key)
  }
  function overflowAction(entry, context, value) {
    if (!window.overflowOpen) return
    var d = window.dock, key = entry.key
    var section = window.sectionsById[key]
    var item = window.overflowValue(entry)
    // A focus change rebuilds app objects between press and release. Keep
    // the original scope and key, but act on the freshly resolved object.
    var selected = window.overflowKey(entry, value)
    if (!selected || selected !== window.overflowKey(entry, item)) { window.closeMenu(); return }
    // Leave the grab in place. Setting the new anchor dismisses » once
    // the context menu is ready, without a frame with no keyboard owner.
    if (entry.kind === "workspace" || (!context && entry.kind !== "device")) window.closeMenu()
    if (entry.kind === "app") {
      if (context) window.openMenu(more, item, key === "shelf" ? -1 : Number(key))
      else if (key === "shelf") d.activateOnShelf(item)
      else d.activateInSection(item, Number(key))
    } else if (entry.kind === "workspace" && section) d.activateSpace(section)
    else if (entry.kind === "folder" || entry.kind === "drive") {
      var folder = window.overflowFolder(entry)
      if (!folder || window.overflowKey(entry, folder.folder) !== selected) { window.closeMenu(); return }
      if (context) window.openFolderMenu(folder)
      else window.toggleFolder(folder)
    } else if (entry.kind === "device") {
      window.openDeviceMenu(more, item)
    } else if (entry.kind === "trash") {
      if (context && trashLoader.item) trashLoader.item.openMenu()
      else if (!context) d.trash.open()
    } else if (entry.kind === "button") {
      if (context) window.openSettingsMenu(more)
      else d.openApps()
    }
  }

  // ---- folders ------------------------------------------------------------

  property Item openFolderItem: null
  onOpenFolderItemChanged: window.draggingOut = false
  // A file is being dragged out of the open folder.
  property bool draggingOut: false

  function toggleFolder(item) {
    var opening = window.openFolderItem !== item
    window.closeMenu()
    window.closePreview()
    window.hovered = null
    if (opening && item.startOpenScan) item.startOpenScan()
    window.openFolderItem = opening ? item : null
    if (opening && !item.startOpenScan) item.refresh()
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
    function current() { return d.config.folders[i] && d.config.folders[i].path === f.path }
    function pick(name, values) {
      return values.map(function(v) {
        return { text: d.t("folder." + name + "." + v), checked: f[name] === v,
                 run: function() { if (drive) d.setDriveOption(name, v); else if (current()) d.setFolderOption(i, name, v) } }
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
             : { text: d.t("folder.remove"), run: function() { if (current()) d.removeFolder(i) } }])
    window.menuAnchor = item
  }

  // ---- the dock -----------------------------------------------------------

  // Follow the card without extending its input region or rendering its
  // contents into a texture. Keep the shadow inside the bottom margin.
  Loader {
    id: dockShadow
    objectName: "dockShadow"
    anchors.fill: body
    active: body.visible && window.dock.config.shadow && body.color.a > 0
    sourceComponent: Item {
      id: halo
      readonly property real radius: body.radius
      readonly property int spread: Math.min(window.bottomGap, Math.max(1, Style.spacing.sm))
      // Only draw outside the card. A filled shadow beneath translucent
      // backgrounds would darken the entire strip, even at its centre.
      Repeater {
        model: halo.spread
        delegate: Rectangle {
          required property int index
          anchors.fill: parent
          anchors.margins: -(index + 1)
          color: "transparent"
          radius: halo.radius + index + 1
          border.width: 1
          // Rounding each stroke to device pixels makes neighbouring
          // strokes overlap on fractional scales.
          border.pixelAligned: false
          border.color: Qt.rgba(0, 0, 0, Math.min(0.14, body.color.a * 0.3)
                                * Math.pow(1 - index / halo.spread, 2))
        }
      }
    }
  }

  Rectangle {
    id: body
    readonly property real centredX: (window.width - width) / 2
    readonly property real anchoredX: window.anchorItem && window.anchorItem.parent && window.anchorItem.visible
      ? window.anchorAt - window.stripX(window.anchorItem) : centredX
    x: Math.max(0, Math.min(window.width - width, Math.round(anchoredX + (centredX - anchoredX) * window.centring)))
    y: window.shown ? window.height - window.dockExtent : window.height + 2
    width: strip.width + window.fit.gap * 2
    height: window.dockHeight
    radius: dock.radius
    color: window.dock.fill
    border.width: dock.config.border ? Math.max(1, Style.normalBorderWidth) : 0
    border.color: window.bare ? Util.alpha(dock.ink.text, 0.6) : Style.normalBorderColor
    // On low-contrast glass, a partly filled pixel mixed with the shadow
    // can trigger full blur, leaving a dark outline. Let the shadow smooth
    // that edge. Keep Qt's smoothing on distinct fills and borders.
    antialiasing: radius > 0 && (!dockShadow.active || !window.dock.blurWanted
      || border.width > 0 || color.a > 0.5
      || Model.contrast(window.dock.backdrop, window.dock.wallpaperTone) > 1.3)
    opacity: window.obscured ? 0 : 1
    visible: !window.obscured && (window.shown || y < window.height)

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
      anchors.topMargin: pinZone.visible ? -pinZone.height : 0
      function point(event) { return mapToItem(window.contentItem, event.x, event.y) }
      onEntered: function(drag) {
        window.clearFileDrop()
        var paths = Model.droppedPaths(drag.urls)
        if (window.obscured || !(drag.supportedActions & Qt.CopyAction) || !paths.length) {
          drag.accepted = false
          return
        }
        window.trackFileDrop(point(drag), paths)
        drag.accept(Qt.CopyAction)
      }
      onPositionChanged: function(drag) {
        if (!window.dropHover) { drag.accepted = false; return }
        window.trackFileDrop(point(drag), window.dropPaths)
        drag.accept(Qt.CopyAction)
      }
      onExited: window.clearFileDrop()
      onDropped: function(event) {
        // A release can arrive without a last move. Never select a new
        // recipient here, and keep the layout held until submission.
        const target = window.fileTargetAt(strip, point(event))
        const paths = Model.droppedPaths(event.urls)
        const original = window.dropPaths
        if (target && !window.obscured && target === window.dropOwner && window.dropSlot
            && target.key() === window.dropSlot.key && (event.supportedActions & Qt.CopyAction)
            && original && paths.length === original.length && paths.every((path, i) => path === original[i])
            && target.submit(paths)) event.accept(Qt.CopyAction)
        else event.accepted = false
        window.clearFileDrop()
      }
    }

    // Keep the drop target outside the row. Making room by shifting icons
    // could put a copy destination or Trash under a stationary pointer.
    Item {
      id: pinZone
      objectName: "pinFolder"
      visible: window.shown && !window.dock.reordering && !!window.pinPath && directoryCheck.accepted
      readonly property bool selected: window.dropOwner === pinZone
      readonly property real centre: strip.x + (folderDivider.visible
        ? folderDivider.x + window.fit.folders * (window.slotSize + strip.spacing) / 2
        : sectionsRow.x + sectionsRow.width)
      x: Math.max(0, Math.min(body.width - width, Math.round(centre - width / 2)))
      y: -height
      width: Math.min(body.width, pinLabel.implicitWidth + Style.spacing.lg * 3)
      height: Math.min(window.tipRoom, Math.max(window.iconSize, pinLabel.implicitHeight + Style.spacing.lg * 2) + window.gap)
      function key() { return "pin-folder" }
      function submit(paths) {
        return visible && paths.length === 1 && window.dock.addFolder(window.pinPath, true)
      }
      Rectangle {
        width: parent.width
        height: parent.height - window.gap
        radius: Model.corner(Style.cornerRadius, 8)
        color: pinZone.selected ? Commons.Color.accent : Commons.Color.popups.background
        border.color: Commons.Color.accent
        border.width: 1
        Text {
          id: pinLabel
          anchors.centerIn: parent
          width: Math.max(0, parent.width - Style.spacing.md)
          horizontalAlignment: Text.AlignHCenter
          textFormat: Text.PlainText
          text: window.dock.t("drop.pinFolder")
          elide: Text.ElideRight
          font.pixelSize: window.fit.font
          font.bold: true
          color: pinZone.selected ? Commons.Color.popups.background : Commons.Color.popups.text
        }
      }
    }

    // No animation of its own: it follows its sections' frame by frame, so
    // the edges, the centring and the icons move as one.
    Behavior on y { NumberAnimation { duration: window.dock.duration(200); easing.type: Easing.OutCubic } }

    WorkspaceDrag {
      id: workspaceDrag
      dockWindow: window
      row: sectionsRow
      sections: sectionRepeater
      x: strip.x + sectionsRow.x
      y: strip.y + sectionsRow.y
    }

    Row {
      id: strip
      enabled: !window.dock.reordering
      x: window.fit.gap
      y: Math.round((body.height - window.slotSize) / 2)
      spacing: window.fit.gap

      // The Omarchy menu, drawn as Omarchy's dock draws its apps button.
      Item {
        id: appsButton
        visible: window.fit.button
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
      // stack (running apps on top) that opens on hover or a launcher drag.
      Rectangle {
        id: shelfBox
        readonly property string dropKey: "shelf"
        readonly property var plan: window.fit.rows.shelf
        readonly property int count: Math.min(plan.count, shelfKeys.count)
        visible: count > 0 || window.emptyShelf
        readonly property int gapIndex: window.dropTarget === "shelf" && window.gridDragging && !collapsed
          && window.roomForGap(shelfBox) ? window.dropIndex : -1
        function insertIndex(at) { return collapsed ? -1 : window.slotIndex(shelfCells, count, at) }
        readonly property int stackWidth: Fit.stackWidth(window.iconSize, window.gap, count)
        readonly property int extraWidth: Math.max(0, Fit.rowWidth(window.fit, count) - Math.max(window.slotSize, stackWidth))
        readonly property bool collapsed: plan.folded && window.springKey !== dropKey
        readonly property var stackItems: {
          var front = [], idle = []
          for (var i = 0; i < count && i < window.dock.shelf.length && front.length < Fit.STACK_MAX; i++) {
            var item = window.dock.shelf[i]
            if (item.windows.length) front.push(item)
            else if (idle.length < Fit.STACK_MAX) idle.push(item)
          }
          return front.concat(idle).slice(0, Fit.STACK_MAX)
        }
        width: Math.max(shelfContent.width, window.slotSize)
        height: window.slotSize
        radius: Model.corner(Style.cornerRadius, 8)
        color: window.dropTarget === "shelf" ? Style.hoverFill : "transparent"
        border.width: window.dropTarget === "shelf" ? 1 : 0
        border.color: window.dock.ink.accent

        HoverHandler { id: shelfHover }
        Timer { running: shelfHover.hovered && window.canDwell; interval: 450; onTriggered: window.dwell(shelfBox) }

        Item {
          id: shelfContent
          height: parent.height
          // As in a section: only the folding animates here.
          property real progress: shelfBox.collapsed ? 0 : 1
          readonly property real unfold: window.animateFold ? progress : shelfBox.collapsed ? 0 : 1
          Behavior on progress {
            enabled: window.animateFold
            NumberAnimation { duration: window.dock.duration(220); easing.type: Easing.OutCubic }
          }
          readonly property real rowWidth: window.gridDragging && shelfRow.visible && shelfRow.implicitWidth > 0
            ? shelfRow.implicitWidth : Fit.rowWidth(window.fit, shelfBox.count)
          width: Math.round(shelfBox.stackWidth + (rowWidth - shelfBox.stackWidth) * unfold)

          Row {
            id: shelfRow
            // Leave the folded stack and its badge outside the row's clip.
            anchors.fill: parent
            clip: shelfContent.unfold < 1
            spacing: window.iconGap
            // Folded, the icons under the stack take no hover or clicks.
            enabled: shelfContent.unfold === 1
            opacity: shelfBox.collapsed ? 0 : 1
            visible: opacity > 0
            Behavior on opacity { enabled: !window.snapFit; NumberAnimation { duration: window.dock.duration(180) } }
            Repeater {
              id: shelfCells
              model: !shelfBox.collapsed || shelfRow.visible ? shelfKeys : 0
              delegate: Row {
                id: shelfCell
                required property string key
                required property int index
                visible: index < shelfBox.count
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
                  open: shelfCell.index === shelfBox.count - 1 && shelfBox.gapIndex === shelfBox.count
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

          Loader {
            id: shelfStackLoader
            x: Math.max(0, Math.round((window.slotSize - shelfBox.stackWidth) / 2))
            height: parent.height
            readonly property bool wanted: shelfBox.count > 0 && (shelfBox.collapsed || shelfContent.unfold < 1)
            function load() {
              setSource(Qt.resolvedUrl("IconStack.qml"), {
                dockWindow: window,
                height: Qt.binding(function() { return shelfStackLoader.height }),
                items: Qt.binding(function() { return shelfBox.stackItems }),
                agentState: Qt.binding(function() { return shelfBox.collapsed ? window.dock.itemsAgentState(window.dock.shelf) : "" }),
                urgent: Qt.binding(function() { return shelfBox.collapsed && window.dock.config.attention === "bounce" && window.dock.itemsUrgent(window.dock.shelf) }),
                enabled: Qt.binding(function() { return shelfBox.collapsed })
              })
            }
            onWantedChanged: if (wanted) load(); else setSource("")
            Component.onCompleted: if (wanted && !source.toString()) load()
            opacity: shelfBox.collapsed ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { enabled: !window.snapFit; NumberAnimation { duration: window.dock.duration(180) } }
            Connections {
              target: shelfStackLoader.item
              function onClicked() { window.openItem(shelfBox) }
            }
          }
        }
      }

      Divider { visible: appsButton.visible || shelfBox.visible }

      Row {
        id: sectionsRow
        z: workspaceDrag.source ? 1 : 0
        spacing: window.fit.sectionGap
        Repeater {
          id: sectionRepeater
          model: sectionKeys
          delegate: Section {
            dockWindow: window
          }
        }
      }

      Divider { id: folderDivider; visible: window.fit.folders > 0 }

      Repeater {
        id: folderRepeater
        model: window.dock.config.folders
        delegate: FolderIcon {
          dockWindow: window
          visible: index < window.fit.folders
        }
      }

      Divider { visible: tailnetLoader.visible }

      Loader {
        id: tailnetLoader
        readonly property bool wanted: window.dock.config.tailnet && window.dock.tailnet.devices.length > 0
        visible: window.fit.rows.tailnet.count > 0 && window.dock.tailnet.devices.length > 0
        function load() { setSource(Qt.resolvedUrl("TailnetGroup.qml"), { dockWindow: window }) }
        onWantedChanged: if (wanted) load(); else setSource("")
        Component.onCompleted: if (wanted && !source.toString()) load()
      }

      // Plugged-in drives, then Trash at the far end.
      Divider { visible: window.fit.drives > 0 }

      Repeater {
        id: driveRepeater
        model: driveKeys
        delegate: DriveSlot {}
      }

      Divider { visible: trashLoader.visible }
      Loader {
        id: trashLoader
        readonly property bool wanted: window.dock.config.trash
        visible: window.fit.trash
        function load() { setSource(Qt.resolvedUrl("TrashIcon.qml"), { dockWindow: window }) }
        onWantedChanged: if (wanted) load(); else setSource("")
        Component.onCompleted: if (wanted && !source.toString()) load()
        onLoaded: item.visible = Qt.binding(function() { return window.fit.trash })
      }

      Item {
        id: more
        visible: window.fit.overflow
        width: window.fit.moreWidth
        height: window.slotSize
        Accessible.role: Accessible.Button
        Accessible.name: window.dock.t("overflow.more")
        Accessible.onPressAction: window.toggleOverflow()
        Text {
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: "»"
          font.pixelSize: Math.max(1, Math.min(more.width, Math.round(window.iconSize * 0.9)))
          color: moreMouse.containsMouse || window.overflowOpen ? window.dock.ink.accent : window.dock.ink.text
        }
        MouseArea {
          id: moreMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onContainsMouseChanged: window.hoverIcon(containsMouse ? more : null, more.Accessible.name)
          onClicked: window.toggleOverflow()
        }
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
    readonly property alias folderIcon: icon
    // 0 gone, 1 in place: the first half opens the room, the second moves the icon.
    property real shown: 0
    Behavior on shown { NumberAnimation { duration: window.dock.duration(520); easing.type: Easing.InOutSine } }
    Component.onCompleted: shown = Qt.binding(function() { return slot.leaving ? 0 : 1 })
    // With animations off, shown reaches zero inside ListModel.setProperty.
    // Removing that row while Qt still notifies its delegates can crash Qt.
    function forgetLater(device) {
      Qt.callLater(function() { window.forgetDrive(device) })
    }
    onShownChanged: if (leaving && shown === 0) forgetLater(key)
    onLeavingChanged: if (leaving) {
      if (shown === 0) forgetLater(key)
      if (window.openFolderItem === icon) window.closeFolder()
      if (window.menuAnchor === icon) window.closeMenu()
    }

    function ease(t) { return 1 - Math.pow(1 - Math.max(0, Math.min(1, t)), 3) }
    readonly property real room: ease(shown * 2)
    readonly property real rise: ease(shown * 2 - 1)

    width: Math.round(window.slotSize * room)
    height: window.slotSize
    visible: index < window.fit.drives && width > 0
    // It sinks into the dock as into a slot, not out under its edge.
    clip: shown < 1

    FolderIcon {
      id: icon
      dockWindow: window
      modelData: window.driveByKey[slot.key] || ({ path: "", disk: slot.key })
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

  Rectangle {
    id: nameTip
    readonly property point at: window.hovered ? window.hovered.mapToItem(window.contentItem, window.hovered.width / 2, 0) : Qt.point(0, 0)
    visible: !window.obscured && !!window.hovered && !window.menuOpen && !window.dragging && !window.previewOpen && !window.folderOpen && !window.dropHover
    x: Math.max(0, Math.min(window.width - width, Math.round(at.x - width / 2)))
    y: body.y - height - window.gap
    width: Math.min(window.width, tipText.implicitWidth + Style.spacing.lg * 2)
    height: tipText.implicitHeight + Style.spacing.sm * 2
    radius: Model.corner(Style.cornerRadius, 6)
    color: Commons.Color.tooltip.background
    border.width: Style.normalBorderWidth
    border.color: Commons.Color.tooltip.border
    Text {
      id: tipText
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: window.hoveredName
      width: Math.max(0, parent.width - Style.spacing.lg * 2)
      elide: Text.ElideRight
      color: Commons.Color.tooltip.text
      font.pixelSize: Math.max(window.fit.font, Math.round(window.requestedSize * 0.34))
    }
  }

  // Lazy overlay window for popups, previews, menus, drag ghosts and poofs.
  Loader {
    id: overlayLoader
    readonly property bool wanted: window.overlayLoaded && !window.obscured
    function load() { setSource(Qt.resolvedUrl("DockOverlay.qml"), { dockWindow: window }) }
    onWantedChanged: {
      if (wanted) load()
      else { setSource(""); Qt.callLater(gc) }
    }
    Component.onCompleted: if (wanted && !source.toString()) load()
  }
}
