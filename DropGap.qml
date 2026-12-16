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
  readonly property bool active: dockWindow.gridDragging && !dockWindow.gapSnap
  readonly property real progress: body.item ? body.item.progress : 0
  // The icon's share of the room as it opens.
  readonly property real room: width * dockWindow.slotSize / full
  width: full * progress
  height: dockWindow.slotSize

  // Allocate the animation and outline only during a launcher drag.
  Loader {
    id: body
    anchors.fill: parent
    active: gap.active
    sourceComponent: Component {
      Item {
        id: inner
        property real progress: 0
        Component.onCompleted: if (gap.open) { slide.to = 1; slide.restart() }
        Connections {
          target: gap
          function onOpenChanged() {
            slide.to = gap.open ? 1 : 0
            slide.restart()
          }
        }
        NumberAnimation on progress {
          id: slide
          running: false
          duration: gap.dockWindow.dock.duration(240)
          easing.type: Easing.OutCubic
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
          opacity: inner.progress
          scale: inner.progress
        }
      }
    }
  }
}
