import QtQuick
import "Model.js" as Model

// A file's picture on the dock and in folder popups: the thumbnail a file
// manager already made (XDG thumbnail cache), else a small picture decoded
// from the file itself, else the icon for its kind. Each source that fails
// to load hands over to the next.
Image {
  id: thumb

  required property var entry
  property var dock: null

  readonly property var sources: dock && entry ? dock.thumbSources(entry) : []
  property int attempt: 0
  onSourcesChanged: attempt = 0

  source: attempt < sources.length ? sources[attempt] : ""
  onStatusChanged: if (status === Image.Error && attempt < sources.length - 1) attempt++
  sourceSize.width: 128
  sourceSize.height: 128
  fillMode: Image.PreserveAspectFit
  asynchronous: true
  smooth: true
  mipmap: true
}
