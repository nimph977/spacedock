import QtQuick

// Decode staged icons with the same Qt image plugin as the dock.
QtObject {
  readonly property Image probe: Image {
    sourceSize: Qt.size(32, 32)
    cache: false
    asynchronous: false
  }

  Component.onCompleted: Qt.callLater(function() {
    var args = Qt.application.arguments
    var start = args.indexOf("--icons")
    if (start < 0 || start + 1 >= args.length) return Qt.exit(1)
    for (let i = start + 1; i < args.length; i++) {
      probe.source = args[i]
      if (probe.status !== Image.Ready) return Qt.exit(1)
    }
    Qt.exit(0)
  })
}
