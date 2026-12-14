import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// A workspace drag stays in the dock window. Translate the real sections
// above their resting places so the row, the grab and the hit targets stay
// still, even as the neighbours make room for a different-sized section.
Item {
  id: drag
  required property var dockWindow
  required property Row row
  required property Repeater sections
  readonly property var dock: dockWindow.dock

  property Item source: null
  property int from: -1
  property int to: -1
  property point pressAt
  property point travel
  property real offset: 0
  property bool held: false
  property bool valid: false
  property bool snap: false
  readonly property int duration: dock.duration(180)

  function start(item, at) {
    if (source || dock.reordering || dockWindow.dragging || dockWindow.gridDragging) return
    dockWindow.closeMenu()
    dockWindow.closeFolder()
    dockWindow.closePreview()
    dockWindow.hovered = null
    dockWindow.holdAnchor(row)
    pressAt = at
    travel = Qt.point(0, 0)
    from = item.index
    to = from
    offset = 0
    source = item
    held = true
  }

  function move(at) {
    if (!held || !source) return
    var dx = at.x - pressAt.x
    travel = Qt.point(dx, at.y - pressAt.y)
    var local = row.mapFromItem(dockWindow.contentItem, at.x, at.y)
    var pad = dockWindow.gap
    var inside = local.x >= -pad && local.x <= row.width + pad && local.y >= -pad && local.y <= row.height + pad
    var widths = []
    for (var i = 0; i < sections.count; i++) widths.push(sections.itemAt(i).width)
    var gap = Model.workspaceGap(widths, row.spacing, from, dx)
    valid = inside && (gap.to === from || path(gap.to).length > 0)
    to = valid ? gap.to : from
    offset = valid ? gap.offset : 0
  }

  function path(target) {
    var ids = []
    for (var i = 0; i < sections.count; i++) ids.push(sections.itemAt(i).ws)
    return Model.workspacePath(ids, from, target)
  }

  function shift(index) {
    if (!source) return 0
    if (index === from) return held ? travel.x : offset
    if (index > from && index <= to) return -source.width - row.spacing
    if (index < from && index >= to) return source.width + row.spacing
    return 0
  }

  function release() {
    if (!held) return
    held = false
    if (source && valid && from !== to && dock.reorderWorkspaces(path(to))) return
    cancel()
  }

  function cancel() {
    held = false
    valid = false
    to = from
    offset = 0
    returnHome.restart()
  }

  Timer { id: returnHome; interval: drag.duration; onTriggered: drag.source = null }

  // The actual delegates now take their translated positions in the row.
  function landed() {
    snap = true
    source = null
    row.forceLayout()
    Qt.callLater(function() { drag.snap = false })
  }

  Rectangle {
    x: drag.source ? drag.source.x + drag.offset : 0
    width: drag.source ? drag.source.width : 0
    height: drag.row.height
    radius: Model.innerRadius(drag.dock.radius, drag.dockWindow.gap)
    color: Util.alpha(Commons.Color.accent, 0.08)
    border.color: Util.alpha(Commons.Color.accent, 0.4)
    border.width: Style.normalBorderWidth
    opacity: drag.held && drag.valid ? 1 : 0
    visible: opacity > 0
    Behavior on x {
      enabled: !drag.snap && drag.held
      NumberAnimation { duration: drag.duration; easing.type: Easing.OutCubic }
    }
    Behavior on opacity { NumberAnimation { duration: drag.dock.duration(120) } }
  }
}
