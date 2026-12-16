import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// What a coding agent in this app's window is doing: a spinning arc while it
// works (around how many work, past one), a pulsing "!" when it waits for the
// user, a check when it is done. Invisible for "".
Item {
  id: badge

  property string state: ""
  property int count: 0
  property int size: 14
  // Off with the dock's animations: the arc and the "!" hold still.
  property bool motion: true
  readonly property real pulseScale: 1.25
  readonly property int pulseMargin: Math.ceil(size * (pulseScale - 1) / 2)

  implicitWidth: size
  implicitHeight: size
  visible: state !== ""

  readonly property color tone: state === "waiting" ? Commons.Color.warning : Commons.Color.accent
  readonly property string toneCss: "rgb(" + Math.round(tone.r * 255) + "," + Math.round(tone.g * 255) + "," + Math.round(tone.b * 255) + ")"

  Rectangle {
    id: bg
    anchors.fill: parent
    radius: width / 2
    color: Commons.Color.popups.background
    border.width: Math.max(1, Math.round(badge.size / 10))
    border.color: badge.state === "working" ? Util.alpha(badge.tone, 0.3) : badge.tone

    SequentialAnimation {
      running: badge.state === "waiting" && badge.visible && badge.motion
      loops: Animation.Infinite
      onRunningChanged: if (!running) bg.scale = 1
      ScaleAnimator { target: bg; from: 1; to: badge.pulseScale; duration: 450; easing.type: Easing.InOutSine }
      ScaleAnimator { target: bg; from: badge.pulseScale; to: 1; duration: 450; easing.type: Easing.InOutSine }
    }
  }

  // A quarter of the ring, turning on the scene graph thread (no Canvas FBO).
  Image {
    id: arc
    anchors.fill: parent
    visible: badge.state === "working"
    source: visible ? "data:image/svg+xml;utf8," + encodeURIComponent(Model.agentSpinnerSvg(badge.toneCss)) : ""
    sourceSize: Qt.size(badge.size * 2, badge.size * 2)
    smooth: true
    mipmap: true
    RotationAnimator on rotation {
      running: arc.visible && badge.motion
      from: 0
      to: 360
      duration: 1100
      loops: Animation.Infinite
    }
  }

  Text {
    textFormat: Text.PlainText
    anchors.centerIn: parent
    readonly property bool counts: badge.state === "working" && badge.count > 1
    visible: badge.state === "waiting" || badge.state === "done" || counts
    text: counts ? (badge.count > 9 ? "9+" : String(badge.count)) : badge.state === "waiting" ? "!" : "✓"
    color: badge.tone
    font.pixelSize: Math.round(badge.size * (counts && badge.count > 9 ? 0.45 : counts ? 0.58 : 0.7))
    font.bold: true
  }
}
