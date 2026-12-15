import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// The room a row of icons opens for an app dragged in from the launcher: it
// widens by one icon and its gap, the icons after it slide aside, and a soft
// outline of the place grows in the middle of it.
Item {
  id: gap

  required property var dockWindow
  property bool open: false
  // At the end of a row the room comes after the last icon's gap.
  property bool trailing: false
  // In an empty row there is no gap to add.
  property bool alone: false

  readonly property real full: dockWindow.slotSize + (alone ? 0 : dockWindow.iconGap)
  readonly property real progress: width / full
  // The icon's share of the room as it opens.
  readonly property real room: width * dockWindow.slotSize / full
  width: open ? full : 0
  height: dockWindow.slotSize
  Behavior on width {
    // The app has landed: its icon takes the room in the same frame.
    enabled: gap.dockWindow.gridDragging && !gap.dockWindow.gapSnap
    NumberAnimation { duration: gap.dockWindow.dock.duration(240); easing.type: Easing.OutCubic }
  }

  Rectangle {
    visible: gap.width > 0
    x: (gap.trailing ? gap.width - gap.room : 0) + (gap.room - width) / 2
    anchors.verticalCenter: parent.verticalCenter
    // A hint of the place, smaller than an icon, so the room reads as room.
    width: Math.round(gap.dockWindow.iconSize * 0.6)
    height: width
    radius: Model.corner(Style.cornerRadius, Math.round(width * 0.25))
    color: Util.alpha(Commons.Color.accent, 0.07)
    border.width: Style.normalBorderWidth
    border.color: Util.alpha(Commons.Color.accent, 0.35)
    opacity: gap.progress
    scale: gap.progress
  }
}
