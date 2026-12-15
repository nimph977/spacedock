import QtQuick
import Quickshell
import "AppResolver.js" as Resolver

// Hold a single catalog revision open. Each unique window class misses the
// desktop index. Retain the resolver, but no synthetic windows or history.
ShellRoot {
  id: root
  readonly property var key: Resolver.create({ applications: { values: [] }, heuristicLookup: function() { return null } })
  property int batch: 0

  Timer {
    running: true
    repeat: true
    interval: 150
    onTriggered: {
      if (root.batch === 6) { Qt.quit(); return }
      const end = root.batch * 10000
      for (let i = Math.max(0, end - 10000); i < end; i++) {
        const name = "chrome-bench.example__entry-" + i + "-Default"
        if (root.key(name) !== name) throw Error("resolver changed " + name)
      }
      gc()
      console.log("SD_CACHE", end)
      root.batch++
    }
  }
}
