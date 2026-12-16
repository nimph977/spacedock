import { test } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"

// Keep the real Preview, tile loaders and LatestProcess queue. Both IPC
// channels and the capture surface are inert and controlled by the test.
test("Qt Quick waits for the current preview's DPMS reply before streaming", t => {
  const dir = mkdtempSync(join(tmpdir(), "sd-preview-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const write = (file, text) => writeFileSync(join(dir, file), text)
  function mock(uri, types) {
    const path = uri.replaceAll(".", "/")
    mkdirSync(join(dir, path), { recursive: true })
    const defs = ["module " + uri]
    for (const [type, source] of Object.entries(types)) {
      const singleton = source.startsWith("QtObject")
      defs.push((singleton ? "singleton " : "") + type + " 1.0 " + type + ".qml")
      write(path + "/" + type + ".qml", (singleton ? "pragma Singleton\n" : "") + "import QtQuick\n" + source)
    }
    write(path + "/qmldir", defs.join("\n") + "\n")
  }
  mock("Quickshell", { Quickshell: "QtObject { property var screens: [] }" })
  mock("Quickshell.Hyprland", {
    Hyprland: `QtObject {
      property var monitors: ({values: []})
      property var workspaces: ({values: []})
      property int refreshes: 0
      property var query
      property int queries: 0
      property int starts: 0
      property int streams: 0
      signal rawEvent(var event)
      function refreshMonitors() { refreshes++ }
      function refreshToplevels() {}
    }`
  })
  mock("Quickshell.Io", {
    Process: `import Quickshell.Hyprland
    Item {
      property bool running
      property var command
      property var stdout
      signal exited(int code, int status)
      onRunningChanged: if (running) { Hyprland.query = this; Hyprland.queries++ }
    }`,
    StdioCollector: "Item { property string text }"
  })
  mock("Quickshell.Wayland", {
    ScreencopyView: `import Quickshell.Hyprland
    Item {
      property var captureSource
      property bool live
      property bool hasContent
      property size constraintSize
      property size sourceSize
      onLiveChanged: {
        if (live) Hyprland.starts++
        Hyprland.streams += live ? 1 : -1
      }
      Component.onDestruction: if (live) Hyprland.streams--
    }`
  })
  mock("qs.Commons", {
    Style: "QtObject { property int cornerRadius: 8; property int normalBorderWidth: 1; property var spacing: ({ md:6, sm:4 }) }",
    Color: `QtObject {
      property color background: "black"
      property color foreground: "white"
      property var popups: ({ background:"black", text:"white", border:"gray" })
    }`,
    Util: "QtObject { function alpha(c, a) { return c } }"
  })
  write("AgentBadge.qml", "import QtQuick\nItem { property int size; property bool motion }")
  for (const file of ["Model.js", "KeyedModel.qml", "LatestProcess.qml", "tests/tst_preview.qml"])
    copyFileSync(new URL("../" + file, import.meta.url), join(dir, file.split("/").pop()))
  const preview = readFileSync(new URL("../Preview.qml", import.meta.url), "utf8")
  assert.ok(preview.includes("id: refresh\n    running: preview.shown && preview.layout.length > 0\n    repeat: true\n    interval: 500"))
  write("Preview.qml", preview.replace(
    "id: refresh\n    running: preview.shown && preview.layout.length > 0\n    repeat: true\n    interval: 500",
    "id: refresh\n    running: preview.shown && preview.layout.length > 0\n    repeat: true\n    interval: 120"))
  const runner = ["/usr/lib/qt6/bin/qmltestrunner", "/usr/lib64/qt6/bin/qmltestrunner"].find(existsSync) || "qmltestrunner6"
  const result = spawnSync(runner, ["-o", "-,txt", "-input", dir, "-import", dir], {
    cwd: dir, timeout: 22000, encoding: "utf8",
    env: { PATH: process.env.PATH, LANG: "C.UTF-8", QT_QPA_PLATFORM: "offscreen", QT_QUICK_BACKEND: "software",
      QML_DISABLE_DISK_CACHE: "1", HOME: dir, XDG_CACHE_HOME: dir, XDG_CONFIG_HOME: dir, XDG_RUNTIME_DIR: dir }
  })
  if (result.error?.code === "ENOENT") return t.skip("requires Qt 6 qmltestrunner")
  const log = result.stdout + result.stderr
  assert.equal(result.status, 0, log)
  assert.doesNotMatch(log, /QWARN|Binding loop|TypeError|ReferenceError|Unable to assign/, log)
})
