import QtQuick
import QtQuick.Effects

// Loaded lazily by FileThumb only when a bitmap thumbnail needs rounded corners,
// keeping QtQuick.Effects out of startup memory and SVG-only folder popups.
Item {
  id: effectHost
  required property Image target
  required property real cornerRadius

  Item {
    id: roundMask
    width: effectHost.target.width
    height: effectHost.target.height
    visible: false
    layer.enabled: true
    Rectangle {
      anchors.centerIn: parent
      width: effectHost.target.paintedWidth
      height: effectHost.target.paintedHeight
      radius: effectHost.cornerRadius
    }
  }

  Component {
    id: maskEffect
    MultiEffect {
      maskEnabled: true
      maskSource: roundMask
      maskThresholdMin: 0.5
      maskSpreadAtMin: 1
    }
  }

  Component.onCompleted: {
    target.layer.effect = maskEffect
    target.layer.enabled = true
  }
  Component.onDestruction: {
    if (target) {
      target.layer.enabled = false
      target.layer.effect = null
    }
  }
}
