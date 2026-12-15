import { test } from "node:test"
import assert from "node:assert/strict"
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { spawnSync } from "node:child_process"
import { tmpdir } from "node:os"
import { join } from "node:path"

// Actual store and QML drop handlers, with a private HOME and fake windows.
// Force a stale revision synchronously rather than racing the debounce timer.
test("a conflicting pin save never moves a window, and the next drop still works", t => {
  if (!existsSync("/usr/bin/quickshell")) return t.skip("requires Quickshell")
  const dir = mkdtempSync(join(tmpdir(), "sd-pin-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const file = join(dir, ".config/omarchy/spacedock.json")
  mkdirSync(join(dir, ".config/omarchy"), { recursive: true })
  mkdirSync(join(dir, "scripts"))
  writeFileSync(file, '{"pins":{"1":["app"]}}')
  for (const name of ["ConfigStore.qml", "Model.js", "scripts/state.py"])
    copyFileSync(new URL("../../" + name, import.meta.url), join(dir, name))
  const src = readFileSync(new URL("../../Spacedock.qml", import.meta.url), "utf8")
  const handlers = ["drop", "setPins", "pinnedAt"].map(name => {
    const start = src.indexOf("  function " + name + "(")
    assert.notEqual(start, -1)
    return src.slice(start, src.indexOf("\n  }", start) + 4)
  }).join("\n")
  writeFileSync(join(dir, "shell.qml"), `import QtQuick
import Quickshell
import "Model.js" as Model
ShellRoot {
  id: root
  QtObject { id: handle }
  property var windows: [{ key: "app", ws: 1, toplevel: handle }]
  property var pins: Model.normalizeConfig(settings.value).pins
  property var pendingMoves: Object.create(null)
  property int stage: 0
  function moveWindows(list, ws) {
    console.log("SD_MOVE", stage, list.length, ws, settings.saved.pins[ws])
    Qt.quit()
  }
  ${handlers}
  ConfigStore {
    id: settings
    onFailed: {
      root.pendingMoves = Object.create(null)
      console.log("SD_CONFLICT", root.pinnedAt("app"))
      root.stage = 2
    }
  }
  Timer {
    running: true
    repeat: true
    interval: 20
    onTriggered: {
      if (!settings.revision) return
      if (root.stage === 0) {
        root.stage = 1
        settings.revision = "stale"
        root.drop("app", 1, "2")
      } else if (root.stage === 2) {
        root.stage = 3
        root.drop("app", 1, "2")
        root.drop("app", 2, "3")
        stop()
      }
    }
  }
}
`)
  const result = spawnSync("/usr/bin/quickshell", ["--no-color", "-p", dir], {
    cwd: dir, timeout: 5000, killSignal: "SIGKILL", encoding: "utf8",
    env: { HOME: dir, XDG_RUNTIME_DIR: dir, LANG: "C.UTF-8", QT_QPA_PLATFORM: "offscreen",
      QS_DISABLE_FILE_WATCHER: "1", PATH: "/usr/bin", DBUS_SESSION_BUS_ADDRESS: "unix:path=" + join(dir, "no-bus") }
  })
  const log = result.stdout + result.stderr
  assert.equal(result.status, 0, log)
  assert.match(log, /SD_CONFLICT 1/, log)
  assert.equal(log.match(/SD_MOVE/g)?.length, 1, log)
  assert.match(log, /SD_MOVE 3 1 3 .*app/, log)
  assert.deepEqual(JSON.parse(readFileSync(file, "utf8")).pins, { 3: ["app"] })
})
