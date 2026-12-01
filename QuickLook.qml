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

  readonly property string path: entry ? entry.path : ""
  readonly property bool isImage: !!entry && !entry.dir && ["png", "jpg", "jpeg", "webp", "gif", "bmp", "svg", "avif", "tif", "tiff", "ico"].indexOf(entry.ext) >= 0
  readonly property bool isText: !!entry && !entry.dir && !isImage && ["txt", "md", "json", "js", "mjs", "ts", "qml", "py", "sh", "bash", "zsh", "fish",
    "conf", "cfg", "ini", "toml", "yaml", "yml", "xml", "html", "css", "csv", "log", "lua", "c", "h", "cpp", "hpp",
    "rs", "go", "java", "kt", "rb", "php", "sql", "diff", "patch", "desktop", "service", "env", "srt", "tex"].indexOf(entry.ext) >= 0
  readonly property bool imageOk: isImage && image.status !== Image.Error
  readonly property int pad: Style.spacing.lg
  readonly property real captionH: caption.implicitHeight + Style.spacing.md
  readonly property real innerW: maxW - pad * 2
  readonly property real innerH: maxH - pad * 2 - captionH

  // Deferred: isText and the command binding update after this handler runs.
  onPathChanged: {
    reader.running = false
    reader.text = ""
    Qt.callLater(function() { if (look.isText && look.path !== "") reader.running = true })
  }

  function fileUrl(p) { return "file://" + String(p).split("/").map(encodeURIComponent).join("/") }
  function human(bytes) {
    var units = ["B", "KB", "MB", "GB", "TB"]
    var i = 0
    while (bytes >= 1000 && i < units.length - 1) { bytes /= 1000; i++ }
    return (i ? bytes.toFixed(bytes < 10 ? 1 : 0) : bytes) + " " + units[i]
  }

  visible: entry !== null
  color: Commons.Color.popups.background
  border.width: Style.normalBorderWidth
  border.color: Commons.Color.popups.border
  radius: Math.max(Style.cornerRadius, 12)

  // Pictures keep their aspect, at most their own size; text and icons
  // take a page-like box.
  readonly property real artW: imageOk && image.implicitWidth > 0
    ? Math.min(innerW, image.implicitWidth, image.implicitHeight > 0 ? innerH * image.implicitWidth / image.implicitHeight : innerW)
    : isText ? Math.min(innerW, 560) : 160
  readonly property real artH: imageOk && image.implicitWidth > 0
    ? artW * image.implicitHeight / image.implicitWidth
    : isText ? Math.min(innerH, 420) : 160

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
      source: look.isImage ? look.fileUrl(look.path) : ""
      sourceSize: Qt.size(Math.round(look.maxW * 2), Math.round(look.maxH * 2))
      fillMode: Image.PreserveAspectFit
      asynchronous: true
      smooth: true
      mipmap: true
    }

    Text {
      anchors.fill: parent
      visible: look.isText
      text: reader.text
      textFormat: Text.PlainText
      wrapMode: Text.NoWrap
      color: Commons.Color.popups.text
      font.family: "monospace"
      font.pixelSize: Math.round(13 * Style.fontScale)
    }

    Image {
      anchors.centerIn: parent
      visible: !look.imageOk && !look.isText
      width: 128
      height: 128
      source: look.entry && look.dock ? Quickshell.iconPath(Model.fileIcon(look.entry), "text-x-generic") : ""
      sourceSize: Qt.size(256, 256)
      fillMode: Image.PreserveAspectFit
    }
  }

  Text {
    id: caption
    anchors.horizontalCenter: parent.horizontalCenter
    y: art.y + art.height + Style.spacing.sm
    width: Math.min(implicitWidth, look.innerW)
    text: look.entry ? look.entry.name + (look.entry.dir ? "" : "  ·  " + look.human(look.entry.size)) : ""
    textFormat: Text.PlainText
    elide: Text.ElideMiddle
    color: Util.alpha(Commons.Color.popups.text, 0.7)
    font.pixelSize: Math.round(13 * Style.fontScale)
  }

  // The first 32 KiB only; timeout so a FIFO cannot hold the reader.
  Process {
    id: reader
    property string text: ""
    command: ["timeout", "2", "head", "-c", "32768", "--", look.path]
    stdout: StdioCollector { id: out; onStreamFinished: reader.text = out.text }
  }
}
