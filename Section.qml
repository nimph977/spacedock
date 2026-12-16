import QtQuick
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model
import "DockFit.js" as Fit

// One workspace: its label, then its apps. A collapsed section (not in front,
// with collapsing on, more than one app unless those fold too) shows its apps
// as a small stack instead, and opens out when the workspace comes to the
// front or the pointer rests on it. Clicking the label or the stack goes
// to the workspace, and starts its pinned apps when nothing runs there.
Item {
  id: sec

  required property var dockWindow
  required property string key
  required property int index
  readonly property var dock: dockWindow.dock
  property var heldSection: null
  readonly property var section: heldSection || dockWindow.sectionsById[key] || null
  readonly property int ws: Number(key)
  // Keep the previous workspace open while the pointer stays, space permitting.
  onActiveChanged: if (!active && section && dockWindow.engaged && !dockWindow.fitFrozen) dockWindow.keepOpen(key)
  readonly property bool active: !!section && section.active
  readonly property bool standalone: active && dockWindow.bare
  readonly property var ink: standalone ? dock.workspaceInk : dock.ink
  readonly property alias highlight: highlight
  readonly property var plan: dockWindow.fit.rows[key] || ({ count: 0, label: 0, folded: false })
  readonly property int count: Math.min(plan.count, items.length)
  readonly property bool collapsed: count > 0 && plan.folded && dockWindow.springKey !== key
  readonly property bool dropTarget: dockWindow.dropTarget === key
  readonly property string dropKey: key
  // Where room is open for an app dragged in from the launcher, -1 for none.
  readonly property int gapIndex: dropTarget && dockWindow.gridDragging && !collapsed && dockWindow.roomForGap(sec)
    ? dockWindow.dropIndex : -1
  // Where an app dropped at this point (window coordinates) goes among the
  // pins; -1 while folded (the end).
  function insertIndex(at) {
    return sec.collapsed ? -1 : sec.dockWindow.slotIndex(cells, Math.min(sec.pinnedCount, sec.count), at)
  }
  readonly property var items: section ? section.items : []
  // Pins come first; a line parts them from apps that only run here.
  readonly property int pinnedCount: items.filter(function(i) { return i.pinned }).length
  // The strongest agent state on the workspace, shown while it is folded.
  readonly property string agentState: dock.itemsAgentState(sec.items)
  readonly property bool urgent: dock.config.attention !== "off" && dock.itemsUrgent(sec.items)

  readonly property int pad: dockWindow.fit.gap
  // Exact row width even while collapsed (row hidden), preventing any 1-frame
  // jump on unfold or preview placement.
  readonly property int fullWidth: Fit.rowWidth(dockWindow.fit, count, pinnedCount)
  readonly property int stackWidth: Fit.stackWidth(dockWindow.iconSize, dockWindow.gap, count)
  readonly property int extraWidth: Math.max(0, fullWidth - stackWidth)
  readonly property real rowWidth: (dockWindow.gridDragging || changing) && row.visible && row.implicitWidth > 0 ? row.implicitWidth : fullWidth
  width: labelBox.width + content.width + pad * 2
  // Its width once open, for the preview to take its place at once.
  readonly property real openWidth: labelBox.width + rowWidth + pad * 2
  height: dockWindow.slotSize

  readonly property var sorter: dockWindow.workspaceDrag
  readonly property bool carried: sorter.source === sec
  readonly property bool lifted: carried && sorter.held
  z: carried ? 2 : 0
  transform: Translate {
    x: sec.sorter.shift(sec.index)
    y: sec.lifted ? Math.max(-sec.dockWindow.tipRoom, Math.min(-sec.pad, sec.sorter.travel.y - sec.height * 0.42)) : 0
    Behavior on x {
      enabled: !sec.lifted && !sec.sorter.snap
      NumberAnimation { duration: sec.sorter.duration; easing.type: Easing.OutCubic }
    }
    Behavior on y { NumberAnimation { duration: sec.dock.duration(130); easing.type: Easing.OutCubic } }
  }
  opacity: lifted && !sorter.valid ? 0.56 : 1
  Behavior on opacity { NumberAnimation { duration: sec.dock.duration(120) } }

  readonly property var itemsByKey: {
    var map = {}
    sec.items.forEach(function(i) { map[i.key] = i })
    return map
  }

  readonly property var order: {
    var map = {}
    sec.items.forEach(function(i, n) { map[i.key] = n })
    return map
  }

  // An app that opens grows into the open row, one that closes or leaves
  // shrinks away first: its cell stays (leaving) until then.
  property bool rowBuilt: false
  readonly property bool showRow: !sec.collapsed || row.visible
  onShowRowChanged: {
    if (showRow) Qt.callLater(function() { if (sec.showRow) sec.rowBuilt = true })
    else rowBuilt = false
  }
  onCollapsedChanged: if (collapsed && Object.keys(leaving).length) syncKeys()
  readonly property bool animateCells: rowBuilt && dockWindow.animateFold && !collapsed && dock.animates
  property var leaving: ({})
  // Cells still growing or shrinking; the row is followed frame by frame.
  property var growing: ({})
  readonly property bool changing: Object.keys(growing).length > 0
  function mark(key, on) {
    if (!!sec.growing[key] === on) return
    var next = Object.assign({}, sec.growing)
    if (on) next[key] = true
    else delete next[key]
    sec.growing = next
  }
  function syncKeys() {
    var next = sec.items.map(function(i) { return i.key })
    var keep = {}
    if (sec.animateCells) {
      var old = []
      for (var i = 0; i < keys.count; i++) old.push(keys.get(i).key)
      old.forEach(function(k, n) {
        if (next.indexOf(k) >= 0) return
        keep[k] = true
        // Right after the nearest earlier neighbour that stays.
        var at = 0
        for (var p = n - 1; p >= 0; p--) {
          var q = next.indexOf(old[p])
          if (q >= 0) { at = q + 1; break }
        }
        next.splice(at, 0, k)
      })
    }
    keys.sync(next)
    sec.leaving = keep
  }
  function depart(key) {
    if (!sec.leaving[key]) return
    for (var i = 0; i < keys.count; i++) if (keys.get(i).key === key) { keys.remove(i); break }
    var rest = Object.assign({}, sec.leaving)
    delete rest[key]
    sec.leaving = rest
  }

  KeyedModel { id: keys }
  onItemsChanged: syncKeys()
  Component.onCompleted: { syncKeys(); rowBuilt = showRow }

  Rectangle {
    anchors.fill: parent
    anchors.margins: -1
    radius: liftCard.radius
    color: "#26000000"
    opacity: liftCard.opacity
    visible: opacity > 0
    transform: Translate { y: sec.pad }
  }

  Rectangle {
    id: liftCard
    anchors.fill: parent
    radius: Model.innerRadius(sec.dock.radius, sec.dockWindow.gap)
    color: Commons.Color.popups.background
    border.color: Util.alpha(sec.dock.ink.accent, 0.7)
    border.width: sec.standalone ? 0 : Style.normalBorderWidth
    opacity: sec.lifted ? 1 : 0
    visible: opacity > 0
    Behavior on opacity { NumberAnimation { duration: sec.dock.duration(140) } }
  }

  Rectangle {
    id: highlight
    anchors.fill: parent
    anchors.margins: sec.dockWindow.bare && sec.pad > 1 ? 1 : 0
    radius: sec.dockWindow.bare && !sec.dock.config.border ? sec.dock.radius
      : Model.innerRadius(sec.dock.radius, sec.dockWindow.gap)
    color: {
      if (sec.standalone) {
        const fill = sec.dock.workspaceFill
        return sec.dropTarget ? Qt.tint(fill, Util.alpha(sec.ink.accent, 0.16)) : fill
      }
      return sec.dropTarget ? Style.hoverFill : sec.active ? Style.selectedAccentFill : "transparent"
    }
    border.width: sec.dropTarget && !sec.standalone ? 1 : 0
    border.color: sec.ink.accent
    Behavior on color { ColorAnimation { duration: sec.dock.duration(180) } }
  }

  HoverHandler {
    id: sectionHover
    onHoveredChanged: {
      if (hovered && !sec.sorter.source) {
        // Fresh window places by the time the preview shows, so its tiles
        // do not move once it is up.
        if (sec.dock.config.previews && !sec.active && !sec.dockWindow.dragging) {
          // A monitor may have gone to sleep or woken since the last hover.
          Hyprland.refreshMonitors()
          if (sec.dockWindow.canPreview) Hyprland.refreshToplevels()
        }
      }
      else if (sec.dockWindow.previewSection === sec) sec.dockWindow.leavePreview()
    }
  }
  Timer {
    running: sectionHover.hovered && sec.dockWindow.canDwell
    interval: 450
    onTriggered: {
      sec.dockWindow.dwell(sec)
      sec.dockWindow.showPreview(sec)
    }
  }

  Item {
    id: labelBox
    x: sec.pad
    width: sec.plan.label || 0
    height: parent.height

    // The number in the middle, centred by the digits' own outline, not their
    // text box: side bearings and the room for descenders would set it off.
    // The workspace's layout, when shown, sits on the line of the apps' dots.
    Item {
      anchors.fill: parent
      opacity: sec.active || (sec.section && sec.section.running) ? 1 : 0.5

      TextMetrics { id: digit; font: label.font; text: label.text }
      Text {
        id: label
        readonly property rect tight: digit.tightBoundingRect
        x: parent.width / 2 - (tight.x + tight.width / 2)
        y: parent.height / 2 - (baselineOffset + tight.y + tight.height / 2)
        textFormat: Text.PlainText
        text: Model.spaceSlot(sec.ws)
        font.pixelSize: sec.dockWindow.fit.font
        font.bold: sec.active
        color: sec.agentState === "waiting" || sec.urgent ? sec.ink.warning : sec.active ? sec.ink.accent : sec.ink.text
      }
      Image {
        visible: sec.dock.config.layoutIcons
        width: Math.round(sec.dockWindow.iconSize * 0.16)
        height: width
        x: (parent.width - width) / 2
        // Align with the running dots and keep larger marks inside the slot.
        y: parent.height - Math.max(height, sec.dockWindow.indicatorMargin + (sec.dockWindow.spacing.dot + height) / 2)
        readonly property string mode: (sec.heldSection ? sec.heldSection.layout : sec.dock.layouts[sec.key]) || ""
        source: visible ? sec.dock.layoutMarkSource(mode, label.color, sec.standalone) : ""
        sourceSize: Qt.size(width * 2, height * 2)
        smooth: true
        mipmap: true
      }
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: sec.lifted ? Qt.ClosedHandCursor : Qt.PointingHandCursor
      preventStealing: true
      property point pressAt
      property bool moved: false

      function at(event) {
        return mapToItem(sec.dockWindow.contentItem, event.x, event.y)
      }
      onPressed: function(event) {
        if (sec.dockWindow.dragging || sec.dock.reordering) { event.accepted = false; return }
        pressAt = at(event)
        moved = false
      }
      onPositionChanged: function(event) {
        if (!pressed) return
        var p = at(event)
        if (!moved && Math.hypot(p.x - pressAt.x, p.y - pressAt.y) > 6) {
          moved = true
          sec.sorter.start(sec, pressAt)
        }
        if (sec.lifted) sec.sorter.move(p)
      }
      onReleased: function(event) {
        if (sec.lifted) {
          sec.sorter.move(at(event))
          sec.sorter.release()
        }
      }
      onClicked: if (!moved && sec.section) sec.dock.activateSpace(sec.section)
      onCanceled: if (sec.lifted) sec.sorter.cancel()
    }
  }

  Item {
    id: content
    x: labelBox.x + labelBox.width
    height: parent.height
    // Only the folding animates here: room opening in the row is followed
    // frame by frame, or the clip would lag behind the icons it pushes.
    property real progress: sec.collapsed ? 0 : 1
    readonly property real unfold: sec.dockWindow.animateFold ? progress : sec.collapsed ? 0 : 1
    Behavior on progress {
      enabled: sec.dockWindow.animateFold
      NumberAnimation { duration: sec.dock.duration(220); easing.type: Easing.OutCubic }
    }
    width: Math.round(sec.stackWidth + (sec.rowWidth - sec.stackWidth) * unfold)

    Row {
      id: row
      // Only the row needs clipping. The stack and its badge can hop above it.
      anchors.fill: parent
      clip: content.unfold < 1
      spacing: sec.dockWindow.iconGap
      // Only once fully open: a click while it unfolds goes to the stack.
      enabled: content.unfold === 1
      opacity: sec.collapsed ? 0 : 1
      visible: opacity > 0
      Behavior on opacity { enabled: !sec.dockWindow.snapFit; NumberAnimation { duration: sec.dock.duration(180) } }
      Repeater {
        id: cells
        model: sec.showRow ? keys : 0
        delegate: Row {
          id: cell
          required property string key
          required property int index
          readonly property var pos: sec.order[key]
          readonly property bool gone: !!sec.leaving[key]
          visible: gone || pos < sec.count
          enabled: !gone
          readonly property bool split: pos > 0 && pos === sec.pinnedCount
          readonly property real centre: appIcon.x + appIcon.width / 2
          // 0 to 1 as the app comes, back to 0 as it goes.
          property real grow: 1
          // The row adds its spacing after every cell: at grow 0, minus that
          // spacing takes no room at all, so the gap opens with the icon.
          width: grow < 1 ? (implicitWidth + row.spacing) * grow - row.spacing : implicitWidth
          opacity: grow
          transform: [
            Scale {
              origin.x: cell.implicitWidth / 2
              origin.y: cell.height / 2
              xScale: 0.6 + 0.4 * cell.grow
              yScale: xScale
            },
            // Centred in the room it has so far.
            Translate { x: (cell.width - cell.implicitWidth) / 2 }
          ]
          NumberAnimation on grow {
            id: growth
            running: false
            duration: sec.dock.duration(220)
            easing.type: Easing.OutCubic
            onRunningChanged: sec.mark(cell.key, running)
            onFinished: if (cell.gone) {
              var k = cell.key
              Qt.callLater(function() { sec.depart(k) })
            }
          }
          onGoneChanged: {
            growth.to = gone ? 0 : 1
            growth.restart()
          }
          // Not on the section's first build, nor for an app dropped from
          // the launcher: it lands in the room already open (AppIcon).
          Component.onCompleted: if (sec.animateCells && sec.dockWindow.landKey !== key) {
            grow = 0
            growth.to = 1
            growth.restart()
          }
          Component.onDestruction: if (sec) sec.mark(cell.key, false)
          DropGap { dockWindow: sec.dockWindow; open: cell.index === sec.gapIndex }
          Rectangle {
            visible: cell.split
            width: 1
            height: Math.round(sec.dockWindow.slotSize * 0.45)
            anchors.verticalCenter: parent.verticalCenter
            color: sec.ink.text
            opacity: 0.18
          }
          Item { visible: cell.split; width: sec.dockWindow.fit.splitGap; height: 1 }
          AppIcon {
            id: appIcon
            dockWindow: sec.dockWindow
            ink: sec.ink
            key: cell.key
            item: sec.itemsByKey[cell.key] || null
            ws: sec.ws
            onActivated: if (item) sec.dock.activateInSection(item, sec.ws)
            onMenuRequested: if (item) sec.dockWindow.openMenu(this, item, sec.ws)
          }
          DropGap {
            dockWindow: sec.dockWindow
            trailing: true
            open: cell.index === sec.count - 1 && sec.gapIndex === sec.count
          }
        }
      }
      // An empty workspace: the room is all there is.
      DropGap {
        visible: sec.count === 0
        dockWindow: sec.dockWindow
        alone: true
        open: sec.gapIndex === 0
      }
    }

    Loader {
      id: stackLoader
      height: parent.height
      readonly property bool wanted: sec.count > 0 && (sec.collapsed || content.unfold < 1)
      function load() {
        setSource(Qt.resolvedUrl("IconStack.qml"), {
          dockWindow: sec.dockWindow,
          height: Qt.binding(function() { return stackLoader.height }),
          items: Qt.binding(function() { return sec.items.slice(0, Math.min(sec.count, Fit.STACK_MAX)) }),
          agentState: Qt.binding(function() { return sec.collapsed ? sec.agentState : "" }),
          urgent: Qt.binding(function() { return sec.urgent && sec.dock.config.attention === "bounce" }),
          enabled: Qt.binding(function() { return sec.collapsed || content.unfold < 1 })
        })
      }
      onWantedChanged: if (wanted) load(); else setSource("")
      Component.onCompleted: if (wanted && !source.toString()) load()
      opacity: sec.collapsed ? 1 : 0
      visible: opacity > 0
      Behavior on opacity { enabled: !sec.dockWindow.snapFit; NumberAnimation { duration: sec.dock.duration(180) } }
      Connections {
        target: stackLoader.item
        function onClicked() { if (sec.section) sec.dock.activateSpace(sec.section) }
      }
    }
  }
}
