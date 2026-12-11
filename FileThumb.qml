import QtQuick
import QtQuick.Effects

// A file's picture on the dock and in folder popups: its thumbnail from
// Spacedock's disk cache once made, else a drawing of its kind, both as in
// Omarchy's Files. Each source that fails to load hands
// over to the next.
Item {
  id: thumb

  required property var entry
  property var dock: null
  property alias sourceSize: image.sourceSize
  // On the dock itself, drawn on lighter paper.
  property bool raised: false

  readonly property var sources: dock && entry ? dock.thumbSources(entry, raised) : []
  property int attempt: 0
  onSourcesChanged: attempt = 0

  Image {
    id: image
    anchors.fill: parent
    source: thumb.attempt < thumb.sources.length ? thumb.sources[thumb.attempt] : ""
    onStatusChanged: if (status === Image.Error && thumb.attempt < thumb.sources.length - 1) thumb.attempt++
    sourceSize.width: 128
    sourceSize.height: 128
    fillMode: Image.PreserveAspectFit
    // Disk thumbnails decode off the GUI thread; inline SVG cards decode
    // synchronously so a palette update never flashes the stack blank.
    asynchronous: thumb.attempt === 0 && thumb.sources.length > 1
    smooth: true
    mipmap: true
    // Only a thumbnail is masked, with the theme's corners; drawn art has its own.
    readonly property real radius: (thumb.dock ? thumb.dock.artRadius : 0) * width / 128
    layer.enabled: radius > 0 && thumb.attempt === 0 && thumb.sources.length > 1 && status === Image.Ready
    layer.effect: MultiEffect {
      maskEnabled: true
      maskSource: roundMask
      maskThresholdMin: 0.5
      maskSpreadAtMin: 1
    }
  }

  Item {
    id: roundMask
    anchors.fill: parent
    visible: false
    layer.enabled: image.layer.enabled
    Rectangle {
      anchors.centerIn: parent
      width: image.paintedWidth
      height: image.paintedHeight
      radius: image.radius
    }
  }
}
