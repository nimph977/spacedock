import QtQuick
import QtQuick.Effects
import qs.Commons
import qs.Commons as Commons

// The puff of smoke an icon pulled off the dock vanishes in, as a widget
// pulled off Omarchy's bar does: the icon pops, swelling as it fades, while
// a cloud billows out where it was let go and thins away, throwing off a few
// specks. Laid out afresh for each poof so no two look alike.
Item {
  id: poof

  // The icon's size, which the cloud takes.
  property real size: 48
  property var dock
  property url image
  property real progress: 1
  property real seed: 0

  readonly property real span: size / 2
  readonly property real puffSize: size * 0.6
  readonly property real margin: puffSize * 1.4 + 16

  // Plays at a point of the parent; with motion reduced there is nothing to play.
  function play(at, source) {
    if (poof.dock.duration(560) === 0) return
    poof.x = Math.round(at.x)
    poof.y = Math.round(at.y)
    poof.image = source
    poof.seed = Math.random()
    animation.restart()
  }

  // A steady pseudo-random 0 to 1 for part n of this poof.
  function noise(n) {
    var v = Math.sin(n * 12.9898 + seed * 78.233) * 43758.5453
    return v - Math.floor(v)
  }
  // How far along a part starting `from` and ending `to` is.
  function phase(from, to) {
    return Math.max(0, Math.min(1, (progress - from) / (to - from)))
  }
  function outCubic(t) { return 1 - Math.pow(1 - t, 3) }
  function outBack(t) { return 1 + 2.4 * Math.pow(t - 1, 3) + 1.4 * Math.pow(t - 1, 2) }

  visible: animation.running
  z: 20

  NumberAnimation {
    id: animation
    target: poof
    property: "progress"
    from: 0
    to: 1
    duration: poof.dock.duration(560)
  }

  // The icon, picking up as the drag left it.
  Image {
    readonly property real t: poof.outCubic(poof.phase(0, 0.3))
    width: poof.size
    height: poof.size
    x: -width / 2
    y: -height / 2
    source: poof.image
    sourceSize: Qt.size(poof.size * 2, poof.size * 2)
    fillMode: Image.PreserveAspectFit
    scale: 0.82 + 0.45 * t
    opacity: 0.4 * (1 - t)
  }

  // Overlapping puffs blurred into one soft cloud, ringed faintly in the
  // bar's background so it reads over light windows and dark alike.
  Item {
    id: cloud
    width: (poof.span + poof.margin) * 2
    height: width
    x: -width / 2
    y: -height / 2
    layer.enabled: poof.visible
    layer.effect: MultiEffect {
      blurEnabled: true
      blur: 0.6
      blurMax: 20
      shadowEnabled: true
      shadowColor: Commons.Color.bar.background
      shadowBlur: 0.9
      shadowOpacity: 0.7
      shadowHorizontalOffset: 0
      shadowVerticalOffset: 0
    }

    Repeater {
      model: 14
      Rectangle {
        required property int index
        // The first sits in the middle; the rest ring it unevenly.
        readonly property real angle: Math.PI * 2 * (index + poof.noise(index) * 0.7) / 13
        readonly property real reach: index === 0 ? 0 : 0.3 + 0.7 * poof.noise(index + 20)
        readonly property real begin: index === 0 ? 0 : 0.1 * poof.noise(index + 40)
        readonly property real end: 0.82 + 0.18 * poof.noise(index + 60)
        readonly property real t: poof.phase(begin, end)
        // Billows out fast, overshooting a touch, then drifts, rises and
        // swells as it thins, the way smoke spreads.
        readonly property real grow: poof.outBack(Math.min(1, t / 0.4))
        readonly property real size: poof.puffSize * (index === 0 ? 1.25 : 0.6 + 0.55 * poof.noise(index + 80)) * (0.3 + 0.8 * grow + 0.4 * t)
        readonly property real drift: 0.55 + 0.55 * poof.outCubic(t)
        width: size
        height: size
        radius: size / 2
        x: cloud.width / 2 + Math.cos(angle) * poof.span * reach * drift - size / 2
        y: cloud.height / 2 + Math.sin(angle) * poof.span * reach * drift - 10 * poof.outCubic(t) - size / 2
        color: Commons.Color.bar.text
        opacity: Math.min(1, t / 0.08) * (1 - Math.pow(Math.max(0, t - 0.3) / 0.7, 1.4)) * 0.9
      }
    }
  }

  Repeater {
    model: 7
    Rectangle {
      required property int index
      readonly property real angle: Math.PI * 2 * (index + 0.5 + poof.noise(index + 100) * 0.6) / 7
      readonly property real reach: 1.15 + 0.6 * poof.noise(index + 120)
      readonly property real t: poof.phase(0.04, 0.7 + 0.2 * poof.noise(index + 140))
      readonly property real size: 2 + 1.5 * poof.noise(index + 160)
      width: size
      height: size
      radius: size / 2
      x: Math.cos(angle) * (poof.span + poof.puffSize * 0.6) * reach * poof.outCubic(t) - size / 2
      y: Math.sin(angle) * (poof.span + poof.puffSize * 0.6) * reach * poof.outCubic(t) - size / 2
      color: Commons.Color.bar.text
      opacity: (t > 0 ? 1 : 0) * (1 - t) * 0.9
    }
  }
}
