import QtQuick
import QtTest
import Quickshell
import Quickshell.Hyprland

Item {
  component Output: QtObject {
    property string name
    property int id: name === "DP-1" ? 0 : 1
    property int width: 1920
    property int height: 1080
    property int x: 0
    property int y: 0
    property real scale: 1
    property var lastIpcObject: ({ dpmsStatus: true })
  }
  Output { id: a; name: "DP-1" }
  Output { id: b; name: "DP-2" }
  Output { id: replacement; name: "DP-2" }
  Item { id: section; property int ws: 2 }
  QtObject {
    id: panel
    property int width: 1200
    property int iconSize: 40
    property int previewHeight: 200
    property bool canPreview: true
    property var monitor: a
    property var dock: panel
    property var windows: []
    property bool animates: false
    function duration() { return 0 }
    function iconFor() { return "" }
    function agentState() { return "" }
    function t(key) { return key }
    function previewHovered() {}
  }
  Preview { id: preview; dockWindow: panel }

  TestCase {
    name: "PreviewDpms"
    when: windowShown
    function show(ws, monitor) {
      section.ws = ws
      Hyprland.workspaces = { values: [{ id: ws, monitor: monitor }] }
      panel.windows = Array.from({ length: 6 }, (_, i) => ({
        ws: ws, address: "w" + i, monitor: monitor, toplevel: {}, focusHistory: i,
        at: [i * 200, 0], size: [200, 500]
      }))
      preview.section = section
    }

    function waitUntil(fn, timeout = 2000) {
      const deadline = Date.now() + timeout
      while (!fn() && Date.now() < deadline) wait(5)
      verify(fn())
    }
    function pending(streams = 0) {
      waitUntil(() => Hyprland.query && Hyprland.query.running, 2000)
      compare(Hyprland.query.command.slice(-3), ["hyprctl", "-j", "monitors"])
      compare(Hyprland.streams, streams)
      compare(preview.layout.length, 6)
    }

    function reply(dock, source, code = 0) {
      const query = Hyprland.query
      query.running = false
      query.stdout.text = JSON.stringify([
        { name: "DP-1", id: 0, dpmsStatus: dock },
        { name: "DP-2", id: 1, dpmsStatus: source }
      ])
      query.exited(code, 0)
    }

    function test_freshness() {
      Quickshell.screens = [a, b]
      Hyprland.monitors = { values: [a, b] }
      show(2, b)
      pending()
      // The cache still says both are awake well past the hover delay.
      a.lastIpcObject = { dpmsStatus: true }
      b.lastIpcObject = { dpmsStatus: true }
      wait(200)
      compare(Hyprland.starts, 0)
      compare(Hyprland.queries, 1)
      reply(true, false)
      pending()
      reply(false, true)
      pending()
      reply(true, true, 1)
      pending()
      // Flush a cancelled success after changing workspaces on the same pair.
      show(3, b)
      reply(true, true)
      pending()
      // Removal and replug with the same connector name and monitor id.
      Hyprland.monitors = { values: [a] }
      Hyprland.monitors = { values: [a, replacement] }
      show(3, replacement)
      reply(true, true)
      pending()
      compare(Hyprland.starts, 0)
      reply(true, true)
      waitUntil(() => Hyprland.streams === 4)
      panel.windows = panel.windows.map(w => Object.assign({}, w, { at: [w.at[0], 80] }))
      replacement.lastIpcObject = { dpmsStatus: true }
      pending(4)
      reply(true, true)
      compare(Hyprland.starts, 4)
      panel.windows = panel.windows.map((w, i) => i ? w : Object.assign({}, w, { toplevel: {} }))
      pending()
      compare(Hyprland.starts, 4)
      reply(true, true)
      waitUntil(() => Hyprland.streams === 4)
      panel.monitor = null
      waitUntil(() => Hyprland.streams === 0)
      panel.monitor = a
      pending()
      Quickshell.screens = [a]
      Quickshell.screens = [a, replacement]
      reply(true, true)
      pending()
      reply(true, true)
      waitUntil(() => Hyprland.streams === 4)
      a.lastIpcObject = {}
      waitUntil(() => Hyprland.streams === 0)
      a.lastIpcObject = { dpmsStatus: true }
      pending()
      reply(true, true)
      waitUntil(() => Hyprland.streams === 4)
      Hyprland.rawEvent({ name: "dpms" })
      pending()
      reply(true, null)
      compare(Hyprland.streams, 0)
      Hyprland.workspaces = { values: [] }
      preview.section = null
      const checks = Hyprland.refreshes, queries = Hyprland.queries
      wait(180)
      compare(Hyprland.refreshes, checks)
      compare(Hyprland.queries, queries)
    }

    function test_renewal() {
      Quickshell.screens = [a, b]
      Hyprland.monitors = { values: [a, b] }
      show(2, b)
      pending()
      const before = Hyprland.starts
      reply(true, true)
      // Stay live across the initial deadline with no loader churn.
      for (let i = 0; i < 4; ++i) {
        pending(4)
        reply(true, true)
        compare(Hyprland.starts, before + 4)
      }
      // A hung worker cannot keep an earlier approval alive.
      pending(4)
      const queries = Hyprland.queries
      wait(450)
      compare(Hyprland.streams, 0)
      compare(Hyprland.queries, queries)
      reply(true, true)
      compare(Hyprland.starts, before + 4)
      // A fresh answer restores streams. Either output can veto renewal.
      for (const dockAwake of [false, true]) {
        pending()
        reply(true, true)
        pending(4)
        reply(dockAwake, !dockAwake)
        waitUntil(() => Hyprland.streams === 0)
      }
      pending()
      reply(true, true)
      pending(4)
      preview.section = null
      reply(true, true)
      waitUntil(() => Hyprland.streams === 0)
      const closed = Hyprland.queries
      wait(180)
      compare(Hyprland.queries, closed)
    }
  }
}
