import QtQuick

// A file's picture on the dock and in folder popups: its thumbnail from
// the desktop or Spacedock cache, else a drawing of its kind, both as in
// Omarchy's Files. Falls back to the kind drawing if a thumbnail fails to load.
Item {
  id: thumb

  required property var entry
  property var dock: null
  property alias sourceSize: image.sourceSize
  property bool cache: true
  // On the dock itself, drawn on lighter paper.
  property bool raised: false

  readonly property string thumbnail: dock && entry ? dock.thumbSource(entry) : ""
  property bool thumbFailed: false
  onThumbnailChanged: thumbFailed = false
  readonly property bool useThumb: thumbnail !== "" && !thumbFailed
  readonly property real cornerRadius: (dock ? dock.artRadius : 0) * width / 128

  Image {
    id: image
    anchors.fill: parent
    source: !thumb.dock || !thumb.entry ? ""
      : thumb.useThumb ? thumb.thumbnail
      : thumb.dock.kindIconSource(thumb.entry, thumb.raised)
    onStatusChanged: if (status === Image.Error && thumb.useThumb) thumb.thumbFailed = true
    sourceSize.width: 128
    sourceSize.height: 128
    fillMode: Image.PreserveAspectFit
    // Disk thumbnails skip Qt's global pixmap cache and decode off-thread;
    // inline SVG kind icons stay shared in cache so 120 identical cells
    // rasterize the SVG once instead of per delegate.
    cache: thumb.cache || !thumb.useThumb
    asynchronous: thumb.useThumb
    smooth: true
    mipmap: true
  }

  // Only a bitmap thumbnail needs rounded masking; drawn SVGs already round themselves.
  Loader {
    // Software rendering cannot run the mask shader. Keep the image visible.
    readonly property bool wanted: thumb.cornerRadius > 0 && thumb.useThumb && image.status === Image.Ready
      && GraphicsInfo.api !== GraphicsInfo.Software
    function load() {
      setSource(Qt.resolvedUrl("RoundedMask.qml"), { target: image, cornerRadius: Qt.binding(function() { return thumb.cornerRadius }) })
    }
    onWantedChanged: if (wanted) load(); else setSource("")
    Component.onCompleted: if (wanted && !source.toString()) load()
  }
}
