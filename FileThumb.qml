import QtQuick
import QtQuick.Effects

// A file's picture on the dock and in folder popups: its thumbnail from
// Spacedock's disk cache once made, else a drawing of its kind, both as in
// Omarchy's Files. Falls back to the kind drawing if a thumbnail fails to load.
Item {
  id: thumb

  required property var entry
  property var dock: null
  property alias sourceSize: image.sourceSize
  property alias cache: image.cache
  // On the dock itself, drawn on lighter paper.
  property bool raised: false

  readonly property string thumbKey: dock && entry ? dock.thumbKey(entry) : ""
  readonly property bool hasThumb: !!dock && thumbKey !== "" && !!dock.thumbs[thumbKey]
  property bool thumbFailed: false
  onThumbKeyChanged: thumbFailed = false
  onHasThumbChanged: if (hasThumb) thumbFailed = false
  readonly property bool useThumb: hasThumb && !thumbFailed

  Image {
    id: image
    anchors.fill: parent
    source: !thumb.dock || !thumb.entry ? ""
      : thumb.useThumb ? ("file://" + thumb.dock.thumbDir + thumb.thumbKey + ".png")
      : thumb.dock.kindIconSource(thumb.entry, thumb.raised)
    onStatusChanged: if (status === Image.Error && thumb.useThumb) thumb.thumbFailed = true
    sourceSize.width: 128
    sourceSize.height: 128
    fillMode: Image.PreserveAspectFit
    // Disk thumbnails decode off the GUI thread; inline SVG cards decode
    // synchronously so a palette update never flashes the stack blank.
    asynchronous: thumb.useThumb
    smooth: true
    mipmap: true
    // Only a thumbnail is masked, with the theme's corners; drawn art has its own.
    readonly property real radius: (thumb.dock ? thumb.dock.artRadius : 0) * width / 128
    layer.enabled: radius > 0 && thumb.useThumb && status === Image.Ready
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
