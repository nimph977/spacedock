import QtQuick
import QtTest
import Quickshell.Hyprland
import qs.Commons as Commons
import "Model.js" as Model
import "DockFit.js" as Fit

Item {
  width: 1200
  height: 600

  // An internal Qt drag, confined to this offscreen scene.
  Item {
    id: file
    property var urls: ["file:///fixture.txt"]
    Drag.source: file
    Drag.supportedActions: Qt.CopyAction
  }

  QtObject {
    id: fake
    // The geometry below was measured on this appearance, not the shipped one.
    readonly property var look: ({ density: "relaxed", opacity: 100, blur: false, shadow: false, border: true, menuButton: "menu", autohide: "off" })
    function normalize(raw) { return Model.normalizeConfig(Object.assign({}, look, raw)) }
    readonly property var defaults: ({ collapse: false, shelfCollapse: false, tailnetFold: "open",
      folders: [{path:"/one"}, {path:"/two"}, {path:"/three"}], trash: true, trashCount: true })
    property var config: fake.normalize(defaults)
    readonly property var initialPins: ({ shelf:["x","y","z"], "1":["a","b","c","d","e"], "2":["j","k","l"], "12":["m","n"] })
    property var pins: initialPins
    property int activeWs: 1
    property var windows: [{ key: "w", ws: 1 }]
    property var sections: Model.buildSections(pins, windows, activeWs, 5)
    // One screen, whose sections the fixtures set directly.
    property var monitorBlocks: ({})
    function sectionsFor(block, monitorName, monitorWs) { return sections }
    property var shelf: Model.shelfItems(pins, [], 1)
    readonly property var peers: ["A","B","C","D"].map(function(name) {
      return {id: "peer-" + name, name: name, dns: name + ".test", canSend: true}
    })
    property var tailnet: ({devices: peers})
    readonly property var drives: [{ display:"folder", sort:"added", dev:"a", name:"A", path:"/a", disk:"A" }, { display:"folder", sort:"added", dev:"b", name:"B", path:"/b", disk:"B" }]
    property var driveFolders: drives
    property QtObject trash: QtObject {
      property int count: 10
      property string icon
      property bool busy: false
      property var ticket: ({ digest: "fixture" })
      function prepare() {}
      function empty() { fake.lastAction = "deleted" }
      function move(paths) { fake.lastAction = "Trash:" + paths.join(","); return true }
    }
    property var ink: ({ text:"white", accent:"blue", warning:"yellow" })
    property var workspaceInk: ({ text:"black", accent:"red", warning:"yellow" })
    property color workspaceFill: "#ccaaaaaa"
    property var iconPalette: ({ background:"black", accent:"blue" })
    property color fill: "black"
    property color wallpaperTone: "#ded3c0"
    readonly property var backdrop: Model.over(fill, wallpaperTone)
    readonly property bool blurWanted: config.blur && Model.hasBackground(config)
    property int radius: 8
    property bool animates: false
    property bool reordering: false
    property bool fsWatchOk: true
    property var layouts: ({})
    property string lastAction
    property var lastItem
    signal reorderStarted()
    signal reorderFinished(var path)
    signal folderDirty(string dir)
    function duration(ms) { return animates ? Math.round(ms * 0.4) : 0 }
    function sendTo(peer, paths) { lastAction += peer.dns + paths.join(",") }
    function copyText(value) { lastAction = value }
    function probeDrop(key, paths, ws) {
      return { accepted: true, destroy: function() {}, submit: function() { lastAction = ws + "/" + key; return true } }
    }
    function drop(key, ws, target) { lastAction = key + " from " + ws + " to " + target }
    function pin(key, target, index) { lastAction = target + "/" + key + "/" + index }
    function copyInto(folder, paths) { lastAction = folder.dev + " " + folder.path + " " + folder.sequence }
    function openFolder(folder) { lastAction = folder.path }
    function addFolder(path, fromDrop) { lastAction = (fromDrop ? "pin:" : "typed:") + path; return true }
    function removeFolder(index) { lastAction = "removed" + config.folders[index].path }
    function itemsAgentState() { return "" }
    function itemsUrgent() { return false }
    property var urgent: ({})
    function agentSummary() { return Model.EMPTY_AGENT }
    function iconFor() { return "" }
    function glyphSource() { return "" }
    function deviceIconSource() { return "" }
    function folderIconSource() { return "" }
    function kindIconSource() { return "" }
    function fileIconSource() { return "" }
    function thumbSource() { return "" }
    property int artRadius: 0
    function expandPath(p) { return p }
    function nameFor(key) { return key }
    function t(key, ws, title) { return key === "menu.shelfWindow" ? "[" + ws + "] " + title : key }
    function focusWindow(win) { lastAction = win ? win.ws + "/" + win.address : "missing" }
    function activateInSection(item, ws) { lastItem = item; lastAction = ws + "/" + item.key }
    function activateOnShelf(item) { lastItem = item; lastAction = "shelf/" + item.key }
    function pinnedAt() { return "" }
  }

  DockWindow { id: w; dock: fake; width: 1800 }

  TestCase {
    name: "DockGeometry"
    when: windowShown
    readonly property Item body: w.workspaceDrag.parent
    SignalSpy { id: menuChanges; target: w; signalName: "menuOpenChanged" }

    function waitUntil(fn, timeout = 5000) {
      var deadline = Date.now() + timeout
      while (!fn() && Date.now() < deadline) wait(5)
      verify(fn())
    }
    function init() {
      w.width = 1800
      w.anchorItem = null
      w.centring = 1
      w.openItems = []
      w.hotKey = ""
      fake.config = fake.normalize(fake.defaults)
      fake.pins = fake.initialPins
      fake.activeWs = 1
      fake.windows = [{ key: "w", ws: 1 }]
      fake.shelf = Model.shelfItems(fake.pins, [], 1)
      fake.driveFolders = fake.drives
      fake.tailnet = { devices: fake.peers }
      fake.lastAction = ""
      fake.lastItem = null
      checkGeometry()
      // Replacing peers can leave a newly created Row waiting for polish
      // even when the dock's overall width did not change.
      var group = child(w, item => item instanceof TailnetGroup)
      waitUntil(function() { return device(group, 1).x === w.slotSize + w.iconGap })
    }
    function cleanup() {
      w.cancelDrag()
      file.Drag.cancel()
      file.urls = ["file:///fixture.txt"]
      Hyprland.monitors = {values: []}
      w.closeMenu()
      w.closeFolder()
      w.gridEnd()
      fake.animates = false
    }

    function test_blurTracksCard() {
      function configure(overrides) {
        fake.config = fake.normalize(Object.assign({}, fake.defaults,
          { background: "theme", opacity: 36, blur: true }, overrides))
      }
      function checkCard() {
        checkGeometry()
        verify(!!w.blurRegion)
        compare(w.blurRegion.x, body.x)
        compare(w.blurRegion.y, body.y)
        compare(w.blurRegion.width, body.width)
        compare(w.blurRegion.height, body.height)
        // Only the rendered alpha should cut the corners of a filled dock.
        compare(w.blurRegion.radius, 0)
      }
      configure({})
      checkCard()
      w.width = 480
      checkCard()
      configure({blur:false})
      compare(w.blurRegion, null)
      configure({background:"none"})
      compare(w.blurRegion.card, w.activeHighlight)
      compare(w.blurRegion.radius, w.activeHighlight.radius)
      configure({background:"accent", density:"compact"})
      checkCard()
      configure({background:"accent", density:"dense"})
      checkCard()
      configure({opacity:0})
      compare(w.blurRegion.card, w.activeHighlight)
      configure({autohide:"always"})
      compare(w.blurRegion, null)
      configure({})
      checkCard()
    }

    function test_shadowTracksCard() {
      var shadow = findChild(w, "dockShadow")
      verify(!shadow.active)
      const glass = {shadow:true, blur:true, opacity:36, border:false}
      fake.config = fake.normalize(glass)
      fake.fill = Qt.rgba(0.98, 0.99, 1, fake.config.opacity / 100)
      waitUntil(function() { return !!shadow.item })
      const cutoff = Model.blurIgnoreAlpha(body.color.a)
      verify(body.color.a > cutoff)
      for (const density of ["relaxed", "compact", "dense"]) {
        fake.config = fake.normalize(Object.assign({}, glass, {density}))
        checkGeometry()
        compare(w.dockTopFromBottom, body.height + 5)
        compare(w.exclusiveZone, w.dockTopFromBottom)
        compare(shadow.width, body.width)
        compare(shadow.item.radius, body.radius)
        verify(body.radius > 0 && !body.antialiasing)
        compare(w.blurRegion.radius, 0)
        const rings = shadow.item.children.filter(item => item instanceof Rectangle)
        compare(rings.length, 4)
        for (const ring of rings) {
          verify(!ring.border.pixelAligned)
          verify(ring.border.color.a < cutoff)
        }
      }
      fake.config = fake.normalize(Object.assign({}, glass, {border:true}))
      verify(body.antialiasing)
      fake.config = fake.normalize(Object.assign({}, glass, {blur:false}))
      verify(body.antialiasing)
      fake.config = fake.normalize(glass)
      fake.fill = Qt.rgba(0, 0, 0, 0.36)
      verify(body.antialiasing)
      fake.fill = "transparent"
      compare(shadow.item, null)
      fake.fill = "black"
      verify(shadow.active)
      fake.config = fake.normalize({shadow: "false"})
      verify(!shadow.active)
    }

    function child(parent, match) {
      for (var item of parent.children) {
        if (match(item)) return item
        var found = child(item, match)
        if (found) return found
      }
      return null
    }

    function centre(item) { return item.mapToItem(file.parent, item.width / 2, item.height / 2) }

    function dragTo(item) {
      verify(!!item && item.visible)
      var point = centre(item)
      file.x = point.x
      file.y = point.y
      if (!file.Drag.active) file.Drag.active = true
      wait(10)
      if (!w.dropHover) waitUntil(function() { return w.dropHover }, 200)
      verify(w.dropHover)
    }

    function device(group, n) {
      return child(group, item => item.modelData && item.modelData.id === fake.peers[n].id)
    }

    // A one-pixel movement asks Qt to pick the target again. The new
    // occupant shouldn't inherit the drop while we're in the old slot.
    function nudgeOver(replacement) {
      file.x += 1
      wait(10)
      verify(replacement.visible && replacement.contains(replacement.mapFromItem(file, 0, 0)))
    }

    function test_recipient_data() {
      return [{tag:"800", width:800}, {tag:"1800", width:1800}, {tag:"re-enter", width:1800, retry:true}]
    }
    function test_recipient(data) {
      fake.windows = [{key:"v", ws:1}, {key:"w", ws:1}]
      w.width = data.width
      checkGeometry()
      var group = child(w, i => i instanceof TailnetGroup)
      if (group.collapsed) {
        w.openItem(group)
        checkGeometry()
        wait(30)
      }
      var peer = device(group, 1)
      dragTo(peer)
      verify(peer.dropOk)
      fake.windows = []
      wait(50)
      var next = device(group, 2)
      nudgeOver(next)
      verify(!next.dropOk)
      if (data.retry) {
        dragTo(peer)
        dragTo(next)
        compare(file.Drag.drop(), Qt.CopyAction)
        compare(fake.lastAction, "C.test/fixture.txt")
      } else {
        compare(file.Drag.drop(), Qt.IgnoreAction)
        compare(fake.lastAction, "")
      }
    }

    function test_selectionChangedBeforeDrop() {
      const group = child(w, i => i instanceof TailnetGroup)
      dragTo(device(group, 1))
      file.urls = ["file:///other.txt"]
      compare(file.Drag.drop(), Qt.IgnoreAction)
      compare(fake.lastAction, "")
    }

    function test_partialOverlap_data() { return [{tag:"direct"}, {tag:"nudge", nudge:true}] }
    function test_partialOverlap(data) {
      var group = child(w, i => i instanceof TailnetGroup)
      var peer = device(group, 1)
      var right = peer.mapToItem(file.parent, peer.width, 0).x
      dragTo(peer)
      // C moves over the pointer, but still extends beyond B's old edge.
      w.width -= 2 * (w.iconGap + Math.round(peer.width * 0.75))
      wait(40)
      var next = device(group, 2)
      verify(next.contains(next.mapFromItem(file, 0, 0)))
      if (data.nudge) nudgeOver(next)
      file.x = right + 1
      wait(40)
      verify(next.contains(next.mapFromItem(file, 0, 0)))
      compare(file.Drag.drop(), Qt.IgnoreAction)
      compare(fake.lastAction, "")
    }

    function test_diskGone_data() { return [{tag:"off"}, {tag:"on", motion:true}] }
    function test_diskGone(data) {
      fake.animates = !!data.motion
      var drive = child(w, i => i instanceof FolderIcon && i.drive && i.folder.dev === "b")
      dragTo(drive)
      verify(drive.dropOver)
      fake.driveFolders = []
      wait(data.motion ? 280 : 40)
      var trash = child(w, i => i instanceof TrashIcon)
      nudgeOver(trash)
      verify(!trash.highlighted)
      compare(file.Drag.drop(), Qt.IgnoreAction)
      compare(fake.lastAction, "")
      dragTo(trash)
      verify(trash.highlighted)
      compare(file.Drag.drop(), Qt.CopyAction)
      compare(fake.lastAction, "Trash:/fixture.txt")
    }

    function test_appReplaced() {
      fake.pins = {"2":["k","l"]}
      fake.windows = [{key:"a", ws:1}, {key:"b", ws:1}]
      w.width = 300
      checkGeometry()
      var app = child(w, i => i instanceof AppIcon && i.key === "a")
      dragTo(app)
      verify(app.dropOk)
      fake.windows = [{key:"c", ws:1}, {key:"b", ws:1}]
      wait(60)
      var replacement = child(w, i => i instanceof AppIcon && i.key === "c")
      nudgeOver(replacement)
      verify(!replacement.dropOk)
      compare(file.Drag.drop(), Qt.IgnoreAction)
      compare(fake.lastAction, "")
    }

    function test_pinFolder_data() {
      return [{tag:"first", empty:true}, {tag:"next"}, {tag:"compact", density:"compact"}, {tag:"dense", density:"dense"},
              {tag:"ordinary file", file:true}, {tag:"changed", changed:true}, {tag:"cancel", cancel:true}]
    }
    function test_pinFolder(data) {
      fake.config = fake.normalize(Object.assign({}, fake.defaults, {
        folders: data.empty ? [] : fake.defaults.folders, density: data.density
      }))
      checkGeometry()
      var check = findChild(w, "folderDropCheck")
      var zone = findChild(w, "pinFolder")
      verify(!zone.visible)
      var app = child(w, i => i instanceof AppIcon && i.key === "a")
      var folder = child(w, i => i instanceof FolderIcon && i.path === "/two")
      var initialWidth = body.width
      file.urls = ["file:///New%20folder%20/"]
      dragTo(data.empty ? app : folder)
      compare(check.command.slice(-2), ["-d", "/New folder "])
      check.exited(data.file ? 1 : 0, 0)
      check.running = false
      compare(zone.visible, !data.file)
      compare(body.width, initialWidth)
      if (data.file) {
        compare(file.Drag.drop(), Qt.CopyAction)
        verify(fake.lastAction.includes("/two"))
        return
      }
      dragTo(zone)
      verify(zone.selected && !app.dropOver && (!folder || !folder.dropOver))
      if (data.changed) file.urls = ["file:///something-else"]
      if (data.cancel) file.Drag.cancel()
      else compare(file.Drag.drop(), data.changed ? Qt.IgnoreAction : Qt.CopyAction)
      compare(fake.lastAction, data.changed || data.cancel ? "" : "pin:/New folder ")
      verify(!w.dropHover && !zone.visible)
    }

    function test_switchFileTarget() {
      var app = child(w, i => i instanceof AppIcon && i.key === "a")
      var folder = child(w, i => i instanceof FolderIcon && i.path === "/two")
      dragTo(app)
      verify(app.dropOk)
      dragTo(folder)
      verify(!app.dropCheck && folder.dropOver)
      compare(file.Drag.drop(), Qt.CopyAction)
      verify(fake.lastAction.includes("/two"))
    }

    function test_staleSlot_data() {
      return [{tag:"peer"}, {tag:"folder", folder:true}, {tag:"same file", immediate:true}]
    }
    function test_staleSlot(data) {
      var group = child(w, i => i instanceof TailnetGroup)
      dragTo(data.folder ? child(w, i => i instanceof FolderIcon && i.path === "/two") : device(group, 1))
      if (data.folder)
        fake.config = fake.normalize(Object.assign({}, fake.defaults, {folders:[{path:"/one"}, {path:"/other"}, {path:"/three"}]}))
      else fake.tailnet = {devices: [fake.peers[0], fake.peers[2], fake.peers[1], fake.peers[3]]}
      wait(80)
      file.Drag.cancel()
      verify(!w.dropHover && !w.dropSlot)
      if (!data.immediate) {
        waitUntil(function() { return w.heldHeight === 0 }, 500)
        file.urls = ["file:///different.txt"]
      }
      var next = data.folder ? child(w, i => i instanceof FolderIcon && i.path === "/other") : device(group, 2)
      verify(next.contains(next.mapFromItem(file, 0, 0)))
      dragTo(next)
      compare(file.Drag.drop(), Qt.CopyAction)
      if (data.folder) verify(fake.lastAction.includes("/other"))
      else compare(fake.lastAction, data.immediate ? "C.test/fixture.txt" : "C.test/different.txt")
    }

    function test_taildrop_data() {
      return [
        {tag: "800-still-0", index: 0, motion: false, width: 800},
        {tag: "800-motion-2", index: 2, motion: true, width: 800},
        {tag: "1800-still-3", index: 3, motion: false, width: 1800},
        {tag: "1800-motion-1", index: 1, motion: true, width: 1800}
      ]
    }

    function test_taildrop(data) {
      w.width = data.width
      fake.config = fake.normalize(Object.assign({}, fake.defaults, {tailnetFold: "folded"}))
      checkGeometry()
      fake.animates = data.motion
      var group = child(w, item => item instanceof TailnetGroup)
      verify(group.collapsed)
      dragTo(group)
      verify(!group.collapsed)
      checkGeometry()
      var peer = device(group, data.index)
      dragTo(device(group, (data.index + 1) % 4))
      dragTo(peer)
      // Small moves while Qt crosses neighbouring icons used to fold
      // and reopen the group, leaving the first icon as the recipient.
      for (var i = 0; i < 4; i++) {
        file.x += 1
        wait(10)
        verify(!group.collapsed)
      }
      verify(peer.dropOver && !group.collapsed)
      verify(peer.contains(peer.mapFromItem(file, 0, 0)))
      compare(file.Drag.drop(), Qt.CopyAction)
      compare(fake.lastAction, fake.peers[data.index].dns + "/fixture.txt")
      verify(!w.dropHover)
    }

    function test_taildropAuto_data() {
      return [{tag:"still"}, {tag:"immediate", immediate:true}, {tag:"move", move:true},
              {tag:"replaced", move:true, replace:true}, {tag:"intentional", next:true}]
    }

    function test_taildropAuto(data) {
      fake.config = fake.normalize(Object.assign({}, fake.defaults, { tailnetFold:"auto" }))
      checkGeometry()
      var group = child(w, item => item instanceof TailnetGroup)
      verify(group.collapsed)
      fake.animates = true
      fake.tailnet = {devices: fake.peers.slice(0, 3)}
      waitUntil(function() { return group.unfold > 0.65 && group.unfold < 1 })
      var peer = device(group, 1)
      dragTo(peer)
      verify(peer.dropOk)
      if (!data.immediate) waitUntil(function() { return group.unfold === 1 }, 500)
      verify(peer.contains(peer.mapFromItem(file, 0, 0)))
      if (data.replace) {
        fake.tailnet = {devices: [fake.peers[0], fake.peers[3], fake.peers[2]]}
        wait(30)
      }
      if (data.move) { file.x += 1; wait(40) }
      if (data.next) dragTo(device(group, 2))
      var action = file.Drag.drop()
      compare(fake.lastAction, data.replace ? "" : data.next ? "C.test/fixture.txt" : "B.test/fixture.txt")
      compare(action, data.replace ? Qt.IgnoreAction : Qt.CopyAction)
      verify(!w.dropHover)
    }

    function test_staleRecipient() {
      var group = child(w, item => item instanceof TailnetGroup)
      var peer = device(group, 1)
      dragTo(peer)
      verify(peer.dropOver)
      // The window moves its centred contents one slot to the left.
      w.width -= 2 * (w.slotSize + w.iconGap)
      wait(30)
      verify(device(group, 2).contains(device(group, 2).mapFromItem(file, 0, 0)))
      file.Drag.drop()
      compare(fake.lastAction, "")
      checkGeometry()
      dragTo(device(group, 1))
      fake.tailnet = {devices: fake.peers.slice().reverse()}
      wait(30)
      file.Drag.drop()
      compare(fake.lastAction, "")
      verify(!w.dropHover)
      fake.tailnet = {devices: fake.peers.map(p => Object.assign({}, p, {dns:"same.test"}))}
      wait(30)
      dragTo(device(group, 1))
      file.Drag.drop()
      compare(fake.lastAction, "")
    }

    function test_unfoldApps_data() { return [{tag: "shelf", key: "x", ws: -1}, {tag: "workspace", key: "l", ws: 2}] }
    function test_unfoldApps(data) {
      w.width = 800
      fake.config = fake.normalize(Object.assign({}, fake.defaults, {collapse: true, shelfCollapse: true}))
      checkGeometry()
      var group = child(w, item => item.dropKey === (data.ws < 0 ? "shelf" : String(data.ws)))
      verify(group.collapsed)
      dragTo(group)
      verify(!group.collapsed)
      checkGeometry()
      var app = child(group, item => item instanceof AppIcon && item.key === data.key)
      dragTo(app)
      verify(app.dropOver)
      compare(file.Drag.drop(), Qt.CopyAction)
      compare(fake.lastAction, data.ws + "/" + data.key)
    }

    function test_removedTarget_data() {
      return [{ tag: "app", match: i => i instanceof AppIcon && i.key === "w", remove: () => fake.windows = [] },
              { tag: "folder", match: i => i instanceof FolderIcon && !i.drive, remove: () => fake.config = fake.normalize({folders: [], autohide: "always"}) },
              { tag: "drive", match: i => i instanceof FolderIcon && i.drive, remove: () => fake.driveFolders = [] },
              { tag: "peer", match: i => i.modelData && i.modelData.id === "peer-A", remove: () => fake.tailnet = {devices: []} }]
    }
    function test_removedTarget(data) {
      fake.config = fake.normalize(Object.assign({}, fake.defaults, {autohide: "always"}))
      w.revealed = true
      checkGeometry()
      wait(30)
      var target = child(w, data.match)
      dragTo(target)
      verify(target.dropOver)
      data.remove()
      wait(30)
      file.Drag.cancel()
      w.width = 380
      waitUntil(function() { return !w.dropHover && !w.fitFrozen && !w.busy })
      checkGeometry()
      waitUntil(function() { return !w.shown && !w.revealed }, 1000)
    }

    // Sliding along the bottom edge under a revealed dock must not let it
    // hide and come straight back.
    function test_edgeHoldsRevealedDock() {
      fake.config = fake.normalize(Object.assign({}, fake.defaults, {autohide: "always"}))
      mouseMove(w.contentItem, 5, 5)
      waitUntil(function() { return !w.shown })
      mouseMove(w.contentItem, 20, w.height - 1)
      waitUntil(function() { return w.revealed && w.shown })
      for (var x = 40; x <= 400; x += 40) {
        mouseMove(w.contentItem, x, w.height - 1)
        wait(40)
        verify(w.shown && w.revealed)
      }
      wait(200)
      verify(w.shown)
      mouseMove(w.contentItem, Math.round(w.width / 2), w.height - w.bottomGap + 1)
      wait(200)
      verify(w.shown)
      mouseMove(w.contentItem, 5, 5)
      waitUntil(function() { return !w.shown && !w.revealed }, 1000)
    }

    function test_scratchpad() {
      var folder = child(w, i => i instanceof FolderIcon && !i.drive)
      w.toggleFolder(folder)
      w.draggingOut = true
      dragTo(folder)
      verify(folder.dropOver)
      Hyprland.monitors = {values: [{name:"test", lastIpcObject: {specialWorkspace: {name: "special:scratchpad"}}}]}
      verify(w.obscured && !w.shown && !w.folderOpen && !w.draggingOut && !w.dropHover && !w.fitFrozen)
      verify(!folder.dropOver)
      w.width = 380
      Hyprland.monitors = {values: []}
      checkGeometry()
    }

    function test_peerReplaced() {
      var group = child(w, item => item instanceof TailnetGroup)
      var peer = device(group, 1)
      dragTo(peer)
      verify(peer.dropOver)
      fake.tailnet = {devices: fake.peers.slice(1).concat([{ id:"peer-E", name:"E", dns:"E.test", canSend:true }])}
      wait(60)
      file.x += 1
      wait(40)
      file.Drag.drop()
      compare(fake.lastAction, "")
    }

    function test_driveViewsCloseOnReplacement_data() {
      return [{tag: "popup", menu: false}, {tag: "menu", menu: true}]
    }

    function test_driveViewsCloseOnReplacement(data) {
      function replace(sequence) {
        fake.driveFolders = [Object.assign({}, fake.drives[0], {sequence: sequence}), fake.drives[1]]
      }
      replace("71")
      wait(60)
      var drive = child(w, i => i instanceof FolderIcon && i.drive && i.folder.sequence === "71")
      verify(!!drive)
      if (data.menu) w.openFolderMenu(drive)
      else w.toggleFolder(drive)
      waitUntil(function() { return w.overlayLoaded && (data.menu ? w.menuOpen : w.folderOpen) })
      if (!data.menu) w.draggingOut = true
      replace("72")
      waitUntil(function() { return !w.menuOpen && !w.folderOpen && !w.draggingOut && !w.fitFrozen })
    }

    function test_driveReplaced_data() {
      return [{tag: "same mount", path: "/a", move: false},
              {tag: "different mount", path: "/different", move: true}]
    }

    function test_driveReplaced(data) {
      fake.driveFolders = [Object.assign({}, fake.drives[0], {sequence: "71"}), fake.drives[1]]
      wait(60)
      var drive = child(w, i => i instanceof FolderIcon && i.drive && i.folder.dev === "a")
      dragTo(drive)
      verify(drive.dropOver)
      fake.driveFolders = [Object.assign({}, fake.drives[0], {sequence: "72", path: data.path}), fake.drives[1]]
      wait(40)
      if (data.move) { file.x += 1; wait(40) }
      file.Drag.drop()
      compare(fake.lastAction, "")
    }

    function test_dockRelease() {
      fake.windows = [{ key:"v", ws:1 }, {key:"w", ws:1}]
      fake.pins = {"2": ["j","k","l"]}
      w.width = w.fit.width
      checkGeometry()
      var j = child(w, i => i instanceof AppIcon && i.key === "j")
      var pos = centre(child(w, i => i instanceof AppIcon && i.key === "w"))
      w.startDrag("j", 2, centre(j))
      w.moveDrag(pos)
      compare(w.dropTarget, "1")
      fake.windows = []
      wait(75)
      compare(w.targetItem(pos).dropKey, "2")
      w.endDrag(pos)
      compare(fake.lastAction, "")
    }

    function test_trashRelease_data() {
      return [{tag:"app"}, {tag:"folder", folder:true}, {tag:"release elsewhere", release:true}]
    }

    function test_trashRelease(data) {
      var trash = child(w, i => i instanceof TrashIcon)
      var pos = centre(trash)
      var source = data.folder ? child(w, i => i instanceof FolderIcon && !i.drive)
                               : child(w, i => i instanceof AppIcon && i.key === "a")
      if (data.folder) w.startDrag("", -1, centre(source), source.index)
      else w.startDrag("a", 1, centre(source))
      w.moveDrag(pos)
      compare(w.dropTarget, "")
      if (data.release) pos = centre(source)
      else {
        w.width -= 2 * w.slotSize
        wait(30)
      }
      verify(!w.inside(trash, pos))
      w.endDrag(pos)
      compare(fake.lastAction, "")
      verify(!w.iconDragging)
    }

    function test_gapCancel_data() {
      return [{tag:"workspace", key:"1", last:"w"}, {tag:"shelf", key:"shelf", last:"z"}]
    }
    function test_gapCancel(data) {
      var group = child(w, i => i.dropKey === data.key)
      var first = child(group, i => i instanceof AppIcon)
      var last = child(group, i => i instanceof AppIcon && i.key === data.last)
      var right = last.mapToItem(group, last.width, 0).x
      fake.animates = true
      w.gridMove(first.mapToItem(w, 2, 2))
      compare(group.gapIndex, 0)
      waitUntil(function() { return last.mapToItem(group, last.width, 0).x > right + 10 })
      // The gap has already started closing when the launcher cancels.
      w.gridMove(Qt.point(0, 0))
      wait(20)
      w.gridEnd()
      wait(30)
      compare(last.mapToItem(group, last.width, 0).x, right)
      checkGeometry()
      // Starting another drag must not revive the interrupted animation.
      w.gridMove(Qt.point(0, 0))
      wait(30)
      compare(last.mapToItem(group, last.width, 0).x, right)
      w.gridEnd()
    }

    function test_foldedArtwork() {
      fake.config = fake.normalize(Object.assign({}, fake.defaults, {collapse:true, shelfCollapse:true}))
      fake.pins = {"2":["a","b","c","d","e"], shelf:["u","v","x","y","z"]}
      fake.shelf = Model.shelfItems(fake.pins, [], 1)
      checkGeometry()
      for (var key of ["shelf","2"]) {
        var group = child(w, item => item.dropKey === key)
        var stack = child(group, item => item instanceof IconStack)
        var icons = stack.children.filter(i => i instanceof SmoothIcon)
        compare(icons.length, 3)
        compare(icons.map(i => i.ownerKey), fake.pins[key].slice(0, 3))
        compare(stack.width, group.stackWidth)
        for (var icon of icons) {
          compare(icon.opacity, 1)
          verify(icon.width >= 0.8 * w.iconSize)
          verify(icon.x >= 0 && icon.x + icon.width <= stack.width)
          verify(icon.y >= 0 && icon.y + icon.height <= stack.height)
        }
      }
    }

    function test_frozenStack_data() {
      return [{tag:"workspace", key:"2"}, {tag:"shelf", key:"shelf"}]
    }
    function test_frozenStack(data) {
      fake.config = fake.normalize(Object.assign({}, fake.defaults, { collapse:true, shelfCollapse:true }))
      fake.pins = {"1":["a"], "2":["j","k"], shelf:["x","y"]}
      fake.shelf = Model.shelfItems(fake.pins, [], 1)
      w.width = w.fit.width
      checkGeometry()
      var group = child(w, item => item.dropKey === data.key)
      var stack = child(group, item => item instanceof IconStack)
      var trash = child(w, item => item instanceof TrashIcon)
      verify(group.collapsed && trash.visible)
      compare(stack.shown, 2)
      w.gridMove(Qt.point(0, 0))
      if (data.key === "shelf") fake.shelf = Model.shelfItems(fake.initialPins, [{key:"z", ws:1}], 1)
      else fake.windows = fake.windows.concat([{key:"extra", ws:2}])
      wait(40)
      verify(w.fitFrozen)
      compare(group.plan.count, 2)
      compare(stack.shown, 2)
      verify(trash.mapToItem(w, trash.width, 0).x <= w.width)
      checkGeometry()
      w.gridEnd()
      checkGeometry()
    }

    function test_gridRelease() {
      fake.pins = {"2": ["j","k","l"]}
      w.width = w.fit.width
      checkGeometry()
      var pos = centre(child(w, i => i instanceof AppIcon && i.key === "w"))
      w.gridMove(pos)
      compare(w.dropTarget, "1")
      fake.windows = []
      wait(40)
      compare(w.targetItem(pos).dropKey, "2")
      w.gridDrop(pos, "app")
      verify(fake.lastAction.startsWith("2/app/"))
      fake.lastAction = ""
      w.gridMove(pos)
      w.width = 200
      w.gridDrop(pos, "app")
      compare(fake.lastAction, "")
      checkGeometry()
    }

    function test_activePriority() {
      fake.pins = {"1": Array.from({length: 14}, (_, i) => "old" + i),
                   "2": Array.from({length: 14}, (_, i) => "new" + i)}
      fake.windows = []
      w.width = 800
      w.openSettingsMenu(body)
      fake.activeWs = 2
      checkGeometry()
      verify(w.openItems.includes("1"))
      compare(w.fitInput.hot, "")
      compare(w.fit.rows["2"].count, 14)
    }

    function test_animationWidth_data() {
      return [{tag:"new", midFold:false}, {tag:"closing", midFold:true}, {tag:"compressed", midFold:true, compress:true}]
    }
    function test_animationWidth(data) {
      w.width = 820
      fake.config = fake.normalize({ collapse:true, shelf:false, menuButton:"hidden", tailnet:false, trash:false, folders:[] })
      fake.windows = []
      fake.driveFolders = []
      var first = Array.from({length: 11}, (_, i) => "pin" + i)
      fake.pins = data.midFold ? {"1": first.slice(0, 1), "2": ["r","s","t"]} : {"1": first}
      if (data.midFold) fake.activeWs = 2
      waitUntil(function() { return !w.fitInput.drives })
      checkGeometry()
      compare(w.fit.level, 0)
      wait(30)
      fake.animates = true
      if (data.midFold) {
        fake.activeWs = 1
        wait(30)
        verify(!w.snapFit && body.width > w.fit.width)
      }
      fake.pins = {"1": data.compress ? first.concat(["extra"]) : first, "2": ["r","s","t"]}
      compare(w.fit.level > 0, !!data.compress)
      for (var i = 0; i < 12; i++) {
        wait(10)
        verify(body.width <= w.width, "animated width " + body.width)
      }
      checkGeometry()
    }

    function overflowRow(kind, key) {
      w.width = 300
      checkGeometry()
      if (!w.overflowOpen) w.toggleOverflow()
      var popup = findChild(w, "spacedockOverflow")
      verify(!!popup)
      var list = child(popup, i => i instanceof ListView)
      waitUntil(function() { return list.activeFocus })
      list.currentIndex = popup.entries.findIndex(e => e.kind === kind && (!key || e.key === key))
      verify(list.currentIndex >= 0)
      waitUntil(function() { return !!list.currentItem })
      return list.currentItem
    }

    function test_overflowRefresh_data() {
      return [{tag:"workspace", key:"1"}, {tag:"shelf", key:"shelf"}, {tag:"replacement", key:"1", replace:true}]
    }

    function test_overflowRefresh(data) {
      var row = overflowRow("app", data.key)
      var pressed = row.value
      if (data.key === "shelf") fake.shelf = Model.shelfItems(fake.pins, fake.windows, 1)
      else if (data.replace && pressed.key !== "w")
        fake.pins = Object.assign({}, fake.pins, {"1": fake.pins["1"].map(k => k === pressed.key ? "other" : k)})
      else fake.windows = [{ key:data.replace ? "other" : "w", ws:1, focused:true }]
      var current = row.value
      verify(current !== pressed)
      w.overflowAction(row.modelData, false, pressed)
      compare(fake.lastAction, data.replace ? "" : data.key + "/" + pressed.key)
      verify(fake.lastItem === (data.replace ? null : current))
      verify(!w.menuOpen)
    }

    function contextMenu(row, context) {
      var overlay = child(w, i => i instanceof DockOverlay)
      verify(overlay.wantsKeyboard)
      menuChanges.clear()
      row.activate(context)
      compare(menuChanges.count, 0)
      verify(overlay.wantsKeyboard && w.menuOpen && !w.overflowOpen)
      var menu = findChild(w, "spacedockMenu")
      waitUntil(function() { return menu && menu.activeFocus })
      return menu
    }

    function test_menuFocus() {
      var menu = contextMenu(overflowRow("app", "1"), true)
      menu.back()
      verify(!w.menuOpen)
      menu = contextMenu(overflowRow("folder"), true)
      compare(menu.currentIndex, 1) // skip the sort header
      menu.moveSelection(-1)
      compare(menu.currentIndex, w.menuEntries.length - 1)
      menu.moveSelection(1)
      compare(menu.currentIndex, 1)
      var entries = [{header:"Options"}]
      for (var i = 0; i < 32; i++) entries.push({text:"Item " + i})
      w.menuEntries = entries
      menu.moveSelection(-1)
      var view = child(menu, item => item instanceof Flickable)
      waitUntil(function() { return view.contentY > 0 && view.contentY + view.height >= view.contentHeight })
      menu.moveSelection(1)
      waitUntil(function() { return view.contentY === 0 })
      menu.back()
      verify(!w.menuOpen)
    }

    // Exercise the same selection and activation functions that the key
    // handlers call, without generating input or touching the system Trash.
    function test_submenuDefault_data() {
      return [{tag:"cancel", cancel:true}, {tag:"back", cancel:false}]
    }
    function test_submenuDefault(data) {
      var menu = contextMenu(overflowRow("device"), false)
      w.menuEntries = [{text:"Open"}, {header:""}, {text:"Empty", submenu:[
        {header:"Confirm"}, {text:"Delete", destructive:true, defaultAction:true, run:() => fake.lastAction = "delete"},
        {text:"Cancel", defaultAction:data.cancel, run:() => fake.lastAction = "cancel"}
      ]}]
      menu.moveSelection(1)
      compare(menu.currentIndex, 2)
      menu.activate(menu.currentIndex)
      verify(menu.activeFocus)
      compare(menu.currentIndex, data.cancel ? 4 : 0)
      menu.activate(menu.currentIndex)
      if (data.cancel) {
        compare(fake.lastAction, "cancel")
        verify(!w.menuOpen)
      } else {
        compare(fake.lastAction, "")
        compare(menu.currentIndex, 2)
        verify(menu.activeFocus)
        menu.back()
        verify(!w.menuOpen)
      }
    }

    function test_clippedMenuRow_data() {
      return [{tag:"visible part"}, {tag:"clipped part", outside:true},
              {tag:"keyboard", keyboard:true}, {tag:"destructive", destructive:true}]
    }

    function test_clippedMenuRow(data) {
      fake.config = fake.normalize({ folders:[{path:"/one"}] })
      fake.driveFolders = []
      fake.tailnet = {devices:[]}
      fake.pins = {"1":["a","b","c"]}
      fake.shelf = []
      w.width = 800
      checkGeometry()
      w.openFolderMenu(child(w, i => i instanceof FolderIcon && !i.drive))
      var menu = findChild(w, "spacedockMenu")
      var view = child(menu, i => i instanceof Flickable)
      var index = w.menuEntries.findIndex(e => e.text === "folder.openInFiles")
      if (data.destructive) {
        var entries = w.menuEntries.slice()
        entries[index] = {text:"Delete", destructive:true, run:() => fake.lastAction = "delete"}
        w.menuEntries = entries
      }
      var row = child(menu, i => i.modelData && i.index === index)
      waitUntil(() => row.y < view.height && row.y + row.height > view.height)
      if (data.keyboard) {
        menu.currentIndex = index
        menu.activate(index)
        compare(fake.lastAction, "")
        verify(w.menuOpen && row.y + row.height <= view.contentY + view.height)
        menu.activate(index)
      } else {
        menu.activate(index, data.outside ? row.height - 1 : row.height / 2)
      }
      compare(fake.lastAction, data.outside || data.destructive ? "" : "/one")
    }

    function test_clippedTrashMenu_data() {
      return [{tag:"scaled", height:336}, {tag:"must scroll", height:248}]
    }

    function test_clippedTrashMenu(data) {
      var style = Commons.Style.spacing
      try {
        w.screenHeight = data.height
        Commons.Style.fontScale = 2
        Commons.Style.spacing = Object.assign({}, style, {sm: 8, md: 12, popupRowHeight: 56})
        var icon = child(w, i => i instanceof TrashIcon)
        icon.openMenu()
        var menu = findChild(w, "spacedockMenu")
        waitUntil(function() { return menu && menu.activeFocus })
        menu.activate(w.menuEntries.findIndex(e => !!e.submenu))
        var view = child(menu, item => item instanceof Flickable)
        var cancel = child(menu, item => item.modelData && item.modelData.defaultAction)
        compare(w.menuEntries[menu.currentIndex].text, "trash.cancel")
        waitUntil(function() {
          var y = cancel.mapToItem(view, 0, 0).y
          return view.contentHeight > view.height && y >= 0 && y + cancel.height <= view.height
        })
        // Even a second activation over Delete cannot confirm immediately.
        menu.activate(w.menuEntries.findIndex(e => e.destructive))
        compare(fake.lastAction, "")
        verify(!w.menuOpen)
      } finally {
        Commons.Style.spacing = style
        Commons.Style.fontScale = 1
        w.screenHeight = 480
      }
    }

    function test_deviceCopy() {
      function addresses(name, v4, v6) {
        fake.tailnet = {devices: fake.peers.map(p => Object.assign({}, p, {name:name, ipv4:v4, ipv6:v6}))}
      }
      addresses("Old", "100.64.0.1", "fd00::1")
      var menu = contextMenu(overflowRow("device"), false)
      var copy = w.menuEntries.findIndex(e => !!e.submenu)
      menu.activate(copy)
      verify(menu.activeFocus)
      compare(menu.currentIndex, 0)
      menu.moveSelection(1)
      compare(w.menuEntries[menu.currentIndex].text, "Old")
      var stale = w.menuEntries.find(e => e.text === "100.64.0.1").run
      addresses("New", "100.64.0.2", "fd00::2")
      stale()
      compare(fake.lastAction, "")
      verify(menu.activeFocus && !!w.menuEntries[0].back)
      verify(w.menuEntries.some(e => e.text === "New"))
      verify(!w.menuEntries.some(e => e.text === "100.64.0.1" || e.text === "fd00::1"))
      menu.back()
      compare(menu.currentIndex, copy)
      verify(menu.activeFocus)
      menu.activate(menu.currentIndex)
      menu.moveSelection(-1)
      compare(w.menuEntries[menu.currentIndex].text, "100.64.0.2")
      menu.activate(menu.currentIndex)
      compare(fake.lastAction, "100.64.0.2")
      verify(!w.menuOpen)
      menu = contextMenu(overflowRow("device"), true)
      addresses("New", "100.64.0.2", "fd00::3")
      menu.activate(copy)
      menu.moveSelection(-1)
      menu.moveSelection(-1)
      menu.activate(menu.currentIndex)
      compare(fake.lastAction, "fd00::3")
    }

    function test_overflowFolder() {
      var row = overflowRow("folder")
      compare(row.Accessible.name, "one")
      var pressed = row.value
      var folders = [{path:"/two"}, {path:"/one"}, {path:"/three"}]
      fake.config = fake.normalize(Object.assign({}, fake.defaults, {folders: folders}))
      wait(30)
      compare(row.Accessible.name, "two")
      w.overflowAction(row.modelData, true, pressed)
      verify(!w.menuOpen)
      overflowRow("folder").activate(false)
      compare(w.openFolderItem.path, "/two")
      w.closeFolder()
      // The folder took keyboard focus in the same still-loaded overlay.
      verify(w.overlayLoaded)
      overflowRow("folder").activate(true)
      verify(w.menuOpen && !w.overflowOpen)
      var remove = w.menuEntries[w.menuEntries.length - 1].run
      w.closeMenu()
      remove()
      compare(fake.lastAction, "removed/two")
      fake.lastAction = ""
      fake.config = fake.normalize(fake.defaults)
      remove()
      compare(fake.lastAction, "")
    }

    function test_duplicateFolders_data() {
      return [{tag:"focus"}, {tag:"reordered", reorder:true}, {tag:"same label", label:true, reorder:true},
              {tag:"identical", same:true}, {tag:"ambiguous", same:true, reorder:true}]
    }
    function test_duplicateFolders(data) {
      var first = {path:"/one", name:"By Name", sort:"name", view:"list"}
      var second = data.same ? first : {path:"/one", name:data.label ? first.name : "Recent", sort:"added", view:"fan"}
      var other = {path:"/two"}
      fake.config = fake.normalize({folders:[first, second, other]})
      overflowRow("folder")
      var popup = findChild(w, "spacedockOverflow")
      var list = child(popup, i => i instanceof ListView)
      list.currentIndex++
      compare(list.currentItem.value.name, second.name)
      var pressed = list.currentItem.value
      var entry = list.currentItem.modelData
      var previous = popup.rowKeys
      if (data.reorder) {
        fake.config = fake.normalize({folders:data.same ? [other, first, second] : [second, first, other]})
        list.currentItem.activate(true)
        verify(w.overflowOpen)
      } else {
        fake.windows = [{key:"w", ws:1, focused:true}]
      }
      waitUntil(() => popup.rowKeys !== previous)
      if (data.same && data.reorder) {
        compare(list.currentIndex, -1)
        verify(!list.currentItem)
        return
      }
      contextMenu(list.currentItem, true)
      compare(w.menuAnchor.index, data.reorder ? 0 : 1)
      compare(w.menuAnchor.folder.name, second.name)
      compare(w.menuAnchor.folder.sort, second.sort)
      if (data.reorder) {
        w.closeMenu()
        w.toggleOverflow()
        w.overflowAction(entry, true, pressed)
        verify(!w.menuOpen)
      }
    }

    function test_windowMenuScope_data() {
      return [{tag: "moved", change: {ws: 2}}, {tag: "reassigned", change: {key: "other"}},
              {tag: "replaced", change: {toplevel: {title: "First"}}}, {tag: "closed"},
              {tag: "shelf replacement", shelf: true, change: {toplevel: {title: "First"}}}]
    }

    function test_windowMenuScope(data) {
      const first = {key: "x", address: "0xa", ws: 1, toplevel: {title: "First"}}
      const second = {key: "x", address: "0xb", ws: 1, toplevel: {title: "Second"}}
      fake.windows = [first, second]
      fake.shelf = Model.shelfItems(fake.pins, fake.windows, 1)
      const item = data.shelf ? fake.shelf[0] : fake.sections[0].items.find(i => i.key === "x")
      w.openMenu(body, item, data.shelf ? -1 : 1)
      compare(w.menuEntries[1].text, data.shelf ? "[1] First" : "First")
      const run = w.menuEntries[1].run
      fake.windows = [second, Object.assign({}, first)]
      verify(w.menuOpen)
      run()
      compare(fake.lastAction, "1/0xa")
      fake.lastAction = ""
      fake.windows = data.change ? [Object.assign({}, first, data.change), second] : [second]
      verify(!w.menuOpen)
      run()
      compare(fake.lastAction, "")
    }

    function test_windowMenuShelf() {
      const first = {key: "x", address: "0xa", ws: 1, toplevel: {title: "First"}}
      const second = {key: "x", address: "0xb", ws: 2, focused: true, toplevel: {title: "Second"}}
      fake.windows = [first, second]
      fake.shelf = Model.shelfItems(fake.pins, fake.windows, 1)
      w.openMenu(body, fake.shelf[0], -1)
      const run = w.menuEntries[1].run
      verify(!!child(w, i => i instanceof Text && i.text === "[1] First"))
      const rows = w.menuEntries
      fake.windows = [second, Object.assign({}, first)]
      verify(w.menuEntries === rows)
      fake.windows = [Object.assign({}, second, {focused: false}), Object.assign({}, first, {ws: 105, focused: true})]
      verify(w.menuOpen)
      compare(w.menuEntries[1].text, "[5] First")
      verify(!!child(w, i => i instanceof Text && i.text === "[5] First"))
      compare(w.menuEntries[1].checked, true)
      compare(w.menuEntries[2].text, "[2] Second")
      compare(w.menuEntries[2].checked, false)
      w.closeMenu()
      run()
      compare(fake.lastAction, "105/0xa")
    }

    function test_overflowOwner() {
      var row = overflowRow("app", "1")
      var app = row.value
      row.activate(true)
      verify(w.menuOpen && w.menuAnchor === w.overflowButton)
      if (app.key === "w") fake.windows = [{ key:"other", ws:1 }]
      else fake.pins = Object.assign({}, fake.pins, {"1": fake.pins["1"].map(k => k === app.key ? "other" : k)})
      verify(w.fit.overflow && !w.menuOpen)
      overflowRow("app", "shelf").activate(true)
      verify(w.menuOpen)
      fake.shelf = []
      verify(w.fit.overflow && !w.menuOpen)
      row = overflowRow("device")
      var peer = row.value
      row.activate(true)
      verify(w.menuOpen && w.menuAnchor === w.overflowButton)
      fake.tailnet = {devices: fake.peers.map(p => p === peer ? {id:"new", name:p.name, dns:p.dns, canSend:true} : p)}
      verify(w.fit.overflow && !w.menuOpen)
    }

    function checkGeometry() {
      waitUntil(function() { return body.width === w.fit.width }, 500)
      verify(body.x >= 0 && body.x + body.width <= w.width, "body outside " + w.width)
      compare(w.workspaceDrag.sections.count, w.fit.ids.length)
      for (var i = 0; i < w.fit.ids.length; i++) {
        var item = w.workspaceDrag.sections.itemAt(i)
        compare(item.key, w.fit.ids[i])
        verify(item.height > 0 && item.width > 0)
      }
    }

    function test_appearance_data() {
      return [{tag:"compact", density:"compact", pitch:48, gap:2}, {tag:"dense", density:"dense", pitch:44, gap:1}]
    }

    function test_appearance(data) {
      var relaxed = w.fit.width, height = w.dockHeight
      var flags = Object.assign({}, fake.defaults, { background:"none", density:data.density })
      fake.config = fake.normalize(flags)
      checkGeometry()
      verify(w.fit.width < relaxed && w.dockHeight < height)
      compare(w.iconGap, 0)
      compare(w.iconSize, 36)
      compare(w.slotSize, data.pitch)
      compare(w.fit.gap, data.gap)
      compare(body.height, data.pitch + 2 * data.gap)
      compare(w.exclusiveZone, body.height + w.bottomGap)
      var app = child(w, i => i instanceof AppIcon && i.key === "w")
      var art = child(app, i => i instanceof SmoothIcon)
      var mark = child(app, i => i.bar !== undefined)
      var top = mark.mapToItem(app, 0, 0).y
      verify(top >= art.y + art.height && top + mark.height < app.height)
      compare(body.border.width, 0)
      var sec = w.workspaceDrag.sections.itemAt(0)
      compare(w.blurRegion.card, sec.highlight)
      compare(sec.highlight.color, fake.workspaceFill)
      compare(sec.highlight.border.width, 0)
      w.dropTarget = sec.key
      compare(sec.highlight.border.width, 0)
      verify(sec.highlight.color !== fake.workspaceFill)
      w.dropTarget = null
      compare(sec.ink, fake.workspaceInk)
      fake.activeWs = 2
      compare(w.blurRegion.card, w.workspaceDrag.sections.itemAt(1).highlight)
      compare(sec.ink, fake.ink)
      fake.config = fake.normalize(Object.assign({}, flags, {border:true}))
      compare(body.border.width, 0)
      compare(w.blurRegion.card.border.width, 0)
      for (var width of [840, 480, 200, 80, 32, 1800]) {
        w.width = width
        checkGeometry()
        if (w.blurRegion) {
          var card = w.blurRegion.card
          var point = card.mapToItem(w, 0, 0)
          compare(w.blurRegion.x, point.x)
          compare(w.blurRegion.y, point.y)
          compare(w.blurRegion.width, card.width)
          compare(w.blurRegion.height, card.height)
        }
      }
      fake.config = fake.normalize(fake.defaults)
      checkGeometry()
      verify(body.border.width > 0)
      compare(w.blurRegion, null)
      compare(w.fit.width, relaxed)
    }

    function test_fit() {
      // The previous gesture may still have a delayed fold pending.
      // Let it finish before opening a section without a hover event.
      waitUntil(function() { return w.heldHeight === 0 }, 1500)
      for (var width of [1800, 1100, 940, 720, 580, 400, 240, 160, 90, 32, 800]) {
        w.width = width
        checkGeometry()
      }
      var sec = w.workspaceDrag.sections.itemAt(1)
      w.openItem(sec)
      checkGeometry()
      verify(!sec.collapsed)
      w.openItem(w.workspaceDrag.sections.itemAt(5))
      checkGeometry()
      w.width = 300
      checkGeometry()
      verify(w.fit.overflow)
      w.toggleOverflow()
      waitUntil(function() { return w.overlayLoaded && w.menuOpen })
      var popup = findChild(w, "spacedockOverflow")
      verify(!!popup)
      verify(popup.width > 100 && popup.x >= 0 && popup.x + popup.width <= w.width)
      verify(popup.height <= w.screen.height - w.dockHeight)
      var hidden = Fit.hidden(w.fitInput, w.fit)
      compare(popup.entries.length, hidden.length)
      verify(popup.height < popup.entries.length * popup.rowHeight)
      var drive = hidden.find(function(e) { return e.kind === "drive" })
      verify(!!drive)
      compare(w.popupAnchor(w.overflowFolder(drive)), w.overflowButton)
      var app = hidden.find(function(e) { return e.kind === "app" && e.key === "1" })
      verify(!!app)
      w.overflowAction(app, true, w.overflowValue(app))
      verify(w.menuOpen && !w.overflowOpen && w.menuAnchor === w.overflowButton)
      w.toggleOverflow()
      w.overflowAction(app, false, w.overflowValue(app))
      compare(fake.lastAction, "1/" + fake.sections[0].items[app.index].key)
      verify(!w.menuOpen)
      w.width = 100
      fake.activeWs = 5
      checkGeometry()
      verify(w.fit.ids.includes("5") && w.fit.ids.includes("12"))
      fake.activeWs = 1
      checkGeometry()
      var old = w.fit
      w.gridMove(Qt.point(0, 0))
      w.width = 2000
      compare(w.fit, old)
      w.gridEnd()
      checkGeometry()
      verify(!w.fit.overflow)
      w.openItems = []
      fake.config = fake.normalize({ collapse: true, shelfCollapse: true, folders: [] })
      checkGeometry()
      var target = w.workspaceDrag.sections.itemAt(1)
      verify(target.collapsed)
      var pos = target.mapToItem(w, 6, 6)
      w.gridMove(pos)
      waitUntil(function() { return !target.collapsed }, 500)
      verify(body.width <= w.width)
      w.gridEnd()
      checkGeometry()
      target = w.workspaceDrag.sections.itemAt(1)
      w.dwell(target)
      verify(!w.canDwell)
      checkGeometry()
      verify(!target.collapsed)
      var before = w.fit
      w.startDrag("a", 1, pos)
      w.openItem(w.workspaceDrag.sections.itemAt(5))
      compare(w.fit, before)
      w.cancelDrag()
      checkGeometry()
      before = w.fit
      w.workspaceDrag.start(target, pos)
      w.width = 400
      verify(w.fitFrozen && w.fit === before)
      w.workspaceDrag.cancel()
      waitUntil(function() { return !w.fitFrozen })
      checkGeometry()
      w.width = 32
      checkGeometry()
      compare(w.fit.ids.length, 0)
      fake.config = fake.normalize({ iconSize: 64, folders: [], menuButton: "hidden", shelf: false,
        trash: false, tailnet: false })
      fake.shelf = []
      fake.driveFolders = []
      w.width = 720
      waitUntil(function() { return !w.fitInput.drives })
      checkGeometry()
      verify(!w.fit.button && !w.fit.trash && !w.fit.drives)
    }

    function test_quickLookPortrait() {
      try {
        w.screenHeight = 960
        w.width = 540
        fake.config = fake.normalize({iconSize:50, folders:[{path:"/one"}]})
        fake.pins = {}
        fake.shelf = []
        fake.windows = []
        fake.driveFolders = []
        fake.tailnet = {devices:[]}
        checkGeometry()
        compare(w.iconSize, 50)
        var icon = child(w, i => i instanceof FolderIcon && !i.drive)
        w.toggleFolder(icon)
        var entries = Array.from({length:10}, (_, i) => ({
          name:i + ".txt", path:"/one/" + i + ".txt", ext:"txt", size:32, dir:false
        }))
        child(icon, i => i instanceof FolderListing).result = {count:10, items:entries, partial:false}
        var grid = child(w, i => i instanceof FolderPopup)
        compare(grid.view, "grid")
        grid.lookEntry = entries[0]
        var look = child(w, i => i instanceof QuickLook)
        function aboveGrid() {
          return look.visible && look.y >= w.gap && look.y + look.height <= grid.y - w.gap &&
            look.x >= w.gap && look.x + look.width <= w.width - w.gap
        }
        verify(aboveGrid())
        look.excerpt = "Text preview"
        verify(aboveGrid())
        verify(look.artW >= 200 && look.artH > 0)
        look.maxW = 1
        look.maxH = 1
        compare(look.innerW, 0)
        compare(look.innerH, 0)
        compare(look.artW, 0)
        compare(look.artH, 0)
      } finally {
        w.screenHeight = 480
      }
    }

    function test_folderFocusAfterMenu_data() { return [{tag:"app"}, {tag:"settings", settings:true}] }
    function test_folderFocusAfterMenu(data) {
      w.toggleFolder(child(w, i => i instanceof FolderIcon && !i.drive))
      var popup = child(w, i => i instanceof FolderPopup)
      var keys = popup.children.find(i => i.focus)
      waitUntil(() => keys.activeFocus)
      if (data.settings) w.openSettingsMenu(body)
      else {
        var icon = child(w, i => i instanceof AppIcon && i.key === "w")
        w.openMenu(icon, icon.item, icon.ws)
      }
      var menu = findChild(w, "spacedockMenu")
      waitUntil(() => menu.activeFocus && !keys.activeFocus)
      w.closeMenu()
      waitUntil(() => w.folderOpen && keys.activeFocus, 500)
    }

    function test_selectedSide_data() {
      return [{tag:"shelf", width:1800}, {tag:"overflow", width:300}, {tag:"section", width:1800, local:true}]
    }
    function test_selectedSide(data) {
      var a = {key:"x", address:"0xa", ws:1, toplevel:{title:"A"}, focused:false}
      var b = {key:"x", address:"0xb", ws:data.local ? 1 : 2, toplevel:{title:"B"}, focused:true}
      fake.windows = [a, b]
      fake.shelf = Model.shelfItems(fake.pins, fake.windows, 1)
      w.width = data.width
      checkGeometry()
      if (data.local) w.openMenu(body, fake.sections[0].items.find(i => i.key === "x"), 1)
      else if (w.fit.overflow) contextMenu(overflowRow("app", "shelf"), true)
      else w.openMenu(child(w, i => i instanceof AppIcon && i.ws === -1 && i.key === "x"), fake.shelf[0], -1)
      var menu = findChild(w, "spacedockMenu")
      waitUntil(() => menu.activeFocus)
      menu.moveSelection(1)
      compare(menu.currentIndex, 2)
      verify(w.menuEntries[2].checked)
      // The check follows focus. The keyboard selection stays with B.
      a = Object.assign({}, a, {focused:true})
      b = Object.assign({}, b, {focused:false})
      fake.windows = [b, a]
      verify(w.menuEntries[1].checked && !w.menuEntries[2].checked)
      compare(menu.currentIndex, 2)
      if (!data.local) {
        fake.windows = [Object.assign({}, a, {ws:3}), b]
        fake.shelf = Model.shelfItems(fake.pins, fake.windows, 1)
        compare(w.menuEntries[1].text, "[3] A")
      }
      menu.activate(menu.currentIndex)
      compare(fake.lastAction, b.ws + "/0xb")
    }

    function test_overflowSelection_data() {
      return [{tag:"count"}, {tag:"reorder", reorder:true}, {tag:"gone", gone:true}]
    }
    function test_overflowSelection(data) {
      overflowRow("app", "shelf")
      var list = child(findChild(w, "spacedockOverflow"), i => i instanceof ListView)
      list.currentIndex++
      compare(list.currentItem.value.key, "y")
      if (data.reorder || data.gone) {
        fake.shelf = [fake.shelf[2], fake.shelf[0], data.gone ? {key:"other", windows:[]} : fake.shelf[1]]
        // Before the list catches up, Enter must not select the new occupant.
        list.currentItem.activate(false)
        compare(fake.lastAction, "")
      } else {
        var count = list.count
        fake.windows = fake.windows.concat([{key:"f", ws:1}])
        waitUntil(() => list.count !== count)
      }
      if (data.gone) {
        waitUntil(() => list.currentIndex === -1, 500)
        verify(!list.currentItem && !fake.lastAction)
        return
      }
      waitUntil(() => list.currentItem && list.currentItem.value?.key === "y", 500)
      list.currentItem.activate(false)
      compare(fake.lastAction, "shelf/y")
    }

    function test_overflowScroll() {
      fake.shelf = Array.from({length:40}, (_, i) => ({key:"app" + i, windows:[]}))
      overflowRow("app", "shelf")
      var list = child(findChild(w, "spacedockOverflow"), i => i instanceof ListView)
      list.currentIndex += 30
      function selectedVisible() {
        var row = list.currentItem
        return row && row.value?.key === "app30" && row.y >= list.contentY
          && row.y + row.height <= list.contentY + list.height
      }
      waitUntil(selectedVisible, 500)
      var count = list.count
      fake.windows = fake.windows.concat([{key:"f", ws:1}])
      waitUntil(() => list.count !== count && selectedVisible(), 500)
      list.contentY = 0
      list.activateSelection(false)
      compare(fake.lastAction, "")
      waitUntil(selectedVisible, 500)
      list.activateSelection(false)
      compare(fake.lastAction, "shelf/app30")
    }

    function test_autoHeight() {
      fake.config = fake.normalize({iconSize:64, folders:[{path:"/one"}], trash:false, menuButton:"hidden", shelf:false})
      fake.pins = {}
      fake.shelf = []
      fake.driveFolders = []
      fake.tailnet = {devices:[]}
      fake.windows = Array.from({length:28}, (_, i) => ({key:"app" + i, ws:1}))
      w.width = 800
      checkGeometry()
      compare(w.iconSize, 24)
      w.toggleOverflow()
      var popup = findChild(w, "spacedockOverflow")
      var list = child(popup, i => i instanceof ListView)
      list.currentIndex = popup.entries.findIndex(e => e.kind === "folder")
      var menu = contextMenu(list.currentItem, true)
      menu.moveSelection(-1)
      var view = child(menu, i => i instanceof Flickable)
      var row = child(menu, i => i.modelData && i.modelData.text === "folder.remove")
      function fullyVisible() {
        var y = row.mapToItem(view, 0, 0).y
        return y >= 0 && y + row.height <= view.height
      }
      waitUntil(() => view.contentY > 0 && fullyVisible())
      var previousHeight = view.height
      fake.activeWs = 2
      waitUntil(() => w.iconSize === 64 && view.height < previousHeight && fullyVisible(), 500)
      compare(w.menuEntries[menu.currentIndex].text, "folder.remove")
      // Scrolling can hide the selection before the next key event.
      view.contentY -= 1
      verify(!fullyVisible())
      menu.activate(menu.currentIndex)
      compare(fake.lastAction, "")
    }

    function test_smartDialog() {
      var monitor = {name:"test", x:0, y:0, width:1920, height:1080, scale:1, activeWorkspace:{id:1}}
      var other = Object.assign({}, monitor, {name:"other", x:1920, activeWorkspace:{id:11}})
      Hyprland.monitors = {values:[monitor, other]}
      fake.config = fake.normalize({autohide:"smart"})
      var parent = {wayland:{appId:"app"}, workspace:{id:1}, monitor:monitor, lastIpcObject:{at:[0,0], size:[1024,500]}}
      var dialog = {wayland:{appId:"app", parent:parent.wayland}, workspace:{id:1}, monitor:monitor,
                    lastIpcObject:{at:[200,790], size:[540,280]}}
      try {
        Hyprland.toplevels = {values:[parent, dialog]}
        verify(w.covered)
        for (var change of [{workspace:{id:2}}, {monitor:other},
                            {lastIpcObject:Object.assign({}, dialog.lastIpcObject, {hidden:true})},
                            {lastIpcObject:Object.assign({}, dialog.lastIpcObject, {mapped:false})}]) {
          Hyprland.toplevels = {values:[parent, Object.assign({}, dialog, change)]}
          verify(!w.covered)
        }
      } finally {
        Hyprland.toplevels = {values:[]}
      }
    }

    function test_dockPower_data() {
      return [{tag:"asleep", report:{dpmsStatus:false}}, {tag:"disabled", report:{dpmsStatus:true, disabled:true}}]
    }
    function test_dockPower(data) {
      function output(name, report) {
        return {name:name, x:0, y:0, width:1920, height:1080, scale:1, activeWorkspace:{id:1}, lastIpcObject:report}
      }
      var here = output("test", {dpmsStatus:true}), other = output("other", {dpmsStatus:true})
      Hyprland.monitors = {values:[here, other]}
      w.toggleFolder(child(w, i => i instanceof FolderIcon && !i.drive))
      w.openSettingsMenu(body)
      var grab = child(w, i => i instanceof HyprlandFocusGrab)
      verify(w.menuOpen && w.folderOpen && grab.active)
      Hyprland.monitors = {values:[output("test", {}), output("other", data.report)]}
      verify(w.menuOpen && w.folderOpen && grab.active)
      Hyprland.monitors = {values:[output("test", data.report), other]}
      verify(!w.menuOpen && !w.folderOpen && !w.shown)
      compare(grab.active, false)
      Hyprland.monitors = {values:[here, other]}
      verify(!w.obscured && !w.menuOpen && !w.folderOpen)
    }
  }
}
