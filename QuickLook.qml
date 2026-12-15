import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// Space over a file in a folder popup shows it here, like macOS's Quick Look:
// a picture at size, the start of a text file, otherwise the file's icon,
// with its name and size. Display only; Space or Escape closes it.
Rectangle {
  id: look

  property var entry: null
  property var dock: null
  // Room it may take.
  property real maxW: 600
  property real maxH: 400

  readonly property string kind: Model.lookKind(entry)
  readonly property string folder: entry ? entry.path.slice(0, entry.path.lastIndexOf("/")) || "/" : ""
  property string preview: ""
  property var excerpt: null
  readonly property bool isText: excerpt !== null
  readonly property bool imageOk: preview !== "" && image.status === Image.Ready
  readonly property int pad: Style.spacing.lg
  readonly property real captionH: caption.implicitHeight + Style.spacing.md
  readonly property real innerW: Math.max(0, maxW - pad * 2)
  readonly property real innerH: Math.max(0, maxH - pad * 2 - captionH)

  // Coalesce pointer movement and invalidate an old read immediately.
  onEntryChanged: {
    reader.submit(null)
    preview = ""
    excerpt = null
    delay.restart()
  }
  Timer {
    id: delay
    interval: 70
    onTriggered: {
      if (!look.kind || !look.dock) return
      var e = look.entry
      reader.submit(Model.previewCommand(look.dock.previewScript, look.folder, [e.name, e.key, look.kind], true))
    }
  }

  function human(bytes) {
    var units = ["B", "KB", "MB", "GB", "TB"]
    var i = 0
    while (bytes >= 1000 && i < units.length - 1) { bytes /= 1000; i++ }
    return (i ? bytes.toFixed(bytes < 10 ? 1 : 0) : bytes) + " " + units[i]
  }

  visible: entry !== null && innerW > 0 && innerH > 0
  color: Commons.Color.popups.background
  border.width: Style.normalBorderWidth
  border.color: Commons.Color.popups.border
  radius: Model.corner(Style.cornerRadius, 12)

  // Pictures keep their aspect, at most their own size; text and icons
  // take a page-like box.
  readonly property real artW: imageOk && image.implicitWidth > 0
    ? Math.min(innerW, image.implicitWidth, image.implicitHeight > 0 ? innerH * image.implicitWidth / image.implicitHeight : innerW)
    : Math.min(innerW, isText ? 560 : 160)
  readonly property real artH: imageOk && image.implicitWidth > 0
    ? artW * image.implicitHeight / image.implicitWidth
    : Math.min(innerH, isText ? 420 : 160)

  width: Math.max(artW, Math.min(innerW, caption.implicitWidth)) + pad * 2
  height: artH + captionH + pad * 2

  Item {
    id: art
    x: (look.width - look.artW) / 2
    y: look.pad
    width: look.artW
    height: look.artH
    clip: true

    Image {
      id: image
      anchors.fill: parent
      visible: look.imageOk
      source: look.preview
      sourceSize: Qt.size(Math.round(look.maxW * 2), Math.round(look.maxH * 2))
      fillMode: Image.PreserveAspectFit
      asynchronous: true
      cache: false
      smooth: true
      mipmap: true
    }

    Text {
      anchors.fill: parent
      visible: look.isText
      text: look.excerpt || ""
      textFormat: Text.PlainText
      wrapMode: Text.NoWrap
      color: Commons.Color.popups.text
      font.family: "monospace"
      font.pixelSize: Math.round(13 * Style.fontScale)
    }

    Image {
      anchors.centerIn: parent
      visible: !look.imageOk && !look.isText
      width: Math.min(128, parent.width, parent.height)
      height: width
      source: look.entry && look.dock ? look.dock.kindIconSource(look.entry) : ""
      sourceSize: Qt.size(256, 256)
      fillMode: Image.PreserveAspectFit
    }
  }

  Text {
    id: caption
    anchors.horizontalCenter: parent.horizontalCenter
    y: art.y + art.height + Style.spacing.sm
    width: Math.min(implicitWidth, look.innerW)
    text: look.entry ? Model.fileLabel(look.entry.name) + (look.entry.dir ? "" : "  ·  " + look.human(look.entry.size)) : ""
    textFormat: Text.PlainText
    elide: Text.ElideMiddle
    color: Util.alpha(Commons.Color.popups.text, 0.7)
    font.pixelSize: Math.round(13 * Style.fontScale)
  }

  // Only a downscaled PNG or a bounded plain-text excerpt enters QML.
  LatestProcess {
    id: reader
    stdout: StdioCollector { id: out }
    onDone: function(ok) {
      if (!ok || !look.entry || !look.dock) return
      if (out.text.trim() === "stale") {
        look.dock.folderDirty(look.folder)
      } else if (look.kind === "image" && out.text.trim() === look.entry.key) {
        look.preview = Model.fileUrl(look.dock.thumbDir + "look-" + look.entry.key + ".png")
      } else if (look.kind === "text" && out.text.length <= 196640) {
        try {
          var text = JSON.parse(out.text).text
          if (typeof text === "string" && text.length <= 32768) look.excerpt = text
        } catch (e) {}
      }
    }
  }
}
