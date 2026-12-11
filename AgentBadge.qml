import QtQuick
import qs.Commons
import qs.Commons as Commons

// What a coding agent in this app's window is doing: a spinning arc while it
// works, a pulsing "!" when it waits for the user, a check when it is done.
// Invisible for "".
Item {
  id: badge

  property string state: ""
  property int size: 14
  // Off with the dock's animations: the arc and the "!" hold still.
  property bool motion: true

  width: size
  height: size
  visible: state !== ""

  readonly property color tone: state === "waiting" ? Commons.Color.warning : Commons.Color.accent

  Rectangle {
    anchors.fill: parent
    radius: width / 2
    color: Commons.Color.popups.background
    border.width: Math.max(1, Math.round(badge.size / 10))
    border.color: badge.state === "working" ? Util.alpha(badge.tone, 0.3) : badge.tone

    SequentialAnimation on scale {
      running: badge.state === "waiting" && badge.visible && badge.motion
      loops: Animation.Infinite
      onRunningChanged: if (!running) parent.scale = 1
      NumberAnimation { to: 1.25; duration: 450; easing.type: Easing.InOutSine }
      NumberAnimation { to: 1; duration: 450; easing.type: Easing.InOutSine }
    }
  }

  // A quarter of the ring, turning.
  Canvas {
    id: arc
    anchors.fill: parent
    visible: badge.state === "working"
    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      var line = Math.max(1.5, badge.size / 7)
      ctx.lineWidth = line
      ctx.lineCap = "round"
      ctx.strokeStyle = badge.tone
      ctx.beginPath()
      ctx.arc(width / 2, height / 2, width / 2 - line / 2 - 0.5, -Math.PI / 2, Math.PI * 0.25)
      ctx.stroke()
    }
    onVisibleChanged: requestPaint()
    Connections {
      target: badge
      function onToneChanged() { arc.requestPaint() }
    }
    RotationAnimator on rotation {
      running: arc.visible && badge.motion
      from: 0
      to: 360
      duration: 1100
      loops: Animation.Infinite
    }
  }

  Text {
    anchors.centerIn: parent
    visible: badge.state === "waiting" || badge.state === "done"
    text: badge.state === "waiting" ? "!" : "✓"
    color: badge.tone
    font.pixelSize: Math.round(badge.size * 0.7)
    font.bold: true
  }
}
