import QtQuick

// Double-buffered async Image: keeps the previous icon visible until a new
// source (such as a theme redraw) finishes decoding, so icons never flash
// blank during a theme switch. Frees the previous buffer once swapped.
Item {
  id: root

  property url source: ""
  property size sourceSize: Qt.size(width * 2, height * 2)
  property int fillMode: Image.PreserveAspectFit
  property bool smooth: true
  property bool mipmap: true

  property bool frontA: true

  function commit(isA) {
    var img = isA ? imgA : imgB
    var other = isA ? imgB : imgA
    if (String(img.source) !== String(root.source)) return
    // A failed refresh must not replace the last usable image.
    if (img.status !== Image.Ready) return
    if (root.frontA !== isA) root.frontA = isA
    if (String(other.source) !== "") other.source = ""
  }

  function load(url) {
    var s = String(url || "")
    if (!s) {
      imgA.source = ""
      imgB.source = ""
      return
    }
    var front = frontA ? imgA : imgB
    var backIsA = !frontA
    var back = backIsA ? imgA : imgB
    if (String(front.source) === s && front.status === Image.Ready) return
    if (String(back.source) === s && back.status === Image.Ready) {
      commit(backIsA)
      return
    }
    back.source = url
    commit(backIsA)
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
    onStatusChanged: root.commit(true)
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
    onStatusChanged: root.commit(false)
  }
}
