import QtQuick

// Double-buffered async Image: keeps the previous icon visible until a new
// source (such as a theme redraw) finishes decoding, so icons never flash
// blank during a theme switch.
Item {
  id: root

  property url source: ""
  property size sourceSize: Qt.size(width * 2, height * 2)
  property int fillMode: Image.PreserveAspectFit
  property bool smooth: true
  property bool mipmap: true

  property bool frontA: true

  function load(url) {
    var s = String(url || "")
    if (!s) {
      imgA.source = ""
      imgB.source = ""
      return
    }
    var front = frontA ? imgA : imgB
    var back = frontA ? imgB : imgA
    if (String(front.source) === s && front.status === Image.Ready) return
    if (String(back.source) === s && back.status === Image.Ready) {
      frontA = !frontA
      return
    }
    back.source = url
    if (back.status === Image.Ready) frontA = !frontA
  }

  onSourceChanged: load(source)
  Component.onCompleted: load(source)

  Image {
    id: imgA
    anchors.fill: parent
    sourceSize: root.sourceSize
    fillMode: root.fillMode
    smooth: root.smooth
    mipmap: root.mipmap
    asynchronous: true
    visible: root.frontA
    onStatusChanged: {
      if (root.frontA || String(source) !== String(root.source)) return
      if (status === Image.Ready || status === Image.Error) root.frontA = true
    }
  }

  Image {
    id: imgB
    anchors.fill: parent
    sourceSize: root.sourceSize
    fillMode: root.fillMode
    smooth: root.smooth
    mipmap: root.mipmap
    asynchronous: true
    visible: !root.frontA
    onStatusChanged: {
      if (!root.frontA || String(source) !== String(root.source)) return
      if (status === Image.Ready || status === Image.Error) root.frontA = false
    }
  }
}
