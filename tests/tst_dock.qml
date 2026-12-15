import QtQuick
import QtTest
import Quickshell.Hyprland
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
    readonly property var defaults: ({ collapse: false, shelfCollapse: false, tailnetFold: "open",
      folders: [{path:"/one"}, {path:"/two"}, {path:"/three"}], trash: true, trashCount: true })
    property var config: Model.normalizeConfig(defaults)
    readonly property var initialPins: ({ shelf:["x","y","z"], "1":["a","b","c","d","e"], "2":["j","k","l"], "12":["m","n"] })
    property var pins: initialPins
    property int activeWs: 1
    property var windows: [{ key: "w", ws: 1 }]
    property var sections: Model.buildSections(pins, windows, activeWs, 5)
    property var shelf: Model.shelfItems(pins, [], 1)
    readonly property var peers: ["A","B","C","D"].map(function(name) {
      return {id: "peer-" + name, name: name, dns: name + ".test", canSend: true}
    })
    property var tailnet: ({devices: peers})
    readonly property var drives: [{ display:"folder", sort:"added", dev:"a", name:"A", path:"/a", disk:"A" }, { display:"folder", sort:"added", dev:"b", name:"B", path:"/b", disk:"B" }]
    property var driveFolders: drives
    property QtObject trash: QtObject { property int count: 10; property string icon; property bool busy: false }
    property var ink: ({ text:"white", accent:"blue", warning:"yellow" })
    property var solidPalette: ({ background:"black", accent:"blue" })
    property color fill: "black"
    property int radius: 8
    property bool animates: false
    property bool reordering: false
    property bool fsWatchOk: true
    property var layouts: ({})
    property string lastAction
    signal reorderStarted()
    signal reorderFinished(var path)
    signal folderDirty(string dir)
    function registerDock() {}
    function duration(ms) { return animates ? ms : 0 }
    function sendTo(peer, paths) { lastAction += peer.dns + paths.join(",") }
    function probeDrop(key, paths, ws) {
      return { accepted: true, destroy: function() {}, submit: function() { lastAction = ws + "/" + key; return true } }
    }
    function drop(key, ws, target) { lastAction = key + " from " + ws + " to " + target }
    function pin(key, target, index) { lastAction = target + "/" + key + "/" + index }
    function copyInto(folder, paths) { lastAction = folder.dev + " " + folder.path + " " + folder.sequence }
    function removeFolder(index) { lastAction = "removed" + config.folders[index].path }
    function itemsAgentState() { return "" }
    function itemsUrgent() { return false }
    property var urgent: ({})
    function agentSummary() { return Model.EMPTY_AGENT }
    function iconFor() { return "" }
    function glyphSource() { return "" }
    function deviceIconSource() { return "" }
    function folderIconSource() { return "" }
    function expandPath(p) { return p }
    function nameFor(key) { return key }
    function t(key) { return key }
    function activateInSection(item, ws) { lastAction = ws + "/" + item.key }
    function pinnedAt() { return "" }
  }

  DockWindow { id: w; dock: fake; width: 1800 }

  TestCase {
    name: "DockGeometry"
    when: windowShown
    readonly property Item body: w.workspaceDrag.parent

    function init() {
      w.width = 1800
      w.anchorItem = null
      w.centring = 1
      w.openItems = []
      w.hotKey = ""
      fake.config = Model.normalizeConfig(fake.defaults)
      fake.pins = fake.initialPins
      fake.activeWs = 1
      fake.windows = [{ key: "w", ws: 1 }]
      fake.shelf = Model.shelfItems(fake.pins, [], 1)
      fake.driveFolders = fake.drives
      fake.tailnet = { devices: fake.peers }
      fake.lastAction = ""
      checkGeometry()
    }
    function cleanup() {
      w.cancelDrag()
      file.Drag.cancel()
      Hyprland.monitors = {values: []}
      w.closeMenu()
      w.closeFolder()
      w.gridEnd()
      fake.animates = false
    }

    function test_shadowTracksCard() {
      var shadow = findChild(w, "dockShadow")
      verify(!shadow.active)
      fake.config = Model.normalizeConfig({shadow: true})
      tryVerify(function() { return !!shadow.item })
      compare(shadow.width, body.width)
      compare(shadow.item.radius, body.radius)
      fake.fill = "transparent"
      compare(shadow.item, null)
      fake.fill = "black"
      verify(shadow.active)
      fake.config = Model.normalizeConfig({shadow: "false"})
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
      wait(30)
      verify(w.dropHover)
    }

    function device(group, n) {
      return child(group, item => item.modelData && item.modelData.id === fake.peers[n].id)
    }

    function test_taildrop_data() {
      var rows = []
      for (var width of [800, 1800])
        for (var motion of [false, true])
          for (var i = 0; i < 4; i++)
            rows.push({tag: width + (motion ? "-motion-" : "-still-") + i, index: i, motion: motion, width: width})
      return rows
    }

    function test_taildrop(data) {
      w.width = data.width
      fake.config = Model.normalizeConfig(Object.assign({}, fake.defaults, {tailnetFold: "folded"}))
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
      // Small moves while Qt crosses neighbouring DropAreas used to fold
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
      fake.config = Model.normalizeConfig(Object.assign({}, fake.defaults, {collapse: true, shelfCollapse: true}))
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
              { tag: "folder", match: i => i instanceof FolderIcon && !i.drive, remove: () => fake.config = Model.normalizeConfig({folders: [], autohide: "always"}) },
              { tag: "drive", match: i => i instanceof FolderIcon && i.drive, remove: () => fake.driveFolders = [] },
              { tag: "peer", match: i => i.modelData && i.modelData.id === "peer-A", remove: () => fake.tailnet = {devices: []} }]
    }
    function test_removedTarget(data) {
      fake.config = Model.normalizeConfig(Object.assign({}, fake.defaults, {autohide: "always"}))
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
      tryVerify(function() { return !w.dropHover && !w.fitFrozen && !w.busy })
      checkGeometry()
      tryVerify(function() { return !w.shown && !w.revealed }, 1000)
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
      w.width = 800
      fake.config = Model.normalizeConfig({ collapse:true, shelf:false, menuButton:"hidden", tailnet:false, trash:false, folders:[] })
      fake.windows = []
      fake.driveFolders = []
      var first = Array.from({length: 11}, (_, i) => "pin" + i)
      fake.pins = data.midFold ? {"1": first.slice(0, 1), "2": ["r","s","t"]} : {"1": first}
      if (data.midFold) fake.activeWs = 2
      tryVerify(function() { return !w.fitInput.drives })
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
      for (var i = 0; i < 24; i++) {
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
      tryVerify(function() { return list.activeFocus })
      list.currentIndex = popup.entries.findIndex(e => e.kind === kind && (!key || e.key === key))
      verify(list.currentIndex >= 0)
      tryVerify(function() { return !!list.currentItem })
      return list.currentItem
    }

    function test_overflowFolder() {
      var row = overflowRow("folder")
      compare(row.Accessible.name, "one")
      var pressed = row.value
      var folders = [{path:"/two"}, {path:"/one"}, {path:"/three"}]
      fake.config = Model.normalizeConfig(Object.assign({}, fake.defaults, {folders: folders}))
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
      fake.config = Model.normalizeConfig(fake.defaults)
      remove()
      compare(fake.lastAction, "")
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
      tryVerify(function() { return body.width === w.fit.width }, 500)
      verify(body.x >= 0 && body.x + body.width <= w.width, "body outside " + w.width)
      compare(w.workspaceDrag.sections.count, w.fit.ids.length)
      for (var i = 0; i < w.fit.ids.length; i++) {
        var item = w.workspaceDrag.sections.itemAt(i)
        compare(item.key, w.fit.ids[i])
        verify(item.height > 0 && item.width > 0)
      }
    }

    function test_fit() {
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
      tryVerify(function() { return w.overlayLoaded && w.menuOpen })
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
      fake.config = Model.normalizeConfig({ collapse: true, shelfCollapse: true, folders: [] })
      checkGeometry()
      var target = w.workspaceDrag.sections.itemAt(1)
      verify(target.collapsed)
      var pos = target.mapToItem(w, 6, 6)
      w.gridMove(pos)
      wait(450)
      verify(!target.collapsed)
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
      tryVerify(function() { return !w.fitFrozen })
      checkGeometry()
      w.width = 32
      checkGeometry()
      compare(w.fit.ids.length, 0)
      fake.config = Model.normalizeConfig({ iconSize: 64, folders: [], menuButton: "hidden", shelf: false,
        trash: false, tailnet: false })
      fake.shelf = []
      fake.driveFolders = []
      w.width = 720
      tryVerify(function() { return !w.fitInput.drives })
      checkGeometry()
      verify(!w.fit.button && !w.fit.trash && !w.fit.drives)
    }
  }
}
