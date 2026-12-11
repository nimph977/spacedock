import QtQuick

// The hop of an app asking for attention, as the macOS Dock does it: a few
// rounds, then still. It starts again only on a new ask; the warning colour
// on the workspace label stays until the window is seen.
Item {
  id: bounce

  property bool active: false
  // 0 at rest, 1 at the top of a hop: the owner lifts its icon by it.
  property real hop: 0

  onActiveChanged: if (active) anim.restart(); else anim.stop()
  Component.onCompleted: if (active) anim.restart()

  SequentialAnimation {
    id: anim
    loops: 3
    NumberAnimation { target: bounce; property: "hop"; to: 1; duration: 180; easing.type: Easing.OutQuad }
    NumberAnimation { target: bounce; property: "hop"; to: 0; duration: 260; easing.type: Easing.OutBounce }
    NumberAnimation { target: bounce; property: "hop"; to: 0.6; duration: 150; easing.type: Easing.OutQuad }
    NumberAnimation { target: bounce; property: "hop"; to: 0; duration: 220; easing.type: Easing.OutBounce }
    PauseAnimation { duration: 1000 }
    onStopped: bounce.hop = 0
  }
}
